import MinamoCore
import SwiftUI

/// The layout inside a node. Drawing and hit testing both use it, so they always agree.
///
/// From top to bottom: header, video inputs, outputs, switch, parameters. Inputs sit above outputs, so straight links flow from the top left to the bottom right.
/// An effect has two outputs, the processed video and the one that goes to a stack node.
/// Connecting either one blocks the other. The switch and the parameters double as inputs for value and cycle nodes.
@MainActor
struct NodeLayout {
    enum Row: Equatable {
        case output(String)
        /// An effect's input for the video to process, and output for the result
        case through
        /// An effect's output that connects to a stack node
        case effectOutput
        /// A message. Click to see all of it
        case message(String)
        case setting(SourceSetting)
        /// The node's switch
        case toggle
        /// For effects drawn behind the original: whether to overlay the original
        case original
        case parameter(FilterDefinition.Parameter)
        /// An effect connected to a stack node. Drag up and down to reorder
        case effect(Int, String)
        /// The last input of a stack node. Click to choose an effect to add
        case addEffect
        /// The number on a value node. Also its output
        case value(String)
        /// A setting of a cycle node with a minimum and a maximum
        case range(String, CycleSettings.Field, CycleSettings.Field)
        /// The button that starts the next turn of a cycle node right away
        case fire(String, symbol: String)
        case input(Int, String)
    }

    /// A setting of a source
    enum SourceSetting: Equatable {
        /// Click to choose from a list
        case choice(Choice, label: String, value: String)
        case flip(Bool)
        case image(path: String)
        case text(String)
        case bold(Bool)
        case textSize(Double)
        case color(red: Double, green: Double, blue: Double, alpha: Double)
    }

    enum Choice: Equatable { case server, alpha, font }

    static let width: CGFloat = 200
    static let header: CGFloat = 28
    static let row: CGFloat = 24
    static let bottom: CGFloat = 6
    /// In an effect's header: the fold button on the left, and the number of nodes sharing its settings on the right
    static let foldWidth: CGFloat = 24
    static let sharedWidth: CGFloat = 34
    /// The lock button at the right end of a source's header
    static let lockWidth: CGFloat = 30

