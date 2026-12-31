import CoreMedia
import CoreVideo
import Foundation
import MinamoShared
import Testing
@testable import MinamoCore

struct OutputFormatTests {
    private func engine() throws -> RenderEngine {
        let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let engine = try RenderEngine(userFilterFolder: folder)
        engine.filters.reloadAndWait()
        return engine
    }

    /// The colors of evenly spaced points
    private func colors(_ buffer: CVPixelBuffer, columns: Int, rows: Int) -> [[Int]] {
        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(buffer, .readOnly) }
        let base = CVPixelBufferGetBaseAddress(buffer)!.assumingMemoryBound(to: UInt8.self)
        return (0..<rows).flatMap { row in
            (0..<columns).map { column in
                let x = (column * 2 + 1) * CVPixelBufferGetWidth(buffer) / (columns * 2)
                let y = (row * 2 + 1) * CVPixelBufferGetHeight(buffer) / (rows * 2)
                let offset = y * CVPixelBufferGetBytesPerRow(buffer) + x * 4
                return (0..<3).map { Int(base[offset + $0]) }
            }
        }
    }

    @Test func outputSizeDoesNotChangeTheLook() throws {
        let engine = try engine()
        var document = Document()
        document.addSource(name: "Background", kind: .color(ColorSettings(red: 0.2, green: 0.4, blue: 0.1, width: 1920, height: 1080)))
        document.addSource(name: "Front", kind: .color(ColorSettings(red: 0.9, green: 0.1, blue: 0.5, width: 600, height: 300)),
                           placement: Placement(x: 480, y: 270, scaleX: 1.5, scaleY: 1.2))
        // The blur radius is in pixels, so drawing at the output size would change how it looks
        document.addFilter("blur.metal", after: document.currentScene.graph.output!.id)
        engine.setDocument(document)
        let full = try #require(engine.drawFrame(time: 0)).buffer
        engine.setFormat(OutputFormat(.hd, .standard))
        let small = try #require(engine.drawFrame(time: 0)).buffer
        #expect(CVPixelBufferGetWidth(full) == 1920 && CVPixelBufferGetHeight(full) == 1080)
        #expect(CVPixelBufferGetWidth(small) == 1280 && CVPixelBufferGetHeight(small) == 720)
        let expected = colors(full, columns: 32, rows: 18), actual = colors(small, columns: 32, rows: 18)
        #expect(Set(expected).count > 2, "not blurred")
        #expect(zip(expected.joined(), actual.joined()).allSatisfy { abs($0 - $1) <= 3 })
    }

    @Test(arguments: OutputRate.allCases) func frameRateCanChangeWhileRunning(_ rate: OutputRate) async throws {
        let engine = try engine()
        engine.setFormat(OutputFormat(.fullHD, rate == .smooth ? .standard : .smooth))
        let counter = FrameCounter()
        engine.start { _, _ in counter.add() }
        try await Task.sleep(for: .seconds(0.5))
        engine.setFormat(OutputFormat(.hd, rate))
        try await Task.sleep(for: .seconds(0.3))
        let measured = try await counter.rate(over: 1.5)
        let frame = try #require(engine.latestFrame)
        engine.stop()
        #expect(CVPixelBufferGetHeight(frame.buffer) == 720)
        #expect(abs(measured - Double(rate.rawValue)) <= Double(rate.rawValue) / 10, "\(measured)")
    }

    private func sample(width: Int, height: Int, duration: CMTime) throws -> CMSampleBuffer {
        var buffer: CVPixelBuffer?, description: CMFormatDescription?, sample: CMSampleBuffer?
        CVPixelBufferCreate(nil, width, height, kCVPixelFormatType_32BGRA, nil, &buffer)
        let image = try #require(buffer)
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: image, formatDescriptionOut: &description)
        var timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: image, formatDescription: try #require(description), sampleTiming: &timing, sampleBufferOut: &sample)
        return try #require(sample)
    }

    @Test func readsTheFormatFromReceivedVideo() throws {
        for size in OutputSize.allCases {
            for rate in OutputRate.allCases {
                let format = OutputFormat(size, rate)
                #expect(OutputFormat(of: try sample(width: format.width, height: format.height, duration: format.frameDuration)) == format)
            }
        }
        #expect(OutputFormat(of: try sample(width: 1280, height: 720, duration: .invalid)) == nil)
        #expect(OutputFormat(of: try sample(width: 8, height: 8, duration: OutputFormat.standard.frameDuration)) == nil)
    }
}
