import CoreGraphics
import Foundation
import Metal
import MetalPerformanceShaders
import MinamoShared

/// Composites the current scene into one image. Used only on the rendering queue.
///
/// Walks the scene's `Graph` back from the output. Each node is drawn once per frame, and its result is reused.
final class Compositor {
    static let workingFormat = MTLPixelFormat.rgba16Float
    private static let distanceFormat = MTLPixelFormat.r16Float

    let device: MTLDevice
    private let library: FilterLibrary
    private let importPipeline: MTLRenderPipelineState
    private let imagePipeline: MTLRenderPipelineState
    private let quadPipeline: MTLRenderPipelineState
    private let outputPipeline: MTLRenderPipelineState
    private let maskPipeline: MTLRenderPipelineState
    private let distancePipeline: MTLRenderPipelineState
    private let distanceTransform: MPSImageEuclideanDistanceTransform

    private struct Slot {
        var provider: SourceProvider
        var imported: MTLTexture?
        var importedVersion: Int?
        var importedEncoding: SourceFrame.Encoding?
    }

    private var slots: [UUID: Slot] = [:]
    private var pool: [MTLTexture] = []
    private var blank: MTLTexture?
    private var usedThisFrame: [MTLTexture] = []

    /// What a filter with `@previous` output in the last frame
    private struct History {
        var texture: MTLTexture
        var padding: Int
        var inputSize: (width: Int, height: Int)
        var filter: CompiledFilter
    }

    /// Keeps images apart when the same effect applies to several videos
    private struct HistoryKey: Hashable {
        /// The stack node the video passes through, or the effect node
        var owner: UUID
        var index: Int
    }

    /// Holds only the last frame. Starts from transparent after switching scenes or a pause in rendering
    private var histories: [HistoryKey: History] = [:]
    private var nextHistories: [HistoryKey: History] = [:]

