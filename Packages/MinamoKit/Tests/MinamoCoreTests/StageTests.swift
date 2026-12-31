import Foundation
import Testing
@testable import MinamoCore

/// フィルターのノードに積んだエフェクト
struct StageTests {
    private var document: Document
    private let item: UUID
    private let first: Node
    private let second: Node

    /// ソース → a → b → レイヤー合成
    init() {
        var document = Document()
        item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0))).id
        first = document.addFilter("a.metal", after: item)
        second = document.addFilter("b.metal", after: first.id)
        self.document = document
    }

    private var graph: Graph { document.currentScene.graph }

    private func files(_ node: UUID) -> [String] { graph[node]?.stages.compactMap { document.filter($0.filterID)?.file } ?? [] }

    private func expectReadable(line: Int = #line) throws {
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document, "\(line)行目")
    }

    @Test mutating func 重ねると一つになり前後の線と設定への線が残る() throws {
        let merge = graph.output!.mainInput!
        let a = first.id, b = second.id
        let value = document.addValue(0.3, to: InputSocket(node: a, stage: first.stages[0].id, parameter: "x")).id
        document.updateGraph { $0.stack(a, onto: b, at: 0) }
        #expect(files(b) == ["a.metal", "b.metal"] && graph[a] == nil)
        #expect(graph[b]?.inputs == [item] && graph[merge]?.inputs == [b])
        #expect(graph.stage(first.stages[0].id)?.valueInputs == ["x": value])
        #expect(graph.usedNodes.contains(value))
        try expectReadable()
    }

    @Test mutating func 重ねたときのスイッチは積む先に従い周期が違えばオフにする() {
        let a = first.id, b = second.id, stage = first.stages[0].id
        let cycle = document.addSwitchCycle(to: InputSocket(switchOf: a)).id
        var same = graph
        same.connect(cycle, to: InputSocket(switchOf: b))
        same.stack(a, onto: b, at: 1)
        #expect(same[b]?.switchInput == cycle && same.stage(stage)?.isSwitchedOn == true)

        var lost = graph
        lost.stack(a, onto: b, at: 1)
        #expect(lost[b]?.switchInput == nil && lost.stage(stage)?.isSwitchedOn == false)
        #expect(lost.stage(second.stages[0].id)?.isSwitchedOn == true)
    }

    @Test mutating func フィルターのほかには重ねられない() {
        let a = first.id
        var copy = graph
        for (id, target, index) in [(a, a, 0), (item, a, 0), (a, item, 0), (a, graph.output!.id, 0), (a, second.id, 5)] {
            let isStacked = copy.stack(id, onto: target, at: index)
            #expect(!isStacked)
        }
        #expect(copy == graph)
    }

    @Test mutating func 重ねて輪になる入力は外れる() {
        let a = first.id, b = second.id, stage = second.stages[0].id, item = item
        document.updateGraph { graph in
            graph.connect(a, to: InputSocket(node: b, stage: stage, input: 0))
            graph.connect(item, to: InputSocket(node: b, stage: stage, input: 1))
            graph.stack(b, onto: a, at: 1)
        }
        #expect(graph.stage(stage)?.inputs == [nil, item])
        #expect(!graph.isUsed(a, by: item))
    }

    @Test mutating func 順を入れ替える() {
        let a = first.id, b = second.id
        document.updateGraph { $0.stack(b, onto: a, at: 1) }
        document.addStage("c.metal", to: a)
        let ids = graph[a]!.stages.map(\.id)
        func moved(_ from: Int, _ to: Int) -> [Int] {
            var copy = graph
            copy.moveStage(ids[from], in: a, to: to)
            return copy[a]!.stages.map { ids.firstIndex(of: $0.id)! }
        }
        #expect(moved(0, 3) == [1, 2, 0] && moved(2, 0) == [2, 0, 1] && moved(0, 2) == [1, 0, 2])
        #expect(moved(1, 1) == [0, 1, 2] && moved(1, 2) == [0, 1, 2] && moved(1, 9) == [0, 1, 2])
    }

    @Test mutating func 分けると同じスイッチの別のノードになり線はつながったまま() throws {
        let a = first.id, merge = graph.output!.mainInput!, b = second.id
        document.updateGraph { $0.stack(b, onto: a, at: 1) }
        let cycle = document.addSwitchCycle(to: InputSocket(switchOf: a)).id
        let before = graph

        let last = before[a]!.stages[1].id
        var copy = before
        let split = copy.split(last, x: 5, y: 6)
        let after = try #require(split)
        #expect(copy[after]?.inputs == [a] && copy[merge]?.inputs == [after] && copy[after]?.switchInput == cycle)
        #expect(copy[after]?.x == 5 && copy[after]?.stages.map(\.id) == [last] && copy[a]?.stages.count == 1)
        // 戻すと元どおり
        copy.stack(after, onto: a, at: 1)
        #expect(copy == before)

        copy = before
        let front = copy.split(before[a]!.stages[0].id, x: 0, y: 0)
        let ahead = try #require(front)
        #expect(copy[ahead]?.inputs == [item] && copy[a]?.inputs == [ahead] && copy[merge]?.inputs == [a])
        let alone = copy.split(copy[a]!.stages[0].id, x: 0, y: 0)
        #expect(alone == nil)
    }

    @Test mutating func 消すと使わない設定も消え最後の一つならノードごと消える() {
        let a = first.id, extra = document.addStage("c.metal", to: a)!
        document.removeStage(first.stages[0].id, from: a)
        #expect(files(a) == ["c.metal"] && document.filters.count == 2)
        document.removeStage(extra.id, from: a)
        #expect(graph[a] == nil && graph[second.id]?.inputs == [item] && document.filters.count == 1)
    }

    @Test mutating func 積んだまま複製もコピーもシーンの複製もできる() throws {
        let a = first.id
        document.addStage("c.metal", to: a)
        let shared = document.duplicateNodes([a], linked: true).first!
        #expect(files(shared) == ["a.metal", "c.metal"] && document.filters.count == 3)
        #expect(document.users(ofFilter: first.stages[0].filterID) == 2)
        document.makeFilterIndependent(graph[shared]!.stages[0].id)
        #expect(document.users(ofFilter: first.stages[0].filterID) == 1 && files(shared) == ["a.metal", "c.metal"])

        document.duplicateNodes([a], linked: false)
        document.duplicateScene(document.currentSceneID)
        let ids = document.scenes.flatMap(\.graph.nodes).flatMap(\.stages).map(\.id)
        #expect(Set(ids).count == ids.count)
        try expectReadable()
    }

    @Test mutating func 設定がなくなったエフェクトだけが消える() {
        let a = first.id
        document.addStage("c.metal", to: a)
        let missing = first.stages[0].filterID
        document.filters.removeAll { $0.id == missing }
        document.repair()
        #expect(files(a) == ["c.metal"])
        document.filters.removeAll { $0.file == "c.metal" }
        document.repair()
        #expect(graph[a] == nil)
    }

    @Test func フィルターが一つだけだった版の設定を読める() throws {
        let source = UUID(), node = UUID(), value = UUID(), filter = UUID(), output = UUID(), scene = UUID()
        let json = """
            {"version": 1, "currentSceneID": "\(scene)", "sources": [{"id": "\(source)", "name": "A", "kind": {"color": {"_0":
                {"red": 1, "green": 0, "blue": 0, "alpha": 1, "width": 10, "height": 10}}}}],
             "filters": [{"id": "\(filter)", "file": "mask.metal", "values": {"x": 0.5}}],
             "scenes": [{"id": "\(scene)", "name": "S", "graph": {"nodes": [
                {"id": "\(source)", "kind": {"source": {"_0": {"id": "\(source)", "sourceID": "\(source)", "isVisible": true, "isLocked": false,
                    "placement": {"x": 0, "y": 0, "scaleX": 1, "scaleY": 1}}}}, "x": 0, "y": 0, "isMuted": false, "inputs": []},
                {"id": "\(value)", "kind": {"value": {"_0": 0.7}}, "x": 0, "y": 0, "isMuted": false, "inputs": []},
                {"id": "\(node)", "kind": {"filter": {"_0": "\(filter)"}}, "name": "N", "x": 1, "y": 2, "isMuted": true, "isEffectOnly": true,
                 "inputs": ["\(source)", null, "\(source)"], "parameterLinks": {"x": "\(value)"}},
                {"id": "\(output)", "kind": {"output": {}}, "x": 0, "y": 0, "isMuted": false, "inputs": ["\(node)"]}]}}]}
            """
        var document = try JSONDecoder().decode(Document.self, from: Data(json.utf8))
        document.repair()
        let read = try #require(document.currentScene.graph[node]), stage = try #require(read.stages.first)
        #expect(read.name == "N" && !read.isSwitchedOn && read.inputs == [source] && read.stages.count == 1)
        #expect(stage.filterID == filter && stage.isSwitchedOn && stage.isExpanded && !stage.overlaysOriginal)
        #expect(stage.inputs == [nil, source] && stage.valueInputs == ["x": value])
        #expect(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document)) == document)
    }
}
