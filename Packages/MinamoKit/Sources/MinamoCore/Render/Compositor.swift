import CoreGraphics
import Foundation
import Metal
import MinamoShared

/// 今のシーンを 1 枚に合成する。描画キューからだけ使う。
///
/// ソース → [フィルター…] → 位置・サイズ → 重ねる → [シーンフィルター…] → 出力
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

    func render(_ document: Document, time: Double, into output: MTLTexture, commands: MTLCommandBuffer) -> [UUID: SourceInfo] {
        defer {
            pool = usedThisFrame
            usedThisFrame = []
        }
        syncProviders(document.sources)

        let scene = document.currentScene
        let shown = Set(scene.items.filter(\.isVisible).map(\.sourceID))
        var infos: [UUID: SourceInfo] = [:]
        // 1 つのソースを何か所に置いても、取り込みとフィルターは 1 回で済ませる
        var layers: [UUID: Layer] = [:]
        for source in document.sources {
            let imported = importSource(source.id, commands: commands)
            infos[source.id] = SourceInfo(
                size: imported.map { CGSize(width: $0.width, height: $0.height) },
                status: slots[source.id]?.provider.status ?? .ready)
            guard let imported, shown.contains(source.id) else { continue }
            layers[source.id] = applyFilters(
                source.filters, to: Layer(texture: imported), time: time, commands: commands)
        }

        guard let canvas = makeTexture(width: output.width, height: output.height) else { return infos }
        let quads = scene.items.reversed().compactMap { item -> (MTLTexture, CGRect)? in
            guard item.isVisible, let layer = layers[item.sourceID] else { return nil }
            let placement = item.placement
            let rect = CGRect(
                x: placement.x + layer.origin.x * placement.scaleX,
                y: placement.y + layer.origin.y * placement.scaleY,
                width: Double(layer.texture.width) * placement.scaleX,
                height: Double(layer.texture.height) * placement.scaleY)
            guard rect.width > 0, rect.height > 0 else { return nil }
            // 大きく縮めるときは、ちらつかないように縮小版を作ってから描く
            let shrinks = min(placement.scaleX, placement.scaleY) < 0.7
            return (shrinks ? mipmapped(layer.texture, commands: commands) : layer.texture, rect)
        }
        drawQuads(quads, into: canvas, commands: commands)

        var final = Layer(texture: canvas)
        final = applyFilters(scene.filters, to: final, time: time, crops: true, commands: commands)
        encode(outputPipeline, into: output, textures: [final.texture], commands: commands)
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

    // MARK: フィルター

    /// フィルターが広げた余白のぶん、元の左上からずれた 1 枚。
    private struct Layer {
        var texture: MTLTexture
        var origin = CGPoint.zero
    }

    private struct FilterUniforms {
        var width: Float
        var height: Float
        var padding: Float
        var time: Float
    }

    /// 上から順にかける。読めないフィルターは飛ばす。
    /// - Parameter crops: シーン全体にかけるときは、余白を作らず元の大きさを保つ
    private func applyFilters(
        _ filters: [FilterInstance], to layer: Layer, time: Double, crops: Bool = false, commands: MTLCommandBuffer
    ) -> Layer {
        var layer = layer
        for instance in filters where instance.isEnabled {
            guard let filter = library.compiled(instance.file) else { continue }
            let definition = filter.definition
            let padding = crops ? 0 : definition.paddingPixels(values: instance.values)
            let input = layer.texture
            guard let target = makeTexture(width: input.width + padding * 2, height: input.height + padding * 2)
            else { continue }

            var uniforms = FilterUniforms(
                width: Float(input.width), height: Float(input.height), padding: Float(padding), time: Float(time))
            var values = definition.parameters.map { Float($0.value(in: instance.values)) }
            if values.isEmpty { values = [0] }
            encode(filter.pipeline, into: target, textures: [input], commands: commands) {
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
        }
        return layer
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
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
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
