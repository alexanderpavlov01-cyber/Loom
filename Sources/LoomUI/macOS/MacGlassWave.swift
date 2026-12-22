import AppKit
import IOSurface
import LoomCore
import Metal

public enum LoomGlassWaves {
    public static var enabled: () -> Bool = { LoomControlLens.enabled() }
}

struct LoomGlassWavePipelines {
    let crests: MTLComputePipelineState
    let radii: MTLComputePipelineState
    let content: MTLRenderPipelineState
    let multiply: MTLRenderPipelineState
    let mask: MTLRenderPipelineState
    let displacement: MTLRenderPipelineState
}

extension LoomGlassWaveDrawing {
    static func encode(_ buffer: MTLCommandBuffer, pipelines: LoomGlassWavePipelines, heights: MTLBuffer, parameters: [Float], disc: Bool = false, texture: MTLTexture, fresh: Bool,
                       draws: [(pipeline: MTLRenderPipelineState, slot: Slot)], uniforms: (Slot) -> [Float]) -> Bool {
        guard let kernel = buffer.makeComputeCommandEncoder() else { return false }
        let shape = disc ? pipelines.radii : pipelines.crests
        kernel.setComputePipelineState(shape)
        kernel.setBytes(parameters, length: parameters.count * MemoryLayout<Float>.size, index: 0)
        kernel.setBuffer(heights, offset: 0, index: 1)
        let threads = min(disc ? LoomGlassDiscModel.sampleCount : sampleCount, shape.maxTotalThreadsPerThreadgroup)
        kernel.dispatchThreadgroups(MTLSize(width: 3, height: 1, depth: 1), threadsPerThreadgroup: MTLSize(width: threads, height: 1, depth: 1))
        kernel.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = fresh ? .clear : .load
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = buffer.makeRenderCommandEncoder(descriptor: pass) else { return false }
        encoder.setFragmentBuffer(heights, offset: 0, index: 1)
        let edge = LoomGlassWaveAtlas.edge
        for (pipeline, slot) in draws {
            let values = uniforms(slot)
            encoder.setViewport(MTLViewport(originX: Double(slot.x - edge), originY: Double(slot.y - edge), width: Double(slot.width + 2 * edge), height: Double(slot.height + 2 * edge), znear: 0, zfar: 1))
            encoder.setRenderPipelineState(pipeline)
            encoder.setFragmentBytes(values, length: values.count * MemoryLayout<Float>.size, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
        return true
    }
}

final class LoomGlassWaveAtlas {
    static let phases = GlassWaveAtlasLayout.phases
    static let largestSide = GlassWaveAtlasLayout.largestSide
    static let edge = GlassWaveAtlasLayout.edge

    let surface: IOSurface
    let texture: MTLTexture
    let sizes: [(width: Int, height: Int)]
    let space: CGColorSpace
    private let slots: [[LoomGlassWaveDrawing.Slot]]
    private var phase = 0
    private(set) var fresh = true

    static func layout(_ sizes: [(width: Int, height: Int)]) -> (width: Int, height: Int, slots: [[LoomGlassWaveDrawing.Slot]]) {
        GlassWaveAtlasLayout.layout(sizes)
    }

    init?(_ sizes: [(width: Int, height: Int)], space: CGColorSpace) {
        let layout = Self.layout(sizes)
        guard layout.width <= Self.largestSide, layout.height <= Self.largestSide,
              let made = LoomShaders.shared.makeStillTarget(width: layout.width, height: layout.height, space: space.copyPropertyList()) else { return nil }
        (surface, texture) = made
        self.sizes = sizes
        self.space = space
        slots = layout.slots
    }

    func fits(_ sizes: [(width: Int, height: Int)], space: CGColorSpace) -> Bool {
        space === self.space && sizes.elementsEqual(self.sizes) { $0 == $1 }
    }

    func next() -> [LoomGlassWaveDrawing.Slot] { slots[phase] }

    func advance() {
        phase = (phase + 1) % Self.phases
        fresh = false
    }

    func show(_ slot: LoomGlassWaveDrawing.Slot, in layer: CALayer) {
        if layer.contents as AnyObject? !== surface { layer.contents = surface }
        layer.contentsRect = rect(slot)
    }

    func rect(_ slot: LoomGlassWaveDrawing.Slot) -> CGRect {
        let width = CGFloat(texture.width), height = CGFloat(texture.height)
        return CGRect(x: CGFloat(slot.x) / width, y: CGFloat(slot.y) / height, width: CGFloat(slot.width) / width, height: CGFloat(slot.height) / height)
    }
}

final class LoomGlassWaveBackdrop {
    static let sourceName = "loom.glassWave.displacement"
    let container = LoomShaderSource()
    let backdrop: CALayer
    let mask = LoomShaderSource()
    let displacement = LoomShaderSource()

    static var available: Bool {
        #if arch(arm64)
        if #available(macOS 26.0, *) { return LoomGlassTemplates.available }
        #endif
        return false
    }

    init?() {
        guard let filter = LoomVariableBlur.filter("displacementMap"), let backdrop = LoomVariableBlur.backdropClass?.init() else { return nil }
        self.backdrop = backdrop
        backdrop.delegate = LoomActionlessDelegate.shared
        backdrop.setValue(1.0, forKey: "scale")
        backdrop.rasterizationScale = 1
        if let blur = LoomVariableBlur.filter("gaussianBlur") {
            blur.setValue(1.0, forKey: "inputRadius")
            backdrop.filters = [blur]
        }
        mask.magnificationFilter = .linear
        backdrop.mask = mask
        container.addSublayer(backdrop)
        displacement.name = Self.sourceName
        displacement.zPosition = -1
        displacement.magnificationFilter = .linear
        container.addSublayer(displacement)
        filter.setValue(Self.sourceName, forKey: "inputSourceSublayerName")
        filter.setValue(-LoomGlassWaveDrawing.displacementAmount, forKey: "inputAmount")
        filter.setValue(NSValue(point: CGPoint(x: 0.5, y: 0.5)), forKey: "inputOffset")
        container.filters = [filter]
    }

    func layout(_ bounds: CGRect, scale: CGFloat) {
        container.rasterizationScale = scale
        for layer in [container, backdrop, mask, displacement] { layer.frame = bounds }
    }
}

final class LoomGlassWaveMask {
    let layer = LoomShaderSource()
    let bar = CAShapeLayer()
    let overflow = CAGradientLayer()

    init() {
        let clear = CGColor(gray: 0, alpha: 0), white = CGColor(gray: 1, alpha: 1)
        bar.fillColor = white
        overflow.colors = [clear, clear, white, white, clear, clear]
        overflow.startPoint = CGPoint(x: 0, y: 0.5)
        overflow.endPoint = CGPoint(x: 1, y: 0.5)
        for part in [bar, overflow] {
            part.delegate = LoomActionlessDelegate.shared
            layer.addSublayer(part)
        }
    }

    func layout(_ size: CGSize, spec: LoomGlassWaveSpec) {
        layer.frame = CGRect(origin: .zero, size: size)
        bar.frame = layer.frame
        let radius = min(spec.rest, size.width) / 2
        bar.path = CGPath(roundedRect: CGRect(x: 0, y: 0, width: size.width, height: spec.rest), cornerWidth: radius, cornerHeight: radius, transform: nil)
        overflow.frame = CGRect(x: 0, y: spec.rest, width: size.width, height: max(0, size.height - spec.rest))
        let edge = Double(spec.edgeInset(width: size.width))
        overflow.locations = [0, edge * 0.5, edge, 1 - edge, 1 - edge * 0.5, 1].map { NSNumber(value: $0) }
    }
}

final class GlassWaveLayer: LoomLayer {
    static let colorDuration = GlassWavePlayback.colorDuration
    static var isActive: () -> Bool = { NSApp?.isActive ?? false }
    static var reducesMotion: () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    weak var frameDriver: LoomFrameDriver?
    private var playback = GlassWavePlayback()
    var spec: LoomGlassWaveSpec { playback.spec }
    var model: LoomGlassWaveModel? { playback.model }
    var disc: LoomGlassDiscModel? { playback.disc }
    private(set) var backdrop: LoomGlassWaveBackdrop?
    private(set) var multiply: LoomShaderSource?
    let content = LoomShaderSource()
    let stack = LoomShaderSource()
    private(set) var shape: LoomGlassWaveMask?
    private(set) var draws = 0
    private var palette: [CGColor] = []
    private var shown: [Float] = []
    private var stopFrames: (() -> Void)?
    private var observers: [(NotificationCenter, NSObjectProtocol)] = []
    private var heights: MTLBuffer?
    private(set) var atlas: LoomGlassWaveAtlas?
    private var converted: (palette: [CGColor], space: CGColorSpace, values: [Float])?

    var framesRunning: Bool { stopFrames != nil }

    override var rasterSpace: CGColorSpace {
        didSet { if rasterSpace !== oldValue { redraw() } }
    }

    var visible = false {
        didSet {
            guard visible != oldValue else { return }
            observe(visible)
            refreshFrames()
            if visible { redraw() } else { releaseSurfaces() }
        }
    }

    deinit {
        stopFrames?()
        for (center, token) in observers { center.removeObserver(token) }
    }

    func reset() {
        visible = false
        releaseSurfaces()
        playback = GlassWavePlayback()
        palette = []
        shown = []
        frameDriver = nil
        installGlass(false)
        stack.removeFromSuperlayer()
        shape = nil
    }

    private var mode: LoomGlassWaveMode { playback.mode(hasBackdrop: backdrop != nil) }
    private var animates: Bool { playback.animates(reducedMotion: Self.reducesMotion(), active: Self.isActive()) }

    override func configure(_ e: Element, theme: LoomTheme) {
        let next = LoomGlassWaveSpec(e.style.glassWave)
        let changed = playback.configure(next, dark: theme.isDark, level: e.style.value)
        if stack.superlayer == nil {
            let mask = LoomGlassWaveMask()
            shape = mask
            stack.addSublayer(content)
            addSublayer(stack)
        }
        stack.mask = next.disc == nil ? shape?.layer : nil
        installGlass(LoomGlassWaveBackdrop.available && LoomGlassWaves.enabled() && !next.flat)
        if changed { place() }
        let colors = (0 ..< 2).map { i -> CGColor in
            let value = i < next.colors.count ? next.colors[i] : next.colors.first ?? .null
            return value == .null ? theme.color(e.effectiveForeground, default: "accent") : theme.color(ColorRef(value), default: "accent")
        }
        let recolored = colors != palette
        if recolored {
            let animated = !palette.isEmpty && visible && !Self.reducesMotion() && frameDriver != nil
            palette = colors
            playback.recolor(from: shown, animated: animated)
        }
        refreshFrames()
        if changed || recolored { redraw() }
    }

    override func layoutContent() {
        place()
        redraw()
    }

    private func place() {
        guard stack.superlayer != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let box = CGRect(origin: .zero, size: bounds.size)
        for layer in [stack, content] + [multiply].compactMap({ $0 }) { layer.frame = box }
        backdrop?.layout(box, scale: contentsScale)
        if box.width > 0 { shape?.layout(box.size, spec: spec) }
        CATransaction.commit()
    }

    private func installGlass(_ on: Bool) {
        guard on != (backdrop != nil) else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        guard on, let glass = LoomGlassWaveBackdrop() else {
            backdrop?.container.removeFromSuperlayer()
            backdrop = nil
            multiply?.removeFromSuperlayer()
            multiply = nil
            content.compositingFilter = nil
            return
        }
        let darkening = LoomShaderSource()
        darkening.compositingFilter = "multiplyBlendMode"
        stack.insertSublayer(glass.container, at: 0)
        stack.insertSublayer(darkening, below: content)
        content.compositingFilter = "plusL"
        backdrop = glass
        multiply = darkening
        place()
    }

    private func releaseSurfaces() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        atlas = nil
        for layer in [content, multiply, backdrop?.mask, backdrop?.displacement] { layer?.contents = nil }
        CATransaction.commit()
    }

    private func observe(_ on: Bool) {
        for (center, token) in observers { center.removeObserver(token) }
        observers = []
        guard on else { return }
        func watch(_ center: NotificationCenter, _ name: Notification.Name) {
            observers.append((center, center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in self?.refreshFrames() }))
        }
        watch(.default, NSApplication.didBecomeActiveNotification)
        watch(.default, NSApplication.didResignActiveNotification)
        watch(NSWorkspace.shared.notificationCenter, NSWorkspace.accessibilityDisplayOptionsDidChangeNotification)
    }

