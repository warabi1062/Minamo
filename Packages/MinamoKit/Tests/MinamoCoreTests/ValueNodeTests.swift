import Foundation
import Testing
@testable import MinamoCore

struct ValueNodeTests {
    private let red = SourceKind.color(ColorSettings(red: 1, green: 0, blue: 0))

    /// ソース → フィルター → レイヤー合成 に、`strength` へ「値」をつないだシーン
    private func document() -> (Document, item: UUID, filter: AppliedFilter, value: UUID) {
        var document = Document()
        let item = document.addSource(name: "A", kind: red).id
        let filter = document.addFilter("a.metal", after: item)
        document.updateFilter(filter.filterID) { $0.values["strength"] = 0.1 }
        let value = document.addValue(0.8, to: InputSocket(node: filter.effect, parameter: "strength")).id
        return (document, item, filter, value)
    }

    private func strength(_ document: Document, _ node: UUID) -> Double? {
        let graph = document.currentScene.graph
        return graph[node]?.effect.flatMap { effect in document.filter(effect.filterID).map { graph.values(of: $0, at: effect) } }?["strength"]
    }

    private func expectRefused(_ connected: Bool) { #expect(!connected) }

    @Test func つなぐと値が優先され外すと元に戻る() {
        var (document, _, filter, value) = document()
        #expect(strength(document, filter.effect) == 0.8)
        document.updateValue(value, to: 0.3)
        #expect(strength(document, filter.effect) == 0.3)
        #expect(document.currentScene.graph.usedNodes.contains(value))
        document.updateGraph { $0.disconnect(InputSocket(node: filter.effect, parameter: "strength")) }
        #expect(strength(document, filter.effect) == 0.1)
    }

    @Test func 映像と値は互いにつなげない() {
        var (document, item, filter, value) = document()
        let before = document
        document.updateGraph { graph in
            expectRefused(graph.connect(value, to: InputSocket(node: filter.id, index: 0)))
            expectRefused(graph.connect(value, to: InputSocket(node: filter.id, effect: 0)))
            expectRefused(graph.connect(item, to: InputSocket(node: filter.id, effect: 0)))
            expectRefused(graph.connect(value, to: InputSocket(node: graph.output!.id, index: 0)))
            expectRefused(graph.connect(item, to: InputSocket(node: filter.effect, parameter: "strength")))
            expectRefused(graph.connect(item, to: InputSocket(node: value, index: 0)))
            for link in graph.links { expectRefused(graph.insert(existing: value, into: link)) }
        }
        #expect(document == before)
    }

    @Test func 線をつなぎ替えられる() {
        var (document, _, filter, value) = document()
        document.updateGraph {
            $0.moveLink(from: value, at: InputSocket(node: filter.effect, parameter: "strength"), to: InputSocket(node: filter.effect, parameter: "blur"))
        }
        #expect(document.currentScene.graph[filter.effect]?.effect?.valueInputs == ["blur": value])
    }

    @Test func 値を消すか外すと線だけがなくなる() {
        let (document, item, filter, value) = document()
        var removed = document, detached = document, disconnected = document
        removed.removeNodes([value])
        detached.updateGraph { $0.detach([value]) }
        disconnected.updateGraph { $0.disconnectAll(from: value) }
        for result in [removed, detached, disconnected] {
            #expect(result.currentScene.graph[filter.effect]?.effect?.valueInputs == [:])
            #expect(result.currentScene.graph[filter.id]?.inputs == [item])
        }
        #expect(removed.currentScene.graph[value] == nil && detached.currentScene.graph[value] != nil)
    }

    @Test func フィルターを消しても値は残る() {
        var (document, _, filter, value) = document()
        document.removeNodes([filter.effect])
        #expect(document.currentScene.graph[filter.id]?.effects == [])
        #expect(document.currentScene.graph[value]?.value == 0.8)
        #expect(!document.currentScene.graph.links.contains { $0.from == value })
    }

    @Test func 保存して読み直せて前の版の設定も読める() throws {
        let (document, _, filter, value) = document()
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)
    }

    @Test func 読み込むと参照切れの値の線は外れる() {
        var (document, item, filter, _) = document()
        document.updateGraph { $0.updateEffect(filter.effect) { $0.valueInputs = ["strength": UUID(), "blur": item] } }
        document.repair()
        #expect(document.currentScene.graph[filter.effect]?.effect?.valueInputs == [:])
    }

    @Test func 複製しても貼っても見た目は変わらない() throws {
        var (document, item, filter, value) = document()
        // 値から切り離し、数を引き継ぐ
        let clone = document.duplicateNodes([filter.effect], linked: false).first!
        #expect(document.currentScene.graph[clone]?.effect?.valueInputs == [:] && strength(document, clone) == 0.8)
        // 設定を共有した複製は、同じ値につないだままにする
        document.duplicateNodes([filter.effect], linked: true)
        #expect(document.currentScene.graph.links.count { $0.from == value } == 2)
        // 値も一緒に選んだときは、複製した値につなぐ
        let copies = document.duplicateNodes([filter.effect, value], linked: false)
        let copied = try #require(document.currentScene.graph.nodes.first { copies.contains($0.id) && $0.value != nil })
        #expect(document.currentScene.graph.nodes.compactMap(\.effect).contains { $0.valueInputs == ["strength": copied.id] })

        // 別のシーンでは、値を連れてこなくても数を引き継ぐ
        let clip = try #require(document.clip([item, filter.id, filter.effect]))
        document.addScene()
        document.paste(clip, offset: (0, 0))
        let pasted = try #require(document.currentScene.graph.nodes.first { $0.isEffect })
        #expect(pasted.effect?.valueInputs == [:] && strength(document, pasted.id) == 0.8)
    }

    @Test func 名前はノードごとに付き空にすると消える() throws {
        var (document, item, filter, value) = document()
        document.renameNode(value, to: " 影の強さ ")
        document.renameNode(filter.id, to: "文字の影")
        document.renameNode(item, to: "ソース")
        document.renameNode(document.currentScene.graph.output!.id, to: "出力")
        #expect(document.currentScene.graph.nodes.compactMap(\.name).sorted() == ["影の強さ", "文字の影"].sorted())
        #expect(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document)) == document)

        // 複製は名前を引き継ぎ、設定を共有していても、名前は別々に変えられる
        let copies = document.duplicateNodes([filter.id], linked: true)
        let copy = try #require(copies.first)
        #expect(document.currentScene.graph[copy]?.name == "文字の影")
        document.renameNode(copy, to: "  ")
        #expect(document.currentScene.graph[copy]?.name == nil)
        #expect(document.currentScene.graph[filter.id]?.name == "文字の影")
    }

    @Test func シーンの複製と整列でも線は残る() throws {
        var (document, _, _, _) = document()
        document.duplicateScene(document.currentSceneID)
        document.updateGraph { $0.arrange { _ in NodeShape(height: 100, outputs: [:], inputs: [:]) } }
        let graph = document.currentScene.graph
        let value = try #require(graph.nodes.first { $0.value != nil }), filter = try #require(graph.nodes.first { $0.isEffect })
        #expect(filter.effect?.valueInputs == ["strength": value.id])
        #expect(value.x < filter.x)
        #expect(Set(graph.nodes.map { "\($0.x),\($0.y)" }).count == graph.nodes.count)
    }
}
