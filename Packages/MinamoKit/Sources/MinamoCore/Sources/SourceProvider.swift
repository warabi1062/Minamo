import Foundation
import Metal

/// One frame of a source.
struct SourceFrame {
    enum Encoding: Equatable {
        /// sRGB video, converted by `minamo_import`
        case video(AlphaMode, flipsVertically: Bool)
        /// An image drawn with CGContext
        case image
    }

    var texture: MTLTexture
    var encoding: Encoding
    /// Stays the same while the contents don't change. If nil, the frame is imported every time
    var version: Int?
}

public enum SourceStatus: Equatable, Sendable {
    case ready
    case waiting(String)
    case failed(String)

    public var message: String? {
        switch self {
        case .ready: nil
        case .waiting(let text), .failed(let text): text
        }
    }
}

/// Provides the contents of a source. Called only on the rendering queue.
protocol SourceProvider: AnyObject {
    /// Takes on new settings of the same kind and returns true. If false, the provider is recreated
    func update(_ kind: SourceKind) -> Bool
    func frame() -> SourceFrame?
    var status: SourceStatus { get }
}

enum SourceProviders {
    /// nil for patterns, which `Compositor` draws itself
    static func make(_ kind: SourceKind, device: MTLDevice) -> SourceProvider? {
        switch kind {
        case .syphon(let settings): SyphonProvider(settings: settings, device: device)
        case .image(let settings): ImageProvider(settings: settings, device: device)
        case .color(let settings): ColorProvider(settings: settings, device: device)
        case .text(let settings): TextProvider(settings: settings, device: device)
        case .pattern: nil
        }
    }
}

/// A solid color
final class ColorProvider: SourceProvider {
    private let device: MTLDevice
    private var settings: ColorSettings
    private var texture: MTLTexture?
    private var version = 0

    init(settings: ColorSettings, device: MTLDevice) {
        self.settings = settings
        self.device = device
    }

    var status: SourceStatus { texture == nil ? .failed("単色を表示できません。アプリを開き直してください") : .ready }

    func update(_ kind: SourceKind) -> Bool {
        guard case .color(let new) = kind else { return false }
        if new != settings {
            settings = new
            texture = nil
        }
        return true
    }

    func frame() -> SourceFrame? {
        if texture == nil { texture = makeTexture() }
        guard let texture else { return nil }
        return SourceFrame(texture: texture, encoding: .video(.straight, flipsVertically: false), version: version)
    }

    private func makeTexture() -> MTLTexture? {
        version += 1
        let width = min(max(settings.width, 1), 8192), height = min(max(settings.height, 1), 8192)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        let pixel = [settings.blue, settings.green, settings.red, settings.alpha]
            .map { UInt32((min(max($0, 0), 1) * 255).rounded()) }
        let packed = pixel[0] | pixel[1] << 8 | pixel[2] << 16 | pixel[3] << 24
        let pixels = [UInt32](repeating: packed, count: width * height)
        texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                        withBytes: pixels, bytesPerRow: width * 4)
        return texture
    }
}
