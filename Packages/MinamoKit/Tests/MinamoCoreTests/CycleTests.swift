import Foundation
import Testing
@testable import MinamoCore

struct CycleTests {
    /// Returns numbers in a fixed order
    private struct Numbers: RandomNumberGenerator {
        var state: UInt64 = 1
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state
        }
    }

    private func settings(_ changes: [(CycleSettings.Field, Double)]) -> CycleSettings {
        var settings = CycleSettings()
        for (field, value) in changes { settings[field] = value }
        return settings
    }

    /// When run at 30 fps: the start times, how long it stayed on, and the value at the time
    private func run(_ settings: CycleSettings, seconds: Double) -> [(start: Double, length: Double, value: Double)] {
        var generator = Numbers()
        var progress = CycleProgress(at: 0, using: &generator)
        var result: [(start: Double, length: Double, value: Double)] = []
        var wasActive = false
        for frame in 0...Int(seconds * 30) {
            let time = Double(frame) / 30
            progress.advance(to: time, settings, using: &generator)
            let reading = progress.reading(at: time, settings)
            if reading.isActive {
                if !wasActive { result.append((time, 0, reading.value)) }
                result[result.count - 1].length = time - result.last!.start
            }
            wasActive = reading.isActive
        }
        return result
    }

    @Test func picksAnewWithinTheRangeEveryTime() {
        let events = run(CycleSettings(), seconds: 3000)
        let gaps = zip(events.dropFirst(), events).map { $0.start - $1.start }
        #expect(events.count > 28 && (80...100.1).contains(events[0].start))
        #expect(gaps.allSatisfy { (79.9...100.1).contains($0) })
        #expect(events.allSatisfy { (0.4...2.1).contains($0.length) && (0.4...0.9).contains($0.value) })
        #expect(Set(gaps.map { $0.rounded() }).count > 5)
        #expect(Set(events.map { ($0.value * 100).rounded() }).count > 5)
    }

    @Test func equalMinimumAndMaximumGiveTheSameResult() {
        let events = run(settings([
            (.intervalMaximum, 10), (.intervalMinimum, 10), (.lengthMaximum, 1), (.lengthMinimum, 1), (.valueMaximum, 0.5), (.valueMinimum, 0.5),
        ]), seconds: 100.5)
        #expect(events.map { $0.start.rounded() } == (1...10).map { Double($0) * 10 })
        #expect(events.allSatisfy { $0.value == 0.5 })
    }

    @Test func firingNowRestartsTheInterval() {
        var generator = Numbers()
        let settings = settings([(.intervalMinimum, 50), (.intervalMaximum, 50)])
        var progress = CycleProgress(at: 0, using: &generator)
        let waiting = progress.reading(at: 30, settings)
        #expect(!waiting.isActive && waiting.remaining == 20 && (0.4...0.9).contains(waiting.value))
        progress.fire(at: 30, using: &generator)
        let reading = progress.reading(at: 30, settings)
        #expect(reading.isActive && reading.remaining == 50 && reading.value != waiting.value)
    }

    @Test func shorterIntervalAppliesAtOnceWithoutRepeating() {
        var generator = Numbers()
        var progress = CycleProgress(at: 0, using: &generator)
        var settings = settings([(.intervalMinimum, 100), (.intervalMaximum, 100)])
        progress.advance(to: 50, settings, using: &generator)
        #expect(!progress.reading(at: 50, settings).isActive)
        settings[.intervalMinimum] = 5
        settings[.intervalMaximum] = 5
        progress.advance(to: 50, settings, using: &generator)
        #expect(progress.reading(at: 50, settings).isActive)
        #expect(progress.reading(at: 50, settings).remaining == 5)
    }

    @Test func minimumAndMaximumDoNotCross() {
        var settings = settings([(.intervalMinimum, 200), (.lengthMaximum, 0.2), (.valueMinimum, 2)])
        #expect(settings[.intervalMaximum] == 200 && settings[.lengthMinimum] == 0.2 && settings[.valueMaximum] == 2)
        settings[.intervalMaximum] = -5
        settings[.valueMinimum] = .nan
        #expect(settings[.intervalMinimum] == 0.1 && settings[.valueMinimum] == 2)
    }

    @Test func readsSettingsFromEarlierVersions() throws {
        let old = """
            {"intervalMinimum": 5, "intervalMaximum": 6, "lengthMinimum": 1, "lengthMaximum": 2,
             "peakMinimum": 0.16, "peakMaximum": 0.93, "rest": 0, "smoothness": 0.25}
            """
        let settings = try JSONDecoder().decode(CycleSettings.self, from: Data(old.utf8))
        #expect(settings[.intervalMaximum] == 6 && settings[.valueMinimum] == 0.16 && settings[.valueMaximum] == 0.93)
    }

    @Test func startsWithTheRangeOfTheParameter() {
        func values(_ minimum: Double, _ maximum: Double) -> [Double] {
            let settings = CycleSettings(for: .init(name: "a", label: "", minimum: minimum, maximum: maximum, defaultValue: maximum))
            return [settings[.valueMinimum], settings[.valueMaximum]]
        }
        #expect(values(0, 1) == [0.4, 0.9])
        #expect(values(-60, 60) == [24, 54])
        #expect(values(10, 20) == [14, 19])
        #expect(values(-10, 0) == [-9, -4])
    }

    @Test func connectsLikeAValueAndIsSaved() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0)))
        let filter = document.addFilter("a.metal", after: item.id)
        let cycle = document.addCycle(to: InputSocket(node: filter.effect, parameter: "strength"))
        document.updateGraph { $0.connect(cycle.id, to: InputSocket(node: filter.effect, parameter: "blur")) }
        document.updateCycle(cycle.id, .valueMinimum, to: 0.2)
        document.updateCycle(cycle.id, .valueMaximum, to: 0.6)
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)

        let graph = document.currentScene.graph, effect = graph[filter.effect]!.effect!, instance = document.filter(filter.filterID)!
        #expect(graph.values(of: instance, at: effect) == ["strength": 0.4, "blur": 0.4])
        #expect(graph.values(of: instance, at: effect, cycles: [cycle.id: CycleReading(value: 0.7, remaining: 0, isActive: true)]) == ["strength": 0.7, "blur": 0.7])
        #expect(!graph.canConnect(cycle.id, to: InputSocket(node: filter.id, index: 0)))

        // Even when left behind in another scene, the middle of the range is carried over
        let clip = try #require(document.clip([filter.effect]))
        document.addScene()
        document.paste(clip, offset: (0, 0))
        let pasted = try #require(document.currentScene.graph.nodes.first { $0.isEffect })
        #expect(document.filter(pasted.effect!.filterID)?.values == ["strength": 0.4, "blur": 0.4])
    }

    @Test func advancesAllScenesAndForgetsRemovedCycles() {
        var document = Document()
        let first = document.addCycle().id
        document.addScene()
        let second = document.addCycle().id
        var clock = CycleClock()
        #expect(Set(clock.advance(document, to: 0, firing: []).keys) == [first, second])
        let fired = clock.advance(document, to: 1, firing: [first])
        #expect(fired[first]?.isActive == true && fired[second]?.isActive == false)
        document.removeNodes([second])
        #expect(Set(clock.advance(document, to: 2, firing: []).keys) == [first])
    }
}
