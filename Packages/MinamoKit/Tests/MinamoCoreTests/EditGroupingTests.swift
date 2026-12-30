import Foundation
import Testing
@testable import MinamoCore

struct EditGroupingTests {
    @Test func ドラッグの間は最初の変更だけを残す() {
        let grouping = Recorder()
        grouping.begin()
        #expect(grouping.shouldRecord())
        #expect(!grouping.shouldRecord())
        grouping.end()
        grouping.begin()
        #expect(grouping.shouldRecord())
    }

    @Test func ドラッグの後にメニューから選んだ変更は別に残す() {
        let grouping = Recorder()
        grouping.begin()
        _ = grouping.shouldRecord()
        grouping.end()
        #expect(grouping.shouldRecord())
        #expect(grouping.shouldRecord())
    }

    @Test func 同じ対象を続けて変えている間はまとめる() {
        let grouping = Recorder()
        func change(_ target: UUID, at time: TimeInterval) -> Bool {
            grouping.begin(continuing: target, at: time)
            defer { grouping.end() }
            return grouping.shouldRecord()
        }
        let a = UUID(), b = UUID()
        #expect(change(a, at: 0))
        #expect(!change(a, at: 0.5))
        #expect(!change(a, at: 1.2))
        #expect(change(a, at: 3))
        #expect(change(b, at: 3.1))
        // 間に別の変更が入ったら、続きとして扱わない
        #expect(grouping.shouldRecord())
        #expect(change(b, at: 3.2))
    }
}

/// `#expect` の中では mutating メソッドを呼べないため
private final class Recorder {
    private var grouping = EditGrouping()

    func begin() { grouping.begin() }
    func begin(continuing target: UUID, at time: TimeInterval) { grouping.begin(continuing: target, at: time) }
    func end() { grouping.end() }
    func shouldRecord() -> Bool { grouping.shouldRecord() }
}