    let node: Node
    let rows: [Row]
    private let isShared: Bool
    /// The outputs that can be connected now. An effect's other output (and for video, its input) is blocked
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
            if case .pattern(let settings) = source?.kind { rows += Self.rows(settings, studio: studio) }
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
        let definition = file.flatMap(studio.filterEntry)?.definition
        if let definition, definition.isSource {
            return [.message("これは模様なので、ソースとして使います。このノードを消して、「追加」の「模様」から置き直してください。")]
        }
        var rows = problems(file, studio: studio)
        guard effect.isExpanded else { return rows }
        // Keep existing links visible even while the definition can't be read
        let labels = definition?.inputs.map(\.label) ?? []
        let count = max(labels.count, (inputs.lastIndex { $0 != nil } ?? -1) + 1)
        rows += (0..<count).map { .input($0 + 1, labels.indices.contains($0) ? labels[$0] : "入力 \($0 + 2)") }
        if definition?.drawsBehind == true { rows.append(.original) }
        return rows + (definition?.parameters ?? []).map { .parameter($0) }
    }

    private static func rows(_ pattern: PatternSettings, studio: Studio) -> [Row] {
        let definition = studio.filterEntry(pattern.file)?.definition
        if let definition, !definition.isSource {
            return [.message("\(pattern.file) に // @source がないので、模様として使えません。")]
        }
        return problems(pattern.file, studio: studio) + (definition?.parameters ?? []).map { .parameter($0) }
    }

    /// What is wrong with the file of an effect or a pattern
    private static func problems(_ file: String?, studio: Studio) -> [Row] {
        let entry = file.flatMap(studio.filterEntry)
        if let error = entry?.error {
            let state = entry?.definition == nil ? "エラーのため、使えていません。ファイルを直して保存すると、また使えます。"
                : "エラーのため、直す前の内容で動いています。ファイルを直して保存すると、反映されます。"
            return [.message("\(state)\n\n\(error)")]
        }
        if entry == nil, let file, !studio.filterEntries.isEmpty {
            return [.message("\(file) が見つかりません。ファイルを戻すと、また使えます。")]
        }
        return []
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
        case .pattern: return []
        case .color(let settings):
            return [.color(red: settings.red, green: settings.green, blue: settings.blue, alpha: settings.alpha)]
        case .text(let settings):
            return [
                .text(settings.text),
                .choice(.font, label: "フォント", value: settings.family.map(Self.fontName) ?? "標準"),
                .bold(settings.isBold), .textSize(settings.size),
                .color(red: settings.red, green: settings.green, blue: settings.blue, alpha: settings.alpha),
            ]
        }
    }

    /// The name of a font family in the user's language
    static func fontName(_ family: String) -> String { NSFontManager.shared.localizedName(forFamily: family, face: nil) }

    var height: CGFloat { Self.header + CGFloat(rows.count) * Self.row + Self.bottom }
    var frame: CGRect { CGRect(x: node.x, y: node.y, width: Self.width, height: height) }

    func frame(ofRow index: Int) -> CGRect {
        CGRect(x: node.x, y: node.y + Self.header + CGFloat(index) * Self.row, width: Self.width, height: Self.row)
    }

    static let rangeWidth: CGFloat = 40
    static let rangeGap: CGFloat = 14

    /// Where the minimum and maximum can be grabbed. `row` excludes the side margins
    static func rangeFrames(in row: CGRect) -> (minimum: CGRect, maximum: CGRect) {
        let maximum = CGRect(x: row.maxX - rangeWidth, y: row.minY, width: rangeWidth, height: row.height)
        return (maximum.offsetBy(dx: -rangeWidth - rangeGap, dy: 0), maximum)
    }

    /// Where the effect's parameters are folded and unfolded
    var foldFrame: CGRect? {
        node.isEffect ? CGRect(x: node.x, y: node.y, width: Self.foldWidth, height: Self.header) : nil
    }

    /// The number of nodes sharing the effect's settings, if it is shared
    var sharedFrame: CGRect? {
        isShared ? CGRect(x: frame.maxX - Self.sharedWidth, y: node.y, width: Self.sharedWidth, height: Self.header) : nil
    }

    var lockFrame: CGRect? {
        guard node.isSource else { return nil }
        return CGRect(x: frame.maxX - Self.lockWidth, y: node.y, width: Self.lockWidth, height: Self.header)
    }

    /// The node's name. Double-click to change it
    var nameFrame: CGRect? {
        if node.kind == .output { return nil }
        let end = (lockFrame ?? sharedFrame)?.minX ?? frame.maxX - 8
        return CGRect(x: node.x + 24, y: node.y, width: end - node.x - 24, height: Self.header)
    }

    /// The index of the video of a merge node, or the effect of a stack node, at that height.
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

    /// Blocked sockets. They can't be grabbed or connected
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

    /// The dimensions used to arrange nodes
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

    /// The connected inputs of an effect whose parameters are folded. Gathered in the header to keep the links visible, and not grabbable until unfolded
    var foldedSockets: [(socket: InputSocket, point: CGPoint)] {
        guard let effect = node.effect, !effect.isExpanded else { return [] }
        let sockets = node.inputs.indices.dropFirst().filter { node.inputs[$0] != nil }.map { InputSocket(node: node.id, index: $0) }
            + effect.valueInputs.keys.sorted().map { InputSocket(node: node.id, parameter: $0) }
        return sockets.map { ($0, CGPoint(x: node.x, y: node.y + Self.header / 2)) }
    }
}

extension Studio {
    func title(of node: Node) -> String { node.name ?? defaultTitle(of: node) }

    /// The name shown when the node has none of its own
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

    /// A number shown on a cycle node
    func text(of field: CycleSettings.Field, in settings: CycleSettings, node: UUID) -> String {
        let digits = switch field {
        case .intervalMinimum, .intervalMaximum: 0...1
        case .lengthMinimum, .lengthMaximum: 0...2
        case .valueMinimum, .valueMaximum: isCoarseValue(node) ? 0...1 : 2...2
        }
        return settings[field].formatted(.number.precision(.fractionLength(digits)).grouping(.never))
    }

    /// How much a cycle node's number changes for a drag across the full width, and the step it snaps to
    func dragScale(of field: CycleSettings.Field, node: UUID, from value: Double) -> (span: Double, step: Double) {
        switch field {
        case .intervalMinimum, .intervalMaximum: value < 10 ? (20, 0.1) : (200, 1)
        case .lengthMinimum, .lengthMaximum: (10, 0.1)
        case .valueMinimum, .valueMaximum: (valueSpan(node), isCoarseValue(node) ? 1 : 0.01)
        }
    }

    /// How much a value or cycle number changes for a drag across the full width. Follows the finest of the connected parameters.
    func valueSpan(_ id: UUID) -> Double {
        let graph = document.currentScene.graph
        return graph.links.filter { $0.from == id }.compactMap { parameter(at: $0.to) }.map { $0.maximum - $0.minimum }.min() ?? 1
    }

