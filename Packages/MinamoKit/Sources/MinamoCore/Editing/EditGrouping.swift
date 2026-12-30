import Foundation

/// ひと続きの操作で起きた変更を、まとめて 1 回で取り消せるようにするための判定。
public struct EditGrouping: Sendable {
    private static let continuationInterval: TimeInterval = 1

    private var isOpen = false
    private var isRecorded = false
    private var target: UUID?
    private var lastTime: TimeInterval = 0

    public init() {}

    /// ドラッグの始まり。`end` までの変更を 1 回分にまとめる。
    public mutating func begin() {
        isOpen = true
        isRecorded = false
        target = nil
    }

    /// 始まりと終わりが分からない操作（カラーパネルなど）。同じ対象を続けて変えている間は 1 回分にまとめる。
    public mutating func begin(continuing target: UUID, at time: TimeInterval) {
        let continues = target == self.target && time - lastTime < Self.continuationInterval
        isOpen = true
        isRecorded = continues && isRecorded
        self.target = target
        lastTime = time
    }

    public mutating func end() { isOpen = false }

    /// この変更の前の状態を、取り消しの履歴に残すべきか。
    public mutating func shouldRecord() -> Bool {
        guard isOpen else {
            target = nil
            return true
        }
        defer { isRecorded = true }
        return !isRecorded
    }
}
