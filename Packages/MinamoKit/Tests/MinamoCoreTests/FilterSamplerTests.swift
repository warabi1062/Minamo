import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Metal
import Testing
@testable import MinamoCore

struct FilterSamplerTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)

    private func bytes(_ buffer: CVPixelBuffer) -> [UInt8] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let row = CVPixelBufferGetBytesPerRow(buffer), base = CVPixelBufferGetBaseAddress(buffer)!
        return (0..<FilterSampler.height).flatMap { y in UnsafeRawBufferPointer(start: base + y * row, count: FilterSampler.width * 4) }
    }

    /// 大きく色が変わった点の割合
    private func difference(_ frame: FilterSampler.Frame) -> Double {
        let count = zip(bytes(frame.original), bytes(frame.filtered)).count { abs(Int($0) - Int($1)) > 12 }
        return Double(count) / Double(FilterSampler.width * FilterSampler.height * 4)
    }

    private func save(_ buffer: CVPixelBuffer, _ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["MINAMO_SAMPLES"] else { return }
        let image = CIImage(cvPixelBuffer: buffer)
        try? CIContext().writePNGRepresentation(
            of: image, to: URL(filePath: folder).appending(path: name + ".png"), format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!)
    }

    @Test func 同梱のフィルターはどれも見本で違いがわかる() async throws {
        let library = FilterLibrary(device: try #require(MTLCreateSystemDefaultDevice()), userFolder: folder)
        library.reloadAndWait()
        let sampler = try FilterSampler(device: try #require(MTLCreateSystemDefaultDevice()), filters: library)
        #expect(library.entries.count >= 45)
        for entry in library.entries {
            #expect(entry.definition?.about != nil, "\(entry.id) に説明がない")
            // 見本の絵は、別のスレッドで読み込まれる
            for _ in 0..<200 where sampler.draw(entry.id, time: 0) == nil { try await Task.sleep(for: .milliseconds(10)) }
            var frame: FilterSampler.Frame?
            for step in 0..<40 { frame = sampler.draw(entry.id, time: Double(step) / 30) }
            let last = try #require(frame)
            save(last.filtered, (entry.id as NSString).deletingPathExtension)
            save(last.original, "original")
            #expect(difference(last) > 0.01, "\(entry.id) の見本に違いが出ない")
        }
        #expect(sampler.draw("missing.metal", time: 0) == nil)
    }

    @Test func 分類は決めた順で自作の分類は後に並ぶ() {
        #expect(FilterLibrary.orderedCategories([nil, "自分用", "背景", "基本", "背景"]) == ["基本", "背景", "自分用", nil])
        #expect(FilterLibrary.orderedCategories([]) == [])
    }

    @Test func 説明と見本の値を読み取る() throws {
        let definition = try FilterDefinition.parse("""
            // @about "赤くする"
            // @category "光"
            // @sample level 0.8
            // @param level "強さ" 0 1 0
            """)
        #expect(definition.about == "赤くする" && definition.category == "光" && definition.sampleValues == ["level": 0.8])
        #expect(try FilterDefinition.parse("// @name \"a\"").about == nil)
        for text in ["// @category 光", "// @category \"a\"\n// @category \"b\"", "// @about 赤くする", "// @about \"a\"\n// @about \"b\"", "// @sample level 1", "// @param level \"\" 0 1 0\n// @sample level"] {
            #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse(text) }
        }
    }
}
