import AppKit
import MinamoCore

/// メニューバーの「仮想カメラ」。開くたびに今の状態から作り直す。
@MainActor
final class CameraMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "仮想カメラ")
    private let studio: Studio

    init(studio: Studio) {
        self.studio = studio
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        add("テスト映像を流す", "会議アプリに映るかを、カラーバーで確かめる") { [studio] in studio.showsTestPattern.toggle() }
            .state = studio.showsTestPattern ? .on : .off
        menu.addItem(.separator())
        addChoices("大きさ", OutputSize.allCases, \.label, selected: studio.outputSize) { [studio] in studio.outputSize = $0 }
        addChoices("コマ数", OutputRate.allCases, \.label, selected: studio.outputRate) { [studio] in studio.outputRate = $0 }
        menu.addItem(.separator())
        let isInstalled = studio.cameraExtension.state != .notInstalled
        add(isInstalled ? "仮想カメラを再インストール" : "仮想カメラをインストール", "会議アプリのカメラ一覧に\(AppInfo.name)が出ないときに使う") {
            [studio] in studio.cameraExtension.install()
        }
        add("仮想カメラを削除…", "会議アプリのカメラ一覧から\(AppInfo.name)を消す") { [weak self] in self?.confirmRemoval() }
            .isEnabled = isInstalled
    }

    private func addChoices<Choice: Equatable>(
        _ title: String, _ choices: [Choice], _ label: KeyPath<Choice, String>, selected: Choice, select: @escaping (Choice) -> Void
    ) {
        let submenu = NSMenu(title: title)
        for choice in choices {
            let item = ClosureMenuItem(title: choice[keyPath: label]) { if choice != selected { select(choice) } }
            item.state = choice == selected ? .on : .off
            submenu.addItem(item)
        }
        let holder = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        holder.submenu = submenu
        menu.addItem(holder)
    }

    @discardableResult
    private func add(_ title: String, _ explanation: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        if #available(macOS 14.4, *) { item.subtitle = explanation } else { item.toolTip = explanation }
        menu.addItem(item)
        return item
    }

    private func confirmRemoval() {
        let alert = NSAlert()
        alert.messageText = "仮想カメラを削除しますか？"
        alert.informativeText = "会議アプリのカメラ一覧から\(AppInfo.name)が消えます。シーンやソースの設定は残ります。"
        if alert.confirmsRemoval() { studio.cameraExtension.remove() }
    }
}
