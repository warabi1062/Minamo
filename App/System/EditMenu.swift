import AppKit

/// メニューバーの「編集」。文字入力でもコピーや取り消しを使えるようにする。
///
/// macOS は「編集」に作文ツールや自動入力などを足すが、止める公式の設定がない。開くたびに、足された項目を隠す。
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