    init(device: MTLDevice, filters: FilterLibrary, outputFormat: MTLPixelFormat = .bgra8Unorm) throws {
        self.device = device
        self.library = filters
        let library = try device.makeLibrary(source: ShaderSource.compositor, options: nil)
        func pipeline(_ vertex: String, _ fragment: String, _ format: MTLPixelFormat, blends: Bool = false) throws -> MTLRenderPipelineState {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: vertex)
            descriptor.fragmentFunction = library.makeFunction(name: fragment)
            let attachment = descriptor.colorAttachments[0]!
            attachment.pixelFormat = format
            if blends {
                attachment.isBlendingEnabled = true
                attachment.sourceRGBBlendFactor = .one
                attachment.sourceAlphaBlendFactor = .one
                attachment.destinationRGBBlendFactor = .oneMinusSourceAlpha
                attachment.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            }
            return try device.makeRenderPipelineState(descriptor: descriptor)
        }
        importPipeline = try pipeline("minamo_vertex", "minamo_import", Self.workingFormat)
        imagePipeline = try pipeline("minamo_vertex", "minamo_import_image", Self.workingFormat)
        quadPipeline = try pipeline("minamo_quad_vertex", "minamo_quad_fragment", Self.workingFormat, blends: true)
        outputPipeline = try pipeline("minamo_vertex", "minamo_output", outputFormat)
        maskPipeline = try pipeline("minamo_vertex", "minamo_mask", Self.distanceFormat)
        distancePipeline = try pipeline("minamo_vertex", "minamo_distance", Self.distanceFormat)
        distanceTransform = MPSImageEuclideanDistanceTransform(device: device)
        distanceTransform.searchLimitRadius = Float(FilterDefinition.maximumDistance)
    }

    /// The state of the sources, for the selection frame and lists in the UI.
    struct SourceInfo: Equatable {
        var size: CGSize?
        var status: SourceStatus
    }

    /// Composites at the size of `canvas`, then scales to `output`. A smaller output doesn't change placements or how filters look.
    func render(
        _ document: Document, cycles: [UUID: CycleReading] = [:], time: Double, canvas: CGSize,
        into output: MTLTexture, commands: MTLCommandBuffer
    ) -> [UUID: SourceInfo] {
        defer {
            // Don't overwrite images that the next frame reads
            pool = usedThisFrame.filter { texture in !nextHistories.values.contains { $0.texture === texture } }
                + histories.values.map(\.texture)
            usedThisFrame = []
            histories = nextHistories
            nextHistories = [:]
        }
        syncProviders(document.sources)

        var infos: [UUID: SourceInfo] = [:]
        var sources: [UUID: MTLTexture] = [:]
        var patterns: [UUID: PatternSettings] = [:]
        for source in document.sources {
            // Drawn for each node, because what is connected to its parameters differs by node
            if case .pattern(let settings) = source.kind {
                patterns[source.id] = settings
                infos[source.id] = SourceInfo(size: library.compiled(settings.file) == nil ? nil : canvas, status: .ready)
                continue
            }
            let imported = importSource(source.id, commands: commands)
            sources[source.id] = imported
            infos[source.id] = SourceInfo(
                size: imported.map { CGSize(width: $0.width, height: $0.height) },
                status: slots[source.id]?.provider.status ?? .ready)
        }

        var frame = Frame(
            graph: document.currentScene.graph, sources: sources, patterns: patterns,
            filters: Dictionary(document.filters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), cycles: cycles,
            size: (Int(canvas.width), Int(canvas.height)), time: time, commands: commands)
        let layer = frame.graph.output?.mainInput.flatMap { draw($0, in: &frame) }
        let final = layer.flatMap { $0.isCanvas ? $0 : merge([$0], in: frame) } ?? merge([], in: frame)
        if let final { encode(outputPipeline, into: output, textures: [final.texture], commands: commands) }
        return infos
    }

    // MARK: Sources

    private func syncProviders(_ sources: [Source]) {
        let ids = Set(sources.map(\.id))
        for id in slots.keys where !ids.contains(id) { slots[id] = nil }
        for source in sources where slots[source.id]?.provider.update(source.kind) != true {
            slots[source.id] = SourceProviders.make(source.kind, device: device).map { Slot(provider: $0) }
        }
    }

    private func importSource(_ id: UUID, commands: MTLCommandBuffer) -> MTLTexture? {
        guard var slot = slots[id], let frame = slot.provider.frame() else { return nil }
        if let imported = slot.imported, let version = frame.version,
           version == slot.importedVersion, frame.encoding == slot.importedEncoding { return imported }

        let width = frame.texture.width, height = frame.texture.height
        if slot.imported?.width != width || slot.imported?.height != height {
            slot.imported = allocate(width: width, height: height, mipmapped: false)
        }
        guard let target = slot.imported else { return nil }
        switch frame.encoding {
        case .image:
            encode(imagePipeline, into: target, textures: [frame.texture], commands: commands)
        case .video(let alpha, let flips):
            let mode: Int32 = switch alpha {
            case .premultiplied: 0
            case .straight: 1
            case .opaque: 2
            }
            var uniforms = (mode, Int32(flips ? 1 : 0))
            encode(importPipeline, into: target, textures: [frame.texture], commands: commands) {
                $0.setFragmentBytes(&uniforms, length: 8, index: 0)
            }
        }
        slot.importedVersion = frame.version
        slot.importedEncoding = frame.encoding
        slots[id] = slot
        return target
    }

    // MARK: Nodes

    /// The image coming out of a node. Images from sources keep their original pixels and carry their placement along.
    private struct Layer {
        var texture: MTLTexture
        /// How far a margin added by filters moved it from the original top left corner
        var origin = CGPoint.zero
        var placement = Placement()
        /// A composited image of the same size as `canvas`
        var isCanvas = false
        /// The thickness given by a filter, for the filters after it to draw. Merging makes it flat again
        var depth = 0.0
        /// The radius of its rounded edges
        var round = 0.0

        /// The area it covers in the output
        var frame: CGRect {
            CGRect(
                x: placement.x + origin.x * placement.scaleX,
                y: placement.y + origin.y * placement.scaleY,
                width: Double(texture.width) * placement.scaleX,
                height: Double(texture.height) * placement.scaleY)
        }
    }

    /// Things needed only while drawing one frame
    private struct Frame {
        let graph: Graph
        let sources: [UUID: MTLTexture]
        let patterns: [UUID: PatternSettings]
        let filters: [UUID: FilterInstance]
        let cycles: [UUID: CycleReading]
        let size: (width: Int, height: Int)
        let time: Double
        let commands: MTLCommandBuffer
        /// Nodes that are done. nil if they have no video
        var finished: [UUID: Layer?] = [:]
    }

    private func draw(_ id: UUID, in frame: inout Frame) -> Layer? {
        if let layer = frame.finished[id] { return layer }
        // Makes sure this ends even if the links form a loop
        frame.finished[id] = .some(nil)
        guard let node = frame.graph[id] else { return nil }
        let layer: Layer?
        switch node.kind {
        case .source(let item):
            let isOn = frame.graph.isOn(node, cycles: frame.cycles)
            let texture = !isOn ? nil : frame.patterns[item.sourceID].map { draw($0, at: node, in: frame) } ?? frame.sources[item.sourceID]
            layer = texture.flatMap { cropped($0, by: item.crop, commands: frame.commands) }.map { Layer(texture: $0, placement: item.placement) }
        case .stack(let effects):
            let isOn = frame.graph.isOn(node, cycles: frame.cycles)
            var current = node.mainInput.flatMap { draw($0, in: &frame) }
            for (index, id) in effects.enumerated() {
                guard let effect = frame.graph[id] else { continue }
                let isOn = isOn && frame.graph.isOn(effect, cycles: frame.cycles)
                current = current.flatMap { apply(effect, isOn: isOn, to: $0, key: HistoryKey(owner: node.id, index: index), in: &frame) }
            }
            layer = current
        case .merge where !frame.graph.isOn(node, cycles: frame.cycles):
            layer = node.mainInput.flatMap { draw($0, in: &frame) }
        case .merge:
            var layers: [Layer] = []
            for case let input? in node.inputs { draw(input, in: &frame).map { layers.append($0) } }
            layer = merge(layers, in: frame)
        case .effect:
            let isOn = frame.graph.isOn(node, cycles: frame.cycles)
            layer = node.mainInput.flatMap { draw($0, in: &frame) }
                .flatMap { apply(node, isOn: isOn, to: $0, key: HistoryKey(owner: node.id, index: 0), in: &frame) }
        case .output, .value, .cycle, .switchCycle:
            layer = nil
        }
        frame.finished[id] = .some(layer)
        return layer
    }

    /// Draws a pattern at the size of the canvas.
    private func draw(_ pattern: PatternSettings, at node: Node, in frame: Frame) -> MTLTexture? {
        guard let filter = library.compiled(pattern.file), filter.definition.isSource else { return nil }
        // Something has to be bound in place of the image, although nothing reads it
        blank = blank ?? allocate(width: 1, height: 1, mipmapped: false)
        guard let blank else { return nil }
        return run(
            filter, on: [blank], settings: frame.graph.values(pattern.values, at: node, cycles: frame.cycles),
            uniforms: FilterUniforms(width: Float(frame.size.width), height: Float(frame.size.height), time: Float(frame.time)),
            key: HistoryKey(owner: node.id, index: 0), commands: frame.commands)
    }

    /// Crops video as it leaves the source, so that the filters after it apply to the cropped shape.
    private func cropped(_ texture: MTLTexture, by crop: Crop, commands: MTLCommandBuffer) -> MTLTexture? {
        guard crop != Crop() else { return texture }
        let size = CGSize(width: texture.width, height: texture.height)
        let origin = crop.clamped(to: size), rest = crop.size(of: size)
        let width = Int(rest.width), height = Int(rest.height)
        guard let target = makeTexture(width: width, height: height), let blit = commands.makeBlitCommandEncoder() else { return nil }
        blit.copy(
            from: texture, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(x: origin.left, y: origin.top, z: 0),
            sourceSize: MTLSize(width: width, height: height, depth: 1),
            to: target, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        blit.endEncoding()
        return target
    }

    /// Draws onto one transparent image, with the first layer in front.
    private func merge(_ layers: [Layer], in frame: Frame) -> Layer? {
        guard let canvas = makeTexture(width: frame.size.width, height: frame.size.height) else { return nil }
        let quads = layers.reversed().compactMap { layer -> (MTLTexture, CGRect)? in
            quad(layer, rect: layer.frame, commands: frame.commands)
        }
        drawQuads(quads, into: canvas, commands: frame.commands)
        return Layer(texture: canvas, isCanvas: true)
    }

    private func quad(_ layer: Layer, rect: CGRect, commands: MTLCommandBuffer) -> (MTLTexture, CGRect)? {
        guard rect.width > 0, rect.height > 0 else { return nil }
        // When shrinking a lot, generate mipmaps first to avoid flicker
        let scale = min(rect.width / Double(layer.texture.width), rect.height / Double(layer.texture.height))
        return (scale < 0.7 ? mipmapped(layer.texture, commands: commands) : layer.texture, rect)
    }

    private struct FilterUniforms {
        var width: Float
        var height: Float
        var padding: Float = 0
        var time: Float
        /// The margin of the previous image. Negative if there is none
        var previousPadding: Float = -1
        /// 1 to overlay the original on a `@behind` filter
        var overlaysOriginal: Float = 0
        /// The thickness of the source
        var depth: Float = 0
        /// The radius of its rounded edges
        var round: Float = 0
    }

    /// Filters that can't be read or have an unconnected input pass the image through.
    /// Effects that output only their addition output nothing instead, so that the original doesn't appear twice.
    private func apply(_ node: Node, isOn: Bool, to base: Layer, key: HistoryKey, in frame: inout Frame) -> Layer? {
        guard let effect = node.effect else { return base }
        var layer = base
        let instance = frame.filters[effect.filterID]
        let filter = instance.flatMap { library.compiled($0.file) }
        let unfiltered = effect.overlaysOriginal || filter?.definition.drawsBehind == false ? layer : nil
        guard let instance, let filter, isOn, !filter.definition.isSource else { return unfiltered }
        let definition = filter.definition
        let settings = frame.graph.values(instance.values, at: node, cycles: frame.cycles)
        let input = layer.texture

        var textures = [input]
        for index in definition.inputs.indices.map({ $0 + 1 }) {
            guard node.inputs.indices.contains(index), let id = node.inputs[index] else { return unfiltered }
            guard let aligned = align(draw(id, in: &frame), to: layer, commands: frame.commands) else { return unfiltered }
            textures.append(aligned)
        }

        // A composited image keeps the output size
        let padding = layer.isCanvas ? 0 : definition.paddingPixels(
            values: settings, size: CGSize(width: input.width, height: input.height))
        let uniforms = FilterUniforms(
            width: Float(input.width), height: Float(input.height), padding: Float(padding), time: Float(frame.time),
            overlaysOriginal: effect.overlaysOriginal ? 1 : 0, depth: Float(layer.depth), round: Float(layer.round))
        guard let target = run(filter, on: textures, settings: settings, uniforms: uniforms, key: key, commands: frame.commands)
        else { return unfiltered }
        layer.texture = target
        layer.depth = definition.depthPixels(values: settings) ?? layer.depth
        layer.round = definition.roundPixels(values: settings) ?? layer.round
        layer.origin.x -= Double(padding)
        layer.origin.y -= Double(padding)
        return layer
    }

    /// - Parameter images: The image to process, followed by the extra inputs
    private func run(
        _ filter: CompiledFilter, on images: [MTLTexture], settings: [String: Double], uniforms: FilterUniforms,
        key: HistoryKey, commands: MTLCommandBuffer
    ) -> MTLTexture? {
        let definition = filter.definition, size = (width: Int(uniforms.width), height: Int(uniforms.height)), padding = Int(uniforms.padding)
        guard let target = makeTexture(width: size.width + padding * 2, height: size.height + padding * 2) else { return nil }
        var textures = images, uniforms = uniforms
        if definition.usesPrevious {
            let history = histories[key].flatMap { $0.filter === filter && $0.inputSize == size ? $0 : nil }
            uniforms.previousPadding = history.map { Float($0.padding) } ?? -1
            textures.append(history?.texture ?? images[0])
            nextHistories[key] = History(texture: target, padding: padding, inputSize: size, filter: filter)
        }
        if definition.usesDistance {
            guard let distances = distances(of: images[0], commands: commands) else { return nil }
            textures.append(distances)
        }
        var values = definition.parameters.map { Float($0.value(in: settings)) }
        if values.isEmpty { values = [0] }
        encode(filter.pipeline, into: target, textures: textures, commands: commands) {
            $0.setFragmentBytes(&uniforms, length: MemoryLayout<FilterUniforms>.size, index: 0)
            if values.count * 4 <= 4096 {
                $0.setFragmentBytes(values, length: values.count * 4, index: 1)
            } else {
                $0.setFragmentBuffer(device.makeBuffer(bytes: values, length: values.count * 4), offset: 0, index: 1)
            }
        }
        return target
    }

    /// Redraws a second or later input so that it lines up with the first image as they appear in the output.
    private func align(_ layer: Layer?, to base: Layer, commands: MTLCommandBuffer) -> MTLTexture? {
        if let layer, layer.isCanvas, base.isCanvas { return layer.texture }
        guard let target = makeTexture(width: base.texture.width, height: base.texture.height) else { return nil }
        let frame = base.frame
        let scaleX = base.placement.scaleX, scaleY = base.placement.scaleY
        let quads = layer.flatMap { layer -> (MTLTexture, CGRect)? in
            guard scaleX > 0, scaleY > 0 else { return nil }
            let rect = layer.frame
            return quad(layer, rect: CGRect(
                x: (rect.minX - frame.minX) / scaleX, y: (rect.minY - frame.minY) / scaleY,
                width: rect.width / scaleX, height: rect.height / scaleY), commands: commands)
        }
        drawQuads(quads.map { [$0] } ?? [], into: target, commands: commands)
        return target
    }

    // MARK: Drawing

    private func encode(
        _ pipeline: MTLRenderPipelineState, into target: MTLTexture, textures: [MTLTexture],
        commands: MTLCommandBuffer, configure: (MTLRenderCommandEncoder) -> Void = { _ in }
    ) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        for (index, texture) in textures.enumerated() { encoder.setFragmentTexture(texture, index: index) }
        configure(encoder)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func drawQuads(_ quads: [(MTLTexture, CGRect)], into canvas: MTLTexture, commands: MTLCommandBuffer) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = canvas
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(quadPipeline)
        for (texture, rect) in quads {
            // rect (16 bytes) + canvas (8 bytes), padded to 32 bytes to match the struct in Metal
            var uniforms: [Float] = [
                Float(rect.minX), Float(rect.minY), Float(rect.width), Float(rect.height),
                Float(canvas.width), Float(canvas.height), 0, 0,
            ]
            encoder.setVertexBytes(&uniforms, length: 32, index: 0)
            encoder.setFragmentTexture(texture, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
    }

    /// How far each pixel is from the outline of the image, positive inside and negative outside.
    private func distances(of source: MTLTexture, commands: MTLCommandBuffer) -> MTLTexture? {
        func make() -> MTLTexture? { makeTexture(width: source.width, height: source.height, format: Self.distanceFormat) }
        guard let mask = make(), let toSolid = make(), let toEmpty = make(), let result = make() else { return nil }
        // The transform finds the closest pixel that isn't 0, so it runs once for the solid pixels and once for the empty ones
        for (wantsSolid, target) in [(Int32(1), toSolid), (Int32(0), toEmpty)] {
            var flag = wantsSolid
            encode(maskPipeline, into: mask, textures: [source], commands: commands) { $0.setFragmentBytes(&flag, length: 4, index: 0) }
            distanceTransform.encode(commandBuffer: commands, sourceTexture: mask, destinationTexture: target)
        }
        var limit = Float(FilterDefinition.maximumDistance)
        encode(distancePipeline, into: result, textures: [source, toSolid, toEmpty], commands: commands) {
            $0.setFragmentBytes(&limit, length: 4, index: 0)
        }
        return result
    }

    private func mipmapped(_ source: MTLTexture, commands: MTLCommandBuffer) -> MTLTexture {
        guard let target = makeTexture(width: source.width, height: source.height, mipmapped: true),
              target.mipmapLevelCount > 1,
              let blit = commands.makeBlitCommandEncoder() else { return source }
        blit.copy(from: source, sourceSlice: 0, sourceLevel: 0, to: target, destinationSlice: 0,
                  destinationLevel: 0, sliceCount: 1, levelCount: 1)
        blit.generateMipmaps(for: target)
        blit.endEncoding()
        return target
    }

    // MARK: Intermediate images

    /// Reuses images from the last frame. Those not used in the current frame are released.
    private func makeTexture(
        width: Int, height: Int, mipmapped: Bool = false, format: MTLPixelFormat = workingFormat
    ) -> MTLTexture? {
        let texture: MTLTexture?
        if let index = pool.firstIndex(where: {
            $0.width == width && $0.height == height && $0.pixelFormat == format && ($0.mipmapLevelCount > 1) == (mipmapped && max(width, height) > 1)
        }) {
            texture = pool.remove(at: index)
        } else {
            texture = allocate(width: width, height: height, mipmapped: mipmapped, format: format)
        }
        if let texture { usedThisFrame.append(texture) }
        return texture
    }

    private func allocate(
        width: Int, height: Int, mipmapped: Bool, format: MTLPixelFormat = workingFormat
    ) -> MTLTexture? {
        guard width <= 16384, height <= 16384 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: format, width: width, height: height, mipmapped: mipmapped)
        descriptor.usage = format == Self.distanceFormat ? [.renderTarget, .shaderRead, .shaderWrite] : [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }
}
