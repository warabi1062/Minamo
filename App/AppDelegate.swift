import AppKit
import MinamoCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var studio: Studio?
    private var statusMenu: StatusMenu?
    private let layout = WindowLayout()
    private var viewMenu: ViewMenu?
    private var sceneMenu: SceneMenu?
    private var cameraMenu: CameraMenu?
    private var window: NSWindow?
    private var licenseWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !waitForPreviousInstance(), activateRunningInstance() { return }
        AppAppearance.current.apply()
        do {
            let studio = try Studio()
            self.studio = studio
            let viewMenu = ViewMenu(layout: layout, studio: studio)
            let sceneMenu = SceneMenu(studio: studio), cameraMenu = CameraMenu(studio: studio)
            self.viewMenu = viewMenu
            self.sceneMenu = sceneMenu
            self.cameraMenu = cameraMenu
            NSApp.mainMenu = MainMenu.make(view: viewMenu.menu, scene: sceneMenu.menu, camera: cameraMenu.menu)
            statusMenu = StatusMenu(studio: studio) { [weak self] in self?.showWindow() }
            studio.start()
            if !Self.launchedAtLogin { showWindow() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "\(AppInfo.name)を起動できません"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    /// 「開き直す」で起動されたときは、前の自分が終わるのを待つ。
    private func waitForPreviousInstance() -> Bool {
        let pid = pid_t(UserDefaults.standard.integer(forKey: Studio.previousPIDKey))
        guard pid > 0 else { return false }
        let deadline = Date().addingTimeInterval(5)
        while kill(pid, 0) == 0 {
            if Date() > deadline { return false }
            usleep(50_000)
        }
        return true
    }

    /// 2 つ起動すると、仮想カメラと設定ファイルを取り合ってしまう。
    private func activateRunningInstance() -> Bool {
        guard let identifier = Bundle.main.bundleIdentifier,
              let other = NSRunningApplication.runningApplications(withBundleIdentifier: identifier)
                .first(where: { $0 != .current }) else { return false }
        if let url = other.bundleURL { NSWorkspace.shared.open(url) }
        NSApp.terminate(nil)
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        showWindow()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    func applicationWillTerminate(_ notification: Notification) { studio?.stop() }

    // MARK: 編集画面

    func showWindow() {
        guard let studio else { return }
        // 画面を開いている間だけ Dock に出す
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = AppInfo.name
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 900, height: 640)
            let content = NSHostingView(rootView: MainView(studio: studio, layout: layout))
            // 中身に合わせてウィンドウが勝手に伸び、画面からはみ出すのを防ぐ
            content.sizingOptions = []
            window.contentView = content
            let status = NSTitlebarAccessoryViewController()
            status.view = NSHostingView(rootView: TitlebarStatus(studio: studio, layout: layout))
            status.view.frame.size = TitlebarStatus.size
            status.layoutAttribute = .trailing
            window.addTitlebarAccessoryViewController(status)
            window.delegate = self
            window.center()
            window.setFrameAutosaveName("Main")
            self.window = window
            showSceneName()
        }
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    /// 今編集しているシーンの名前を、タイトルバーに出し続ける。
    private func showSceneName() {
        guard let studio, let window else { return }
        window.subtitle = withObservationTracking { studio.document.currentScene.name } onChange: { [weak self, weak window] in
            Task { @MainActor in
                guard let self, let window, window === self.window else { return }
                self.showSceneName()
            }
        }
    }

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { studio?.undoManager }

    func windowWillClose(_ notification: Notification) {
        window?.contentView = nil
        window = nil
        // メニューも Dock のアイコンも消えるので、ライセンスだけを残さない
        licenseWindow?.close()
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: ライセンス

    @objc func showLicenses(_ sender: Any?) {
        if licenseWindow == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 520),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = "ライセンス"
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 400, height: 300)
            let content = NSHostingView(rootView: LicenseView())
            content.sizingOptions = []
            window.contentView = content
            window.center()
            licenseWindow = window
        }
        licenseWindow?.makeKeyAndOrderFront(sender)
    }

    /// ログイン時の自動起動なら、画面を開かずに常駐だけする。
    private static var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

enum AppInfo {
    /// Config/Shared.xcconfig で決めた表示名
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Minamo"
}
