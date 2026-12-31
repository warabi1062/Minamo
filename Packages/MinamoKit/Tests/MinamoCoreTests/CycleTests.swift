import Foundation
import Testing
@testable import MinamoCore

struct CycleTests {
    /// いつも同じ順で数を出す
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

    /// 30fps で動かしたときの、始まりの時刻・続いた長さ・いちばん大きい値
    private func run(_ settings: CycleSettings, seconds: Double) -> [(start: Double, length: Double, peak: Double)] {
        var generator = Numbers()
        var progress = CycleProgress(at: 0, using: &generator)
        var result: [(start: Double, length: Double, peak: Double)] = []
        var wasActive = false
        for frame in 0...Int(seconds * 30) {
            let time = Double(frame) / 30
            progress.advance(to: time, settings, using: &generator)
            let reading = progress.reading(at: time, settings)
            if reading.isActive {
                if !wasActive { result.append((time, 0, 0)) }
                result[result.count - 1].length = time - result.last!.start
                result[result.count - 1].peak = max(result.last!.peak, reading.value)
            } else {
                #expect(reading.value == settings.rest)
            }
            wasActive = reading.isActive
        }
        return result
    }

    @Test func 毎回幅の中から選び直す() {
        let events = run(CycleSettings(), seconds: 3000)
        let gaps = zip(events.dropFirst(), events).map { $0.start - $1.start }
        #expect(events.count > 28 && (80...100.1).contains(events[0].start))
        #expect(gaps.allSatisfy { (79.9...100.1).contains($0) })
        #expect(events.allSatisfy { (0.4...2.1).contains($0.length) && (0.4...0.9).contains($0.peak) })
        #expect(Set(gaps.map { $0.rounded() }).count > 5)
        #expect(Set(events.map { ($0.peak * 100).rounded() }).count > 5)
    }

    @Test func 最小と最大が同じなら毎回同じになる() {
        let events = run(settings([
            (.intervalMaximum, 10), (.intervalMinimum, 10), (.lengthMaximum, 1), (.lengthMinimum, 1), (.peakMaximum, 0.5), (.peakMinimum, 0.5),
        ]), seconds: 100.5)
        #expect(events.map { $0.start.rounded() } == (1...10).map { Double($0) * 10 })
        #expect(events.allSatisfy { $0.peak == 0.5 })
    }

    @Test func なめらかさで切り替わり方が変わる() {
        var generator = Numbers()
        var progress = CycleProgress(at: 0, using: &generator)
        progress.fire(at: 10, using: &generator)
        var settings = settings([(.lengthMinimum, 2), (.lengthMaximum, 2), (.peakMinimum, 1), (.peakMaximum, 1)])
        #expect(progress.reading(at: 10, settings).value == 1)
        settings[.smoothness] = 1
        let values = [10, 10.5, 11, 11.5, 11.999].map { progress.reading(at: $0, settings).value }
        #expect(values[0] == 0 && abs(values[1] - 0.5) < 0.001 && values[2] == 1 && abs(values[3] - 0.5) < 0.001 && values[4] < 0.01)
        #expect(!progress.reading(at: 12, settings).isActive)
    }

    @Test func 今すぐ起こすと次までを数え直す() {
        var generator = Numbers()
        let settings = settings([(.intervalMinimum, 50), (.intervalMaximum, 50)])
        var progress = CycleProgress(at: 0, using: &generator)
        #expect(progress.reading(at: 30, settings) == CycleReading(value: 0, remaining: 20, isActive: false))
        progress.fire(at: 30, using: &generator)
        let reading = progress.reading(at: 30, settings)
        #expect(reading.isActive && reading.remaining == 50 && reading.value >= 0.4)
    }

    @Test func 途中で間隔を短くするとすぐ従い続けては起きない() {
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

    @Test func 最小と最大は追い越さない() {
        var settings = settings([(.intervalMinimum, 200), (.lengthMaximum, 0.2), (.peakMinimum, 2), (.smoothness, 9)])
        #expect(settings[.intervalMaximum] == 200 && settings[.lengthMinimum] == 0.2 && settings[.peakMaximum] == 2)
        #expect(settings[.smoothness] == 1)
        settings[.intervalMaximum] = -5
        settings[.rest] = .nan
        #expect(settings[.intervalMinimum] == 0.1 && settings[.rest] == 0)
    }

    @Test func つなぐ設定の範囲に合わせて始める() {
        func values(_ minimum: Double, _ maximum: Double) -> [Double] {
            let settings = CycleSettings(for: .init(name: "a", label: "", minimum: minimum, maximum: maximum, defaultValue: maximum))
            return [settings[.rest], settings[.peakMinimum], settings[.peakMaximum]]
        }
        #expect(values(0, 1) == [0, 0.4, 0.9])
        #expect(values(-60, 60) == [0, 24, 54])
        #expect(values(10, 20) == [10, 14, 19])
        #expect(values(-10, 0) == [0, -9, -4])
    }

    @Test func 値と同じところにつなげて保存もできる() throws {
        var document = Document()
        let item = document.addSource(name: "A", kind: .color(ColorSettings(red: 1, green: 0, blue: 0)))
        let filter = document.addFilter("a.metal", after: item.id)
        let cycle = document.addCycle(to: InputSocket(node: filter.id, parameter: "strength"))
        document.updateGraph { $0.connect(cycle.id, to: InputSocket(node: filter.id, parameter: "blur")) }
        document.updateCycle(cycle.id, .rest, to: 0.2)
        var read = try JSONDecoder().decode(Document.self, from: JSONEncoder().encode(document))
        read.repair()
        #expect(read == document)

        let graph = document.currentScene.graph, node = graph[filter.id]!, instance = document.filter(filter.filterID!)!
        #expect(graph.values(of: instance, at: node) == ["strength": 0.2, "blur": 0.2])
        #expect(graph.values(of: instance, at: node, cycles: [cycle.id: CycleReading(value: 0.7, remaining: 0, isActive: true)]) == ["strength": 0.7, "blur": 0.7])
        #expect(!graph.canConnect(cycle.id, to: InputSocket(node: filter.id, index: 0)))

        // 別のシーンに置いてきても、ふだんの値を引き継ぐ
        let clip = try #require(document.clip([filter.id]))
        document.addScene()
        document.paste(clip, offset: (0, 0))
        let pasted = try #require(document.currentScene.graph.nodes.first { $0.filterID != nil })
        #expect(document.filter(pasted.filterID!)?.values == ["strength": 0.2, "blur": 0.2])
    }

    @Test func すべてのシーンの周期を進めて消えたら忘れる() {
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
