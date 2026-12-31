import Foundation
@testable import MinamoCore

/// 「エフェクト合成」1 つでかけた、エフェクト 1 つ
struct AppliedFilter {
    /// 映像が通る「エフェクト合成」
    var id: UUID
    var effect: UUID
    var filterID: UUID
}

extension Document {
    /// 隣の「エフェクト合成」に加えず、いつも新しく作ってかける。`previous` が nil なら、映像の線にはつながない。
    @discardableResult
    mutating func addFilter(_ file: String, after previous: UUID? = nil) -> AppliedFilter {
        let stack = addStack(after: previous).id, effect = addEffect(file, to: InputSocket(node: stack, effect: 0))
        return AppliedFilter(id: stack, effect: effect.id, filterID: effect.effect!.filterID)
    }
}
