import Foundation

/// Decides which changes belong to one continuous action, so that they are undone in one step.
public struct EditGrouping: Sendable {
    private static let continuationInterval: TimeInterval = 1

    private var isOpen = false
    private var isRecorded = false
    private var target: UUID?
    private var lastTime: TimeInterval = 0

    public init() {}

    /// The start of a drag. Changes until `end` count as one step.
    public mutating func begin() {
        isOpen = true
        isRecorded = false
        target = nil
    }

    /// For actions with no clear start or end, such as the color panel. Changes to the same target count as one step while they keep coming.
    public mutating func begin(continuing target: UUID, at time: TimeInterval) {
        let continues = target == self.target && time - lastTime < Self.continuationInterval
        isOpen = true
        isRecorded = continues && isRecorded
        self.target = target
        lastTime = time
    }

    public mutating func end() { isOpen = false }

    /// Whether the state before this change should go into the undo history.
    public mutating func shouldRecord() -> Bool {
        guard isOpen else {
            target = nil
            return true
        }
        defer { isRecorded = true }
        return !isRecorded
    }
}
