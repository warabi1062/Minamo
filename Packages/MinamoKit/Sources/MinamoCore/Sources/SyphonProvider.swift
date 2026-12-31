import AppKit
import Metal
import Syphon

public struct SyphonServer: Hashable, Identifiable, Sendable {
    public var appName: String
    public var serverName: String

    public var id: Self { self }

    public var label: String {
        if serverName.isEmpty { return appName }
        return appName.isEmpty ? serverName : "\(appName) — \(serverName)"
    }

    public init(appName: String, serverName: String) {
        self.appName = appName
        self.serverName = serverName
    }
}

/// The Syphon servers running now.
public enum SyphonDirectory {
    /// Server notifications have to arrive on the main thread, so call this once from there at launch.
    @MainActor public static func start() { _ = SyphonServerDirectory.shared() }

    public static var servers: [SyphonServer] {
        var seen = Set<SyphonServer>()
        return descriptions(appName: nil, serverName: nil).map {
            SyphonServer(appName: $0[SyphonServerDescriptionAppNameKey] as? String ?? "",
                         serverName: $0[SyphonServerDescriptionNameKey] as? String ?? "")
        }.filter { seen.insert($0).inserted }
    }

    static func descriptions(appName: String?, serverName: String?) -> [[String: Any]] {
        SyphonServerDirectory.shared().servers(matchingName: serverName, appName: appName)
    }
}

/// Video from Syphon. Reconnects automatically if the server starts later, or quits and comes back.
final class SyphonProvider: SourceProvider {
    private static let retryInterval: TimeInterval = 0.5

    private let device: MTLDevice
    private var settings: SyphonSettings
    private var client: SyphonMetalClient?
    private var nextAttempt: TimeInterval = 0
    private var hasFrame = false
    /// The app that owns the connected server
    private var owner: NSRunningApplication?
    private var connectedID: String?
    /// Servers of force-quit apps stay in Syphon's list, so remember them and stay away
    private var deadIDs = Set<String>()

    init(settings: SyphonSettings, device: MTLDevice) {
        self.settings = settings
        self.device = device
    }

    deinit { client?.stop() }

    var status: SourceStatus {
        if settings.isUnselected { return .waiting("Syphonの出力元を選んでください") }
        return hasFrame ? .ready : .waiting("\(settings.serverName.isEmpty ? settings.appName : settings.serverName) を待っています")
    }

    func update(_ kind: SourceKind) -> Bool {
        guard case .syphon(let new) = kind else { return false }
        if new.appName != settings.appName || new.serverName != settings.serverName {
            disconnect()
            nextAttempt = 0
        }
        settings = new
        return true
    }

    func frame() -> SourceFrame? {
        if owner?.isTerminated == true {
            // A force quit sends no notification, and the client stays valid
            if let connectedID { deadIDs.insert(connectedID) }
            disconnect()
        } else if let client, !client.isValid {
            disconnect()
        }
        if client == nil { connectIfNeeded() }
        guard let texture = client?.newFrameImage() else {
            hasFrame = false
            return nil
        }
        hasFrame = true
        // Syphon stores rows from the bottom up, as OpenGL does
        return SourceFrame(
            texture: texture, encoding: .video(settings.alpha, flipsVertically: !settings.flipsVertically), version: nil)
    }

    private func connectIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard !settings.isUnselected, now >= nextAttempt else { return }
        nextAttempt = now + Self.retryInterval
        let found = SyphonDirectory.descriptions(
            appName: settings.appName.isEmpty ? nil : settings.appName,
            serverName: settings.serverName.isEmpty ? nil : settings.serverName)
        func id(_ description: [String: Any]) -> String? { description[SyphonServerDescriptionUUIDKey] as? String }
        guard let description = found.last(where: { id($0).map { !deadIDs.contains($0) } ?? true }) else { return }
        connectedID = id(description)
        let appName = description[SyphonServerDescriptionAppNameKey] as? String
        owner = NSWorkspace.shared.runningApplications.last { $0.localizedName == appName }
        client = SyphonMetalClient(
            serverDescription: description, device: device, options: nil, newFrameHandler: nil)
    }

    private func disconnect() {
        client?.stop()
        client = nil
        owner = nil
        connectedID = nil
        hasFrame = false
    }
}
