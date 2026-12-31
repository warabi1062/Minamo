import AppKit

/// The Edit menu. Makes copy and undo work in text fields.
///
/// macOS adds Writing Tools, AutoFill and so on to the Edit menu, with no documented way to turn all of them off.
/// Hides the added items every time the menu opens.
@MainActor
final class EditMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "編集")
    private let ownItems: [NSMenuItem]

    override init() {
        ownItems = [
            NSMenuItem(title: "取り消す", action: Selector(("undo:")), keyEquivalent: "z"),
            NSMenuItem(title: "やり直す", action: Selector(("redo:")), keyEquivalent: "Z"),
            .separator(),
            NSMenuItem(title: "カット", action: #selector(NSText.cut(_:)), keyEquivalent: "x"),
            NSMenuItem(title: "コピー", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
            NSMenuItem(title: "ペースト", action: #selector(NSText.paste(_:)), keyEquivalent: "v"),
            NSMenuItem(title: "すべてを選択", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a"),
        ]
        super.init()
        ownItems.forEach(menu.addItem)
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        for item in menu.items where !ownItems.contains(item) { item.isHidden = true }
    }
}
