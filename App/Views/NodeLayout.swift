import MinamoCore
import SwiftUI

/// ノードの中の並び。絵と、つかめる場所の判定が必ず一致するように、どちらもここから計算する。
///
/// 上から、見出し → 映像の入口 → 出口 → スイッチ → 設定項目。入口が出口より上にあるので、線をまっすぐにすると、左上から右下へ流れる。
/// フィルターでは、設定項目の代わりに、積んだエフェクトの見出しと設定項目が上から順に並ぶ。
/// スイッチとフィルターの設定項目は、「値」や周期をつなぐ入口も兼ねる。
@MainActor
struct NodeLayout {
    enum Row: Equatable {
        case output(String)
        /// 知らせ。押すと全文が出る
        case message(String)
        case setting(SourceSetting)
        /// ノードのスイッチ
        case toggle
        /// 積んだエフェクトの見出し。押すと設定項目を開け閉めし、上下に動かすと順が変わる
        case stage(FilterStage)
        /// エフェクトの追加の映像の入口
        case extra(FilterStage, Int, String)
        /// 後ろに敷くエフェクトの、元の絵も重ねるかのスイッチ
        case original(FilterStage)
        case parameter(FilterStage, FilterDefinition.Parameter)
        /// エフェクトを積むボタン
        case addStage
        /// 「値」ノードの数。出口も兼ねる
        case value(String)
        /// 「周期」ノードの、最小と最大がある設定
        case range(String, CycleSettings.Field, CycleSettings.Field)
        /// 「周期」ノードの次の回を、今すぐ始めるボタン
        case fire(String, symbol: String)
        case input(Int, String)
    }

    /// ソースの設定項目
    enum SourceSetting: Equatable {
        /// 押すと候補から選べる
        case choice(Choice, label: String, value: String)
        case flip(Bool)
        case image(path: String)
        case color(ColorSettings)
    }

    enum Choice: Equatable { case server, alpha }

    static let width: CGFloat = 200
    static let header: CGFloat = 28
    static let row: CGFloat = 24
    static let bottom: CGFloat = 6
    /// エフェクトの見出しの、スイッチと、設定を共有している数
    static let stageSwitchWidth: CGFloat = 36
    static let sharedWidth: CGFloat = 30
    /// ソースの見出しの右端の、ロックのボタン
    static let lockWidth: CGFloat = 30

    let node: Node
    let rows: [Row]

    init(_ node: Node, studio: Studio) {
        self.node = node
        switch node.kind {
        case .source(let item):
            let source = studio.document.source(item.sourceID)
            var rows: [Row] = [.output(source?.kind.label ?? ""), .toggle]
            rows += (source.map { Self.settings($0.kind) } ?? []).map { .setting($0) }
            if let message = studio.frameInfo.statuses[item.sourceID]?.message { rows.append(.message(message)) }
            self.rows = rows
        case .filter(let stages):
            rows = [.input(0, "映像"), .output("映像"), .toggle] + stages.flatMap { Self.rows($0, studio: studio) } + [.addStage]
        case .merge:
            let graph = studio.document.currentScene.graph
            rows = node.inputs.enumerated().map { index, id in
                .input(index, id.flatMap { graph[$0] }.map { studio.pathTitle(of: $0, in: graph) } ?? "")
            } + [.input(node.inputs.count, node.inputs.isEmpty ? "ここにつなぐ" : "いちばん後ろに追加"), .output("映像"), .toggle]
        case .output:
            rows = [.input(0, "映像")]
        case .value(let value):
            rows = [.value(value.formatted(.number.precision(studio.isCoarseValue(node.id) ? .fractionLength(0...2) : .fractionLength(2...3))))]
        case .cycle:
            let reading = studio.cycles[node.id]
            let status = reading.map { "あと\(Self.duration($0.remaining))" } ?? ""
            rows = [
                .output(status), .range("間隔（秒）", .intervalMinimum, .intervalMaximum), .range("値", .valueMinimum, .valueMaximum),
                .fire("今すぐ選び直す", symbol: "arrow.clockwise"),
            ]
        case .switchCycle:
            let reading = studio.cycles[node.id]
            let status = reading.map { $0.isActive ? "オン" : "オフ・あと\(Self.duration($0.remaining))" } ?? ""
            rows = [
                .output(status), .range("間隔（秒）", .intervalMinimum, .intervalMaximum), .range("長さ（秒）", .lengthMinimum, .lengthMaximum),
                .fire("今すぐ試す", symbol: "play.fill"),
            ]
        }
    }

