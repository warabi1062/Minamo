import MinamoCore
import SwiftUI

/// ノードの中の並び。絵と、つかめる場所の判定が必ず一致するように、どちらもここから計算する。
///
/// 上から、見出し → 映像の入口 → 出口 → スイッチ → 設定項目。入口が出口より上にあるので、線をまっすぐにすると、左上から右下へ流れる。
/// エフェクトの出口は、かけた後の映像と、「エフェクト合成」につなぐものの 2 つで、
/// 片方をつなぐと、もう片方は塞がる。スイッチと設定項目は、「値」や周期をつなぐ入口も兼ねる。
@MainActor
struct NodeLayout {
    enum Row: Equatable {
        case output(String)
        /// エフェクトの、かける映像の入口と、かけた後の映像の出口
        case through
        /// エフェクトの、「エフェクト合成」につなぐ出口
        case effectOutput
        /// 知らせ。押すと全文が出る
        case message(String)
        case setting(SourceSetting)
        /// ノードのスイッチ
        case toggle
        /// 後ろに敷くエフェクトの、元の絵も重ねるかのスイッチ
        case original
        case parameter(FilterDefinition.Parameter)
        /// 「エフェクト合成」につないだエフェクト。上下に動かすと順が変わる
        case effect(Int, String)
        /// 「エフェクト合成」の、最後につなぐ入口。押すと、足すエフェクトを選べる
        case addEffect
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
    /// エフェクトの見出しの、左端の開け閉めのボタンと、右端の設定を共有している数
    static let foldWidth: CGFloat = 24
    static let sharedWidth: CGFloat = 34
    /// ソースの見出しの右端の、ロックのボタン
    static let lockWidth: CGFloat = 30

    let node: Node
    let rows: [Row]
    private let isShared: Bool
    /// 今つなげる出口。エフェクトの、残りの出口（映像なら入口も）は塞がっている
    private let availableOutputs: [Signal]

