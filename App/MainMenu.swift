import AppKit

/// A minimal menu bar: scene commands, plus what text fields need for copy and undo.
@MainActor
enum MainMenu {
    static func make(edit: NSMenu, view: NSMenu, scene: NSMenu) -> NSMenu {
        let main = NSMenu()
        add("", to: main, items: [
            item("\(AppInfo.name)について", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            item("ライセンス", #selector(AppDelegate.showLicenses(_:)), ""),
            .separator(),
            item("\(AppInfo.name)を隠す", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("\(AppInfo.name)を終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add(edit, to: main)
        add(view, to: main)
        add(scene, to: main)
        return main
    }

    private static func add(_ title: String, to main: NSMenu, items: [NSMenuItem]) {
        let menu = NSMenu(title: title)
        items.forEach(menu.addItem)
        add(menu, to: main)
    }

    private static func add(_ menu: NSMenu, to main: NSMenu) {
        let holder = NSMenuItem()
        holder.submenu = menu
        main.addItem(holder)
    }

    private static func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        NSMenuItem(title: title, action: action, keyEquivalent: key)
    }
}
