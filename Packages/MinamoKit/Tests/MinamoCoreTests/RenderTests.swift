import CoreVideo
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import MinamoCore

struct RenderTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)

    private struct Pixel: Equatable, CustomStringConvertible {
        var r: Int, g: Int, b: Int
        var description: String { "(\(r), \(g), \(b))" }
        func isClose(to other: Pixel, tolerance: Int = 2) -> Bool {
            abs(r - other.r) <= tolerance && abs(g - other.g) <= tolerance && abs(b - other.b) <= tolerance
        }
    }

    private final class Image {
        let buffer: CVPixelBuffer
        init(_ buffer: CVPixelBuffer) {
            self.buffer = buffer
            CVPixelBufferLockBaseAddress(buffer, .readOnly)
        }
        deinit { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        subscript(x: Int, y: Int) -> Pixel {
            let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
            let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
            return Pixel(r: Int(base[offset + 2]), g: Int(base[offset + 1]), b: Int(base[offset]))
        }
    }

    private func engine(filters: [String: String] = [:]) throws -> RenderEngine {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in filters {
            try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8)
        }
        let engine = try RenderEngine(userFilterFolder: folder)
        engine.filters.reloadAndWait()
        return engine
    }

    private func draw(_ engine: RenderEngine, _ document: Document) throws -> Image {
        engine.setDocument(document)
        return Image(try #require(engine.drawFrame(time: 0)).0)
    }

    private func color(_ r: Double, _ g: Double, _ b: Double, _ a: Double = 1, width: Int = 100, height: Int = 100) -> SourceKind {
        .color(ColorSettings(red: r, green: g, blue: b, alpha: a, width: width, height: height))
    }

    @Test func 何もなければ黒() throws {
        let image = try draw(try engine(), Document())
        #expect(image[0, 0] == Pixel(r: 0, g: 0, b: 0))
        #expect(image[1919, 1079] == Pixel(r: 0, g: 0, b: 0))
    }

    @Test func 指定した色と位置と大きさで描く() throws {
        var document = Document()
        document.addSource(name: "a", kind: color(0.5, 0.25, 1), placement: Placement(x: 200, y: 100, scaleX: 2, scaleY: 1))
        let image = try draw(try engine(), document)
        let expected = Pixel(r: 128, g: 64, b: 255)
        #expect(image[201, 101].isClose(to: expected), "\(image[201, 101])")
        #expect(image[398, 198].isClose(to: expected), "\(image[398, 198])")
        for (x, y) in [(198, 150), (401, 150), (300, 98), (300, 201)] {
            #expect(image[x, y] == Pixel(r: 0, g: 0, b: 0), "\(x), \(y)")
        }
    }

    @Test func 一覧の上が手前で非表示は出ない() throws {
        var document = Document()
        document.addSource(name: "後ろ", kind: color(1, 0, 0))
        let front = document.addSource(name: "手前", kind: color(0, 1, 0))
        let engine = try engine()
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 0, g: 255, b: 0))
        document.updateItem(front.id) { $0.isVisible = false }
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
        document.updateItem(front.id) { $0.isVisible = true }
        document.scenes[0].items.swapAt(0, 1)
        #expect(try draw(engine, document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func 半透明の白を白に重ねても暗くならない() throws {
        var document = Document()
        document.addSource(name: "背景", kind: color(1, 1, 1))
        document.addSource(name: "半透明", kind: color(1, 1, 1, 0.5))
        #expect(try draw(try engine(), document)[50, 50] == Pixel(r: 255, g: 255, b: 255))
    }

    @Test func フィルターは上から順にかかる() throws {
        let engine = try engine(filters: [
            "半分.metal": "float4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb *= 0.5; return c; }",
            "足す.metal": "// @param amount \"量\" 0 1 0.2\nfloat4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb += amount; return c; }",
        ])
        var document = Document()
        let item = document.addSource(name: "a", kind: color(0.4, 0.4, 0.4))
        document.updateSource(item.sourceID) { $0.filters = [FilterInstance(file: "半分.metal"), FilterInstance(file: "足す.metal")] }
        // 0.4 / 2 + 0.2 = 0.4
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 102, g: 102, b: 102)))
        document.updateSource(item.sourceID) { $0.filters.reverse() }
        // (0.4 + 0.2) / 2 = 0.3
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 77, g: 77, b: 77)))
        document.updateSource(item.sourceID) { $0.filters[0].values["amount"] = 0.6 }
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 128, g: 128, b: 128)))
        document.updateSource(item.sourceID) { $0.filters[0].isEnabled = false }
        #expect(try draw(engine, document)[50, 50].isClose(to: Pixel(r: 51, g: 51, b: 51)))
    }

    @Test func 縁取りはソースの端で切れず元の絵はずれない() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0), placement: Placement(x: 300, y: 300))
        var outline = FilterInstance(file: "縁取り.metal")
        outline.values = ["width": 20, "red": 0, "green": 1, "blue": 0]
        document.updateSource(item.sourceID) { $0.filters = [outline] }
        let image = try draw(try engine(), document)
        #expect(image[350, 350] == Pixel(r: 255, g: 0, b: 0))
        #expect(image[301, 350].isClose(to: Pixel(r: 255, g: 0, b: 0)))
        for (x, y) in [(285, 350), (415, 350), (350, 285), (350, 415)] {
            #expect(image[x, y].isClose(to: Pixel(r: 0, g: 255, b: 0)), "\(x), \(y): \(image[x, y])")
        }
        #expect(image[275, 350] == Pixel(r: 0, g: 0, b: 0))
    }

    @Test func シーンのフィルターは合成後の全体にかかり大きさは変わらない() throws {
        let engine = try engine(filters: [
            "反転.metal": "// @padding 50\nfloat4 filter(float2 uv, Input in) { float4 c = in.source(uv); c.rgb = 1.0 - c.rgb; return c; }",
        ])
        var document = Document()
        document.addSource(name: "a", kind: color(1, 0, 0))
        document.scenes[0].filters = [FilterInstance(file: "反転.metal")]
        let image = try draw(engine, document)
        #expect(image[50, 50] == Pixel(r: 0, g: 255, b: 255))
        #expect(image[99, 99] == Pixel(r: 0, g: 255, b: 255))
        #expect(image[101, 101] == Pixel(r: 255, g: 255, b: 255))
        #expect(image[0, 0] == Pixel(r: 0, g: 255, b: 255))
    }

    @Test func ないフィルターは飛ばす() throws {
        var document = Document()
        let item = document.addSource(name: "a", kind: color(1, 0, 0))
        document.updateSource(item.sourceID) { $0.filters = [FilterInstance(file: "ない.metal")] }
        #expect(try draw(try engine(), document)[50, 50] == Pixel(r: 255, g: 0, b: 0))
    }

    @Test func 画像は上下が正しく半透明の縁がにごらない() async throws {
        // 上半分は不透明の青、下半分は半透明の白
        let url = folder.appending(path: "image.png")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let context = CGContext(data: nil, width: 40, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 20, width: 40, height: 20))
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(destination))

        var document = Document()
        document.addSource(name: "白", kind: color(1, 1, 1))
        let item = document.addSource(name: "画像", kind: .image(ImageSettings(path: url.path)))
        let engine = try engine()
        engine.setDocument(document)
        for _ in 0..<100 where engine.drawFrame(time: 0)?.1[item.sourceID]?.status != .ready {
            try await Task.sleep(for: .milliseconds(20))
        }
        let (buffer, infos) = try #require(engine.drawFrame(time: 0))
        #expect(infos[item.sourceID]?.size == CGSize(width: 40, height: 40))
        let image = Image(buffer)
        #expect(image[20, 5] == Pixel(r: 0, g: 0, b: 255))
        #expect(image[20, 35].isClose(to: Pixel(r: 255, g: 255, b: 255)))
    }

    @Test func 映像が30fpsで出続ける() async throws {
        let engine = try engine()
        engine.start { _ in }
        try await Task.sleep(for: .seconds(2.5))
        let info = try #require(engine.latestFrame).info
        engine.stop()
        #expect((28...32).contains(info.framesPerSecond), "\(info.framesPerSecond)")
    }
}