    init(_ node: Node, studio: Studio) {
        self.node = node
        availableOutputs = studio.document.currentScene.graph.availableOutputs(of: node)
        isShared = node.effect.map { studio.document.users(ofFilter: $0.filterID) > 1 } ?? false
        switch node.kind {
        case .source(let item):
            let source = studio.document.source(item.sourceID)
            var rows: [Row] = [.output(source?.kind.label ?? ""), .toggle]
            rows += (source.map { Self.settings($0.kind) } ?? []).map { .setting($0) }
            if let message = studio.frameInfo.statuses[item.sourceID]?.message { rows.append(.message(message)) }
            self.rows = rows
        case .effect(let effect):
            rows = [.through, .effectOutput, .toggle] + Self.rows(effect, inputs: Array(node.inputs.dropFirst()), studio: studio)
        case .stack(let effects):
            let graph = studio.document.currentScene.graph
            rows = [.input(0, "映像"), .output("映像"), .toggle]
                + effects.enumerated().map { .effect($0, graph[$1].map { studio.title(of: $0) } ?? "") } + [.addEffect]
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

    private static func rows(_ effect: Effect, inputs: [UUID?], studio: Studio) -> [Row] {
        let file = studio.document.filter(effect.filterID)?.file
        let entry = file.flatMap(studio.filterEntry), definition = entry?.definition
        var rows: [Row] = []
        if let error = entry?.error {
            let state = definition == nil ? "エラーのため、このフィルターは効いていません。ファイルを直して保存すると、また効きます。"
                : "エラーのため、直す前の内容で動いています。ファイルを直して保存すると、反映されます。"
            rows.append(.message("\(state)\n\n\(error)"))
        } else if entry == nil, let file, !studio.filterEntries.isEmpty {
            rows.append(.message("\(file) が見つかりません。ファイルを戻すと、また使えます。"))
        }
        guard effect.isExpanded else { return rows }
        // 定義が読めない間も、つながっている線は見えるようにする
        let labels = definition?.inputs.map(\.label) ?? []
        let count = max(labels.count, (inputs.lastIndex { $0 != nil } ?? -1) + 1)
        rows += (0..<count).map { .input($0 + 1, labels.indices.contains($0) ? labels[$0] : "入力 \($0 + 2)") }
        if definition?.drawsBehind == true { rows.append(.original) }
        return rows + (definition?.parameters ?? []).map { .parameter($0) }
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

    /// エフェクトの設定項目を開け閉めするところ
    var foldFrame: CGRect? {
        node.isEffect ? CGRect(x: node.x, y: node.y, width: Self.foldWidth, height: Self.header) : nil
    }

    /// エフェクトの設定をほかでも使っているときの、その数
    var sharedFrame: CGRect? {
        isShared ? CGRect(x: frame.maxX - Self.sharedWidth, y: node.y, width: Self.sharedWidth, height: Self.header) : nil
    }

    var lockFrame: CGRect? {
        guard node.isSource else { return nil }
        return CGRect(x: frame.maxX - Self.lockWidth, y: node.y, width: Self.lockWidth, height: Self.header)
    }

    /// ノードの名前。ダブルクリックで変えられる
    var nameFrame: CGRect? {
        if node.kind == .output { return nil }
        let end = (lockFrame ?? sharedFrame)?.minX ?? frame.maxX - 8
        return CGRect(x: node.x + 24, y: node.y, width: end - node.x - 24, height: Self.header)
    }

    /// 「レイヤー合成」の映像か、「エフェクト合成」のエフェクトの、その高さにあるものの番号。
    func inputIndex(atY y: CGFloat) -> Int {
        let first = rows.firstIndex { row in
            switch row {
            case .effect: true
            case .input: !node.isStack
            default: false
            }
        }
        guard let first else { return 0 }
        let index = Int(((y - frame(ofRow: first).minY) / Self.row).rounded(.down))
        return min(max(index, 0), max((node.isStack ? node.effects.count : node.inputs.count) - 1, 0))
    }

    var outputSockets: [(signal: Signal, point: CGPoint)] {
        rows.enumerated().compactMap { index, row in
            let signal: Signal? = switch row {
            case .output, .value: node.outputs.first
            case .through: .image
            case .effectOutput: .effect
            default: nil
            }
            return signal.flatMap { isBlocked($0) ? nil : $0 }.map { ($0, CGPoint(x: frame.maxX, y: frame(ofRow: index).midY)) }
        }
    }

    func isBlocked(_ signal: Signal) -> Bool { !availableOutputs.contains(signal) }

    /// 塞がっている●。つかめず、線もつなげない
    var blockedSockets: [(signal: Signal, point: CGPoint)] {
        rows.enumerated().flatMap { index, row -> [(signal: Signal, point: CGPoint)] in
            let y = frame(ofRow: index).midY
            return switch row {
            case .through where isBlocked(.image): [(.image, CGPoint(x: node.x, y: y)), (.image, CGPoint(x: frame.maxX, y: y))]
            case .effectOutput where isBlocked(.effect): [(.effect, CGPoint(x: frame.maxX, y: y))]
            default: []
            }
        }
    }

    func point(of signal: Signal) -> CGPoint? { outputSockets.first { $0.signal == signal }?.point }

    /// 整列に使う寸法
    var shape: NodeShape {
        NodeShape(
            height: height, outputs: Dictionary(uniqueKeysWithValues: outputSockets.map { ($0.signal, Double($0.point.y) - node.y) }),
            inputs: Dictionary(uniqueKeysWithValues: (inputSockets + foldedSockets).map { ($0.socket.port, Double($0.point.y) - node.y) }))
    }

    func point(of socket: InputSocket) -> CGPoint? { (inputSockets + foldedSockets).first { $0.socket == socket }?.point }

    var inputSockets: [(socket: InputSocket, point: CGPoint)] {
        rows.enumerated().compactMap { row, value in
            let socket: InputSocket
            switch value {
            case .input(let index, _): socket = InputSocket(node: node.id, index: index)
            case .through where isBlocked(.image): return nil
            case .through: socket = InputSocket(node: node.id, index: 0)
            case .toggle: socket = InputSocket(switchOf: node.id)
            case .effect(let index, _): socket = InputSocket(node: node.id, effect: index)
            case .addEffect: socket = InputSocket(node: node.id, effect: node.effects.count)
            case .parameter(let parameter): socket = InputSocket(node: node.id, parameter: parameter.name)
            case .output, .effectOutput, .message, .original, .setting, .value, .range, .fire: return nil
            }
            return (socket, CGPoint(x: node.x, y: frame(ofRow: row).midY))
        }
    }

    /// 設定項目を閉じたエフェクトの、つないである入口。線が見えなくならないように、見出しに集める。開くまでつかめない
    var foldedSockets: [(socket: InputSocket, point: CGPoint)] {
        guard let effect = node.effect, !effect.isExpanded else { return [] }
        let sockets = node.inputs.indices.dropFirst().filter { node.inputs[$0] != nil }.map { InputSocket(node: node.id, index: $0) }
            + effect.valueInputs.keys.sorted().map { InputSocket(node: node.id, parameter: $0) }
        return sockets.map { ($0, CGPoint(x: node.x, y: node.y + Self.header / 2)) }
    }
}

extension Studio {
    func title(of node: Node) -> String { node.name ?? defaultTitle(of: node) }

    /// 名前を付けていないときに出す名前
    func defaultTitle(of node: Node) -> String {
        switch node.kind {
        case .source(let item): document.source(item.sourceID)?.name ?? ""
        case .effect(let effect): filterTitle(effect.filterID)
        case .stack: "エフェクト合成"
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
        guard case .value(let name) = socket.port, let effect = document.currentScene.graph[socket.node]?.effect,
              let file = document.filter(effect.filterID)?.file else { return nil }
        return filterEntry(file)?.definition?.parameters.first { $0.name == name }
    }

    /// 「赤い札 › 影」のように、元のソースから書いた名前。
    func pathTitle(of node: Node, in graph: Graph) -> String {
        var origin = node
        while origin.isStack || origin.isEffect, let previous = origin.mainInput.flatMap({ graph[$0] }) { origin = previous }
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
    /// 上下に動かしている、「レイヤー合成」の映像か「エフェクト合成」のエフェクト
    var movingInput: InputSocket?

    struct PendingLink {
        /// nil なら、入口から逆向きに引いている
        var from: UUID?
        var signal: Signal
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
