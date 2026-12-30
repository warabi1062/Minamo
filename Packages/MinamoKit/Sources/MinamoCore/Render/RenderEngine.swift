import CoreVideo
import Foundation
import Metal
import MinamoShared

/// 30fps の描画ループ。画面の更新に頼らないので、ウィンドウを閉じても映像が出続ける。
public final class RenderEngine: @unchecked Sendable {
    public struct FrameInfo: Sendable {
        /// ソースの元の大きさ。映像がまだないソースは含まない
        public var sourceSizes: [UUID: CGSize] = [:]
        public var statuses: [UUID: SourceStatus] = [:]
        /// 直近 1 秒に出したフレーム数
        public var framesPerSecond = 0
        /// 「周期」ノードの今の様子
        public var cycles: [UUID: CycleReading] = [:]

        public init() {}
    }

    public enum SetupError: LocalizedError {
        case unavailable
        public var errorDescription: String? { "映像の描画を始められません。Macを再起動してから、もう一度開いてください。" }
    }

    public let filters: FilterLibrary

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private let compositor: Compositor
    private let pixelBuffers: CVPixelBufferPool
    private let textureCache: CVMetalTextureCache
    private let queue = DispatchQueue(label: "minamo.render", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let startTime = ProcessInfo.processInfo.systemUptime
    private var frameTimes: [TimeInterval] = []
    private var clock = CycleClock()

    private let lock = NSLock()
    private var document = Document()
    private var showsTestPattern = false
    private var firedCycles: Set<UUID> = []
    private var latest: (buffer: CVPixelBuffer, info: FrameInfo)?
    private var frameHandler: (@Sendable (CVPixelBuffer) -> Void)?

    public init(userFilterFolder: URL = FilterLibrary.standardUserFolder) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let commandQueue = device.makeCommandQueue(),
              let pool = Self.makePool() else { throw SetupError.unavailable }
        var cache: CVMetalTextureCache?
        CVMetalTextureCacheCreate(nil, nil, device, nil, &cache)
        guard let cache else { throw SetupError.unavailable }
        self.device = device
        self.commandQueue = commandQueue
        pixelBuffers = pool
        textureCache = cache
        filters = FilterLibrary(device: device, userFolder: userFilterFolder)
        compositor = try Compositor(device: device, filters: filters)
    }

    public func setDocument(_ document: Document) { lock.withLock { self.document = document } }
    public func setShowsTestPattern(_ shows: Bool) { lock.withLock { showsTestPattern = shows } }
    /// 「周期」ノードを、次のフレームで 1 回起こす。
    public func fireCycle(_ id: UUID) { lock.withLock { _ = firedCycles.insert(id) } }

    /// 最後に出した 1 枚。プレビューはこれをそのまま表示するので、仮想カメラの映像と必ず一致する。
    public var latestFrame: (buffer: CVPixelBuffer, info: FrameInfo)? { lock.withLock { latest } }

    /// フレームができるたびに描画キューから呼ばれる。
    public func start(onFrame: @escaping @Sendable (CVPixelBuffer) -> Void) {
        lock.withLock { frameHandler = onFrame }
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(OutputFormat.framesPerSecond), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in autoreleasepool { self?.renderFrame() } }
            timer.resume()
            self.timer = timer
        }
    }

    /// 描き終えてから止める。
    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    private func renderFrame() {
        let now = ProcessInfo.processInfo.systemUptime
        guard let (buffer, infos, cycles) = drawFrame(time: now - startTime) else { return }

        frameTimes.append(now)
        frameTimes.removeAll { $0 <= now - 1 }
        var info = FrameInfo()
        info.sourceSizes = infos.compactMapValues(\.size)
        info.statuses = infos.mapValues(\.status)
        info.framesPerSecond = frameTimes.count
        info.cycles = cycles

        let handler = lock.withLock { () -> (@Sendable (CVPixelBuffer) -> Void)? in
            latest = (buffer, info)
            return frameHandler
        }
        handler?(buffer)
    }

    func drawFrame(time: Double) -> (buffer: CVPixelBuffer, sources: [UUID: Compositor.SourceInfo], cycles: [UUID: CycleReading])? {
        let (document, showsTestPattern, fired) = lock.withLock {
            defer { firedCycles = [] }
            return (self.document, self.showsTestPattern, firedCycles)
        }
        let cycles = clock.advance(document, to: time, firing: fired)
        var created: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pixelBuffers, &created)
        guard let buffer = created, let commands = commandQueue.makeCommandBuffer() else { return nil }
        Self.tagColorSpace(buffer)

        var wrapped: CVMetalTexture?
        CVMetalTextureCacheCreateTextureFromImage(
            nil, textureCache, buffer, nil, .bgra8Unorm, OutputFormat.width, OutputFormat.height, 0, &wrapped)
        guard let wrapped, let output = CVMetalTextureGetTexture(wrapped) else { return nil }

        // テスト映像の間も、ソースの状態は更新し続ける
        let infos = compositor.render(
            document, numbers: cycles.mapValues(\.value), time: time, into: output, commands: commands)
        if showsTestPattern { compositor.renderTestPattern(time: time, into: output, commands: commands) }
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        return (buffer, infos, cycles)
    }

    private static func makePool() -> CVPixelBufferPool? {
        let attributes: [CFString: Any] = [
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey: OutputFormat.width,
            kCVPixelBufferHeightKey: OutputFormat.height,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
            kCVPixelBufferMetalCompatibilityKey: true,
        ]
        var pool: CVPixelBufferPool?
        CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
        return pool
    }

    private static func tagColorSpace(_ buffer: CVPixelBuffer) {
        CVBufferSetAttachment(buffer, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_sRGB, .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    }
}
