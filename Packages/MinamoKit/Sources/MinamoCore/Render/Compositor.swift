import CoreGraphics
import Foundation
import Metal
import MinamoShared

/// 今のシーンを 1 枚に合成する。描画キューからだけ使う。
///
/// シーンの `Graph` を出力からさかのぼって描く。どのノードも 1 フレームに 1 回だけ描き、結果を使い回す。
final class Compositor {
    static let workingFormat = MTLPixelFormat.rgba16Float

    let device: MTLDevice
    private let library: FilterLibrary
    private let importPipeline: MTLRenderPipelineState
    private let imagePipeline: MTLRenderPipelineState
    private let quadPipeline: MTLRenderPipelineState
    private let outputPipeline: MTLRenderPipelineState
    private let testPipeline: MTLRenderPipelineState

    private struct Slot {
        var provider: SourceProvider
        var imported: MTLTexture?
        var importedVersion: Int?
        var importedEncoding: SourceFrame.Encoding?
    }

    private var slots: [UUID: Slot] = [:]
    private var pool: [MTLTexture] = []
    private var usedThisFrame: [MTLTexture] = []

    /// `@previous` を書いたフィルターが、前のフレームで出した絵
    private struct History {
        var texture: MTLTexture
        var padding: Int
        var inputSize: (width: Int, height: Int)
        var filter: CompiledFilter
    }

    /// 同じエフェクトをいくつもの映像にかけても、絵が混ざらないようにする
    private struct HistoryKey: Hashable {
        /// 映像が通る「エフェクト合成」か、エフェクトのノード
        var owner: UUID
        var index: Int
    }

