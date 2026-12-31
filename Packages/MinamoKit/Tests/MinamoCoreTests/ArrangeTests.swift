import Foundation
import Testing
@testable import MinamoCore

struct ArrangeTests {
    private let red = SourceKind.color(ColorSettings(red: 1, green: 0, blue: 0))

    /// Stacked in the same order as on screen: header, video inputs, outputs, parameters
    private func shape(_ node: Node) -> NodeShape {
        var inputs: [InputSocket.Port: Double] = [:]
        let count = node.hasImageInput ? node.inputs.count + 1 : 0
        for index in 0..<count { inputs[.image(index)] = Double(40 + index * 24) }
        var ports: [InputSocket.Port] = node.hasSwitch ? [.toggle] : []
        ports += node.effects.indices.map { .effect($0) }
        if node.isEffect { ports += [.image(1)] + ["a", "b", "c", "d", "e", "f"].map { .value($0) } }
        for (row, port) in ports.enumerated() { inputs[port] = Double(64 + (count + row) * 24) }
        return NodeShape(height: Double(58 + (count + ports.count) * 24), outputs: Dictionary(uniqueKeysWithValues: node.outputs.map { ($0, Double(40 + count * 24)) }), inputs: inputs)
    }

    /// Arranges the nodes, and checks that they don't overlap, flow from left to right, and keep their links
    private func arranged(_ document: Document, line: Int = #line) -> Graph {
        let before = document.currentScene.graph
        var graph = before
        graph.arrange(shape: shape)
        #expect(graph.links == before.links, "line \(line)")
        #expect(graph.nodes.map(\.id) == before.nodes.map(\.id), "line \(line)")
        for link in graph.links { #expect(graph[link.from]!.x < graph[link.to.node]!.x, "line \(line)") }
        for (index, node) in graph.nodes.enumerated() {
            for other in graph.nodes[(index + 1)...] where node.x == other.x {
                let (upper, lower) = node.y < other.y ? (node, other) : (other, node)
                #expect(upper.y + shape(upper).height <= lower.y, "line \(line)")
            }
        }
        var again = graph
        again.arrange(shape: shape)
        #expect(again == graph, "line \(line)")
        return graph
    }

    /// The difference in height between the two ends of a link
    private func slope(_ graph: Graph, _ from: UUID, to socket: InputSocket) -> Double {
        let start = graph[from]!, end = graph[socket.node]!
        return start.y + shape(start).outputs[socket.signal]! - end.y - shape(end).inputs[socket.port]!
    }

    @Test func videoLinksInOneRowBecomeStraight() {
        var document = Document()
        // Connect filters and values to the sources behind too, so that the branches push each other
        var chains: [[UUID]] = []
        for name in ["c", "b", "a"] {
            let source = document.addSource(name: name, kind: red)
            let first = document.addFilter("1.metal", after: source.id), second = document.addFilter("2.metal", after: first.id)
            for parameter in ["a", "c", "e"] { document.addValue(1, to: InputSocket(node: first.effect, parameter: parameter)) }
            chains.append([source.id, first.id, second.id])
        }
        let graph = arranged(document)
        for chain in chains {
            for (from, to) in zip(chain, chain.dropFirst()) {
                #expect(slope(graph, from, to: InputSocket(node: to, index: 0)) == 0)
                // Goes down toward the right
                #expect(graph[from]!.y + shape(graph[from]!).outputs[.image]! < graph[to]!.y + shape(graph[to]!).outputs[.image]!)
            }
        }
        // The frontmost source runs straight all the way to the final output
        let output = graph.output!, merge = output.mainInput!
        #expect(slope(graph, chains[2][2], to: InputSocket(node: merge, index: 0)) == 0)
        #expect(slope(graph, merge, to: InputSocket(node: output.id, index: 0)) == 0)
    }

    @Test func nodesFollowTheOrderOfInputs() {
        var document = Document()
        let c = document.addSource(name: "c", kind: red).id, b = document.addSource(name: "b", kind: red).id
        let a = document.addSource(name: "a", kind: red).id
        var graph = arranged(document)
        #expect(graph[a]!.y < graph[b]!.y && graph[b]!.y < graph[c]!.y)

        let filter = document.addFilter("1.metal", after: a)
        let late = document.addValue(1, to: InputSocket(node: filter.effect, parameter: "e"))
        let early = document.addValue(1, to: InputSocket(node: filter.effect, parameter: "b"))
        graph = arranged(document)
        // Parameter inputs are below the video inputs
        #expect(graph[a]!.y < graph[early.id]!.y && graph[early.id]!.y < graph[late.id]!.y)
    }

    @Test func unconnectedNodesGoToTheBottom() {
        var document = Document()
        let a = document.addSource(name: "a", kind: red).id
        document.addFilter("1.metal", after: a)
        let used = document.currentScene.graph.nodes.map(\.id)
        document.addFilter("detached.metal")
        document.addValue(1)
        let graph = arranged(document)
        let bottom = used.map { graph[$0]!.y + shape(graph[$0]!).height }.max()!
        let rest = graph.nodes.filter { !used.contains($0.id) }
        #expect(rest.count == 3 && rest.allSatisfy { $0.y > bottom })
    }

    @Test func nodesWithSeveralConnectionsDoNotOverlap() {
        var document = Document()
        let b = document.addSource(name: "b", kind: red).id, a = document.addSource(name: "a", kind: red).id
        let near = document.addFilter("1.metal", after: a), far = document.addFilter("2.metal", after: near.id)
        let value = document.addValue(1, to: InputSocket(node: near.effect, parameter: "a"))
        let detached = document.addFilter("detached.metal")
        document.updateGraph { graph in
            graph.connect(a, to: InputSocket(node: far.effect, index: 1))
            graph.connect(b, to: InputSocket(node: near.effect, index: 1))
            graph.connect(value.id, to: InputSocket(node: far.effect, parameter: "f"))
            // Connect the same node to the one that doesn't lead to the output as well
            graph.connect(b, to: InputSocket(node: detached.id, index: 0))
            graph.connect(value.id, to: InputSocket(node: detached.effect, parameter: "a"))
        }
        _ = arranged(document)
    }
}
