import Foundation
import Testing
@testable import MinamoCore

struct SwitchTests {
    private var document: Document
    private let filter: AppliedFilter
    private let cycle: Node

    init() {
        var document = Document()
        let item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0)))
        filter = document.addFilter("a.metal", after: item.id)
        cycle = document.addSwitchCycle(to: InputSocket(switchOf: filter.id))
        self.document = document
    }

    private var graph: Graph { document.currentScene.graph }
    private var switchInput: UUID? { graph[filter.id]?.switchInput }

    private func isOn(_ isActive: Bool?) -> Bool {
        graph.isOn(graph[filter.id]!, cycles: isActive.map { [cycle.id: CycleReading(value: 0, remaining: 0, isActive: $0)] } ?? [:])
    }

    @Test mutating func switchFollowsTheCycleUntilDisconnected() {
        let id = filter.id
        #expect(switchInput == cycle.id)
        #expect(isOn(true) && !isOn(false) && !isOn(nil))
        document.updateGraph { $0.disconnect(InputSocket(switchOf: id)) }
        #expect(isOn(false))
        document.updateGraph { $0.update(id) { $0.isSwitchedOn = false } }
        #expect(!isOn(true))
    }

    @Test mutating func differentKindsDoNotConnect() {
        let number = document.addCycle(), value = document.addValue(1), merge = graph.nodes.first { $0.kind == .merge }!
        #expect(!graph.canConnect(cycle.id, to: InputSocket(node: filter.effect, parameter: "strength")))
        #expect(!graph.canConnect(cycle.id, to: InputSocket(node: filter.id, index: 0)))
        #expect(!graph.canConnect(number.id, to: InputSocket(switchOf: filter.id)))
        #expect(!graph.canConnect(value.id, to: InputSocket(switchOf: filter.id)))
        #expect(!graph.canConnect(filter.id, to: InputSocket(switchOf: filter.id)))
        #expect(graph.canConnect(cycle.id, to: InputSocket(switchOf: filter.effect)))
        // Sources and merge nodes have switches too. The final output, and nodes that output numbers or on/off, don't
        #expect(graph.canConnect(cycle.id, to: InputSocket(switchOf: merge.id)))
        #expect(graph.canConnect(cycle.id, to: InputSocket(switchOf: graph.items[0].id)))
        for id in [graph.output!.id, number.id, value.id, cycle.id] { #expect(!graph.canConnect(cycle.id, to: InputSocket(switchOf: id))) }
        #expect(!cycle.hasImageInput && !cycle.hasImageOutput && cycle.number == nil)
    }

    @Test mutating func cyclesCountAsUsedAndTheirLinksGoWithThem() {
        #expect(graph.usedNodes.contains(cycle.id))
        document.updateCycle(cycle.id, .intervalMinimum, to: 5)
        #expect(graph[cycle.id]?.outputs == [.toggle] && graph[cycle.id]?.cycle?[.intervalMinimum] == 5)
        document.removeNodes([cycle.id])
        #expect(switchInput == nil && graph[filter.id] != nil)
    }

    @Test mutating func detachingKeepsTheSwitchConnected() {
        let filters: Set = [filter.id], cycles: Set = [cycle.id]
        document.updateGraph { $0.detach(filters) }
        #expect(switchInput == cycle.id && graph[filter.id]?.mainInput == nil)
        document.updateGraph { $0.detach(cycles) }
        #expect(switchInput == nil)
    }

    @Test mutating func savesLoadsAndRepairsLinks() throws {
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)
        let id = filter.id
        document.updateGraph { $0.update(id) { $0.switchInput = UUID() } }
        document.repair()
        #expect(switchInput == nil)
    }

    @Test mutating func overlaySettingIsSavedAndDuplicated() throws {
        let id = filter.effect
        document.updateGraph { $0.updateEffect(id) { $0.overlaysOriginal = false } }
        let read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        #expect(read.currentScene.graph[id]?.effect?.overlaysOriginal == false)
        let copy = document.duplicateNodes([id], linked: true).first!
        #expect(graph[copy]?.effect?.overlaysOriginal == false)
        // Can be chosen for each effect even when they share settings
        document.updateGraph { $0.updateEffect(copy) { $0.overlaysOriginal = true } }
        #expect(graph[id]?.effect?.overlaysOriginal == false)
    }

    @Test mutating func copiesRelinkToTheCopiedCycleOrTurnOff() throws {
        document.duplicateNodes([filter.id, cycle.id], linked: false)
        let copied = try #require(graph.nodes.first { $0.isStack && $0.id != filter.id })
        #expect(copied.switchInput != cycle.id && graph[copied.switchInput!]?.outputs == [.toggle])

        let clip = try #require(document.clip([filter.id]))
        document.paste(clip, offset: (0, 0))
        #expect(graph.nodes.last?.switchInput == nil && graph.nodes.last?.isSwitchedOn == false)
        // A duplicate that shares settings stays connected to the same cycle
        let shared = document.duplicateNodes([filter.id], linked: true).first!
        #expect(graph[shared]?.switchInput == cycle.id)
        document.addScene()
        document.paste(clip, offset: (0, 0))
        let pasted = try #require(graph.nodes.first { $0.isStack })
        #expect(pasted.switchInput == nil && !pasted.isSwitchedOn)
    }

    @Test mutating func duplicatingASourceDuplicatesItsCycle() throws {
        let item = graph.items[0].id, original = cycle.id
        document.updateGraph { $0.connect(original, to: InputSocket(switchOf: item)) }
        let result = document.duplicateItem(item)
        let copy = try #require(result)
        let copied = try #require(graph[copy.id]?.switchInput)
        #expect(copied != original && graph[copied]?.outputs == [.toggle] && graph[item]?.switchInput == original)
    }

    @Test mutating func sourcesFollowCyclesAndTurnOffWhenLeftBehind() throws {
        let item = graph.items[0].id, cycle = cycle.id
        document.updateGraph { $0.connect(cycle, to: InputSocket(switchOf: item)) }
        #expect(graph[item]?.item?.isVisible == true && !graph.isOn(graph[item]!, cycles: [:]))
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)
        let clip = try #require(document.clip([item]))
        document.addScene()
        document.paste(clip, offset: (0, 0))
        #expect(graph.items.first?.isVisible == false)
    }

    @Test mutating func duplicatedScenesUseTheDuplicatedCycle() throws {
        document.duplicateScene(document.currentSceneID)
        let copied = try #require(graph.nodes.first { $0.isStack })
        #expect(copied.switchInput != cycle.id && graph[copied.switchInput!]?.outputs == [.toggle])
    }
}