    /// Whether the connected parameters have such a wide range that decimals aren't needed
    func isCoarseValue(_ id: UUID) -> Bool { valueSpan(id) > FilterDefinition.Parameter.coarseSpan }

    /// The parameter that `socket` feeds
    func parameter(at socket: InputSocket) -> FilterDefinition.Parameter? {
        guard case .value(let name) = socket.port, let node = document.currentScene.graph[socket.node],
              let file = document.file(of: node) else { return nil }
        return filterEntry(file)?.definition?.parameters.first { $0.name == name }
    }

    /// A name that starts from the original source, such as "Red card › Shadow".
    func pathTitle(of node: Node, in graph: Graph) -> String {
        var origin = node
        while origin.isStack || origin.isEffect, let previous = origin.mainInput.flatMap({ graph[$0] }) { origin = previous }
        return origin.id == node.id ? title(of: node) : "\(title(of: origin)) › \(title(of: node))"
    }

    /// The nodes of the current scene. Later ones are drawn in front
    var nodeLayouts: [NodeLayout] {
        let layouts = document.currentScene.graph.nodes.map { NodeLayout($0, studio: self) }
        return layouts.filter { !selectedNodeIDs.contains($0.node.id) } + layouts.filter { selectedNodeIDs.contains($0.node.id) }
    }
}

/// The visible area of the node editor, and the state of ongoing drags.
@MainActor
@Observable
final class NodeEditorState {
    static let zoomRange: ClosedRange<CGFloat> = 0.25...2
    private static let zoomSteps: [CGFloat] = [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]

    enum ZoomDirection { case `in`, out }

    /// Closes the text field on top of a node. Otherwise it would stay behind when the view moves.
    @ObservationIgnored var finishEditing: () -> Void = {}

    var zoom: CGFloat = 1
    var offset = CGPoint.zero
    var size = CGSize.zero
    /// The link being dragged
    var pending: PendingLink?
    /// The selection box, in node coordinates
    var selectionBox: CGRect?
    /// The link that the node will be inserted into when released
    var insertionTarget: NodeLink?
    /// The video of a merge node, or the effect of a stack node, being dragged up or down
    var movingInput: InputSocket?

    struct PendingLink {
        /// nil when dragging backward from an input
        var from: UUID?
        var signal: Signal
        /// Where the link was connected, or the input where a backward drag started
        var socket: InputSocket?
        var end: CGPoint
    }

    func toView(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x * zoom + offset.x, y: point.y * zoom + offset.y) }
    func toModel(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - offset.x) / zoom, y: (point.y - offset.y) / zoom) }
    func toView(_ rect: CGRect) -> CGRect {
        CGRect(origin: toView(rect.origin), size: CGSize(width: rect.width * zoom, height: rect.height * zoom))
    }

    /// Zooms while keeping what is under `point` (in view coordinates) in place.
    func zoom(by factor: CGFloat, at point: CGPoint) {
        let anchor = toModel(point)
        zoom = min(max(zoom * factor, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)
        offset = CGPoint(x: point.x - anchor.x * zoom, y: point.y - anchor.y * zoom)
    }

    /// Zooms one step in or out while keeping the center of the view in place.
    func stepZoom(_ direction: ZoomDirection) {
        // After zooming to fit, the level may be almost equal to a step. Skip steps that make no visible difference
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

    /// Zooms to fit if the new node is out of sight.
    func reveal(_ id: UUID?, in layouts: [NodeLayout]) {
        guard let frame = layouts.first(where: { $0.node.id == id })?.frame else { return }
        if !CGRect(origin: .zero, size: size).contains(toView(frame)) { fit(layouts) }
    }

    /// Makes all nodes visible.
    func fit(_ layouts: [NodeLayout]) {
        guard let first = layouts.first, size.width > 0, size.height > 0 else { return }
        finishEditing()
        let bounds = layouts.dropFirst().reduce(first.frame) { $0.union($1.frame) }
        let scale = min((size.width - 60) / bounds.width, (size.height - 50) / bounds.height)
        zoom = min(max(scale, Self.zoomRange.lowerBound), 1)
        offset = CGPoint(x: size.width / 2 - bounds.midX * zoom, y: size.height / 2 - bounds.midY * zoom)
    }
}

/// A link between two sockets.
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

    /// How close the link passes to the center of `rect`, or nil if it doesn't pass through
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