    /// 直前のフレームのぶんだけを持つ。シーンを切り替えたり、しばらく描かなかったりしたら、透明から始まる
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
        testPipeline = try pipeline("minamo_vertex", "minamo_test_pattern", outputFormat)
    }

    /// ソースの状態。画面の選択枠や一覧の表示に使う。
    struct SourceInfo: Equatable {
        var size: CGSize?
        var status: SourceStatus
    }

    /// `canvas` の大きさで重ね終えてから、`output` の大きさに合わせる。出力を小さくしても、配置やフィルターの見た目は変わらない。
    func render(
        _ document: Document, cycles: [UUID: CycleReading] = [:], time: Double, canvas: CGSize,
        into output: MTLTexture, commands: MTLCommandBuffer
    ) -> [UUID: SourceInfo] {
        defer {
            // 次のフレームで読む絵に、上書きしないようにする
            pool = usedThisFrame.filter { texture in !nextHistories.values.contains { $0.texture === texture } }
                + histories.values.map(\.texture)
            usedThisFrame = []
            histories = nextHistories
            nextHistories = [:]
        }
        syncProviders(document.sources)

        var infos: [UUID: SourceInfo] = [:]
        var sources: [UUID: MTLTexture] = [:]
        for source in document.sources {
            let imported = importSource(source.id, commands: commands)
            sources[source.id] = imported
            infos[source.id] = SourceInfo(
                size: imported.map { CGSize(width: $0.width, height: $0.height) },
                status: slots[source.id]?.provider.status ?? .ready)
        }

        var frame = Frame(
            graph: document.currentScene.graph, sources: sources,
            filters: Dictionary(document.filters.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }), cycles: cycles,
            size: (Int(canvas.width), Int(canvas.height)), time: time, commands: commands)
        let layer = frame.graph.output?.mainInput.flatMap { draw($0, in: &frame) }
        let final = layer.flatMap { $0.isCanvas ? $0 : merge([$0], in: frame) } ?? merge([], in: frame)
        if let final { encode(outputPipeline, into: output, textures: [final.texture], commands: commands) }
        return infos
    }

    func renderTestPattern(time: Double, into output: MTLTexture, commands: MTLCommandBuffer) {
        var time = Float(time)
        encode(testPipeline, into: output, textures: [], commands: commands) {
            $0.setFragmentBytes(&time, length: 4, index: 0)
        }
    }

    // MARK: ソース

    private func syncProviders(_ sources: [Source]) {
        let ids = Set(sources.map(\.id))
        for id in slots.keys where !ids.contains(id) { slots[id] = nil }
        for source in sources where slots[source.id]?.provider.update(source.kind) != true {
            slots[source.id] = Slot(provider: SourceProviders.make(source.kind, device: device))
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

    // MARK: ノード

    /// ノードから出てくる 1 枚。ソースから来たものは、元の画素のまま、置く場所といっしょに持ち回る。
    private struct Layer {
        var texture: MTLTexture
        /// フィルターが広げた余白のぶん、元の左上からずれた量
        var origin = CGPoint.zero
        var placement = Placement()
        /// 重ね終わった、`canvas` と同じ大きさの絵
        var isCanvas = false

        /// 出力の上で占める場所
        var frame: CGRect {
            CGRect(
                x: placement.x + origin.x * placement.scaleX,
                y: placement.y + origin.y * placement.scaleY,
                width: Double(texture.width) * placement.scaleX,
                height: Double(texture.height) * placement.scaleY)
        }
    }

    /// 1 フレームを描く間だけ使うもの
    private struct Frame {
        let graph: Graph
        let sources: [UUID: MTLTexture]
        let filters: [UUID: FilterInstance]
        let cycles: [UUID: CycleReading]
        let size: (width: Int, height: Int)
        let time: Double
        let commands: MTLCommandBuffer
        /// 描き終えたノード。映像がなければ nil が入る
        var finished: [UUID: Layer?] = [:]
    }

    private func draw(_ id: UUID, in frame: inout Frame) -> Layer? {
        if let layer = frame.finished[id] { return layer }
        // つなぎ方が輪になっていても、止まらずに抜けるようにする
        frame.finished[id] = .some(nil)
        guard let node = frame.graph[id] else { return nil }
        let layer: Layer?
        switch node.kind {
        case .source(let item):
            layer = frame.graph.isOn(node, cycles: frame.cycles)
                ? frame.sources[item.sourceID].flatMap { cropped($0, by: item.crop, commands: frame.commands) }.map { Layer(texture: $0, placement: item.placement) } : nil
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

    /// 後ろのフィルターが、切り抜いた形にかかるように、ソースから出すときに切り抜く。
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

    /// 先頭が手前になるように、透明な 1 枚に重ねる。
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
        // 大きく縮めるときは、ちらつかないように縮小版を作ってから描く
        let scale = min(rect.width / Double(layer.texture.width), rect.height / Double(layer.texture.height))
        return (scale < 0.7 ? mipmapped(layer.texture, commands: commands) : layer.texture, rect)
    }

    private struct FilterUniforms {
        var width: Float
        var height: Float
        var padding: Float
        var time: Float
        /// 前の絵の余白。前の絵がなければ負の数
        var previousPadding: Float
        /// `@behind` のフィルターで、元の絵を重ねるなら 1
        var overlaysOriginal: Float
    }

    /// 読めないフィルターと、つないでいない入力があるフィルターは、絵をそのまま通す。
    /// 足した分だけを出すエフェクトでは、元の絵が二重に出ないように、何も出さない。
    private func apply(_ node: Node, isOn: Bool, to base: Layer, key: HistoryKey, in frame: inout Frame) -> Layer? {
        guard let effect = node.effect else { return base }
        var layer = base
        let instance = frame.filters[effect.filterID]
        let filter = instance.flatMap { library.compiled($0.file) }
        let unfiltered = effect.overlaysOriginal || filter?.definition.drawsBehind == false ? layer : nil
        guard let instance, let filter, isOn else { return unfiltered }
        let definition = filter.definition
        let settings = frame.graph.values(of: instance, at: effect, cycles: frame.cycles)
        let input = layer.texture

        var textures = [input]
        for index in definition.inputs.indices.map({ $0 + 1 }) {
            guard node.inputs.indices.contains(index), let id = node.inputs[index] else { return unfiltered }
            guard let aligned = align(draw(id, in: &frame), to: layer, commands: frame.commands) else { return unfiltered }
            textures.append(aligned)
        }

        // 重ね終わった絵は、出力の大きさを保つ
        let padding = layer.isCanvas ? 0 : definition.paddingPixels(values: settings)
        guard let target = makeTexture(width: input.width + padding * 2, height: input.height + padding * 2)
        else { return unfiltered }

        var uniforms = FilterUniforms(
            width: Float(input.width), height: Float(input.height), padding: Float(padding), time: Float(frame.time),
            previousPadding: -1, overlaysOriginal: effect.overlaysOriginal ? 1 : 0)
        if definition.usesPrevious {
            let history = histories[key].flatMap { $0.filter === filter && $0.inputSize == (input.width, input.height) ? $0 : nil }
            uniforms.previousPadding = history.map { Float($0.padding) } ?? -1
            textures.append(history?.texture ?? input)
            nextHistories[key] = History(
                texture: target, padding: padding, inputSize: (input.width, input.height), filter: filter)
        }
        var values = definition.parameters.map { Float($0.value(in: settings)) }
        if values.isEmpty { values = [0] }
        encode(filter.pipeline, into: target, textures: textures, commands: frame.commands) {
            $0.setFragmentBytes(&uniforms, length: MemoryLayout<FilterUniforms>.size, index: 0)
            if values.count * 4 <= 4096 {
                $0.setFragmentBytes(values, length: values.count * 4, index: 1)
            } else {
                $0.setFragmentBuffer(device.makeBuffer(bytes: values, length: values.count * 4), offset: 0, index: 1)
            }
        }
        layer.texture = target
        layer.origin.x -= Double(padding)
        layer.origin.y -= Double(padding)
        return layer
    }

    /// 2 本目以降の入力を、出力の上での見た目どおりに 1 本目の絵と重なるように描き直す。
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

    // MARK: 描画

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
            // rect (16 バイト) + canvas (8 バイト)。Metal 側の構造体の大きさに合わせて 32 バイト渡す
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

    // MARK: 途中の画像

    /// 前のフレームで使ったものを使い回す。今のフレームで使わなかったものは解放される。
    private func makeTexture(width: Int, height: Int, mipmapped: Bool = false) -> MTLTexture? {
        let texture: MTLTexture?
        if let index = pool.firstIndex(where: {
            $0.width == width && $0.height == height && ($0.mipmapLevelCount > 1) == (mipmapped && max(width, height) > 1)
        }) {
            texture = pool.remove(at: index)
        } else {
            texture = allocate(width: width, height: height, mipmapped: mipmapped)
        }
        if let texture { usedThisFrame.append(texture) }
        return texture
    }

    private func allocate(width: Int, height: Int, mipmapped: Bool) -> MTLTexture? {
        guard width <= 16384, height <= 16384 else { return nil }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: Self.workingFormat, width: width, height: height, mipmapped: mipmapped)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        return device.makeTexture(descriptor: descriptor)
    }
}
