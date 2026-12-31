import Foundation
import Testing
@testable import MinamoCore

struct ArrangeTests {
    private let red = SourceKind.color(ColorSettings(red: 1, green: 0, blue: 0))

    /// 画面と同じく、見出し・映像の入口・出口・設定の順に積む
    private func shape(_ node: Node) -> NodeShape {
        let parameters = !node.isFilter ? [] : ["a", "b", "c", "d", "e", "f"]
        var inputs: [InputSocket.Port: Double] = [:]
        let count = node.hasImageInput ? node.inputs.count + 1 : 0
        for index in 0..<count { inputs[.image(index)] = Double(40 + index * 24) }
        if node.isFilter { inputs[.toggle] = Double(64 + count * 24) }
        for (row, name) in parameters.enumerated() { inputs[.value(stage: node.stages[0].id, name)] = Double(64 + (count + row) * 24) }
        return NodeShape(height: Double(58 + (count + parameters.count) * 24), output: Double(40 + count * 24), inputs: inputs)
    }

    /// 整列して、重ならないこと・左から右へ流れること・つなぎ方が変わらないことを確かめる
    private func arranged(_ document: Document, line: Int = #line) -> Graph {
        let before = document.currentScene.graph
        var graph = before
        graph.arrange(shape: shape)
        #expect(graph.links == before.links, "\(line)行目")
        #expect(graph.nodes.map(\.id) == before.nodes.map(\.id), "\(line)行目")
        for link in graph.links { #expect(graph[link.from]!.x < graph[link.to.node]!.x, "\(line)行目") }
        for (index, node) in graph.nodes.enumerated() {
            for other in graph.nodes[(index + 1)...] where node.x == other.x {
                let (upper, lower) = node.y < other.y ? (node, other) : (other, node)
                #expect(upper.y + shape(upper).height <= lower.y, "\(line)行目")
            }
        }
        var again = graph
        again.arrange(shape: shape)
        #expect(again == graph, "\(line)行目")
        return graph
    }

    /// 線の両端の高さの差
    private func slope(_ graph: Graph, _ from: UUID, to socket: InputSocket) -> Double {
        let start = graph[from]!, end = graph[socket.node]!
        return start.y + shape(start).output - end.y - shape(end).inputs[socket.port]!
    }

    @Test func 一列につないだ映像の線はまっすぐになる() {
        var document = Document()
        // 後ろのソースにもフィルターと値をつなぎ、枝どうしが押し合うようにする
        var chains: [[UUID]] = []
        for name in ["c", "b", "a"] {
            let source = document.addSource(name: name, kind: red)
            let first = document.addFilter("1.metal", after: source.id), second = document.addFilter("2.metal", after: first.id)
            for parameter in ["a", "c", "e"] { document.addValue(1, to: InputSocket(node: first.id, stage: first.stages[0].id, parameter: parameter)) }
            chains.append([source.id, first.id, second.id])
        }
        let graph = arranged(document)
        for chain in chains {
            for (from, to) in zip(chain, chain.dropFirst()) {
                #expect(slope(graph, from, to: InputSocket(node: to, index: 0)) == 0)
                // 右へ進むほど下がる
                #expect(graph[from]!.y + shape(graph[from]!).output < graph[to]!.y + shape(graph[to]!).output)
            }
        }
        // いちばん手前のソースは、最終出力まで通してまっすぐになる
        let output = graph.output!, merge = output.mainInput!
        #expect(slope(graph, chains[2][2], to: InputSocket(node: merge, index: 0)) == 0)
        #expect(slope(graph, merge, to: InputSocket(node: output.id, index: 0)) == 0)
    }

    @Test func 入口の順に上から並ぶ() {
        var document = Document()
        let c = document.addSource(name: "c", kind: red).id, b = document.addSource(name: "b", kind: red).id
        let a = document.addSource(name: "a", kind: red).id
        var graph = arranged(document)
        #expect(graph[a]!.y < graph[b]!.y && graph[b]!.y < graph[c]!.y)

        let filter = document.addFilter("1.metal", after: a)
        let late = document.addValue(1, to: InputSocket(node: filter.id, stage: filter.stages[0].id, parameter: "e"))
        let early = document.addValue(1, to: InputSocket(node: filter.id, stage: filter.stages[0].id, parameter: "b"))
        graph = arranged(document)
        // 設定の入口は、映像の入口より下にある
        #expect(graph[a]!.y < graph[early.id]!.y && graph[early.id]!.y < graph[late.id]!.y)
    }

    @Test func つながっていないノードは下にまとまる() {
        var document = Document()
        let a = document.addSource(name: "a", kind: red).id
        document.addFilter("1.metal", after: a)
        let used = document.currentScene.graph.nodes.map(\.id)
        document.addFilter("detached.metal")
        document.addValue(1)
        let graph = arranged(document)
        let bottom = used.map { graph[$0]!.y + shape(graph[$0]!).height }.max()!
        let rest = graph.nodes.filter { !used.contains($0.id) }
        #expect(rest.count == 2 && rest.allSatisfy { $0.y > bottom })
    }

    @Test func いくつもの入口につながるノードがあっても重ならない() {
        var document = Document()
        let b = document.addSource(name: "b", kind: red).id, a = document.addSource(name: "a", kind: red).id
        let near = document.addFilter("1.metal", after: a), far = document.addFilter("2.metal", after: near.id)
        let value = document.addValue(1, to: InputSocket(node: near.id, stage: near.stages[0].id, parameter: "a"))
        let detached = document.addFilter("detached.metal")
        document.updateGraph { graph in
            graph.connect(a, to: InputSocket(node: far.id, stage: far.stages[0].id, input: 0))
            graph.connect(b, to: InputSocket(node: near.id, stage: near.stages[0].id, input: 0))
            graph.connect(value.id, to: InputSocket(node: far.id, stage: far.stages[0].id, parameter: "f"))
            // 出力につながらないほうにも、同じものをつなぐ
            graph.connect(b, to: InputSocket(node: detached.id, index: 0))
            graph.connect(value.id, to: InputSocket(node: detached.id, stage: detached.stages[0].id, parameter: "a"))
        }
        _ = arranged(document)
    }
}
