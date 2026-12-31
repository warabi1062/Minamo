import AppKit

/// シーンと仮想カメラの操作と、文字入力でコピーや取り消しを使えるようにするための、最小限のメニュー。
@MainActor
enum MainMenu {
    static func make(view: NSMenu, scene: NSMenu, camera: NSMenu) -> NSMenu {
        let main = NSMenu()
        add("", to: main, items: [
            item("\(AppInfo.name)について", #selector(NSApplication.orderFrontStandardAboutPanel(_:)), ""),
            item("ライセンス", #selector(AppDelegate.showLicenses(_:)), ""),
            .separator(),
            item("\(AppInfo.name)を隠す", #selector(NSApplication.hide(_:)), "h"),
            .separator(),
            item("\(AppInfo.name)を終了", #selector(NSApplication.terminate(_:)), "q"),
        ])
        add("編集", to: main, items: [
            item("取り消す", Selector(("undo:")), "z"),
            item("やり直す", Selector(("redo:")), "Z"),
            .separator(),
            item("カット", #selector(NSText.cut(_:)), "x"),
            item("コピー", #selector(NSText.copy(_:)), "c"),
            item("ペースト", #selector(NSText.paste(_:)), "v"),
            item("すべてを選択", #selector(NSText.selectAll(_:)), "a"),
        ])
        add(view, to: main)
        add(scene, to: main)
        add(camera, to: main)
        add("ウィンドウ", to: main, items: [
            item("閉じる", #selector(NSWindow.performClose(_:)), "w"),
            item("しまう", #selector(NSWindow.performMiniaturize(_:)), "m"),
        ])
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
