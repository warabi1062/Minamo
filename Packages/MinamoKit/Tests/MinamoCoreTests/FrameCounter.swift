import Foundation
import MinamoCore

/// Counts the frames output by the render loop
final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func add() { lock.withLock { count += 1 } }

    /// Frames per second over the next `seconds` seconds
    func rate(over seconds: Double) async throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime, before = lock.withLock { count }
        try await Task.sleep(for: .seconds(seconds))
        return Double(lock.withLock { count } - before) / (ProcessInfo.processInfo.systemUptime - start)
    }
}
