import AppKit

/// 画面の外観。会議アプリに出る映像には影響しない。
enum AppAppearance: String, CaseIterable {
    case system, light, dark

    private static let key = "appearance"

    /// 選んだものは、次に起動したときも使う。
    @MainActor static var current: Self {
        get { UserDefaults.standard.string(forKey: key).flatMap(Self.init) ?? .system }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            newValue.apply()
        }
    }

    @MainActor func apply() { NSApp.appearance = name.flatMap(NSAppearance.init) }

    var label: String {
        switch self {
        case .system: "システムに合わせる"
        case .light: "ライト"
        case .dark: "ダーク"
        }
    }

    /// nil なら Mac の設定に従う
    private var name: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

/// メニューバーの「表示」。
@MainActor
final class ViewMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "表示")
    private let appearances = NSMenu(title: "外観")

    override init() {
        super.init()
        let holder = NSMenuItem(title: appearances.title, action: nil, keyEquivalent: "")
        holder.submenu = appearances
        menu.addItem(holder)
        appearances.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for appearance in AppAppearance.allCases {
            let item = ClosureMenuItem(title: appearance.label) { AppAppearance.current = appearance }
            item.state = appearance == .current ? .on : .off
            menu.addItem(item)
        }
    }
}
