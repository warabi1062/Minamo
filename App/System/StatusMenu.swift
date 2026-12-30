import AppKit
import MinamoCore

/// メニューバーの項目。開くたびに今の状態から作り直す。
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let studio: Studio
    private let openWindow: () -> Void

    init(studio: Studio, openWindow: @escaping () -> Void) {
        self.studio = studio
        self.openWindow = openWindow
        super.init()
        item.button?.image = NSImage(systemSymbolName: "water.waves", accessibilityDescription: AppInfo.name)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for scene in studio.document.scenes {
            let entry = add("\(scene.name)", #selector(selectScene), to: menu)
            entry.representedObject = scene.id
            entry.state = scene.id == studio.document.currentSceneID ? .on : .off
            if let key = scene.hotKey { entry.badge = NSMenuItemBadge(string: key.label) }
        }
        menu.addItem(.separator())
        if studio.cameraState != .connected {
            let entry = NSMenuItem(title: "仮想カメラにつながっていません", action: nil, keyEquivalent: "")
            entry.isEnabled = false
            menu.addItem(entry)
        }
        add("編集画面を開く", #selector(open), to: menu)
        add("ログイン時に起動", #selector(toggleLogin), to: menu).state = studio.launchesAtLogin ? .on : .off
        menu.addItem(.separator())
        add("\(AppInfo.name)を終了", #selector(quit), to: menu)
    }

    @discardableResult
    private func add(_ title: String, _ action: Selector, to menu: NSMenu) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        menu.addItem(entry)
        return entry
    }

    @objc private func selectScene(_ sender: NSMenuItem) {
        if let id = sender.representedObject as? UUID { studio.selectScene(id) }
    }

    @objc private func open() { openWindow() }
    @objc private func toggleLogin() { studio.launchesAtLogin.toggle() }
    @objc private func quit() { NSApp.terminate(nil) }
}
