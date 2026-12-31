import AppKit
import MinamoShared
import Observation
import SystemExtensions

/// Camera Extension のインストールと削除。
@MainActor
@Observable
final class CameraExtensionManager: NSObject {
    enum State: Equatable {
        case checking
        case notInstalled
        case installing
        case needsApproval
        case installed
        case removing
        /// Mac の再起動が必要
        case needsRestart
        case failed(String)
    }

    private(set) var state = State.checking { didSet { if state == .needsApproval { watchApproval() } } }

    @ObservationIgnored private var approvalWatch: Task<Void, Never>?
    @ObservationIgnored private var kinds: [ObjectIdentifier: Kind] = [:]

    private enum Kind { case install, remove, check }

    @ObservationIgnored private let retirement = ExtensionRetirement()

    /// 今の状態を調べ、アプリに同梱した拡張のほうが新しければ入れ替える。
    func refresh() {
        submit(.propertiesRequest(forExtensionWithIdentifier: CameraIdentity.extensionBundleID, queue: .main), .check)
    }

    /// 起動する前から許可待ちだったときは、許可されても知らせが来ないので、自分で確かめ続ける。
    private func watchApproval() {
        guard approvalWatch == nil else { return }
        approvalWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: .seconds(2))
                guard let self, state == .needsApproval else { break }
                refresh()
            }
            self?.approvalWatch = nil
        }
    }

    func install() {
        // 有効化できるのは「アプリケーション」に置いたアプリだけ
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            state = .failed("「アプリケーション」フォルダに移してから、もう一度開いてください")
            return
        }
        state = .installing
        submit(.activationRequest(forExtensionWithIdentifier: CameraIdentity.extensionBundleID, queue: .main), .install)
    }

    /// 動いている古い拡張を終わらせてから、同梱の拡張に入れ替える。
    private func replace(version: String) {
        state = .installing
        retirement.request(version: version)
        Task {
            try? await Task.sleep(for: Self.retirementTime)
            install()
        }
    }

    /// 古い拡張が終わり、起動し直されてまた終わるまで待つ時間。macOS が次に起動し直す（約 10 秒後）より短くする
    private static let retirementTime = Duration.seconds(1)
    /// 新しい拡張が起動し、カメラを登録し終えるまで待つ時間
    private static let registrationTime = Duration.seconds(2)

    func remove() {
        state = .removing
        submit(.deactivationRequest(forExtensionWithIdentifier: CameraIdentity.extensionBundleID, queue: .main), .remove)
    }

    func openSystemSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.LoginItems-Settings.extension")!)
    }

    private func submit(_ request: OSSystemExtensionRequest, _ kind: Kind) {
        kinds[ObjectIdentifier(request)] = kind
        request.delegate = self
        OSSystemExtensionManager.shared.submitRequest(request)
    }

    private static var bundledVersion: String? {
        let url = Bundle.main.bundleURL
            .appending(path: "Contents/Library/SystemExtensions/\(CameraIdentity.extensionBundleID).systemextension")
        return Bundle(url: url)?.object(forInfoDictionaryKey: "CFBundleVersion") as? String
    }

    private static func message(for error: Error) -> String {
        let error = error as NSError
        guard error.domain == OSSystemExtensionErrorDomain, let code = OSSystemExtensionError.Code(rawValue: error.code)
        else { return error.localizedDescription }
        switch code {
        case .unsupportedParentBundleLocation: return "「アプリケーション」フォルダに移してから、もう一度開いてください"
        case .authorizationRequired, .requestCanceled: return "許可されなかったので、中止しました。もう一度インストールし、確認の画面で許可してください"
        case .codeSignatureInvalid, .validationFailed, .missingEntitlement, .forbiddenBySystemPolicy:
            return "\(AppInfo.name)の署名を確認できません。\(AppInfo.name)を入手し直してください（\(error.code)）"
        case .extensionNotFound: return "\(AppInfo.name)の中身が欠けています。\(AppInfo.name)を入手し直してください"
        default: return "\(error.localizedDescription)（\(error.code)）"
        }
    }
}

extension CameraExtensionManager: OSSystemExtensionRequestDelegate {
    nonisolated func request(
        _ request: OSSystemExtensionRequest, actionForReplacingExtension existing: OSSystemExtensionProperties,
        withExtension ext: OSSystemExtensionProperties
    ) -> OSSystemExtensionRequest.ReplacementAction { .replace }

    nonisolated func requestNeedsUserApproval(_ request: OSSystemExtensionRequest) {
        MainActor.assumeIsolated {
            retirement.cancel()
            state = .needsApproval
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFinishWithResult result: OSSystemExtensionRequest.Result) {
        MainActor.assumeIsolated {
            switch kinds.removeValue(forKey: ObjectIdentifier(request)) {
            case .install:
                retirement.cancel()
                guard result != .willCompleteAfterReboot else { return state = .needsRestart }
                // 拡張がカメラを登録し終える前に一覧を読むと、このアプリからはずっと見えなくなる
                Task {
                    try? await Task.sleep(for: Self.registrationTime)
                    if state == .installing { state = .installed }
                }
            case .remove: state = result == .willCompleteAfterReboot ? .needsRestart : .notInstalled
            case .check, nil: break
            }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            let kind = kinds.removeValue(forKey: ObjectIdentifier(request))
            if kind == .install { retirement.cancel() }
            // 調べられないのは、まだ入れていないときと同じ扱いにする
            state = kind == .check ? .notInstalled : .failed(Self.message(for: error))
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        MainActor.assumeIsolated {
            kinds[ObjectIdentifier(request)] = nil
            // インストールの途中なら、その結果を待つ
            guard state != .installing, state != .removing else { return }
            let current = properties.filter { !$0.isUninstalling }
            if current.contains(where: \.isAwaitingUserApproval) {
                state = .needsApproval
            } else if let enabled = current.first(where: \.isEnabled) {
                if let bundled = Self.bundledVersion, bundled != enabled.bundleVersion,
                   Bundle.main.bundlePath.hasPrefix("/Applications/") {
                    replace(version: enabled.bundleVersion)
                } else {
                    state = .installed
                }
            } else {
                state = .notInstalled
            }
        }
    }
}
