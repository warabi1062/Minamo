import Foundation

/// フィルターのノードに積んだ、エフェクト 1 つ。上から順にかかる。
public struct FilterStage: Codable, Equatable, Identifiable, Sendable {
    public internal(set) var id: UUID
    /// `Document.filters` にある設定の ID。複数のところから同じ設定を使える
    public internal(set) var filterID: UUID
    /// このエフェクトだけのスイッチ。ノードのスイッチもオンのときだけ、かかる
    public var isSwitchedOn = true
    /// 設定項目を見せているか
    public var isExpanded = true
    /// 影のように後ろに敷くフィルターで、元の絵も重ねて出すか。オフなら、足した分だけを出す
    public var overlaysOriginal = true
    /// `@input` に書いた、追加の映像の入力。上から順
    public internal(set) var inputs: [UUID?] = []
    /// 設定（`@param` の名前）につないだ、数を出すノード
    public internal(set) var valueInputs: [String: UUID] = [:]

    init(id: UUID = UUID(), filterID: UUID) {
        self.id = id
        self.filterID = filterID
    }
}

extension Graph {
    public func stage(_ id: UUID) -> FilterStage? { nodes.lazy.flatMap(\.stages).first { $0.id == id } }

    /// `socket` が、エフェクトの設定か追加の入力なら、そのエフェクト
    public func stage(at socket: InputSocket) -> FilterStage? {
        switch socket.port {
        case .value(let stage, _), .extra(let stage, _): self[socket.node]?.stages.first { $0.id == stage }
        case .image, .toggle: nil
        }
    }

    public mutating func updateStage(_ id: UUID, _ change: (inout FilterStage) -> Void) {
        guard let node = nodes.first(where: { $0.stages.contains { $0.id == id } }) else { return }
        update(node.id) { node in
            guard let index = node.stages.firstIndex(where: { $0.id == id }) else { return }
            change(&node.stages[index])
        }
    }

    /// 同じノードの中で、かける順を変える。
    /// - Parameter index: 動かす前の並びで、この番号のエフェクトの前に入れる
    public mutating func moveStage(_ id: UUID, in node: UUID, to index: Int) {
        update(node) { node in
            guard let from = node.stages.firstIndex(where: { $0.id == id }), (0...node.stages.count).contains(index) else { return }
            let stage = node.stages.remove(at: from)
            node.stages.insert(stage, at: index > from ? index - 1 : index)
        }
    }

    /// フィルターのノード `id` を、別のフィルターのノード `target` に積む。`id` のあったところは前後をつなぎ直す。
    ///
    /// ノードのスイッチは `target` のものに従う。違う周期につないでいたときは、いつもかかってしまわないようにオフにする。
    /// - Parameter index: `target` の、この番号のエフェクトの前に入れる
    @discardableResult
    public mutating func stack(_ id: UUID, onto target: UUID, at index: Int) -> Bool {
        guard id != target, let node = self[id], let base = self[target], node.isFilter, base.isFilter,
              (0...base.stages.count).contains(index) else { return false }
        var stages = node.stages
        let losesCycle = node.switchInput != nil && node.switchInput != base.switchInput
        if losesCycle || (node.switchInput == nil && !node.isSwitchedOn) {
            for index in stages.indices { stages[index].isSwitchedOn = false }
        }
        remove(id)
        for index in stages.indices {
            // 積む先の映像を使っていた入力は、輪になるので外す
            stages[index].inputs = stages[index].inputs.map { input in
                let input = input == id ? node.mainInput : input
                return input.flatMap { isUsed(target, by: $0) ? nil : $0 }
            }
        }
        update(target) { $0.stages.insert(contentsOf: stages, at: index) }
        return true
    }

    /// エフェクトを 1 つ、別のノードに分ける。見た目がなるべく変わらないように、先頭なら元のノードの前、ほかは後ろに挟む。
    /// スイッチは元のノードと同じになる。
    /// - Returns: 分けたノード。エフェクトが 1 つしかなければ、何もせずに nil
    @discardableResult
    public mutating func split(_ id: UUID, x: Double, y: Double) -> UUID? {
        guard let old = nodes.first(where: { $0.stages.contains { $0.id == id } }), old.stages.count > 1,
              let index = old.stages.firstIndex(where: { $0.id == id }) else { return nil }
        var node = Node(kind: .filter([old.stages[index]]), x: x, y: y)
        node.isMuted = old.isMuted
        node.switchInput = old.switchInput
        update(old.id) { $0.stages.remove(at: index) }
        if index > 0 {
            insert(node, after: old.id)
        } else {
            node.inputs = [old.mainInput]
            add(node)
            update(old.id) { $0.inputs = [node.id] }
        }
        return node.id
    }
}
