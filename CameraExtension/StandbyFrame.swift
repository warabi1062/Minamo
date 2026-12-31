import AppKit
import CoreMedia
import MinamoShared

/// The standby image shown while the app isn't running. Other people in the meeting see it too, so the wording is kept calm.
final class StandbyFrame {
    private let buffer: CVPixelBuffer
    private let format: CMFormatDescription
    private let duration: CMTime

    init?(name: String, format output: OutputFormat) {
        let attributes: [CFString: Any] = [
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferCGBitmapContextCompatibilityKey: true,
        ]
        var created: CVPixelBuffer?
        CVPixelBufferCreate(nil, output.width, output.height, kCVPixelFormatType_32BGRA,
                            attributes as CFDictionary, &created)
        guard let created else { return nil }
        Self.draw(name: name, into: created)
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: created, formatDescriptionOut: &description)
        guard let description else { return nil }
        buffer = created
        format = description
        duration = output.frameDuration
    }

    func makeSample() -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }

    private static func draw(name: String, into buffer: CVPixelBuffer) {
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let width = CVPixelBufferGetWidth(buffer), height = CVPixelBufferGetHeight(buffer)
        guard let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(
            data: CVPixelBufferGetBaseAddress(buffer), width: width, height: height,
            bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: space,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return }

        // Draw as if the height were 1080, scaled to the actual size
        let scale = CGFloat(height) / 1080
        context.scaleBy(x: scale, y: scale)
        let bounds = CGRect(x: 0, y: 0, width: CGFloat(width) / scale, height: 1080)
        let colors = [CGColor(srgbRed: 0.05, green: 0.10, blue: 0.16, alpha: 1), CGColor(srgbRed: 0.12, green: 0.26, blue: 0.34, alpha: 1)]
        if let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 1]) {
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: bounds.maxY), options: [])
        }
        // Ripples on the water
        for index in 1...5 {
            let width = CGFloat(index) * 230, height = width * 0.22
            context.setStrokeColor(CGColor(srgbRed: 0.7, green: 0.9, blue: 1, alpha: 0.32 - CGFloat(index) * 0.05))
            context.setLineWidth(3)
            context.strokeEllipse(in: CGRect(x: bounds.midX - width / 2, y: 380 - height / 2, width: width, height: height))
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        text("カメラは待機中です", size: 72, alpha: 0.95, y: 610, in: bounds)
        text(name, size: 34, alpha: 0.55, y: 545, in: bounds)
        NSGraphicsContext.restoreGraphicsState()
    }

    private static func text(_ string: String, size: CGFloat, alpha: CGFloat, y: CGFloat, in bounds: CGRect) {
        let line = NSAttributedString(string: string, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor(white: 1, alpha: alpha),
        ])
        line.draw(at: CGPoint(x: bounds.midX - line.size().width / 2, y: y))
    }
}
