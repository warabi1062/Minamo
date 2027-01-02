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

    /// The share of pixels whose color changed a lot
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

    @Test func everyBuiltInFilterShowsADifferenceInItsSample() async throws {
        let library = FilterLibrary(device: try #require(MTLCreateSystemDefaultDevice()), userFolder: folder)
        library.reloadAndWait()
        let sampler = try FilterSampler(device: try #require(MTLCreateSystemDefaultDevice()), filters: library)
        #expect(library.entries.count >= 50)
        for entry in library.entries {
            #expect(entry.definition?.about != nil, "\(entry.id) has no description")
            // The sample images load on another thread
            for _ in 0..<200 where sampler.draw(entry.id, time: 0) == nil { try await Task.sleep(for: .milliseconds(10)) }
            var frame: FilterSampler.Frame?
            for step in 0..<40 { frame = sampler.draw(entry.id, time: Double(step) / 30) }
            let last = try #require(frame)
            save(last.filtered, (entry.id as NSString).deletingPathExtension)
            save(last.original, "original")
            #expect(difference(last) > 0.01, "\(entry.id) shows no difference in its sample")
        }
        #expect(sampler.draw("missing.metal", time: 0) == nil)
    }

    @Test func customCategoriesFollowTheBuiltInOnes() {
        #expect(FilterLibrary.orderedCategories([nil, "自分用", "背景", "基本", "背景"]) == ["基本", "背景", "自分用", nil])
        #expect(FilterLibrary.orderedCategories([]) == [])
    }

    @Test func readsDescriptionAndSampleValues() throws {
        let definition = try FilterDefinition.parse("""
            // @about "Make it red"
            // @category "光"
            // @sample level 0.8
            // @param level "Strength" 0 1 0
            """)
        #expect(definition.about == "Make it red" && definition.category == "光" && definition.sampleValues == ["level": 0.8])
        #expect(try FilterDefinition.parse("// @name \"a\"").about == nil)
        for text in ["// @category 光", "// @category \"a\"\n// @category \"b\"", "// @about Make it red", "// @about \"a\"\n// @about \"b\"", "// @sample level 1", "// @param level \"\" 0 1 0\n// @sample level"] {
            #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse(text) }
        }
    }
}
