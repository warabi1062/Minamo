import Foundation

/// エフェクトのノードの中身。「エフェクト合成」につなぐと、その映像にかかる。
///
/// `@input` に書いた追加の映像の入力は `Node.inputs` が、スイッチは `Node` が持つ。
public struct Effect: Codable, Equatable, Sendable {
    /// `Document.filters` にある設定の ID。複数のノードから同じ設定を使える
    public internal(set) var filterID: UUID
    /// 設定項目を見せているか
    public var isExpanded = true
    /// 影のように後ろに敷くフィルターで、元の絵も重ねて出すか。オフなら、足した分だけを出す
    public var overlaysOriginal = true
    /// 設定（`@param` の名前）につないだ、数を出すノード
    public internal(set) var valueInputs: [String: UUID] = [:]

    init(filterID: UUID) { self.filterID = filterID }
}

extension Graph {
    public mutating func updateEffect(_ id: UUID, _ change: (inout Effect) -> Void) {
        update(id) { node in
            guard var effect = node.effect else { return }
            change(&effect)
            node.kind = .effect(effect)
        }
    }

    /// 置いてあるエフェクトを、映像の線の途中でかける。間に「エフェクト合成」を作る。
    /// - Returns: 作った「エフェクト合成」。つなげないところなら、何も変えずに nil
    mutating func apply(effect id: UUID, on link: NodeLink) -> UUID? {
        guard let effect = self[id], effect.isEffect else { return nil }
        var copy = self
        let stack = Node(kind: .stack([]), x: effect.x, y: effect.y)
        copy.add(stack)
        guard copy.insert(existing: stack.id, into: link) != nil, copy.connect(id, to: InputSocket(node: stack.id, effect: 0)) else { return nil }
        self = copy
        return stack.id
    }
}

// MARK: 前の版の設定の読み込み

/// 保存したノード 1 つ。フィルターのノードにエフェクトを積んでいた版のものは、「エフェクト合成」とエフェクトのノードに分ける。
struct StoredNode: Decodable {
    let nodes: [Node]

    private enum CodingKeys: String, CodingKey { case id, kind, name, x, y, isMuted, switchInput, inputs, parameterLinks, isEffectOnly }
    private enum KindKeys: String, CodingKey { case filter }
    /// 1 つのノードに、いくつも積めた版
    private struct Stacked: Decodable { var _0: [Stage] }
    /// 1 つのノードにフィルターが 1 つだけだった版
    private struct Single: Decodable { var _0: UUID }
    private struct Stage: Decodable {
        var id: UUID
        var filterID: UUID
        var isSwitchedOn = true
        var isExpanded = true
        var overlaysOriginal = true
        var inputs: [UUID?] = []
        var valueInputs: [String: UUID] = [:]
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let kind = try container.nestedContainer(keyedBy: KindKeys.self, forKey: .kind)
        guard kind.contains(.filter) else {
            nodes = [try Node(from: decoder)]
            return
        }
        var stack = Node(
            id: try container.decode(UUID.self, forKey: .id), kind: .stack([]),
            x: try container.decode(Double.self, forKey: .x), y: try container.decode(Double.self, forKey: .y))
        stack.name = try container.decodeIfPresent(String.self, forKey: .name)
        stack.isMuted = try container.decode(Bool.self, forKey: .isMuted)
        stack.switchInput = try container.decodeIfPresent(UUID.self, forKey: .switchInput)
        let inputs = try container.decode([UUID?].self, forKey: .inputs)
        stack.inputs = Array(inputs.prefix(1))

        let stages: [Stage]
        if let single = try? kind.decode(Single.self, forKey: .filter) {
            stages = [Stage(
                id: UUID(), filterID: single._0,
                overlaysOriginal: try container.decodeIfPresent(Bool.self, forKey: .isEffectOnly) != true,
                inputs: Array(inputs.dropFirst()),
                valueInputs: try container.decodeIfPresent([String: UUID].self, forKey: .parameterLinks) ?? [:])]
        } else {
            stages = try kind.decode(Stacked.self, forKey: .filter)._0
        }
        let effects = stages.enumerated().map { index, stage in
            var effect = Effect(filterID: stage.filterID)
            effect.isExpanded = stage.isExpanded
            effect.overlaysOriginal = stage.overlaysOriginal
            effect.valueInputs = stage.valueInputs
            // 1 つだけだった版から直したものは、ノードと同じ ID を持っている
            var node = Node(
                id: stage.id == stack.id ? UUID() : stage.id, kind: .effect(effect),
                x: stack.x - Graph.columnWidth, y: stack.y + 130 + Double(index) * 70)
            node.isMuted = !stage.isSwitchedOn
            node.inputs = stage.inputs
            return node
        }
        stack.kind = .stack(effects.map(\.id))
        nodes = [stack] + effects
    }
}