    private static func rows(_ stage: FilterStage, studio: Studio) -> [Row] {
        let file = studio.document.filter(stage.filterID)?.file
        let entry = file.flatMap(studio.filterEntry), definition = entry?.definition
        var rows: [Row] = [.stage(stage)]
        if let error = entry?.error {
            let state = definition == nil ? "エラーのため、このフィルターは効いていません。ファイルを直して保存すると、また効きます。"
                : "エラーのため、直す前の内容で動いています。ファイルを直して保存すると、反映されます。"
            rows.append(.message("\(state)\n\n\(error)"))
        } else if entry == nil, let file, !studio.filterEntries.isEmpty {
            rows.append(.message("\(file) が見つかりません。ファイルを戻すと、また使えます。"))
        }
        guard stage.isExpanded else { return rows }
        // 定義が読めない間も、つながっている線は見えるようにする
        let labels = definition?.inputs.map(\.label) ?? []
        let count = max(labels.count, (stage.inputs.lastIndex { $0 != nil } ?? -1) + 1)
        rows += (0..<count).map { .extra(stage, $0, labels.indices.contains($0) ? labels[$0] : "入力 \($0 + 2)") }
        if definition?.drawsBehind == true { rows.append(.original(stage)) }
        return rows + (definition?.parameters ?? []).map { .parameter(stage, $0) }
    }

    private static func duration(_ seconds: Double) -> String {
        let seconds = Int(seconds)
        return seconds < 120 ? "\(seconds)秒" : "\(seconds / 60)分\(seconds % 60)秒"
    }

    private static func settings(_ kind: SourceKind) -> [SourceSetting] {
        switch kind {
        case .syphon(let settings):
            let server = SyphonServer(appName: settings.appName, serverName: settings.serverName)
            return [
                .choice(.server, label: "出力元", value: settings.isUnselected ? "選んでください" : server.label),
                .choice(.alpha, label: "透過", value: settings.alpha.label),
                .flip(settings.flipsVertically),
            ]
        case .image(let settings): return [.image(path: settings.path)]
        case .color(let settings): return [.color(settings)]
        }
    }

    var height: CGFloat { Self.header + CGFloat(rows.count) * Self.row + Self.bottom }
    var frame: CGRect { CGRect(x: node.x, y: node.y, width: Self.width, height: height) }

    func frame(ofRow index: Int) -> CGRect {
        CGRect(x: node.x, y: node.y + Self.header + CGFloat(index) * Self.row, width: Self.width, height: Self.row)
    }

    static let rangeWidth: CGFloat = 40
    static let rangeGap: CGFloat = 14

    /// 最小と最大の、つかめる場所。`row` は左右の余白を除いた行
    static func rangeFrames(in row: CGRect) -> (minimum: CGRect, maximum: CGRect) {
        let maximum = CGRect(x: row.maxX - rangeWidth, y: row.minY, width: rangeWidth, height: row.height)
        return (maximum.offsetBy(dx: -rangeWidth - rangeGap, dy: 0), maximum)
    }

    /// エフェクトの見出しの中の、押せる場所。`row` は左右の余白を除いた行
    static func stageFrames(in row: CGRect) -> (toggle: CGRect, shared: CGRect) {
        let toggle = CGRect(x: row.maxX - stageSwitchWidth, y: row.minY, width: stageSwitchWidth, height: row.height)
        return (toggle, CGRect(x: toggle.minX - sharedWidth, y: row.minY, width: sharedWidth, height: row.height))
    }

    /// 積んだエフェクトの上端の高さ。最後に、積むボタンの上端が入る
    var stageEdges: [CGFloat] {
        rows.enumerated().compactMap { index, row in
            switch row {
            case .stage, .addStage: frame(ofRow: index).minY
            default: nil
            }
        }
    }

    /// `y` で離したときに、何番目のエフェクトの前に入るか。エフェクトの行より上なら nil
    func stageIndex(atY y: CGFloat) -> Int? {
        let edges = stageEdges
        guard let first = edges.first, y >= first else { return nil }
        return zip(edges, edges.dropFirst()).count { ($0 + $1) / 2 < y }
    }

    var lockFrame: CGRect? {
        guard node.isSource else { return nil }
        return CGRect(x: frame.maxX - Self.lockWidth, y: node.y, width: Self.lockWidth, height: Self.header)
    }

    /// ノードの名前。ダブルクリックで変えられる
    var nameFrame: CGRect? {
        if node.kind == .output { return nil }
        let end = lockFrame?.minX ?? frame.maxX - 8
        return CGRect(x: node.x + 24, y: node.y, width: end - node.x - 24, height: Self.header)
    }

