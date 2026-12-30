import Foundation
import Testing
@testable import MinamoCore

struct GraphTests {
    private let red = SourceKind.color(ColorSettings(red: 1, green: 0, blue: 0))

    /// 手前から a, b, c の順に置いたシーン
    private func document() -> (Document, a: UUID, b: UUID, c: UUID) {
        var document = Document()
        let c = document.addSource(name: "c", kind: red).id
        let b = document.addSource(name: "b", kind: red).id
        let a = document.addSource(name: "a", kind: red).id
        return (document, a, b, c)
    }

    private func socket(_ id: UUID, _ index: Int = 0) -> InputSocket { InputSocket(node: id, index: index) }
    private func order(_ document: Document) -> [UUID] { document.currentScene.items.map(\.id) }

    /// `#expect` の中では mutating メソッドを呼べないため
    private func expectRefused(_ connected: Bool) { #expect(!connected) }

    @Test func 輪になるつなぎ方はできない() {
        var (document, a, _, _) = document()
        let first = document.addFilter("1.metal", after: a), second = document.addFilter("2.metal", after: first.id)
        let before = document
        document.updateGraph { graph in
            expectRefused(graph.moveLink(from: second.id, at: nil, to: socket(first.id)))
            expectRefused(graph.moveLink(from: first.id, at: nil, to: socket(first.id)))
            expectRefused(graph.moveLink(from: first.id, at: nil, to: socket(a)))
            expectRefused(graph.moveLink(from: graph.output!.id, at: nil, to: socket(first.id)))
        }
        #expect(document == before)
    }

    @Test func 重なりの順番を動かせる() {
        var (document, a, b, c) = document()
        let merge = document.currentScene.graph.output!.mainInput!
        #expect(order(document) == [a, b, c])
        document.updateGraph { $0.moveInput(of: merge, from: 2, to: 0) }
        #expect(order(document) == [c, a, b])
        document.updateGraph { $0.moveInput(of: merge, from: 0, to: 2) }
        #expect(order(document) == [a, b, c])
        document.updateGraph { $0.moveInput(of: merge, from: 0, to: 3) }
        #expect(order(document) == [a, b, c])
    }

    @Test func 場所とつなぎ先を決めてソースを足せる() {
        var (document, a, b, c) = document()
        let merge = document.currentScene.graph.output!.mainInput!
        let back = document.addSource(name: "d", kind: red, at: CGPoint(x: -500, y: 90), to: socket(merge, 3)).id
        #expect(order(document) == [a, b, c, back])
        #expect(document.currentScene.graph[back].map { [$0.x, $0.y] } == [-500, 90])
        let front = document.addSource(name: "e", kind: red, at: CGPoint(x: 10, y: 20)).id
        #expect(order(document) == [front, a, b, c, back])
    }

    @Test func 線を同じレイヤー合成の中で動かすと順番が変わる() {
        var (document, a, b, c) = document()
        let merge = document.currentScene.graph.output!.mainInput!
        document.updateGraph { $0.moveLink(from: a, at: socket(merge, 0), to: socket(merge, 3)) }
        #expect(order(document) == [b, c, a])
        document.updateGraph { $0.moveLink(from: a, at: socket(merge, 2), to: socket(merge, 0)) }
        #expect(order(document) == [a, b, c])
        document.updateGraph { $0.moveLink(from: a, at: socket(merge, 0), to: nil) }
        #expect(document.currentScene.graph.links.count == 3)
        #expect(!document.currentScene.graph.usedNodes.contains(a))
        #expect(order(document) == [b, c, a])
    }

    @Test func 途中のノードを消すと前後がつながる() {
        var (document, a, b, c) = document()
        let filter = document.addFilter("1.metal", after: a)
        let last = document.addFilter("2.metal", after: document.currentScene.graph.output!.id)
        document.removeNodes([filter.id, last.id])
        #expect(order(document) == [a, b, c])
        #expect(document.currentScene.graph.usedNodes.count == 5)
        #expect(document.filters.isEmpty)
        document.removeNodes([document.currentScene.graph.output!.id])
        #expect(document.currentScene.graph.output != nil)
    }

    @Test func ノードを線から外すと前後がつながる() {
        var document = Document()
        let item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0)))
        let first = document.addFilter("a.metal", after: item.id).id
        let second = document.addFilter("b.metal", after: first).id
        let last = document.addFilter("c.metal", after: second).id
        document.updateGraph { $0.detach([first, second]) }
        let graph = document.currentScene.graph
        #expect(graph[last]?.inputs == [item.id])
        #expect(graph[first]?.mainInput == nil)
        #expect(graph[second]?.inputs == [first])
        #expect(!graph.usedNodes.contains(second))
    }

    @Test func レイヤー合成を線から外しても映像は残る() throws {
        var document = Document()
        let a = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0))).id
        let b = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0))).id
        let merge = try #require(document.currentScene.graph.output?.mainInput)
        document.updateGraph { $0.detach([b]) }
        #expect(document.currentScene.graph[merge]?.inputs == [a])
        document.updateGraph { $0.detach([merge]) }
        #expect(document.currentScene.graph.output?.inputs == [a])
        #expect(document.currentScene.graph[merge]?.inputs == [])
    }

    @Test func 出口の線をすべて外せる() throws {
        var document = Document()
        let a = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0))).id
        let filter = document.addFilter("a.metal").id
        let merge = try #require(document.currentScene.graph.output?.mainInput)
        document.updateGraph {
            $0.connect(a, to: InputSocket(node: filter, index: 0))
            $0.disconnectAll(from: a)
        }
        #expect(document.currentScene.graph[merge]?.inputs == [])
        #expect(document.currentScene.graph[filter]?.inputs == [nil])
    }

    @Test func 線の途中に挟める() {
        var (document, a, _, _) = document()
        let filter = document.addFilter("1.metal")
        let link = document.currentScene.graph.links.first { $0.from == a }!
        document.updateGraph { let inserted = $0.insert(existing: filter.id, into: link); #expect(inserted) }
        #expect(document.currentScene.graph[filter.id]?.inputs == [a])
        #expect(document.currentScene.graph.links.contains(NodeLink(from: filter.id, to: link.to)))
        #expect(document.currentScene.graph.links.count == 5)
    }

    @Test func 出力の直前に挟んだフィルターは順につながる() {
        var (document, _, _, _) = document()
        let output = document.currentScene.graph.output!.id
        let first = document.addFilter("1.metal", after: output), second = document.addFilter("2.metal", after: output)
        #expect(document.currentScene.graph.output?.inputs == [second.id])
        #expect(document.currentScene.graph[second.id]?.inputs == [first.id])
    }

    @Test func シーンを複製するとつなぎ方は別でフィルターの設定は共有() throws {
        var (document, a, _, _) = document()
        let filter = document.addFilter("1.metal", after: a)
        document.duplicateScene(document.currentSceneID)
        #expect(document.filters.count == 1)
        #expect(document.users(ofFilter: filter.filterID!) == 2)
        #expect(document.currentScene.graph.usedNodes.count == 6)
        #expect(document.currentScene.graph.usedNodes.isDisjoint(with: document.scenes[0].graph.usedNodes))
        #expect(document.currentScene.graph.nodes.allSatisfy { $0.item == nil || $0.item?.id == $0.id })
    }

    @Test func 整列すると重ならず左から右へ流れる() {
        var (document, a, _, _) = document()
        document.addFilter("1.metal", after: a)
        document.addFilter("detached.metal")
        document.updateGraph { $0.arrange { _ in 100 } }
        let graph = document.currentScene.graph
        for link in graph.links { #expect(graph[link.from]!.x < graph[link.to.node]!.x) }
        for (index, node) in graph.nodes.enumerated() {
            for other in graph.nodes[(index + 1)...] { #expect(node.x != other.x || abs(node.y - other.y) >= 100) }
        }
    }

    @Test func 壊れたつなぎ方を直して読み込む() {
        var (document, a, b, _) = document()
        let filter = document.addFilter("1.metal", after: a)
        document.updateGraph { graph in
            graph.update(filter.id) { $0.inputs = [filter.id] }
            graph.update(graph.output!.mainInput!) { $0.inputs.append(UUID()) }
        }
        let lost = document.currentScene.graph[b]!.item!.sourceID
        document.sources.removeAll { $0.id == lost }
        document.repair()
        let graph = document.currentScene.graph
        #expect(graph[b] == nil)
        #expect(graph[filter.id]?.mainInput == nil)
        #expect(graph.links.count == 3)
    }
}
