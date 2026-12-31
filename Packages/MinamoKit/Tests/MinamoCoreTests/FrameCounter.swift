import Foundation
import MinamoCore

/// 描画ループが出したコマを数える
final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func add() { lock.withLock { count += 1 } }

    /// これから `seconds` 秒の間の、1 秒あたりのコマ数
    func rate(over seconds: Double) async throws -> Double {
        let start = ProcessInfo.processInfo.systemUptime, before = lock.withLock { count }
        try await Task.sleep(for: .seconds(seconds))
        return Double(lock.withLock { count } - before) / (ProcessInfo.processInfo.systemUptime - start)
    }
}
