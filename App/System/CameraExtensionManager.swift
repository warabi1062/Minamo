import AppKit
import MinamoShared
import Observation
import SystemExtensions

/// Installs and replaces the camera extension.
@MainActor
@Observable
final class CameraExtensionManager: NSObject {
    enum State: Equatable {
        case checking
        case notInstalled
        case installing
        case needsApproval
        case installed
        /// The Mac needs to be restarted
        case needsRestart
        case failed(String)
    }

    private(set) var state = State.checking { didSet { if state == .needsApproval { watchApproval() } } }

    @ObservationIgnored private var approvalWatch: Task<Void, Never>?
    @ObservationIgnored private var kinds: [ObjectIdentifier: Kind] = [:]

    private enum Kind { case install, check }

    @ObservationIgnored private let retirement = ExtensionRetirement()

    /// Checks the current state, and replaces the extension if the bundled one is different.
    func refresh() {
        submit(.propertiesRequest(forExtensionWithIdentifier: CameraIdentity.extensionBundleID, queue: .main), .check)
    }

    /// If approval was already pending at launch, macOS never reports when it is granted, so keep checking.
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
        // Only apps in the Applications folder can activate an extension
        guard Bundle.main.bundlePath.hasPrefix("/Applications/") else {
            state = .failed("「アプリケーション」フォルダに移してから、もう一度開いてください")
            return
        }
        state = .installing
        submit(.activationRequest(forExtensionWithIdentifier: CameraIdentity.extensionBundleID, queue: .main), .install)
    }

    /// Shuts down the running extension, then replaces it with the bundled one.
    private func replace(version: String) {
        state = .installing
        retirement.request(version: version)
        Task {
            try? await Task.sleep(for: Self.retirementTime)
            install()
        }
    }

    /// Time for the old extension to exit, get relaunched, and exit again. Shorter than the time macOS waits before relaunching it once more (about 10 seconds)
    private static let retirementTime = Duration.seconds(1)
    /// Time for the new extension to start and register its camera
    private static let registrationTime = Duration.seconds(2)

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
                // If the app reads the camera list before the extension registers its camera, it never sees that camera
                Task {
                    try? await Task.sleep(for: Self.registrationTime)
                    if state == .installing { state = .installed }
                }
            case .check, nil: break
            }
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, didFailWithError error: Error) {
        MainActor.assumeIsolated {
            let kind = kinds.removeValue(forKey: ObjectIdentifier(request))
            if kind == .install { retirement.cancel() }
            // Treat a failed check as not installed
            state = kind == .check ? .notInstalled : .failed(Self.message(for: error))
        }
    }

    nonisolated func request(_ request: OSSystemExtensionRequest, foundProperties properties: [OSSystemExtensionProperties]) {
        MainActor.assumeIsolated {
            kinds[ObjectIdentifier(request)] = nil
            // If an installation is in progress, wait for its result
            guard state != .installing else { return }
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
