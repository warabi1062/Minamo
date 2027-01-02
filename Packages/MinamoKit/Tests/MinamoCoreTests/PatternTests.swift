import CoreGraphics
import CoreVideo
import Foundation
import Testing
@testable import MinamoCore

struct PatternTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)

    /// Fills the canvas with a shade of red
    private static let level = """
        // @source
        // @param level "a" 0 1 0.2
        float4 filter(float2 uv, Input in) { return float4(level, uv.x > 0.5 ? 1.0 : 0.0, in.size.x == 1920.0 ? 1.0 : 0.0, 1.0); }
        """

    private func engine(_ files: [String: String]) throws -> RenderEngine {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for (name, text) in files { try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8) }
        let engine = try RenderEngine(userFilterFolder: folder)
        engine.filters.reloadAndWait()
        return engine
    }

    /// Red, green and blue at a point of the 1920 x 1080 output
    private func color(_ engine: RenderEngine, _ document: Document, x: Int, y: Int = 540, time: Double = 0) throws -> [Int] {
        engine.setDocument(document)
        let buffer = try #require(engine.drawFrame(time: time)).buffer
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let pixel = CVPixelBufferGetBaseAddress(buffer)! + y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
        return [2, 1, 0].map { Int(pixel.load(fromByteOffset: $0, as: UInt8.self)) }
    }

    private func add(_ file: String, to document: inout Document, placement: Placement = Placement()) -> SceneItem {
        document.addSource(name: "p", kind: .pattern(PatternSettings(file: file)), placement: placement)
    }

    @Test func drawsOverTheWholeCanvasAndFollowsItsSettings() throws {
        let engine = try engine(["level.metal": Self.level])
        var document = Document()
        let item = add("level.metal", to: &document)
        #expect(try color(engine, document, x: 10) == [51, 0, 255] && color(engine, document, x: 1900) == [51, 255, 255])
        document.setValue(0.6, of: "level", at: item.id)
        #expect(try color(engine, document, x: 10) == [153, 0, 255])
        document.setValue(nil, of: "level", at: item.id)
        #expect(try color(engine, document, x: 10) == [51, 0, 255])
        // Placed like any other source
        document.updateItem(item.id) { $0.placement = Placement(x: 960, y: 0, scaleX: 0.5, scaleY: 0.5) }
        #expect(try color(engine, document, x: 900, y: 100) == [0, 0, 0] && color(engine, document, x: 1000, y: 100) == [51, 0, 255])
    }

    @Test func numberNodesDriveEachNodeSeparately() throws {
        let engine = try engine(["level.metal": Self.level])
        var document = Document()
        let left = add("level.metal", to: &document, placement: Placement(scaleX: 0.5))
        let right = document.place(left.sourceID, placement: Placement(x: 960, scaleX: 0.5))
        let value = document.addValue(1, to: InputSocket(node: left.id, parameter: "level"))
        #expect(try color(engine, document, x: 10) == [255, 0, 255] && color(engine, document, x: 970) == [51, 0, 255])

        // Links survive saving and copying a scene
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)
        read.duplicateScene(read.currentSceneID)
        #expect(try color(engine, read, x: 10) == [255, 0, 255])

        // A copy without the number node keeps the number
        let clip = try #require(document.clip([left.id]))
        let pasted = try #require(document.paste(clip, offset: (0, 0)).first.flatMap { document.currentScene.graph[$0] })
        #expect(pasted.valueInputs.isEmpty && document.values(of: pasted) == ["level": 1])
        #expect(document.values(of: document.currentScene.graph[right.id]!) == [:])

        document.removeNodes([value.id])
        #expect(try color(engine, document, x: 10) == [51, 0, 255])
    }

    @Test func canReadItsPreviousImage() throws {
        let engine = try engine(["grow.metal": "// @source\n// @previous\nfloat4 filter(float2 uv, Input in) { return float4(in.previous(uv).r + 0.2, 0.0, 0.0, 1.0); }"])
        var document = Document()
        _ = add("grow.metal", to: &document)
        #expect(try (0..<3).map { try color(engine, document, x: 10, time: Double($0))[0] } == [51, 102, 153])
    }

    @Test func patternsAndEffectsDoNotReplaceEachOther() throws {
        let engine = try engine(["level.metal": Self.level, "plain.metal": "float4 filter(float2 uv, Input in) { return in.source(uv); }"])
        var document = Document()
        let red = document.addSource(name: "r", kind: .color(ColorSettings(red: 1, green: 0, blue: 0)))
        document.applyFilter("level.metal", after: red.id)
        #expect(try color(engine, document, x: 10) == [255, 0, 0])
        for file in ["plain.metal", "missing.metal"] {
            var document = Document()
            _ = add(file, to: &document)
            #expect(try color(engine, document, x: 10) == [0, 0, 0])
        }
        #expect(engine.filters.entries.filter(\.isPattern).map(\.id).contains("level.metal"))
        #expect(engine.filters.entries.filter(\.isPattern).count == 14)
    }

    @Test func rejectsWhatNeedsAnImage() throws {
        #expect(try FilterDefinition.parse("// @source").isSource && !FilterDefinition.parse("").isSource)
        for line in ["@input a \"a\"", "@padding 1", "@behind", "@distance", "@depth 1", "@round 1"] {
            #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @source\n// \(line)") }
        }
        let engine = try engine(["own.metal": "// @source\nfloat4 filter(float2 uv, Input in) { return in.source(uv); }"])
        let error = try #require(engine.filters.entries.first { $0.id == "own.metal" }?.error)
        #expect(error.contains("2行目") && error.contains("元の絵がない"))
    }
}
