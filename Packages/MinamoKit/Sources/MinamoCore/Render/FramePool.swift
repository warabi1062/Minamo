import CoreVideo
import Metal

/// Buffers that carry rendered images to the screen and the camera. Reused once they are free.
final class FramePool {
    /// Keep this until rendering finishes
    struct Frame {
        let buffer: CVPixelBuffer
        let texture: MTLTexture
        /// If released early, the contents of `texture` may be reused for another image
        private let wrapped: CVMetalTexture

        fileprivate init?(buffer: CVPixelBuffer, wrapped: CVMetalTexture) {
            guard let texture = CVMetalTextureGetTexture(wrapped) else { return nil }
            self.buffer = buffer
            self.texture = texture
            self.wrapped = wrapped
        }
    }

    private let width: Int
    private let height: Int
    private let pool: CVPixelBufferPool
    private let cache: CVMetalTextureCache

    init?(device: MTLDevice, width: Int, height: Int) {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: width,
            kCVPixelBufferHeightKey: height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?, cache: CVMetalTextureCache?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let pool, let cache else { return nil }
        self.width = width
        self.height = height
        self.pool = pool
        self.cache = cache
    }

    func next() -> Frame? {
        var buffer: CVPixelBuffer?, wrapped: CVMetalTexture?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        guard let buffer else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
        CVMetalTextureCacheCreateTextureFromImage(nil, cache, buffer, nil, .bgra8Unorm, width, height, 0, &wrapped)
        return wrapped.flatMap { Frame(buffer: buffer, wrapped: $0) }
    }
}
