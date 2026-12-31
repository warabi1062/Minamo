import Foundation
@testable import MinamoCore

/// A single effect applied by a single stack node
struct AppliedFilter {
    /// The stack node the video passes through
    var id: UUID
    var effect: UUID
    var filterID: UUID
}

extension Document {
    /// Always creates a new stack node instead of joining a neighboring one. If `previous` is nil, it isn't connected to a video link.
    @discardableResult
    mutating func addFilter(_ file: String, after previous: UUID? = nil) -> AppliedFilter {
        let stack = addStack(after: previous).id, effect = addEffect(file, to: InputSocket(node: stack, effect: 0))
        return AppliedFilter(id: stack, effect: effect.id, filterID: effect.effect!.filterID)
    }
}
