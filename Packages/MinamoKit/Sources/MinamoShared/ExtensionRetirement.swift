import Foundation
import notify

/// 拡張を入れ替える前に、動いている古い拡張を終わらせておくための合図。
///
/// macOS は、古い拡張に終了を指示した数ミリ秒後に、終わったかを確かめずに新しい拡張を起動する。
/// 間に合わないと起動は断られ、やり直されないので、Mac を再起動するまでカメラが消えたままになる。
///
/// 先に終わらせても、カメラを見ているアプリがあると、古い拡張はすぐに起動し直される。
/// そのときも合図を見てすぐに終われば、macOS は約 10 秒間、起動し直すのを待つ。その間に入れ替える。
public final class ExtensionRetirement {
    private let name: String
    private let token: Int32

    /// 合図を送る側
    public init(name: String = CameraIdentity.retirementName) {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        notify_register_check(name, &token)
        self.token = token
        self.name = name
    }

    /// 合図を待つ側。`version` の拡張に向けた合図が、もう出ているか、これから出ると `handler` を呼ぶ。
    public init(waitingAs version: String, name: String = CameraIdentity.retirementName, handler: @escaping () -> Void) {
        var token: Int32 = NOTIFY_TOKEN_INVALID
        let check = { (token: Int32) in if Self.state(of: token) == Self.code(for: version) { handler() } }
        notify_register_dispatch(name, &token, .global(qos: .userInteractive), check)
        self.token = token
        self.name = name
        check(token)
    }

    deinit { notify_cancel(token) }

    /// `version` の拡張だけに、終わるように伝える。`cancel` するまで、起動し直されてもすぐに終わる。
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

    /// 番号（例 20261230.114330）の数字だけを並べたもの。0 は「合図なし」なので使わない
    private static func code(for version: String) -> UInt64 { UInt64(version.filter(\.isASCIIDigit)) ?? .max }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
