import Foundation
import Testing
@testable import MinamoCore

/// エフェクトのノードと、それをかける「エフェクト合成」
struct EffectTests {
    private var document: Document
    private let item: UUID
    private let first: AppliedFilter
    private let second: AppliedFilter

    /// ソース → a の「エフェクト合成」 → b の「エフェクト合成」 → レイヤー合成
    init() {
        var document = Document()
        item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0))).id
        first = document.addFilter("a.metal", after: item)
        second = document.addFilter("b.metal", after: first.id)
        self.document = document
    }

    private var graph: Graph { document.currentScene.graph }

    private func files(_ node: UUID) -> [String] { graph[node]?.effects.compactMap { graph[$0]?.effect }.compactMap { document.filter($0.filterID)?.file } ?? [] }

    private func expectReadable(line: Int = #line) throws {
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document, "\(line)行目")
    }

    @Test mutating func かけると隣のエフェクト合成に加わる() throws {
        let merge = graph.output!.mainInput!
        // ソースのすぐ後なら先頭に、「エフェクト合成」の後なら最後に、エフェクトの後ならそのすぐ後に入る
        document.applyFilter("front.metal", after: item)
        document.applyFilter("last.metal", after: first.id)
        document.applyFilter("next.metal", after: first.effect)
        #expect(files(first.id) == ["front.metal", "a.metal", "next.metal", "last.metal"])
        #expect(files(second.id) == ["b.metal"])
        #expect(graph[second.id]?.inputs == [first.id] && graph[merge]?.inputs == [second.id])

        // 隣が「エフェクト合成」でなければ、新しく作る
        let whole = document.applyFilter("whole.metal", after: graph.output!.id)
        #expect(graph[whole.stack]?.inputs == [merge] && graph.output?.inputs == [whole.stack])
        let again = document.applyFilter("again.metal", after: graph.output!.id)
        #expect(again.stack == whole.stack && files(whole.stack) == ["whole.metal", "again.metal"])
        try expectReadable()
    }

    @Test mutating func ときどきかかるエフェクト合成には選んだときだけ加わる() {
        let whole = document.applyFilter("whole.metal", after: graph.output!.id).stack
        document.addSwitchCycle(to: InputSocket(switchOf: whole))
        document.addSwitchCycle(to: InputSocket(switchOf: first.id))
        #expect(document.applyFilter("c.metal", after: graph.output!.id).stack != whole)
        #expect(document.applyFilter("d.metal", after: item).stack != first.id)
        #expect(document.applyFilter("e.metal", after: whole).stack == whole)
    }

    @Test mutating func つないでいないエフェクトの後なら最終出力の前にかける() {
        let effect = document.addEffect("c.metal").id
        let new = document.applyFilter("d.metal", after: effect)
        #expect(graph.output?.inputs == [new.stack])
    }

    @Test mutating func 順を入れ替えられ線でも動かせる() {
        let stack = first.id
        for file in ["b", "c"] { document.applyFilter(file, after: stack) }
        document.updateGraph { $0.moveInput(of: stack, from: 0, to: 2) }
        #expect(files(stack) == ["b", "c", "a.metal"])
        let last = graph[stack]!.effects[2], front = graph[stack]!.effects[0]
        document.updateGraph { $0.moveLink(from: last, at: InputSocket(node: stack, effect: 2), to: InputSocket(node: stack, effect: 0)) }
        #expect(files(stack) == ["a.metal", "b", "c"])
        document.updateGraph { $0.moveLink(from: front, at: InputSocket(node: stack, effect: 1), to: InputSocket(node: stack, effect: 3)) }
        #expect(files(stack) == ["a.metal", "c", "b"])
        document.updateGraph { $0.moveLink(from: front, at: InputSocket(node: stack, effect: 2), to: nil) }
        #expect(files(stack) == ["a.metal", "c"] && graph[front] != nil)
    }

    @Test mutating func 映像の線に直接挟んでかけられる() throws {
        let effect = document.addEffect("c.metal").id, link = graph.links.first { $0.from == second.id }!
        document.updateGraph { let inserted = $0.insert(existing: effect, into: link); #expect(inserted) }
        #expect(graph[effect]?.mainInput == second.id && graph.links.contains(NodeLink(from: effect, to: link.to)) && !graph.links.contains(link))
        #expect(graph.usedNodes.contains(effect))
        try expectReadable()
        // エフェクトや設定の線の上には置けない
        let other = document.addEffect("d.metal").id
        for link in graph.links where link.to.signal != .image {
            document.updateGraph { let refused = $0.insert(existing: other, into: link); #expect(!refused) }
        }
        // すぐ後にかけるエフェクトは、「エフェクト合成」に入る
        let next = document.applyFilter("e.metal", after: effect)
        #expect(graph[next.stack]?.inputs == [effect])
        // 消すと、前後がつながる
        document.removeNodes([effect])
        #expect(graph[next.stack]?.inputs == [second.id])
    }

    @Test mutating func 直接かけながらエフェクト合成にもつなげる() throws {
        let effect = document.addEffect("c.metal").id, stack = first.id, link = graph.links.first { $0.from == second.id }!
        document.updateGraph { graph in
            graph.insert(existing: effect, into: link)
            graph.connect(effect, to: InputSocket(node: stack, effect: 1))
        }
        // 自分の後ろにある「エフェクト合成」につないだので、輪になる
        #expect(files(stack) == ["a.metal"])

        let other = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0))).id, own = document.addStack(after: other).id
        document.updateGraph { $0.connect(effect, to: InputSocket(node: own, effect: 0)) }
        #expect(files(own) == ["c.metal"] && graph[effect]?.mainInput == second.id)
        try expectReadable()

        // 出口ごとに線を外せる
        var copy = graph
        copy.disconnectAll(from: effect, .effect)
        #expect(copy[own]?.effects == [] && copy.links.contains { $0.from == effect && $0.to.signal == .image })
        copy = graph
        copy.disconnectAll(from: effect, .image)
        #expect(copy[own]?.effects == [effect] && !copy.links.contains { $0.from == effect && $0.to.signal == .image })

        // 元のソースを消しても、ほかの映像にかけている間は残る
        document.removeItem(item)
        #expect(files(own) == ["c.metal"] && graph[effect]?.mainInput == nil)
        document.removeItem(other)
        #expect(!graph.nodes.contains { $0.isStack })
    }

    @Test mutating func エフェクト合成だけにつないだエフェクトの一本目の映像は使わない() {
        let other = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0)), at: .zero, to: InputSocket(node: first.effect, index: 0)).id
        #expect(graph[first.effect]?.mainInput == other && !graph.usedNodes.contains(other))
        #expect(graph.items.map(\.id) == [item, other])
    }

    @Test mutating func 一つのエフェクトをいくつにもつなげる() throws {
        let effect = first.effect, other = second.id
        document.updateGraph { $0.connect(effect, to: InputSocket(node: other, effect: 0)) }
        #expect(files(first.id) == ["a.metal"] && files(other) == ["a.metal", "b.metal"])
        try expectReadable()
        document.removeNodes([effect])
        #expect(files(first.id) == [] && files(other) == ["b.metal"] && document.filters.count == 1)
        #expect(graph[other]?.inputs == [first.id])
    }

    @Test mutating func 追加の入力が輪になるつなぎ方はできない() {
        let effect = second.effect
        #expect(graph.canConnect(first.id, to: InputSocket(node: effect, index: 1)))
        #expect(!graph.canConnect(second.id, to: InputSocket(node: effect, index: 1)))
        let input = first.id
        document.updateGraph { $0.connect(input, to: InputSocket(node: effect, index: 1)) }
        #expect(graph[effect]?.inputs == [nil, first.id] && graph[effect]?.mainInput == nil)
        // 自分の映像を使っているエフェクトは、つなげない
        #expect(!graph.canConnect(effect, to: InputSocket(node: first.id, effect: 0)))
    }

    @Test mutating func 線から外すと残りはそのままで単独になる() {
        let a = first.id, effect = first.effect
        document.updateGraph { $0.detach([effect]) }
        #expect(files(a) == [] && graph[a]?.inputs == [item] && graph[effect] != nil)
        let b = second.id
        document.updateGraph { $0.detach([b]) }
        #expect(files(b) == ["b.metal"] && graph[b]?.mainInput == nil && graph.output?.mainInput.map { graph[$0]!.inputs } == [a])
    }

    @Test mutating func ソースを消してもほかで使うエフェクトは残る() {
        let other = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0))).id
        let stack = document.addStack(after: other).id, effect = first.effect
        document.updateGraph { $0.connect(effect, to: InputSocket(node: stack, effect: 0)) }
        document.removeItem(item)
        #expect(files(stack) == ["a.metal"] && document.filters.count == 1 && graph[second.effect] == nil)
    }

    @Test mutating func 複製もコピーもシーンの複製もできる() throws {
        let a = first.id, effect = first.effect
        // 「エフェクト合成」だけを複製すると、同じエフェクトにつなぐ
        let only = document.duplicateNodes([a], linked: false).first!
        #expect(graph[only]?.effects == [effect] && document.filters.count == 2)
        let copies = document.duplicateNodes([a, effect], linked: true)
        let stack = copies.first { graph[$0]!.isStack }!
        #expect(graph[stack]?.effects.count == 1 && copies.contains(graph[stack]!.effects[0]))
        #expect(document.users(ofFilter: first.filterID) == 2)
        document.makeFilterIndependent(graph[stack]!.effects[0])
        #expect(document.users(ofFilter: first.filterID) == 1 && files(stack) == ["a.metal"])

        document.duplicateScene(document.currentSceneID)
        let ids = document.scenes.flatMap(\.graph.nodes).map(\.id)
        #expect(Set(ids).count == ids.count)
        #expect(graph.nodes.allSatisfy { $0.effects.allSatisfy { graph[$0]?.isEffect == true } })
        try expectReadable()
    }

    @Test mutating func 設定がなくなったエフェクトだけが消える() {
        let a = first.id, missing = first.filterID
        document.applyFilter("c.metal", after: a)
        document.filters.removeAll { $0.id == missing }
        document.repair()
        #expect(files(a) == ["c.metal"] && graph[first.effect] == nil)
    }

    @Test func エフェクトを積んでいた版の設定を読める() throws {
        let source = UUID(), node = UUID(), cycle = UUID(), value = UUID(), output = UUID(), scene = UUID()
        let filters = [UUID(), UUID()], stages = [node, UUID()]
        let json = """
            {"version": 2, "currentSceneID": "\(scene)", "sources": [{"id": "\(source)", "name": "A", "kind": {"color": {"_0":
                {"red": 1, "green": 0, "blue": 0, "alpha": 1, "width": 10, "height": 10}}}}],
             "filters": [{"id": "\(filters[0])", "file": "a.metal", "values": {"x": 0.5}}, {"id": "\(filters[1])", "file": "mask.metal", "values": {}}],
             "scenes": [{"id": "\(scene)", "name": "S", "graph": {"nodes": [
                {"id": "\(source)", "kind": {"source": {"_0": {"id": "\(source)", "sourceID": "\(source)", "isVisible": true, "isLocked": false,
                    "placement": {"x": 0, "y": 0, "scaleX": 1, "scaleY": 1}}}}, "x": 0, "y": 0, "isMuted": false, "inputs": []},
                {"id": "\(value)", "kind": {"value": {"_0": 0.7}}, "x": 0, "y": 0, "isMuted": false, "inputs": []},
                {"id": "\(cycle)", "kind": {"switchCycle": {"_0": \(String(decoding: try JSONEncoder().encode(CycleSettings()), as: UTF8.self))}}, "x": 0, "y": 0, "isMuted": false, "inputs": []},
                {"id": "\(node)", "kind": {"filter": {"_0": [
                    {"id": "\(stages[0])", "filterID": "\(filters[0])", "isSwitchedOn": true, "isExpanded": false, "overlaysOriginal": true, "inputs": [], "valueInputs": {"x": "\(value)"}},
                    {"id": "\(stages[1])", "filterID": "\(filters[1])", "isSwitchedOn": false, "isExpanded": true, "overlaysOriginal": false, "inputs": ["\(source)"], "valueInputs": {}}]}},
                 "x": 1, "y": 2, "isMuted": false, "switchInput": "\(cycle)", "inputs": ["\(source)"]},
                {"id": "\(output)", "kind": {"output": {}}, "x": 0, "y": 0, "isMuted": false, "inputs": ["\(node)"]}]}}]}
            """
        var document = try JSONDecoder().decode(Document.self, from: Data(json.utf8))
        document.repair()
        let graph = document.currentScene.graph
        let stack = try #require(graph[node]), effects = stack.effects.compactMap { graph[$0] }
        #expect(document.version == Document.currentVersion)
        #expect(stack.switchInput == cycle && stack.isSwitchedOn && stack.inputs == [source] && graph.output?.inputs == [node])
        #expect(effects.map(\.effect?.filterID) == filters && effects.map(\.isSwitchedOn) == [true, false])
        #expect(effects.map(\.effect?.isExpanded) == [false, true] && effects.map(\.effect?.overlaysOriginal) == [true, false])
        #expect(effects[0].effect?.valueInputs == ["x": value] && effects[1].inputs == [nil, source] && effects[1].id == stages[1])
        #expect(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document)) == document)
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
        let graph = document.currentScene.graph
        let read = try #require(graph[node]), applied = try #require(read.effects.first.flatMap { graph[$0] }), effect = try #require(applied.effect)
        #expect(read.name == "N" && !read.isSwitchedOn && read.inputs == [source] && read.effects.count == 1)
        #expect(effect.filterID == filter && applied.isSwitchedOn && effect.isExpanded && !effect.overlaysOriginal)
        #expect(applied.inputs == [nil, nil, source] && effect.valueInputs == ["x": value])
        #expect(try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document)) == document)
    }
}