    func refreshFrames() {
        let wanted = visible && model != nil && (animates || playback.fade != nil)
        guard wanted != (stopFrames != nil) else { return }
        guard wanted, let frameDriver else {
            stopFrames?()
            stopFrames = nil
            return
        }
        stopFrames = frameDriver.loomFrames(maxFps: 0) { [weak self] seconds in self?.step(seconds) }
    }

    func step(_ seconds: Double) {
        if playback.step(seconds, animates: animates) { refreshFrames() }
        redraw()
    }

    private func colors(in space: CGColorSpace) -> [Float] {
        let target: [Float]
        if let converted, converted.space === space, converted.palette == palette {
            target = converted.values
        } else {
            target = palette.flatMap { LoomGlassWaveLayerColor.components($0, in: space) }
            converted = (palette, space, target)
        }
        return playback.colors(toward: target)
    }

    private func redraw() {
        let size = bounds.size, scale = contentsScale
        guard visible, let model, palette.count == 2, size.width > 0, size.height > 0, scale > 0,
              let pipelines = LoomShaders.shared.glassWave, let device = LoomShaders.shared.device, let queue = LoomShaders.shared.queue else { return }
        let width = Int(ceil(size.width * scale)), height = Int(ceil(size.height * scale)), narrow = spec.disc == nil ? Int(ceil(size.width)) : width
        guard width <= 8192, height <= 8192 else { return }
        if heights == nil { heights = device.makeBuffer(length: 3 * LoomGlassDiscModel.sampleCount * MemoryLayout<Float>.size, options: .storageModePrivate) }
        guard let heights, let buffer = queue.makeCommandBuffer() else { return }
        let space = rasterSpace
        var passes: [(layer: CALayer, pipeline: MTLRenderPipelineState, width: Int)] = [(content, pipelines.content, width)]
        if let backdrop, let multiply { passes += [(multiply, pipelines.multiply, width), (backdrop.mask, pipelines.mask, narrow), (backdrop.displacement, pipelines.displacement, narrow)] }
        let sizes = passes.map { (width: $0.width, height: height) }
        if atlas?.fits(sizes, space: space) != true { atlas = LoomGlassWaveAtlas(sizes, space: space) }
        guard let atlas else { return }
        let slots = atlas.next()
        shown = colors(in: space)
        guard encode(buffer, pipelines: pipelines, heights: heights, model: model, atlas: atlas, mode: mode, draws: zip(passes, slots).map { ($0.pipeline, $1) }) else { return }
        buffer.commit()
        buffer.waitUntilScheduled()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (pass, slot) in zip(passes, slots) { atlas.show(slot, in: pass.layer) }
        CATransaction.commit()
        atlas.advance()
        draws += 1
    }

