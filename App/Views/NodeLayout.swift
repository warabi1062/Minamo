import MinamoCore
import SwiftUI

/// ノードの中の並び。絵と、つかめる場所の判定が必ず一致するように、どちらもここから計算する。
///
/// 上から、見出し → 出口 → 設定項目 → 入口。
@MainActor
struct NodeLayout {
    enum Row: Equatable {
        case output(String)
        case error(String)
        case parameter(FilterDefinition.Parameter)
        case input(Int, String)
    }

    static let width: CGFloat = 200
    static let header: CGFloat = 28
    static let row: CGFloat = 24
    static let bottom: CGFloat = 6
    /// 見出しの右端の、オン・オフのボタン
    static let muteWidth: CGFloat = 28

    let node: Node
    let rows: [Row]

    init(_ node: Node, studio: Studio) {
        self.node = node
        // 定義が読めない間も、つながっている線は見えるようにする
        func inputs(_ labels: [String]) -> [Row] {
            let count = max(labels.count, (node.inputs.lastIndex { $0 != nil } ?? -1) + 1)
            return (0..<count).map { .input($0, labels.indices.contains($0) ? labels[$0] : "入力 \($0 + 1)") }
        }
        switch node.kind {
        case .source(let item):
            rows = [.output(studio.document.source(item.sourceID)?.kind.label ?? "")]
        case .filter(let id):
            let entry = studio.document.filter(id).flatMap { studio.filterEntry($0.file) }
            var rows: [Row] = [.output("映像")]
            if entry == nil {
                rows.append(.error("ファイルがありません"))
            } else if entry?.error != nil {
                rows.append(.error("エラーがあります"))
            }
            rows += (entry?.definition?.parameters ?? []).map { .parameter($0) }
            rows += inputs(["映像"] + (entry?.definition?.inputs.map(\.label) ?? []))
            self.rows = rows
        case .merge:
            let graph = studio.document.currentScene.graph
            rows = [.output("映像")] + node.inputs.enumerated().map { index, id in
                .input(index, id.flatMap { graph[$0] }.map { studio.pathTitle(of: $0, in: graph) } ?? "")
            } + [.input(node.inputs.count, node.inputs.isEmpty ? "ここにつなぐ" : "いちばん後ろに追加")]
        case .output:
            rows = inputs(["映像"])
        }
    }

    var height: CGFloat { Self.header + CGFloat(rows.count) * Self.row + Self.bottom }
    var frame: CGRect { CGRect(x: node.x, y: node.y, width: Self.width, height: height) }

    func frame(ofRow index: Int) -> CGRect {
        CGRect(x: node.x, y: node.y + Self.header + CGFloat(index) * Self.row, width: Self.width, height: Self.row)
    }

    var muteFrame: CGRect? {
        if node.kind == .output { return nil }
        return CGRect(x: frame.maxX - Self.muteWidth, y: node.y, width: Self.muteWidth, height: Self.header)
    }

    var outputSocket: CGPoint? {
        rows.firstIndex { if case .output = $0 { true } else { false } }
            .map { CGPoint(x: frame.maxX, y: frame(ofRow: $0).midY) }
    }

    func inputSocket(_ index: Int) -> CGPoint? {
        rows.firstIndex { if case .input(index, _) = $0 { true } else { false } }
            .map { CGPoint(x: node.x, y: frame(ofRow: $0).midY) }
    }

    var inputSockets: [(socket: InputSocket, point: CGPoint)] {
        rows.enumerated().compactMap { row, value in
            guard case .input(let index, _) = value else { return nil }
            return (InputSocket(node: node.id, index: index), CGPoint(x: node.x, y: frame(ofRow: row).midY))
        }
    }
}

extension Studio {
    func title(of node: Node) -> String {
        switch node.kind {
        case .source(let item): document.source(item.sourceID)?.name ?? ""
        case .filter(let id): document.title(ofFilter: id)
        case .merge: "重ねる"
        case .output: "最終出力"
        }
    }

    /// 「赤い札 › 影」のように、元のソースから書いた名前。
    func pathTitle(of node: Node, in graph: Graph) -> String {
        var origin = node
        while origin.filterID != nil, let previous = origin.mainInput.flatMap({ graph[$0] }) { origin = previous }
        return origin.id == node.id ? title(of: node) : "\(title(of: origin)) › \(title(of: node))"
    }

    /// 今のシーンのノード。後ろにあるものほど手前に描く
    var nodeLayouts: [NodeLayout] {
        let layouts = document.currentScene.graph.nodes.map { NodeLayout($0, studio: self) }
        return layouts.filter { !selectedNodeIDs.contains($0.node.id) } + layouts.filter { selectedNodeIDs.contains($0.node.id) }
    }
}

/// ノード編集の見ている場所と、ドラッグの途中の状態。
@MainActor
@Observable
final class NodeEditorState {
    static let zoomRange: ClosedRange<CGFloat> = 0.25...2

    var zoom: CGFloat = 1
    var offset = CGPoint.zero
    var size = CGSize.zero
    /// 引いている途中の線
    var pending: PendingLink?
    /// 範囲選択の枠（ノードの座標）
    var selectionBox: CGRect?
    /// 離すと挟まる線
    var insertionTarget: NodeLink?

    struct PendingLink {
        /// nil なら、入口から逆向きに引いている
        var from: UUID?
        /// もともとつながっていたところ、または逆向きに引き始めた入口
        var socket: InputSocket?
        var end: CGPoint
    }

    func toView(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * zoom + offset.x, y: point.y * zoom + offset.y) }
    func toModel(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - offset.x) / zoom, y: (point.y - offset.y) / zoom) }
    func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }

    /// `point`（画面の座標）の下にあるものを動かさずに拡大縮小する。
    func zoom(by factor: CGFloat, at point: CGPoint) {
        let anchor = toModel(point)
        zoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        offset = CGPoint(x: point.x - anchor.x * zoom, y: point.y - anchor.y * zoom)
    }

    /// すべてのノードが見えるようにする。
    func fit(_ layouts: [NodeLayout]) {
        guard let first = layouts.first, size.width > 0, size.height > 0 else { return }
        let bounds = layouts.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        let scale = min((size.width - 60) / bounds.width, (size.height - 50) / bounds.height)
        zoom = min(max(scale, Self.zoomRange.lowerBound), 1)
        offset = CGPoint(x: size.width / 2 - bounds.midX * zoom, y: size.height / 2 - bounds.midY * zoom)
    }
}

/// ソケットの間の線。
struct LinkCurve {
    var start: CGPoint
    var end: CGPoint

    private var reach: CGFloat { max(abs(end.x - start.x) / 2, min(40, hypot(end.x - start.x, end.y - start.y) / 2)) }
    private var control1: CGPoint { CGPoint(x: start.x + reach, y: start.y) }
    private var control2: CGPoint { CGPoint(x: end.x - reach, y: end.y) }

    var path: Path {
        Path {
            $0.move(to: start)
            $0.addCurve(to: end, control1: control1, control2: control2)
        }
    }

    /// `rect` の中を通っているときの、中心からの近さ。通っていなければ nil
    func distance(through rect: CGRect) -> CGFloat? {
        (0...40).compactMap { step in
            let t = CGFloat(step) / 40, u = 1 - t
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            let point = CGPoint(
                x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                y: a * start.y + b * control1.y + c * control2.y + d * end.y)
            return rect.contains(point) ? hypot(point.x - rect.midX, point.y - rect.midY) : nil
        }
        .min()
    }
}
