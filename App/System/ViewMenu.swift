import AppKit
import MinamoCore

/// The appearance of the UI. Doesn't affect the video sent to meeting apps.
enum AppAppearance: String, CaseIterable {
    case system, light, dark

    private static let key = "appearance"

    /// Remembered across launches.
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

    /// nil follows the Mac's setting
    private var name: NSAppearance.Name? {
        switch self {
        case .system: nil
        case .light: .aqua
        case .dark: .darkAqua
        }
    }
}

/// The View menu.
@MainActor
final class ViewMenu: NSObject, NSMenuDelegate, NSMenuItemValidation {
    let menu = NSMenu(title: "表示")
    private let arrangements = NSMenu(title: "レイアウト")
    private let appearances = NSMenu(title: "外観")
    private let layout: WindowLayout
    private let studio: Studio

    init(layout: WindowLayout, studio: Studio) {
        self.layout = layout
        self.studio = studio
        super.init()
        let arrange = NSMenuItem(title: "ノードを整列", action: #selector(arrangeNodes), keyEquivalent: "l")
        arrange.keyEquivalentModifierMask = [.option, .command]
        arrange.target = self
        menu.addItem(arrange)
        menu.addItem(.separator())
        for submenu in [arrangements, appearances] {
            let holder = NSMenuItem(title: submenu.title, action: nil, keyEquivalent: "")
            holder.submenu = submenu
            menu.addItem(holder)
            submenu.delegate = self
        }
        menu.addItem(.separator())
        menu.addItem(withTitle: "閉じる", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        menu.addItem(withTitle: "しまう", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m")
    }

    @objc private func arrangeNodes() { studio.arrangeNodes() }

    /// Prevents rearranging the nodes unnoticed while they are hidden.
    func validateMenuItem(_ item: NSMenuItem) -> Bool { layout.arrangement != .previewOnly }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if menu === arrangements { return addArrangements() }
        for appearance in AppAppearance.allCases {
            let item = ClosureMenuItem(title: appearance.label) { AppAppearance.current = appearance }
            item.state = appearance == .current ? .on : .off
            menu.addItem(item)
        }
    }

    private func addArrangements() {
        arrangements.autoenablesItems = false
        for arrangement in PaneArrangement.allCases {
            let item = ClosureMenuItem(title: arrangement.label) { [layout] in layout.arrangement = arrangement }
            item.image = NSImage(systemSymbolName: arrangement.symbolName, accessibilityDescription: nil)
            item.state = arrangement == layout.arrangement ? .on : .off
            arrangements.addItem(item)
        }
        arrangements.addItem(.separator())
        let reset = ClosureMenuItem(title: "境界を元の位置に戻す") { [layout] in layout.resetFraction() }
        reset.isEnabled = layout.arrangement.axis != nil
        arrangements.addItem(reset)
    }
}
