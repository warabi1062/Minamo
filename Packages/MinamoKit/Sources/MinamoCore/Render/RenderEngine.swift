import CoreVideo
import Foundation
import Metal
import MinamoShared

/// A render loop with a fixed frame rate. It doesn't depend on screen updates, so video keeps coming with the window closed.
public final class RenderEngine: @unchecked Sendable {
    public struct FrameInfo: Sendable {
        /// The original sizes of the sources. Excludes those with no video yet
        public var sourceSizes: [UUID: CGSize] = [:]
        public var statuses: [UUID: SourceStatus] = [:]
        /// The current state of the cycle nodes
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
    private let queue = DispatchQueue(label: "minamo.render", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let startTime = ProcessInfo.processInfo.systemUptime
    private var clock = CycleClock()
    private var frames: FramePool
    /// The format that `frames` and `timer` are set up for
    private var activeFormat = OutputFormat.standard

    private let lock = NSLock()
    private var document = Document()
    private var format = OutputFormat.standard
    private var firedCycles: Set<UUID> = []
    private var latest: (buffer: CVPixelBuffer, info: FrameInfo)?
    private var frameHandler: (@Sendable (CVPixelBuffer, OutputFormat) -> Void)?

    public init(userFilterFolder: URL = FilterLibrary.standardUserFolder) throws {
        guard let device = MTLCreateSystemDefaultDevice(), let commandQueue = device.makeCommandQueue(),
              let frames = FramePool(device: device, width: OutputFormat.standard.width, height: OutputFormat.standard.height)
        else { throw SetupError.unavailable }
        self.device = device
        self.commandQueue = commandQueue
        self.frames = frames
        filters = FilterLibrary(device: device, userFolder: userFilterFolder)
        compositor = try Compositor(device: device, filters: filters)
    }

    /// Creates a renderer for filter samples. It runs separately from the video output
    public func makeSampler() throws -> FilterSampler { try FilterSampler(device: device, filters: filters) }

    public func setDocument(_ document: Document) { lock.withLock { self.document = document } }
    /// Changes the size and frame rate from the next frame on.
    public func setFormat(_ format: OutputFormat) { lock.withLock { self.format = format } }
    /// Starts the next turn of a cycle node in the next frame.
    public func fireCycle(_ id: UUID) { lock.withLock { _ = firedCycles.insert(id) } }

    /// The last frame output. The preview shows this as is, so it always matches the virtual camera.
    public var latestFrame: (buffer: CVPixelBuffer, info: FrameInfo)? { lock.withLock { latest } }

    /// `onFrame` is called on the rendering queue for every frame.
    public func start(onFrame: @escaping @Sendable (CVPixelBuffer, OutputFormat) -> Void) {
        lock.withLock { frameHandler = onFrame }
        queue.async { [self] in
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            schedule(timer)
            timer.setEventHandler { [weak self] in autoreleasepool { self?.renderFrame() } }
            timer.resume()
            self.timer = timer
        }
    }

    private func schedule(_ timer: DispatchSourceTimer) {
        timer.schedule(deadline: .now(), repeating: 1.0 / Double(activeFormat.framesPerSecond), leeway: .milliseconds(1))
    }

    private func applyFormat() {
        let format = lock.withLock { self.format }
        guard format != activeFormat, let frames = FramePool(device: device, width: format.width, height: format.height) else { return }
        let changesRate = format.framesPerSecond != activeFormat.framesPerSecond
        self.frames = frames
        activeFormat = format
        if changesRate, let timer { schedule(timer) }
    }

    /// Stops after the current frame is done.
    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
        }
    }

    private func renderFrame() {
        let time = ProcessInfo.processInfo.systemUptime - startTime
        guard let (buffer, infos, cycles) = drawFrame(time: time) else { return }

        var info = FrameInfo()
        info.sourceSizes = infos.compactMapValues(\.size)
        info.statuses = infos.mapValues(\.status)
        info.cycles = cycles

        let handler = lock.withLock { () -> (@Sendable (CVPixelBuffer, OutputFormat) -> Void)? in
            latest = (buffer, info)
            return frameHandler
        }
        handler?(buffer, activeFormat)
    }

    func drawFrame(time: Double) -> (buffer: CVPixelBuffer, sources: [UUID: Compositor.SourceInfo], cycles: [UUID: CycleReading])? {
        let (document, fired) = lock.withLock {
            defer { firedCycles = [] }
            return (self.document, firedCycles)
        }
        applyFormat()
        let cycles = clock.advance(document, to: time, firing: fired)
        guard let frame = frames.next(), let commands = commandQueue.makeCommandBuffer() else { return nil }

        let infos = compositor.render(
            document, cycles: cycles, time: time, canvas: PlacementEditing.canvas, into: frame.texture, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed else { return nil }
        return (frame.buffer, infos, cycles)
    }
}
