import Foundation
import Testing
@testable import MinamoCore

/// Effect nodes, and the stack nodes that apply them
struct EffectTests {
    private var document: Document
    private let item: UUID
    private let first: AppliedFilter
    private let second: AppliedFilter

    /// Source → stack a → stack b → merge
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
        #expect(read == document, "line \(line)")
    }

    @Test mutating func applyingJoinsTheNeighboringStack() throws {
        let merge = graph.output!.mainInput!
        // Goes first after a source, last after a stack node, and right after an effect
        document.applyFilter("front.metal", after: item)
        document.applyFilter("last.metal", after: first.id)
        document.applyFilter("next.metal", after: first.effect)
        #expect(files(first.id) == ["front.metal", "a.metal", "next.metal", "last.metal"])
        #expect(files(second.id) == ["b.metal"])
        #expect(graph[second.id]?.inputs == [first.id] && graph[merge]?.inputs == [second.id])

        // Creates a new one if there is no neighboring stack node
        let whole = document.applyFilter("whole.metal", after: graph.output!.id)
        #expect(graph[whole.stack]?.inputs == [merge] && graph.output?.inputs == [whole.stack])
        let again = document.applyFilter("again.metal", after: graph.output!.id)
        #expect(again.stack == whole.stack && files(whole.stack) == ["whole.metal", "again.metal"])
        try expectReadable()
    }

    @Test mutating func joinsASwitchedStackOnlyWhenSelected() {
        let whole = document.applyFilter("whole.metal", after: graph.output!.id).stack
        document.addSwitchCycle(to: InputSocket(switchOf: whole))
        document.addSwitchCycle(to: InputSocket(switchOf: first.id))
        #expect(document.applyFilter("c.metal", after: graph.output!.id).stack != whole)
        #expect(document.applyFilter("d.metal", after: item).stack != first.id)
        #expect(document.applyFilter("e.metal", after: whole).stack == whole)
    }

    @Test mutating func afterAnUnconnectedEffectAppliesBeforeTheOutput() {
        let effect = document.addEffect("c.metal").id
        let new = document.applyFilter("d.metal", after: effect)
        #expect(graph.output?.inputs == [new.stack])
    }

    @Test mutating func effectsCanBeReorderedAndRelinked() {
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

    @Test mutating func effectsCanGoDirectlyIntoAVideoLink() throws {
        let effect = document.addEffect("c.metal").id, link = graph.links.first { $0.from == second.id }!
        document.updateGraph { let inserted = $0.insert(existing: effect, into: link); #expect(inserted) }
        #expect(graph[effect]?.mainInput == second.id && graph.links.contains(NodeLink(from: effect, to: link.to)) && !graph.links.contains(link))
        #expect(graph.usedNodes.contains(effect))
        try expectReadable()
        // Can't be put on effect or parameter links
        let other = document.addEffect("d.metal").id
        for link in graph.links where link.to.signal != .image {
            document.updateGraph { let refused = $0.insert(existing: other, into: link); #expect(!refused) }
        }
        // An effect applied right after it goes into a stack node
        let next = document.applyFilter("e.metal", after: effect)
        #expect(graph[next.stack]?.inputs == [effect])
        // Removing it connects its two sides
        document.removeNodes([effect])
        #expect(graph[next.stack]?.inputs == [second.id])
    }

    @Test mutating func effectsAreEitherInlineOrInAStack() throws {
        let effect = document.addEffect("c.metal").id, link = graph.links.first { $0.from == second.id }!
        let entry = InputSocket(node: effect, index: 0)
        let other = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0))).id
        let purple = InputSocket(node: document.addStack(after: other).id, effect: 0), merge = InputSocket(node: graph.output!.mainInput!, index: 0)
        func outputs() -> [Signal] { graph.availableOutputs(of: graph[effect]!) }
        #expect(outputs() == [.image, .effect])

        // With video connected to either its input or its output, it can't connect to a stack node
        document.updateGraph { $0.connect(other, to: entry) }
        #expect(outputs() == [.image] && !graph.canConnect(effect, to: purple))
        document.updateGraph { $0.disconnect(entry) }
        document.updateGraph { $0.connect(effect, to: merge) }
        #expect(outputs() == [.image] && !graph.canConnect(effect, to: purple))
        document.updateGraph { $0.disconnectAll(from: effect) }

        // Once connected to a stack node, it can't take video or go into a link, but can connect to other stack nodes and extra inputs
        document.updateGraph { $0.connect(effect, to: purple) }
        #expect(outputs() == [.effect] && !graph.canConnect(other, to: entry) && !graph.canConnect(effect, to: merge))
        #expect(graph.canConnect(effect, to: InputSocket(node: first.id, effect: 0)) && graph.canConnect(item, to: InputSocket(node: effect, index: 1)))
        document.updateGraph { let inserted = $0.insert(existing: effect, into: link); #expect(!inserted) }
        try expectReadable()

        document.updateGraph { $0.disconnect(purple) }
        #expect(outputs() == [.image, .effect])
    }

    @Test mutating func oneEffectCanConnectToSeveralStacks() throws {
        let effect = first.effect, other = second.id
        document.updateGraph { $0.connect(effect, to: InputSocket(node: other, effect: 0)) }
        #expect(files(first.id) == ["a.metal"] && files(other) == ["a.metal", "b.metal"])
        try expectReadable()
        document.removeNodes([effect])
        #expect(files(first.id) == [] && files(other) == ["b.metal"] && document.filters.count == 1)
        #expect(graph[other]?.inputs == [first.id])
    }

    @Test mutating func extraInputsCannotFormALoop() {
        let effect = second.effect
        #expect(graph.canConnect(first.id, to: InputSocket(node: effect, index: 1)))
        #expect(!graph.canConnect(second.id, to: InputSocket(node: effect, index: 1)))
        let input = first.id
        document.updateGraph { $0.connect(input, to: InputSocket(node: effect, index: 1)) }
        #expect(graph[effect]?.inputs == [nil, first.id] && graph[effect]?.mainInput == nil)
        // An effect that uses this stack's own video can't be connected
        #expect(!graph.canConnect(effect, to: InputSocket(node: first.id, effect: 0)))
    }

    @Test mutating func detachingLeavesTheRestAsIs() {
        let a = first.id, effect = first.effect
        document.updateGraph { $0.detach([effect]) }
        #expect(files(a) == [] && graph[a]?.inputs == [item] && graph[effect] != nil)
        let b = second.id
        document.updateGraph { $0.detach([b]) }
        #expect(files(b) == ["b.metal"] && graph[b]?.mainInput == nil && graph.output?.mainInput.map { graph[$0]!.inputs } == [a])
    }

    @Test mutating func removingASourceKeepsSharedEffects() {
        let other = document.addSource(name: "B", kind: .color(ColorSettings(red: 0, green: 1, blue: 0))).id
        let stack = document.addStack(after: other).id, effect = first.effect
        document.updateGraph { $0.connect(effect, to: InputSocket(node: stack, effect: 0)) }
        document.removeItem(item)
        #expect(files(stack) == ["a.metal"] && document.filters.count == 1 && graph[second.effect] == nil)
    }

    @Test mutating func duplicatesCopiesAndSceneDuplicatesWork() throws {
        let a = first.id, effect = first.effect
        // Duplicating only the stack node cuts it off from its effects. Sharing settings keeps it connected to the same ones
        let only = document.duplicateNodes([a], linked: false).first!, shared = document.duplicateNodes([a], linked: true).first!
        #expect(graph[only]?.effects == [] && graph[shared]?.effects == [effect] && document.filters.count == 2)
        // Selecting them together gives an independent copy of the whole set
        let clones = document.duplicateNodes([a, effect], linked: false)
        let clone = clones.first { graph[$0]!.isStack }!
        #expect(clones.contains(graph[clone]!.effects[0]) && files(clone) == ["a.metal"] && document.filters.count == 3)
        document.removeNodes(clones)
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

    @Test mutating func onlyEffectsWithoutSettingsAreRemoved() {
        let a = first.id, missing = first.filterID
        document.applyFilter("c.metal", after: a)
        document.filters.removeAll { $0.id == missing }
        document.repair()
        #expect(files(a) == ["c.metal"] && graph[first.effect] == nil)
    }

    @Test func readsSettingsWithStackedEffects() throws {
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

    @Test func readsSettingsWithSingleFilterNodes() throws {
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
