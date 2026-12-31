import Foundation
import notify

/// A signal that shuts down the running extension before it is replaced.
///
/// macOS starts the new extension a few milliseconds after telling the old one to exit, without checking that it did.
/// If the old one isn't gone in time, the launch is refused and never retried, and the camera stays missing until the Mac restarts.
///
/// Even when shut down early, the old extension is relaunched right away if an app is watching the camera.
/// If it sees the signal and exits again at once, macOS waits about 10 seconds before the next relaunch. The replacement happens in that window.
public final class ExtensionRetirement {
    private let name: String
    private let token: Int32

    /// The sending side
    public init(name: String = CameraIdentity.retirementName) {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        notify_register_check(name, &token)
        self.token = token
        self.name = name
    }

    /// The waiting side. Calls `handler` if a signal for extension `version` has been posted, or as soon as one is.
    public init(waitingAs version: String, name: String = CameraIdentity.retirementName, handler: @escaping () -> Void) {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        let check = { (token: Int32) in if Self.state(of: token) == Self.code(for: version) { handler() } }
        notify_register_dispatch(name, &token, .global(qos: .userInteractive), check)
        self.token = token
        self.name = name
        check(token)
    }

    deinit { notify_cancel(token) }

    /// Tells only extension `version` to exit. Until `cancel`, it exits right away even if relaunched.
    public func request(version: String) { post(Self.code(for: version)) }

    public func cancel() { post(0) }

    private func post(_ state: UInt64) {
        notify_set_state(token, state)
        notify_post(name)
    }

    private static func state(of token: Int32) -> UInt64 {
        var state: UInt64 = 0
        return notify_get_state(token, &state) == NOTIFY_STATUS_OK ? state : 0
    }

    /// The digits of the version (such as 20261230.114330). 0 means "no signal", so it is never used
    private static func code(for version: String) -> UInt64 { UInt64(version.filter(\.isASCIIDigit)) ?? .max }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
