import Foundation

/// コピーしたノード。別のシーンにも貼れるように、使っているソースとフィルターの設定も一緒に持つ。
public struct NodeClip: Codable, Equatable, Sendable {
    public var nodes: [Node]
    public var sources: [Source]
    public var filters: [FilterInstance]
    /// 選ばずに置いてきた、数を出すノードの数。貼った先に線がなくても、見た目が変わらないようにする
    public var values: [UUID: Double]
}

extension Document {
    /// 今のシーンのノードをコピーする。最終出力は含めない。コピーするものがなければ nil
    public func clip(_ ids: Set<UUID>) -> NodeClip? {
        let nodes = currentScene.graph.nodes.filter { ids.contains($0.id) && $0.kind != .output }
        guard !nodes.isEmpty else { return nil }
        let sourceIDs = Set(nodes.compactMap { $0.item?.sourceID }), filterIDs = Set(nodes.flatMap(\.stages).map(\.filterID))
        let values = Set(nodes.flatMap(\.stages).flatMap(\.valueInputs.values)).subtracting(nodes.map(\.id))
        return NodeClip(
            nodes: nodes, sources: sources.filter { sourceIDs.contains($0.id) }, filters: filters.filter { filterIDs.contains($0.id) },
            values: Dictionary(uniqueKeysWithValues: values.compactMap { id in currentScene.graph[id]?.number.map { (id, $0) } }))
    }

    /// 今のシーンに貼る。貼ったものどうしの線だけをつなぎ、線の途中に挟めるように、外の映像とはつながない。
    /// スイッチや設定につないだノードは、同じシーンにあればつないだままにする。
    /// - Parameter linked: 設定を元と共有する。元が残っていないものは、新しく作る
    /// - Returns: 貼ったノード
    @discardableResult
    public mutating func paste(_ clip: NodeClip, linked: Bool = false, offset: (x: Double, y: Double)) -> Set<UUID> {
        let existing = Set(currentScene.graph.nodes.filter(\.isControl).map(\.id))
        let copies = Dictionary(clip.nodes.map { ($0.id, UUID()) }, uniquingKeysWith: { first, _ in first })
        var pasted: Set<UUID> = []
        for original in clip.nodes {
            var node = original
            node.id = copies[original.id]!
            node.x += offset.x
            node.y += offset.y
            node.mapImageInputs { copies[$0] }
            func control(_ id: UUID) -> UUID? { copies[id] ?? (existing.contains(id) ? id : nil) }
            node.switchInput = original.switchInput.flatMap(control)
            // 周期を置いてきたノードが、オンのままにならないようにする
            if original.switchInput != nil, node.switchInput == nil { node.isSwitchedOn = false }
            switch node.kind {
            case .source(var item):
                item.id = node.id
                item.isLocked = false
                if !linked || source(item.sourceID) == nil {
                    guard var source = clip.sources.first(where: { $0.id == item.sourceID }) else { continue }
                    source.id = UUID()
                    source.name = uniqueSourceName(source.name)
                    sources.append(source)
                    item.sourceID = source.id
                }
                node.kind = .source(item)
            case .filter(var stages):
                for index in stages.indices {
                    let original = stages[index]
                    stages[index].id = UUID()
                    stages[index].valueInputs = original.valueInputs.compactMapValues(control)
                    guard !linked || filter(original.filterID) == nil,
                          var filter = clip.filters.first(where: { $0.id == original.filterID }) else { continue }
                    filter.id = UUID()
                    for (name, id) in original.valueInputs where stages[index].valueInputs[name] == nil {
                        if let value = clip.values[id] { filter.values[name] = value }
                    }
                    filters.append(filter)
                    stages[index].filterID = filter.id
                }
                stages.removeAll { filter($0.filterID) == nil }
                if stages.isEmpty { continue }
                node.stages = stages
            case .merge: node.inputs.removeAll { $0 == nil }
            case .value, .cycle, .switchCycle: break
            case .output: continue
            }
            updateGraph { $0.add(node) }
            pasted.insert(node.id)
        }
        return pasted
    }
}
