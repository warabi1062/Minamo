import CoreGraphics
import Foundation
import ImageIO
import Metal

/// An image file. Loaded on another thread, so that rendering doesn't stall.
final class ImageProvider: SourceProvider {
    private static let maximumSize = 4096

    /// The size once loaded. Very large images are scaled down, so this can differ from the original pixel size.
    static func loadedSize(of url: URL) -> CGSize? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double, width > 0, height > 0 else { return nil }
        let scale = min(Double(maximumSize) / max(width, height), 1)
        let size = CGSize(width: (width * scale).rounded(), height: (height * scale).rounded())
        // Orientations 5 to 8 swap width and height
        let isTransposed = (properties[kCGImagePropertyOrientation] as? Int ?? 1) >= 5
        return isTransposed ? CGSize(width: size.height, height: size.width) : size
    }

    private let device: MTLDevice
    private var settings: ImageSettings

    private enum State {
        case loading
        case loaded(MTLTexture)
        case failed(String)
    }

    private let lock = NSLock()
    private var state = State.loading
    private var generation = 0

    init(settings: ImageSettings, device: MTLDevice) {
        self.settings = settings
        self.device = device
        load()
    }

    var status: SourceStatus {
        switch lock.withLock({ state }) {
        case .loading: .waiting("画像を読み込んでいます")
        case .loaded: .ready
        case .failed(let message): .failed(message)
        }
    }

    func update(_ kind: SourceKind) -> Bool {
        guard case .image(let new) = kind else { return false }
        if new != settings {
            settings = new
            load()
        }
        return true
    }

    func frame() -> SourceFrame? {
        let (state, generation) = lock.withLock { (self.state, self.generation) }
        guard case .loaded(let texture) = state else { return nil }
        return SourceFrame(texture: texture, encoding: .image, version: generation)
    }

    private func load() {
        let path = settings.path, device = device
        let generation = lock.withLock { () -> Int in
            self.generation += 1
            state = .loading
            return self.generation
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result: State
            if path.isEmpty {
                result = .failed("画像を選んでください")
            } else if let texture = Self.makeTexture(path: path, device: device) {
                result = .loaded(texture)
            } else {
                result = .failed("\((path as NSString).lastPathComponent) を読み込めません。別の画像を選んでください")
            }
            guard let self else { return }
            self.lock.withLock {
                // Discard the result if another image was chosen in the meantime
                if self.generation == generation { self.state = result }
            }
        }
    }

    private static func makeTexture(path: String, device: MTLDevice) -> MTLTexture? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumSize,
        ]
        guard let source = CGImageSourceCreateWithURL(URL(filePath: path) as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .bgra8Unorm, width: image.width, height: image.height, mipmapped: false)
        descriptor.usage = .shaderRead
        guard let data = context.data, let texture = device.makeTexture(descriptor: descriptor) else { return nil }
        texture.replace(region: MTLRegionMake2D(0, 0, image.width, image.height), mipmapLevel: 0,
                        withBytes: data, bytesPerRow: context.bytesPerRow)
        return texture
    }
}
