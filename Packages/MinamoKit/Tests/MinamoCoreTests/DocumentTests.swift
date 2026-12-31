import Foundation
import Testing
@testable import MinamoCore

struct DocumentTests {
    private let red = SourceKind.color(ColorSettings(red: 1, green: 0, blue: 0))

    @Test func newSourcesGoInFront() {
        var document = Document()
        document.addSource(name: "A", kind: red)
        document.addSource(name: "B", kind: red)
        #expect(document.currentScene.items.map { document.source($0.sourceID)!.name } == ["B", "A"])
    }

    @Test func duplicateNamesAreNumbered() {
        var document = Document()
        for _ in 0..<3 { document.addSource(name: "Color", kind: red) }
        #expect(document.sources.map(\.name) == ["Color", "Color 2", "Color 3"])
        #expect(document.uniqueSourceName("Color 2") == "Color 4")
    }

    @Test func duplicatedSourcesAreIndependent() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: red)
        let filter = document.addFilter("a.metal", after: item.id)
        let copy = try unwrap(document.duplicateItem(item.id))
        #expect(document.currentScene.items.map(\.id) == [copy.id, item.id])
        #expect(document.source(copy.sourceID)?.name == "A 2")

        let copied = try #require(document.currentScene.graph.nodes.first { $0.inputs == [copy.id] })
        let effect = try #require(copied.effects.first.flatMap { document.currentScene.graph[$0]?.effect })
        #expect(effect.filterID != filter.filterID)
        #expect(document.filters.count == 2)
    }

    @Test func removingASourceRemovesItsOwnFilters() {
        var document = Document()
        let a = document.addSource(name: "A", kind: red)
        document.addSource(name: "B", kind: red)
        document.addFilter("a.metal", after: a.id)
        document.addFilter("whole.metal", after: document.currentScene.graph.output!.id)
        document.removeItem(a.id)
        #expect(document.filters.map(\.file) == ["whole.metal"])
        #expect(document.currentScene.items.count == 1)
        #expect(document.currentScene.graph.nodes.count == 5)
    }

    @Test func sourcesAreSharedButPlacementIsPerScene() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: red)
        let first = document.currentSceneID
        let second = try unwrap(document.duplicateScene(first))
        document.updateItem(second.items[0].id) { $0.placement.x = 100 }
        document.updateSource(item.sourceID) { $0.name = "Changed" }

        #expect(document.scenes[0].items[0].placement.x == 0)
        #expect(document.scenes[1].items[0].placement.x == 100)
        #expect(document.sources.count == 1)
    }

    @Test func unusedSourcesAreDeleted() throws {
        var document = Document()
        document.addSource(name: "A", kind: red)
        let first = document.currentSceneID
        let second = try unwrap(document.duplicateScene(first))
        document.removeItem(second.items[0].id)
        #expect(document.sources.count == 1)
        document.removeScene(first)
        #expect(document.sources.isEmpty)
        #expect(document.currentSceneID == second.id)
    }

    @Test func lastSceneCannotBeRemoved() {
        var document = Document()
        document.removeScene(document.currentSceneID)
        #expect(document.scenes.count == 1)
    }

    @Test func scenesCanBeRenamedAndReordered() {
        var document = Document()
        let first = document.currentSceneID
        let second = document.addScene().id
        document.renameScene(first, to: " Meeting ")
        document.renameScene(second, to: "  ")
        #expect(document.scenes.map(\.name) == ["Meeting", "シーン 2"])
        document.moveScene(second, by: -1)
        document.moveScene(second, by: -1)
        #expect(document.scenes.map(\.id) == [second, first])
        #expect(document.currentSceneID == second)
    }

    @Test func copiedNodesCanBePastedIntoAnotherScene() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: red)
        document.updateItem(item.id) { $0.placement.x = 50 }
        let filter = document.addFilter("a.metal", after: item.id)
        document.updateFilter(filter.filterID) { $0.values["x"] = 0.5 }
        let copied = try #require(document.clip(Set(document.currentScene.graph.nodes.map(\.id))))
        #expect(!copied.nodes.contains { $0.kind == .output })
        let clip = try JSONDecoder().decode(NodeClip.self, from: JSONEncoder().encode(copied))

        document.addScene()
        let pasted = try unwrap(document.paste(clip, offset: (10, 0)))
        let graph = document.currentScene.graph
        #expect(pasted.count == 4)
        let source = try #require(graph.nodes.first { $0.isSource }), copy = try #require(graph.nodes.first { $0.isStack })
        let effect = try #require(copy.effects.first.flatMap { graph[$0]?.effect })
        #expect(source.item?.placement.x == 50 && source.item?.sourceID != item.sourceID)
        #expect(copy.inputs == [source.id] && effect.filterID != filter.filterID)
        #expect(document.filter(effect.filterID)?.values == ["x": 0.5])
        #expect(graph.nodes.contains { $0.inputs == [copy.id] && pasted.contains($0.id) })
    }

    @Test func pastingWorksAfterRemovingTheOriginal() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: red)
        let clip = try #require(document.clip([item.id]))
        document.removeItem(item.id)
        document.paste(clip, linked: true, offset: (0, 0))
        #expect(document.sources.map(\.name) == ["A"])
        #expect(document.clip([]) == nil)
    }

    @Test func stackingOrderCanBeChanged() {
        var document = Document()
        let ids = ["A", "B", "C"].map { document.addSource(name: $0, kind: red).id }
        document.addFilter("a.metal", after: ids[0])
        func names() -> String { document.currentScene.items.map { document.source($0.sourceID)!.name }.joined() }
        #expect(names() == "CBA")
        document.moveItem(ids[0], .forward)
        #expect(names() == "CAB")
        document.moveItem(ids[0], .front)
        document.moveItem(ids[0], .forward)
        #expect(names() == "ACB")
        document.moveItem(ids[2], .back)
        #expect(names() == "ABC")
        document.moveItem(ids[0], .backward)
        #expect(names() == "BAC")
    }

    @Test func singleSourceCannotBeReordered() {
        var document = Document()
        let item = document.addSource(name: "A", kind: red)
        #expect(document.currentScene.graph.layer(of: item.id) == nil)
    }

    @Test func filtersByName() {
        #expect(SearchText.matches("", in: ["影"]))
        #expect(SearchText.matches("びね", in: ["ビネット", "vignette"]))
        #expect(SearchText.matches("ＳＨＡ", in: ["影", "shadow"]))
        #expect(SearchText.matches("glemir 影", in: ["Glemir › 影"]))
        #expect(!SearchText.matches("影 縁", in: ["影"]))
    }

    @Test func savingAndLoadingKeepsTheState() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DocumentStore(url: folder.appending(path: "document.json"))
        #expect(store.load() == .missing)

        var document = Document()
        let item = document.addSource(name: "Glemir", kind: .syphon(SyphonSettings(appName: "Glemir", serverName: "S")))
        document.addSource(name: "Background", kind: .image(ImageSettings(path: "/a.png")))
        document.updateItem(item.id) { $0.isLocked = true; $0.placement = Placement(x: 1, y: 2, scaleX: 3, scaleY: 4) }
        let filter = document.addFilter("a.metal", after: item.id)
        document.updateFilter(filter.filterID) { $0.values["x"] = 0.5 }
        document.duplicateNodes([filter.id, filter.effect], linked: true)
        try store.save(document)
        #expect(store.load() == .loaded(document))
    }

    @Test func readsSettingsThatStillHaveHotkeys() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = DocumentStore(url: folder.appending(path: "document.json"))
        var document = Document()
        document.addSource(name: "A", kind: red)
        try store.save(document)

        var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: store.url)) as? [String: Any])
        var scenes = try #require(json["scenes"] as? [[String: Any]])
        scenes[0]["hotKey"] = ["keyCode": 18, "modifiers": 256, "label": "⌘1"]
        json["scenes"] = scenes
        try JSONSerialization.data(withJSONObject: json).write(to: store.url)
        #expect(store.load() == .loaded(document))
    }

    @Test func brokenSettingsAreBackedUp() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = DocumentStore(url: folder.appending(path: "document.json"))
        try "{ broken".write(to: store.url, atomically: true, encoding: .utf8)
        guard case .broken(let backup) = store.load() else { Issue.record("not backed up"); return }
        #expect(try String(contentsOf: backup, encoding: .utf8) == "{ broken")
    }

    @Test func savingIsLockedWhenBackupFails() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
            try? FileManager.default.removeItem(at: folder)
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let store = DocumentStore(url: folder.appending(path: "document.json"))
        try "{ broken".write(to: store.url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        #expect(store.load() == .locked)
        #expect(try String(contentsOf: store.url, encoding: .utf8) == "{ broken")
    }
}

/// Mutating methods can't be called inside `#require`
private func unwrap<T>(_ value: T?) throws -> T { try #require(value) }