    /// 「レイヤー合成」の、その高さにある入力の番号。
    func inputIndex(atY y: CGFloat) -> Int {
        guard let first = rows.firstIndex(where: { if case .input = $0 { true } else { false } }) else { return 0 }
        let index = Int(((y - frame(ofRow: first).minY) / Self.row).rounded(.down))
        return min(max(index, 0), max(node.inputs.count - 1, 0))
    }

    var outputSocket: CGPoint? {
        rows.firstIndex { switch $0 { case .output, .value: true; default: false } }
            .map { CGPoint(x: frame.maxX, y: frame(ofRow: $0).midY) }
    }

    /// 整列に使う寸法
    var shape: NodeShape {
        NodeShape(
            height: height, output: outputSocket.map { Double($0.y) - node.y } ?? 0,
            inputs: Dictionary(uniqueKeysWithValues: (inputSockets + foldedSockets).map { ($0.socket.port, Double($0.point.y) - node.y) }))
    }

    func point(of socket: InputSocket) -> CGPoint? { (inputSockets + foldedSockets).first { $0.socket == socket }?.point }

    var inputSockets: [(socket: InputSocket, point: CGPoint)] {
        rows.enumerated().compactMap { row, value in
            let socket: InputSocket
            switch value {
            case .input(let index, _): socket = InputSocket(node: node.id, index: index)
            case .toggle: socket = InputSocket(switchOf: node.id)
            case .extra(let stage, let index, _): socket = InputSocket(node: node.id, stage: stage.id, input: index)
            case .parameter(let stage, let parameter): socket = InputSocket(node: node.id, stage: stage.id, parameter: parameter.name)
            case .output, .message, .stage, .original, .addStage, .setting, .value, .range, .fire: return nil
            }
            return (socket, CGPoint(x: node.x, y: frame(ofRow: row).midY))
        }
    }

    /// 設定項目を閉じたエフェクトの、つないである入口。線が見えなくならないように、見出しに集める。開くまでつかめない
    var foldedSockets: [(socket: InputSocket, point: CGPoint)] {
        rows.enumerated().flatMap { row, value -> [(socket: InputSocket, point: CGPoint)] in
            guard case .stage(let stage) = value, !stage.isExpanded else { return [] }
            let sockets = stage.inputs.indices.filter { stage.inputs[$0] != nil }.map { InputSocket(node: node.id, stage: stage.id, input: $0) }
                + stage.valueInputs.keys.sorted().map { InputSocket(node: node.id, stage: stage.id, parameter: $0) }
            return sockets.map { ($0, CGPoint(x: node.x, y: frame(ofRow: row).midY)) }
        }
    }
}

extension Studio {
    func title(of node: Node) -> String { node.name ?? defaultTitle(of: node) }

    /// 名前を付けていないときに出す名前
    func defaultTitle(of node: Node) -> String {
        switch node.kind {
        case .source(let item): document.source(item.sourceID)?.name ?? ""
        case .filter(let stages): stages.map { filterTitle($0.filterID) }.joined(separator: "・")
        case .merge: "レイヤー合成"
        case .output: "最終出力"
        case .value: "値"
        case .cycle: "数値の周期"
        case .switchCycle: "オン・オフの周期"
        }
    }

