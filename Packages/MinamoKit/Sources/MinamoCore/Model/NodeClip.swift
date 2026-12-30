import Foundation

/// コピーしたノード。別のシーンにも貼れるように、使っているソースとフィルターの設定も一緒に持つ。
public struct NodeClip: Codable, Equatable, Sendable {
    public var nodes: [Node]
    public var sources: [Source]
    public var filters: [FilterInstance]
}

extension Document {
    /// 今のシーンのノードをコピーする。最終出力は含めない。コピーするものがなければ nil
    public func clip(_ ids: Set<UUID>) -> NodeClip? {
        let nodes = currentScene.graph.nodes.filter { ids.contains($0.id) && $0.kind != .output }
        guard !nodes.isEmpty else { return nil }
        let sourceIDs = Set(nodes.compactMap { $0.item?.sourceID }), filterIDs = Set(nodes.compactMap(\.filterID))
        return NodeClip(
            nodes: nodes, sources: sources.filter { sourceIDs.contains($0.id) }, filters: filters.filter { filterIDs.contains($0.id) })
    }

    /// 今のシーンに貼る。貼ったものどうしの線だけをつなぎ、線の途中に挟めるように、外とはつながない。
    /// - Parameter linked: 設定を元と共有する。元が残っていないものは、新しく作る
    /// - Returns: 貼ったノード
    @discardableResult
    public mutating func paste(_ clip: NodeClip, linked: Bool = false, offset: (x: Double, y: Double)) -> Set<UUID> {
        let copies = Dictionary(clip.nodes.map { ($0.id, UUID()) }, uniquingKeysWith: { first, _ in first })
        var pasted: Set<UUID> = []
        for original in clip.nodes {
            var node = original
            node.id = copies[original.id]!
            node.x += offset.x
            node.y += offset.y
            node.inputs = node.inputs.map { $0.flatMap { copies[$0] } }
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
            case .filter(let id):
                if !linked || filter(id) == nil {
                    guard var filter = clip.filters.first(where: { $0.id == id }) else { continue }
                    filter.id = UUID()
                    filters.append(filter)
                    node.kind = .filter(filter.id)
                }
            case .merge: node.inputs.removeAll { $0 == nil }
            case .output: continue
            }
            updateGraph { $0.add(node) }
            pasted.insert(node.id)
        }
        return pasted
    }
}
