import Foundation

/// The contents of an effect node. It applies to a video when inserted into a video link or connected to a stack node.
///
/// The video inputs are in `Node.inputs`, and the switch belongs to `Node`.
public struct Effect: Codable, Equatable, Sendable {
    /// The ID of settings in `Document.filters`. Several nodes can use the same settings
    public internal(set) var filterID: UUID
    /// Whether the parameters are shown
    public var isExpanded = true
    /// For filters drawn behind the original, such as a shadow: whether to overlay the original. If off, only the addition is output
    public var overlaysOriginal = true
    /// The number nodes connected to the parameters, by `@param` name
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
}

// MARK: Reading settings from earlier versions

/// A saved node. In versions where filter nodes held stacks of effects, one is split into a stack node and effect nodes.
struct StoredNode: Decodable {
    let nodes: [Node]

    private enum CodingKeys: String, CodingKey { case id, kind, name, x, y, isMuted, switchInput, inputs, parameterLinks, isEffectOnly }
    private enum KindKeys: String, CodingKey { case filter }
    /// The version where a node could hold any number of effects
    private struct Stacked: Decodable { var _0: [Stage] }
    /// The version where a node held exactly one filter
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
            // Those migrated from the single-filter version have the same ID as the node
            var node = Node(
                id: stage.id == stack.id ? UUID() : stage.id, kind: .effect(effect),
                x: stack.x - Graph.columnWidth, y: stack.y + 130 + Double(index) * 70)
            node.isMuted = !stage.isSwitchedOn
            node.inputs = stage.inputs.isEmpty ? [] : [nil] + stage.inputs
            return node
        }
        stack.kind = .stack(effects.map(\.id))
        nodes = [stack] + effects
    }
}
