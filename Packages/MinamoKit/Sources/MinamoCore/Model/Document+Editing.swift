import Foundation

/// 一覧からの操作。画面に依存しない形で持ち、テストできるようにする。
extension Document {
    // MARK: ソース

    /// 今のシーンの最前面にソースを足す。
    @discardableResult
    public mutating func addSource(name: String, kind: SourceKind, placement: Placement = Placement()) -> SceneItem {
        let source = Source(name: uniqueSourceName(name), kind: kind)
        sources.append(source)
        return place(source.id, placement: placement)
    }

    /// 既存のソースを今のシーンにも置く。中身とフィルターは共有される。
    @discardableResult
    public mutating func place(_ sourceID: UUID, placement: Placement = Placement()) -> SceneItem {
        var item = SceneItem(sourceID: sourceID)
        item.placement = placement
        scenes[currentSceneIndex].items.insert(item, at: 0)
        return item
    }

    /// 中身とフィルターを別々に変えられるコピーを、元のすぐ手前に作る。
    @discardableResult
    public mutating func duplicateItem(_ itemID: UUID) -> SceneItem? {
        let scene = currentSceneIndex
        guard let index = scenes[scene].items.firstIndex(where: { $0.id == itemID }),
              var source = source(scenes[scene].items[index].sourceID) else { return nil }
        source.id = UUID()
        source.name = uniqueSourceName(source.name)
        for index in source.filters.indices { source.filters[index].id = UUID() }
        sources.append(source)

        var item = scenes[scene].items[index]
        item.id = UUID()
        item.sourceID = source.id
        item.isLocked = false
        scenes[scene].items.insert(item, at: index)
        return item
    }

    /// 今のシーンから外す。どのシーンからも使われなくなったソースは消える。
    public mutating func removeItem(_ itemID: UUID) {
        scenes[currentSceneIndex].items.removeAll { $0.id == itemID }
        removeUnusedSources()
    }

    public mutating func updateItem(_ itemID: UUID, _ change: (inout SceneItem) -> Void) {
        let scene = currentSceneIndex
        guard let index = scenes[scene].items.firstIndex(where: { $0.id == itemID }) else { return }
        change(&scenes[scene].items[index])
    }

    public mutating func updateSource(_ id: UUID, _ change: (inout Source) -> Void) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        change(&sources[index])
    }

    public func uniqueSourceName(_ base: String) -> String {
        Self.uniqueName(base, among: sources.map(\.name))
    }

    // MARK: シーン

    @discardableResult
    public mutating func addScene() -> Scene {
        let scene = Scene(name: Self.uniqueName("シーン \(scenes.count + 1)", among: scenes.map(\.name)))
        scenes.append(scene)
        currentSceneID = scene.id
        return scene
    }

    /// 配置とシーンのフィルターをコピーする。ソースは元のシーンと共有する。
    @discardableResult
    public mutating func duplicateScene(_ id: UUID) -> Scene? {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { return nil }
        var scene = scenes[index]
        scene.id = UUID()
        scene.name = Self.uniqueName(scene.name, among: scenes.map(\.name))
        scene.hotKey = nil
        for index in scene.items.indices { scene.items[index].id = UUID() }
        for index in scene.filters.indices { scene.filters[index].id = UUID() }
        scenes.insert(scene, at: index + 1)
        currentSceneID = scene.id
        return scene
    }

    /// 最後の 1 つは消せない。
    public mutating func removeScene(_ id: UUID) {
        guard scenes.count > 1, let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes.remove(at: index)
        if currentSceneID == id { currentSceneID = scenes[min(index, scenes.count - 1)].id }
        removeUnusedSources()
    }

    /// 同じキーをすでに使っているシーン。
    public func sceneUsing(_ hotKey: HotKey, except id: UUID) -> Scene? {
        scenes.first { $0.id != id && $0.hotKey?.matches(hotKey) == true }
    }

    static func uniqueName(_ base: String, among names: [String]) -> String {
        guard names.contains(base) else { return base }
        // 「名前 2」を複製したときは「名前 2 2」ではなく「名前 3」にする
        var stem = base
        if let match = base.range(of: #" \d+$"#, options: .regularExpression) { stem.removeSubrange(match) }
        var number = 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }
}
