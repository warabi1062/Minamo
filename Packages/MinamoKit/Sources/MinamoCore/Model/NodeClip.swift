import Foundation

/// Copied nodes, along with the sources and filter settings they use, so that they can be pasted into other scenes.
public struct NodeClip: Codable, Equatable, Sendable {
    public var nodes: [Node]
    public var sources: [Source]
    public var filters: [FilterInstance]
    /// The numbers of number nodes that weren't selected. Keeps the look unchanged even though their links are cut
    public var values: [UUID: Double]
}

extension Document {
    /// Copies nodes of the current scene, except the final output. nil if there is nothing to copy
    public func clip(_ ids: Set<UUID>) -> NodeClip? {
        let nodes = currentScene.graph.nodes.filter { ids.contains($0.id) && $0.kind != .output }
        guard !nodes.isEmpty else { return nil }
        let sourceIDs = Set(nodes.compactMap { $0.item?.sourceID }), filterIDs = Set(nodes.compactMap(\.effect?.filterID))
        let values = Set(nodes.flatMap(\.valueInputs.values)).subtracting(nodes.map(\.id))
        return NodeClip(
            nodes: nodes, sources: sources.filter { sourceIDs.contains($0.id) }, filters: filters.filter { filterIDs.contains($0.id) },
            values: Dictionary(uniqueKeysWithValues: values.compactMap { id in currentScene.graph[id]?.number.map { (id, $0) } }))
    }

    /// Pastes into the current scene. Only links among the pasted nodes are kept.
    /// - Parameter linked: Shares settings with the originals, and keeps links from effects and from nodes that drive switches and parameters if they are in the same scene.
    ///     Settings that no longer exist are created anew
    /// - Returns: The pasted nodes
    @discardableResult
    public mutating func paste(_ clip: NodeClip, linked: Bool = false, offset: (x: Double, y: Double)) -> Set<UUID> {
        let shared = !linked ? [] : Set(currentScene.graph.nodes.filter { $0.isControl || $0.isEffect }.map(\.id))
        let copies = Dictionary(clip.nodes.map { ($0.id, UUID()) }, uniquingKeysWith: { first, _ in first })
        var pasted: Set<UUID> = []
        for original in clip.nodes {
            var node = original
            node.id = copies[original.id]!
            node.x += offset.x
            node.y += offset.y
            node.mapImageInputs { copies[$0] }
            func control(_ id: UUID) -> UUID? { copies[id] ?? (shared.contains(id) ? id : nil) }
            node.switchInput = original.switchInput.flatMap(control)
            node.effects = original.effects.compactMap(control)
            // Don't leave a node on after it is cut off from its cycle
            if original.switchInput != nil, node.switchInput == nil { node.isSwitchedOn = false }
            let inputs = original.valueInputs
            node.valueInputs = inputs.compactMapValues(control)
            /// The numbers of parameters that were cut off from their number nodes
            let kept = inputs.filter { node.valueInputs[$0.key] == nil }.compactMapValues { clip.values[$0] }
            switch node.kind {
            case .source(var item):
                item.id = node.id
                item.isLocked = false
                if !linked || source(item.sourceID) == nil {
                    guard var source = clip.sources.first(where: { $0.id == item.sourceID }) else { continue }
                    source.id = UUID()
                    source.name = uniqueSourceName(source.name)
                    if case .pattern(var settings) = source.kind {
                        settings.values.merge(kept) { $1 }
                        source.kind = .pattern(settings)
                    }
                    sources.append(source)
                    item.sourceID = source.id
                }
                node.kind = .source(item)
            case .effect(var effect):
                if !linked || filter(effect.filterID) == nil {
                    guard var filter = clip.filters.first(where: { $0.id == effect.filterID }) else { continue }
                    filter.id = UUID()
                    filter.values.merge(kept) { $1 }
                    filters.append(filter)
                    effect.filterID = filter.id
                }
                node.kind = .effect(effect)
            case .merge: node.inputs.removeAll { $0 == nil }
            case .stack, .value, .cycle, .switchCycle: break
            case .output: continue
            }
            updateGraph { $0.add(node) }
            pasted.insert(node.id)
        }
        return pasted
    }
}
