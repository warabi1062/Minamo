import AppKit
import MinamoCore
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var studio: Studio?
    private var statusMenu: StatusMenu?
    private let layout = WindowLayout()
    private let editMenu = EditMenu()
    private var viewMenu: ViewMenu?
    private var sceneMenu: SceneMenu?
    private var window: NSWindow?
    private var licenseWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !waitForPreviousInstance(), activateRunningInstance() { return }
        AppAppearance.current.apply()
        // Minamo has no tabs, so keep macOS from adding tab items to the View menu
        NSWindow.allowsAutomaticWindowTabbing = false
        do {
            let studio = try Studio()
            self.studio = studio
            let viewMenu = ViewMenu(layout: layout, studio: studio)
            let sceneMenu = SceneMenu(studio: studio)
            self.viewMenu = viewMenu
            self.sceneMenu = sceneMenu
            NSApp.mainMenu = MainMenu.make(edit: editMenu.menu, view: viewMenu.menu, scene: sceneMenu.menu)
            statusMenu = StatusMenu(studio: studio) { [weak self] in self?.showWindow() }
            studio.start()
            if !Self.launchedAtLogin, !Studio.isHidden { showWindow() }
        } catch {
            let alert = NSAlert()
            alert.messageText = "\(AppInfo.name)を起動できません"
            alert.informativeText = error.localizedDescription
            alert.runModal()
            NSApp.terminate(nil)
        }
    }

    /// After an automatic relaunch, waits for the previous instance to exit.
    private func waitForPreviousInstance() -> Bool {
        let pid = Studio.previousPID
        guard pid > 0 else { return false }
        let deadline = Date().addingTimeInterval(5)
        while kill(pid, 0) == 0 {
            if Date() > deadline { return false }
            usleep(50_000)
        }
        return true
    }

    /// Two running instances would fight over the virtual camera and the settings file.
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

    // MARK: Editor window

    func showWindow() {
        guard let studio else { return }
        // Show a Dock icon only while the window is open
        NSApp.setActivationPolicy(.regular)
        if window == nil {
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 1180, height: 860),
                styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
            window.title = AppInfo.name
            window.isReleasedWhenClosed = false
            window.contentMinSize = NSSize(width: 900, height: 640)
            let content = NSHostingView(rootView: MainView(studio: studio, layout: layout))
            // Keep the window from growing to fit its content and running off the screen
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

    /// Keeps the name of the scene being edited in the title bar.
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
        // The menu bar and the Dock icon go away, so don't leave the license window behind
        licenseWindow?.close()
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: Licenses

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

    /// When launched at login, stay in the menu bar without opening the window.
    private static var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }
}

enum AppInfo {
    /// The display name set in Config/Shared.xcconfig
    static let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "Minamo"
}
