import CoreGraphics
import CoreText
import Foundation
import Metal

/// Text drawn on a transparent background. Lines are centered.
final class TextProvider: SourceProvider {
    /// Longer text is scaled down to fit
    private static let maximumLength = 4096.0
    /// Room for smooth edges
    private static let margin = 2.0

    private let device: MTLDevice
    private var settings: TextSettings
    private var texture: MTLTexture?
    private var version = 0

    init(settings: TextSettings, device: MTLDevice) {
        self.settings = settings
        self.device = device
    }

    var status: SourceStatus {
        if Self.isEmpty(settings) { return .waiting("文字を入れてください") }
        return texture == nil ? .failed("文字を表示できません。フォントや大きさを変えてください") : .ready
    }

    func update(_ kind: SourceKind) -> Bool {
        guard case .text(let new) = kind else { return false }
        if new != settings {
            settings = new
            texture = nil
        }
        return true
    }

    func frame() -> SourceFrame? {
        if texture == nil { texture = makeTexture() }
        return texture.map { SourceFrame(texture: $0, encoding: .image, version: version) }
    }

    private static func isEmpty(_ settings: TextSettings) -> Bool {
        settings.text.allSatisfy(\.isWhitespace)
    }

    // MARK: Layout

    private struct Line {
        let line: CTLine
        /// The area it covers, including parts of letters that stick out. Measured from the start of its baseline
        let bounds: CGRect
    }

    private struct Layout {
        let lines: [Line]
        /// The distance between baselines, or the height of one line
        let lineHeight: Double
        let descent: Double
        let size: CGSize
    }

    /// The size of the image in pixels. nil if there is no text
    static func size(of settings: TextSettings) -> CGSize? { layout(settings)?.size }

    private static func layout(_ settings: TextSettings) -> Layout? {
        guard !isEmpty(settings) else { return nil }
        let size = min(max(settings.size, TextSettings.sizes.lowerBound), TextSettings.sizes.upperBound)
        let full = layout(settings, size: size)
        let length = max(full.size.width, full.size.height)
        return length > maximumLength ? layout(settings, size: size * (maximumLength - 8) / length) : full
    }

    private static func layout(_ settings: TextSettings, size: Double) -> Layout {
        let font = font(settings, size: size)
        let color = CGColor(srgbRed: settings.red, green: settings.green, blue: settings.blue, alpha: settings.alpha)
        let attributes = [kCTFontAttributeName: font, kCTForegroundColorAttributeName: color] as CFDictionary
        var ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let lines = settings.text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map { text in
            let line = CTLineCreateWithAttributedString(CFAttributedStringCreate(nil, String(text) as CFString, attributes))
            // Letters missing from the font come from another one, which can be taller
            var lineAscent: CGFloat = 0, lineDescent: CGFloat = 0
            let width = CTLineGetTypographicBounds(line, &lineAscent, &lineDescent, nil)
            ascent = max(ascent, lineAscent)
            descent = max(descent, lineDescent)
            let box = CGRect(x: 0, y: 0, width: width, height: 0), glyphs = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
            return Line(line: line, bounds: glyphs.isEmpty ? box : box.union(glyphs))
        }
        let width = lines.map(\.bounds.width).max() ?? 0, height = (ascent + descent) * Double(lines.count)
        return Layout(
            lines: lines, lineHeight: ascent + descent, descent: descent,
            size: CGSize(width: (width + margin * 2).rounded(.up), height: (height + margin * 2).rounded(.up)))
    }

    private static func font(_ settings: TextSettings, size: Double) -> CTFont {
        guard let family = settings.family else {
            return CTFontCreateUIFontForLanguage(settings.isBold ? .emphasizedSystem : .system, size, "ja" as CFString)
                ?? CTFontCreateWithName("Helvetica" as CFString, size, nil)
        }
        let descriptor = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        let font = CTFontCreateWithFontDescriptor(descriptor, size, nil)
        // Not every family has a bold face
        return settings.isBold ? CTFontCreateCopyWithSymbolicTraits(font, size, nil, .traitBold, .traitBold) ?? font : font
    }

    private func makeTexture() -> MTLTexture? {
        version += 1
        guard let layout = Self.layout(settings), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        let width = Int(layout.size.width), height = Int(layout.size.height)
        guard let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        for (index, line) in layout.lines.enumerated() {
            context.textPosition = CGPoint(
                x: (layout.size.width - line.bounds.width) / 2 - line.bounds.minX,
                y: Self.margin + layout.descent + layout.lineHeight * Double(layout.lines.count - 1 - index))
            CTLineDraw(line.line, context)
        }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let data = context.data, let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: data, bytesPerRow: context.bytesPerRow)
        return texture
    }
}
