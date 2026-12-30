import Darwin
import MinamoShared
import os

/// 映像を送ってきたプロセスが、同じ開発チームの Minamo かをコード署名で確かめる。
///
/// `CMIOExtensionClient.signingID` は "unknown" になることがあり、判定に使えない。
/// 拡張のサンドボックスからは相手のファイルも読めないので、カーネルが持つ署名の情報を見る。
enum ClientVerifier {
    private static let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "verifier")

    static func isMinamo(pid: pid_t) -> Bool {
        guard hasValidSignature(pid) else { return false }
        guard let identifier = string(.identity, of: pid), let team = string(.teamID, of: pid),
              let ownTeam = string(.teamID, of: getpid()) else { return false }
        return identifier == CameraIdentity.appBundleID && team == ownTeam
    }

    /// xnu の bsd/sys/codesign.h にある値
    private enum Operation: UInt32 {
        case status = 0
        case identity = 11
        case teamID = 14
    }

    private static let validFlag: UInt32 = 0x1

    private static func hasValidSignature(_ pid: pid_t) -> Bool {
        var flags: UInt32 = 0
        guard csops(pid, Operation.status.rawValue, &flags, MemoryLayout<UInt32>.size) == 0 else {
            log.error("送信元の署名の状態を読めません (\(errno))")
            return false
        }
        return flags & validFlag != 0
    }

    private static func string(_ operation: Operation, of pid: pid_t) -> String? {
        // 先頭の 8 バイトは種類と長さ
        var buffer = [UInt8](repeating: 0, count: 1024)
        guard csops(pid, operation.rawValue, &buffer, buffer.count) == 0 else {
            log.error("送信元の署名を読めません (\(operation.rawValue), \(errno))")
            return nil
        }
        return String(decoding: buffer.dropFirst(8).prefix { $0 != 0 }, as: UTF8.self)
    }
}

@_silgen_name("csops")
private func csops(_ pid: pid_t, _ operation: UInt32, _ data: UnsafeMutableRawPointer, _ size: Int) -> Int32