    private func encode(_ buffer: MTLCommandBuffer, pipelines: LoomGlassWavePipelines, heights: MTLBuffer, model: LoomGlassWaveModel, atlas: LoomGlassWaveAtlas, mode: LoomGlassWaveMode,
                        draws: [(MTLRenderPipelineState, LoomGlassWaveDrawing.Slot)]) -> Bool {
        let size = bounds.size, colors = shown, dark = playback.dark, crests = spec.crests
        let parameters = disc.flatMap { model in spec.disc.map { model.parameters(disc: $0, flat: spec.flat) } } ?? model.parameters(width: size.width, spec: spec), round = spec.disc != nil
        return LoomGlassWaveDrawing.encode(buffer, pipelines: pipelines, heights: heights, parameters: parameters, disc: round, texture: atlas.texture, fresh: atlas.fresh, draws: draws, uniforms: {
            LoomGlassWaveDrawing.uniforms(colors: colors, size: size, slot: $0, mode: mode, dark: dark, crests: crests, disc: round)
        })
    }

    override func render(in context: CGContext) {
        guard let backdrop, let multiply, let plain = plainPicture() else { return super.render(in: context) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shown = (contents: content.contents, rect: content.contentsRect, filter: content.compositingFilter)
        for layer in [backdrop.container, multiply] { layer.isHidden = true }
        content.compositingFilter = nil
        content.contents = plain.image
        content.contentsRect = plain.rect
        super.render(in: context)
        for layer in [backdrop.container, multiply] { layer.isHidden = false }
        (content.contents, content.contentsRect, content.compositingFilter) = shown
        CATransaction.commit()
    }

    private func plainPicture() -> (image: CGImage, rect: CGRect)? {
        let size = [(width: Int(ceil(bounds.width * contentsScale)), height: Int(ceil(bounds.height * contentsScale)))]
        guard !shown.isEmpty, let model, let heights, let pipelines = LoomShaders.shared.glassWave, let buffer = LoomShaders.shared.queue?.makeCommandBuffer(),
              let picture = LoomGlassWaveAtlas(size, space: rasterSpace) else { return nil }
        let slot = picture.next()[0]
        guard encode(buffer, pipelines: pipelines, heights: heights, model: model, atlas: picture, mode: .plain, draws: [(pipelines.content, slot)]) else { return nil }
        buffer.commit()
        return LoomShaders.readBack(picture.texture)?.copy(colorSpace: rasterSpace).map { ($0, picture.rect(slot)) }
    }
}

enum LoomGlassWaveLayerColor {
    static func components(_ color: CGColor, in space: CGColorSpace) -> [Float] {
        let parts = (color.converted(to: space, intent: .defaultIntent, options: nil) ?? color).components ?? []
        switch parts.count {
        case 4...: return parts.prefix(4).map { Float($0) }
        case 2: return [Float(parts[0]), Float(parts[0]), Float(parts[0]), Float(parts[1])]
        default: return [0, 0, 0, 0]
        }
    }
}
