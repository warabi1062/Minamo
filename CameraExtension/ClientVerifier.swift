import Darwin
import MinamoShared
import os

/// Checks by code signature that the process sending video is Minamo from the same development team.
///
/// `CMIOExtensionClient.signingID` can be "unknown", so it can't be relied on.
/// The extension's sandbox can't read the other process's files either, so this asks the kernel for the signing information.
enum ClientVerifier {
    private static let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "verifier")

    static func isMinamo(pid: pid_t) -> Bool {
        guard hasValidSignature(pid) else { return false }
        guard let identifier = string(.identity, of: pid), let team = string(.teamID, of: pid),
              let ownTeam = string(.teamID, of: getpid()) else { return false }
        return identifier == CameraIdentity.appBundleID && team == ownTeam
    }

    /// Values from bsd/sys/codesign.h in xnu
    private enum Operation: UInt32 {
        case status = 0
        case identity = 11
        case teamID = 14
    }

    private static let validFlag: UInt32 = 0x1

    private static func hasValidSignature(_ pid: pid_t) -> Bool {
        var flags: UInt32 = 0
        guard csops(pid, Operation.status.rawValue, &flags, MemoryLayout<UInt32>.size) == 0 else {
            log.error("Could not read the signing status of the sender (\(errno))")
            return false
        }
        return flags & validFlag != 0
    }

    private static func string(_ operation: Operation, of pid: pid_t) -> String? {
        // The first 8 bytes are the type and the length
        var buffer = [UInt8](repeating: 0, count: 1024)
        guard csops(pid, operation.rawValue, &buffer, buffer.count) == 0 else {
            log.error("Could not read the sender's signature (\(operation.rawValue), \(errno))")
            return nil
        }
        return String(decoding: buffer.dropFirst(8).prefix { $0 != 0 }, as: UTF8.self)
    }
}

@_silgen_name("csops")
private func csops(_ pid: pid_t, _ operation: UInt32, _ data: UnsafeMutableRawPointer, _ size: Int) -> Int32