    /// 「周期」ノードの上に出す数
    func text(of field: CycleSettings.Field, in settings: CycleSettings, node: UUID) -> String {
        let digits = switch field {
        case .intervalMinimum, .intervalMaximum: 0...1
        case .lengthMinimum, .lengthMaximum: 0...2
        case .valueMinimum, .valueMaximum: isCoarseValue(node) ? 0...1 : 2...2
        }
        return settings[field].formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    /// 「周期」ノードの数を、端から端までドラッグしたときに変わる量と、止める細かさ
    func dragScale(of field: CycleSettings.Field, node: UUID, from value: Double) -> (span: Double, step: Double) {
        switch field {
        case .intervalMinimum, .intervalMaximum: value < 10 ? (20, 0.1) : (200, 1)
        case .lengthMinimum, .lengthMaximum: (10, 0.1)
        case .valueMinimum, .valueMaximum: (valueSpan(node), isCoarseValue(node) ? 1 : 0.01)
        }
    }

    /// 「値」や「周期」の数を端から端までドラッグしたときに変わる量。つないだ設定のうち、いちばん細かいものに合わせる。
    func valueSpan(_ id: UUID) -> Double {
        let graph = document.currentScene.graph
        return graph.links.filter { $0.from == id }.compactMap { parameter(at: $0.to) }.map { $0.maximum - $0.minimum }.min() ?? 1
    }

    /// 小数がいらないくらい、範囲の広い設定につないでいるか
    func isCoarseValue(_ id: UUID) -> Bool { valueSpan(id) > FilterDefinition.Parameter.coarseSpan }

    /// `socket` が受け取る設定
    func parameter(at socket: InputSocket) -> FilterDefinition.Parameter? {
        guard case .value(_, let name) = socket.port, let stage = document.currentScene.graph.stage(at: socket),
              let file = document.filter(stage.filterID)?.file else { return nil }
        return filterEntry(file)?.definition?.parameters.first { $0.name == name }
    }

    /// 「赤い札 › 影」のように、元のソースから書いた名前。
    func pathTitle(of node: Node, in graph: Graph) -> String {
        var origin = node
        while origin.isFilter, let previous = origin.mainInput.flatMap({ graph[$0] }) { origin = previous }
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
    private static let zoomSteps: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    enum ZoomDirection { case `in`, out }

    /// ノードの上に出している入力欄を閉じる。見ている場所を変えると、欄だけが元の場所に残ってしまうため。
    @ObservationIgnored var finishEditing: () -> Void = {}

    var zoom: CGFloat = 1
    var offset = CGPoint.zero
    var size = CGSize.zero
    /// 引いている途中の線
    var pending: PendingLink?
    /// 範囲選択の枠（ノードの座標）
    var selectionBox: CGRect?
    /// 離すと挟まる線
    var insertionTarget: NodeLink?
    /// 上下に動かしている「レイヤー合成」の入力
    var movingInput: InputSocket?
    /// 上下に動かしているエフェクト
    var movingStage: UUID?
    /// 離すとエフェクトが入るところ
    var stackTarget: StackTarget?

    struct StackTarget: Equatable {
        var node: UUID
        /// 何番目のエフェクトの前か
        var index: Int
    }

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

    /// 画面の中央を動かさずに、決まった刻みで 1 段拡大・縮小する。
    func stepZoom(_ direction: ZoomDirection) {
        // 全体表示などで刻みとほぼ同じ率になっているときに、見た目の変わらない段を踏まない
        let next = switch direction {
        case .in: Self.zoomSteps.first { $0 > zoom + 0.01 }
        case .out: Self.zoomSteps.last { $0 < zoom - 0.01 }
        }
        if let next { setZoom(next) }
    }

    func resetZoom() { setZoom(1) }

    private func setZoom(_ value: CGFloat) {
        finishEditing()
        zoom(by: value / zoom, at: CGPoint(x: size.width / 2, y: size.height / 2))
    }

    /// 足したノードが見えていなければ、全体を表示する。
    func reveal(_ id: UUID?, in layouts: [NodeLayout]) {
        guard let frame = layouts.first(where: { $0.node.id == id })?.frame else { return }
        if !CGRect(origin: .zero, size: size).contains(toView(frame)) { fit(layouts) }
    }

    /// すべてのノードが見えるようにする。
    func fit(_ layouts: [NodeLayout]) {
        guard let first = layouts.first, size.width > 0, size.height > 0 else { return }
        finishEditing()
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

    private var points: [CGPoint] {
        (0...40).map { step in
            let t = CGFloat(step) / 40, u = 1 - t
            let a = u * u * u, b = 3 * u * u * t, c = 3 * u * t * t, d = t * t * t
            return CGPoint(
                x: a * start.x + b * control1.x + c * control2.x + d * end.x,
                y: a * start.y + b * control1.y + c * control2.y + d * end.y)
        }
    }

    /// `rect` の中を通っているときの、中心からの近さ。通っていなければ nil
    func distance(through rect: CGRect) -> CGFloat? {
        points.compactMap { rect.contains($0) ? hypot($0.x - rect.midX, $0.y - rect.midY) : nil }.min()
    }

    func distance(to point: CGPoint) -> CGFloat {
        let points = points
        return zip(points, points.dropFirst()).map { a, b in
            let dx = b.x - a.x, dy = b.y - a.y, length = dx * dx + dy * dy
            let t = length > 0 ? min(max(((point.x - a.x) * dx + (point.y - a.y) * dy) / length, 0), 1) : 0
            return hypot(a.x + t * dx - point.x, a.y + t * dy - point.y)
        }
        .min() ?? .infinity
    }
}
