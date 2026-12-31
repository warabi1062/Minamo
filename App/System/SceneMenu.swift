import AppKit
import MinamoCore

/// The Scene menu. Rebuilt from the current state every time it opens.
@MainActor
final class SceneMenu: NSObject, NSMenuDelegate {
    let menu = NSMenu(title: "シーン")
    private let studio: Studio

    init(studio: Studio) {
        self.studio = studio
        super.init()
        menu.autoenablesItems = false
        menu.delegate = self
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let document = studio.document
        let current = document.currentScene, index = document.currentSceneIndex
        for scene in document.scenes {
            add(scene.name) { [studio] in studio.selectScene(scene.id) }.state = scene.id == current.id ? .on : .off
        }
        menu.addItem(.separator())
        add("シーンを追加") { [studio] in studio.document.addScene() }
        menu.addItem(.separator())
        menu.addItem(.sectionHeader(title: "「\(current.name)」の操作"))
        add("名前を変更…") { [weak self] in self?.rename(current) }
        add("複製") { [studio] in _ = studio.document.duplicateScene(current.id) }
        add("上へ移動") { [studio] in studio.document.moveScene(current.id, by: -1) }.isEnabled = index > 0
        add("下へ移動") { [studio] in studio.document.moveScene(current.id, by: 1) }
            .isEnabled = index < document.scenes.count - 1
        add("削除…") { [weak self] in self?.confirmRemoval(of: current) }.isEnabled = document.scenes.count > 1
    }

    @discardableResult
    private func add(_ title: String, action: @escaping () -> Void) -> NSMenuItem {
        let item = ClosureMenuItem(title: title, action: action)
        menu.addItem(item)
        return item
    }

    private func rename(_ scene: MinamoCore.Scene) {
        let field = NSTextField(string: scene.name)
        field.frame = NSRect(x: 0, y: 0, width: 230, height: 24)
        field.setAccessibilityLabel("シーンの名前")
        let alert = NSAlert()
        alert.messageText = "シーンの名前を変更"
        alert.accessoryView = field
        alert.addButton(withTitle: "変更")
        alert.addButton(withTitle: "キャンセル")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        studio.document.renameScene(scene.id, to: field.stringValue)
    }

    private func confirmRemoval(of scene: MinamoCore.Scene) {
        let alert = NSAlert()
        alert.messageText = "「\(scene.name)」を削除しますか？"
        alert.informativeText = "ほかのシーンで使っていないソースも、一緒に消えます。"
        if alert.confirmsRemoval() { studio.document.removeScene(scene.id) }
    }
}

extension NSAlert {
    /// Shows the alert with Delete and Cancel buttons, such that Return doesn't delete.
    func confirmsRemoval() -> Bool {
        let remove = addButton(withTitle: "削除")
        remove.hasDestructiveAction = true
        remove.keyEquivalent = ""
        addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        return runModal() == .alertFirstButtonReturn
    }
}
