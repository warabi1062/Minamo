import Foundation
import Testing
@testable import MinamoCore

struct EditGroupingTests {
    @Test func recordsOnlyTheFirstChangeOfADrag() {
        let grouping = Recorder()
        grouping.begin()
        #expect(grouping.shouldRecord())
        #expect(!grouping.shouldRecord())
        grouping.end()
        grouping.begin()
        #expect(grouping.shouldRecord())
    }

    @Test func recordsAMenuChangeAfterADragSeparately() {
        let grouping = Recorder()
        grouping.begin()
        _ = grouping.shouldRecord()
        grouping.end()
        #expect(grouping.shouldRecord())
        #expect(grouping.shouldRecord())
    }

    @Test func groupsContinuousChangesToTheSameTarget() {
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
        // Not a continuation if another change came in between
        #expect(grouping.shouldRecord())
        #expect(change(b, at: 3.2))
    }
}

/// Mutating methods can't be called inside `#expect`
private final class Recorder {
    private var grouping = EditGrouping()

    func begin() { grouping.begin() }
    func begin(continuing target: UUID, at time: TimeInterval) { grouping.begin(continuing: target, at: time) }
    func end() { grouping.end() }
    func shouldRecord() -> Bool { grouping.shouldRecord() }
}
