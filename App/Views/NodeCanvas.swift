import AppKit
import MinamoCore
import SwiftUI

/// ノード編集のマウスとキーの操作。キーは Blender に合わせる。
struct NodeCanvas: NSViewRepresentable {
    let studio: Studio
    let state: NodeEditorState

    func makeNSView(context: Context) -> NodeCanvasView { NodeCanvasView(studio: studio, state: state) }
    func updateNSView(_ view: NodeCanvasView, context: Context) {}
}

@MainActor
final class NodeCanvasView: NSView, NSMenuItemValidation {
    private static let socketReach: CGFloat = 13
    private static let linkReach: CGFloat = 7
    /// クリックの手ぶれで、線から外したり順を変えたりしてしまわない距離
    private static let detachThreshold: CGFloat = 4
    /// ノードの縁からこれだけ離れたら、エフェクトを別のノードに分ける
    private static let pullOutReach: CGFloat = 24

    private let studio: Studio
    private let state: NodeEditorState
    private var drag: Drag?
    private var isSpaceDown = false
    private var inlineField: InlineField?
    private var addPopover: NSPopover?

    private enum Drag {
        case pan(last: CGPoint)
        case select(start: CGPoint, original: Set<UUID>)
        case move(start: CGPoint, positions: [UUID: CGPoint], clicked: UUID, moved: Bool)
        /// Option を押して、ノードを線から外そうとしている
        case detach(start: CGPoint, clicked: UUID)
        case link
        case reorder(UUID, index: Int)
        /// エフェクトの見出しをつかんでいる
        case stage(UUID, node: UUID, start: CGPoint, moved: Bool)
        case parameter(FilterDefinition.Parameter, filter: UUID, start: CGPoint, value: Double)
        case value(UUID, start: CGPoint, value: Double)
        case cycle(UUID, CycleSettings.Field, start: CGPoint, value: Double)
    }

    init(studio: Studio, state: NodeEditorState) {
        self.studio = studio
        self.state = state
        super.init(frame: .zero)
        registerForDraggedTypes([.fileURL])
        state.finishEditing = { [weak self] in self?.inlineField?.finish() }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("使わない") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var graph: Graph { studio.document.currentScene.graph }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    // MARK: 当たり判定

    private enum Hit {
        case output(UUID)
        case input(InputSocket)
        /// エフェクトの見出し
        case stage(UUID, FilterStage)
        case stageToggle(UUID, FilterStage)
        case shared(UUID, FilterStage)
        case addStage(UUID, CGRect)
        case lock(UUID)
        case name(UUID, CGRect)
        /// 「レイヤー合成」の、上下に動かせる入力の行
        case entry(UUID, index: Int)
        case parameter(UUID, FilterStage, FilterDefinition.Parameter, CGRect)
        case toggle(UUID)
        case original(UUID, FilterStage)
        /// 「値」ノードの数
        case value(UUID, Double, CGRect)
        /// 「周期」ノードの数
        case cycle(UUID, CycleSettings.Field, CGRect)
        case fire(UUID)
        case setting(UUID, NodeLayout.SourceSetting, CGRect)
        case message(UUID, String, CGRect)
        case node(UUID)
        case link(NodeLink)

        var node: UUID? {
            switch self {
            case .output(let id), .toggle(let id), .original(let id, _), .shared(let id, _), .stage(let id, _), .stageToggle(let id, _),
                 .addStage(let id, _), .parameter(let id, _, _, _), .lock(let id), .name(let id, _), .setting(let id, _, _),
                 .message(let id, _, _), .value(let id, _, _), .cycle(let id, _, _), .fire(let id), .entry(let id, _),
                 .node(let id): id
            case .input(let socket): socket.node
            case .link: nil
            }
        }

        var stage: FilterStage? {
            switch self {
            case .stage(_, let stage), .stageToggle(_, let stage), .shared(_, let stage), .original(_, let stage),
                 .parameter(_, let stage, _, _): stage
            default: nil
            }
        }
    }

    private func hit(_ point: CGPoint) -> Hit? {
        let reach = Self.socketReach / max(state.zoom, 0.5)
        let layouts = Array(studio.nodeLayouts.reversed())
        for layout in layouts {
            if let socket = layout.outputSocket, socket.distance(to: point) <= reach { return .output(layout.node.id) }
            if let nearest = layout.inputSockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }),
               nearest.point.distance(to: point) <= reach { return .input(nearest.socket) }
            guard layout.frame.contains(point) else { continue }
            if layout.lockFrame?.contains(point) == true { return .lock(layout.node.id) }
            if let frame = layout.nameFrame, frame.contains(point) { return .name(layout.node.id, frame) }
            for (index, row) in layout.rows.enumerated() {
                let frame = layout.frame(ofRow: index).insetBy(dx: 10, dy: 0)
                guard frame.contains(point) else { continue }
                switch row {
                case .toggle where layout.node.switchInput == nil: return .toggle(layout.node.id)
                case .stage(let stage):
                    let frames = NodeLayout.stageFrames(in: frame)
                    if frames.toggle.contains(point) { return .stageToggle(layout.node.id, stage) }
                    if frames.shared.contains(point), studio.document.users(ofFilter: stage.filterID) > 1 { return .shared(layout.node.id, stage) }
                    return .stage(layout.node.id, stage)
                case .original(let stage): return .original(layout.node.id, stage)
                case .addStage: return .addStage(layout.node.id, frame)
                case .parameter(let stage, let parameter) where stage.valueInputs[parameter.name] == nil:
                    return .parameter(layout.node.id, stage, parameter, frame)
                case .value: return layout.node.value.map { .value(layout.node.id, $0, frame) }
                case .range(_, let minimum, let maximum):
                    let frames = NodeLayout.rangeFrames(in: frame)
                    if frames.minimum.contains(point) { return .cycle(layout.node.id, minimum, frames.minimum) }
                    if frames.maximum.contains(point) { return .cycle(layout.node.id, maximum, frames.maximum) }
                case .fire: return .fire(layout.node.id)
                case .setting(let setting): return .setting(layout.node.id, setting, frame)
                case .message(let text): return .message(layout.node.id, text, frame)
                case .input(let index, _) where layout.node.kind == .merge && layout.node.inputs.indices.contains(index):
                    return .entry(layout.node.id, index: index)
                case .output, .input, .extra, .toggle, .parameter: break
                }
            }
            return .node(layout.node.id)
        }
        return link(at: state.toView(point)).map { .link($0) }
    }

    /// `point`（画面の座標）にある線。
    private func link(at point: CGPoint) -> NodeLink? {
        let layouts = Dictionary(uniqueKeysWithValues: studio.nodeLayouts.map { ($0.node.id, $0) })
        return graph.links.compactMap { link -> (link: NodeLink, distance: CGFloat)? in
            guard let start = layouts[link.from]?.outputSocket, let end = layouts[link.to.node]?.point(of: link.to)
            else { return nil }
            let distance = LinkCurve(start: state.toView(start), end: state.toView(end)).distance(to: point)
            return distance <= Self.linkReach ? (link, distance) : nil
        }
        .min { $0.distance < $1.distance }?.link
    }

    /// `from` から引いた線を離せる入口。ノードの上ならどこで離しても、同じ種類のいちばん近い入口につなぐ。
    private func dropSocket(_ point: CGPoint, from: UUID) -> InputSocket? {
        let signal = graph[from]?.signal
        let reach = Self.socketReach * 1.5 / max(state.zoom, 0.5)
        for layout in studio.nodeLayouts.reversed() where layout.frame.insetBy(dx: -reach, dy: 0).contains(point) {
            let sockets = layout.inputSockets.filter { $0.socket.signal == signal }
            if let nearest = sockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }) {
                return nearest.socket
            }
        }
        return nil
    }

    private func node(at point: CGPoint) -> UUID? {
        studio.nodeLayouts.last { $0.frame.insetBy(dx: -8, dy: 0).contains(point) }?.node.id
    }

    // MARK: マウス

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        studio.beginDrag()
        defer { if drag == nil { studio.endDrag() } }
        let view = location(event), point = state.toModel(view)
        if isSpaceDown {
            drag = .pan(last: view)
            return
        }
        let extends = event.modifierFlags.contains(.shift)
        let hit = hit(point)
        if event.modifierFlags.contains(.option), beginDetaching(hit, at: point) { return }
        switch hit {
        case .link(let link): studio.selectedLink = link
        case .output(let id):
            state.pending = .init(from: id, socket: nil, end: point)
            drag = .link
        case .input(let socket):
            state.pending = .init(from: graph.source(of: socket), socket: socket, end: point)
            drag = .link
        case .toggle(let id):
            studio.selectedNodeIDs = [id]
            studio.toggleSwitches([id])
        case .original(let id, let stage):
            studio.selectedNodeIDs = [id]
            studio.document.updateGraph { $0.updateStage(stage.id) { $0.overlaysOriginal.toggle() } }
        case .stage(let id, let stage):
            studio.selectedNodeIDs = [id]
            drag = .stage(stage.id, node: id, start: point, moved: false)
        case .stageToggle(let id, let stage):
            studio.selectedNodeIDs = [id]
            studio.document.updateGraph { $0.updateStage(stage.id) { $0.isSwitchedOn.toggle() } }
        case .shared(_, let stage): showSharedMenu(stage, at: view)
        case .addStage(let id, let frame):
            studio.selectedNodeIDs = [id]
            popUpAddMenu(stageEntries(id), at: CGPoint(x: frame.maxX, y: frame.midY))
        case .lock(let id): studio.toggleLock(id)
        case .entry(let id, let index):
            studio.selectedNodeIDs = [id]
            drag = .reorder(id, index: index)
            state.movingInput = InputSocket(node: id, index: index)
        case .setting(let id, let setting, let frame):
            studio.selectedNodeIDs = [id]
            change(setting, of: id, frame: state.toView(frame))
        case .message(let id, let text, let frame):
            studio.selectedNodeIDs = [id]
            showMessage(text, at: state.toView(frame))
        case .parameter(let id, let stage, let parameter, let frame):
            studio.selectedNodeIDs = [id]
            guard let filter = studio.document.filter(stage.filterID) else { return }
            if event.clickCount == 2 {
                editValue(parameter, filter: filter, frame: state.toView(frame))
                return
            }
            drag = .parameter(parameter, filter: filter.id, start: view, value: parameter.value(in: filter.values))
        case .value(let id, let value, let frame):
            studio.selectedNodeIDs = [id]
            if event.clickCount == 2 {
                editNumber(value, label: "値", frame: state.toView(frame)) { [studio] in studio.document.updateValue(id, to: $0) }
                return
            }
            drag = .value(id, start: view, value: value)
        case .cycle(let id, let field, let frame):
            studio.selectedNodeIDs = [id]
            guard let settings = graph[id]?.cycle else { return }
            if event.clickCount == 2 {
                editNumber(settings[field], label: "周期の設定", frame: state.toView(frame)) { [studio] in
                    studio.document.updateCycle(id, field, to: $0)
                }
                return
            }
            drag = .cycle(id, field, start: view, value: settings[field])
        case .fire(let id):
            studio.selectedNodeIDs = [id]
            studio.fireCycle(id)
        case .name(let id, _) where event.clickCount == 2: editName(of: id)
        case .node(let id), .name(let id, _):
            if extends {
                studio.selectedNodeIDs.formSymmetricDifference([id])
            } else if !studio.selectedNodeIDs.contains(id) {
                studio.selectedNodeIDs = [id]
            }
            drag = .move(start: point, positions: selectedPositions, clicked: id, moved: extends)
        case nil:
            drag = .select(start: point, original: extends ? studio.selectedNodeIDs : [])
            studio.selectedLink = nil
            if !extends { studio.selectedNodeIDs = [] }
        }
    }

    private var selectedPositions: [UUID: CGPoint] {
        let nodes = graph.nodes.filter { studio.selectedNodeIDs.contains($0.id) }
        return Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) })
    }

    /// Option を押している間は「外す」操作になる。●なら線をすべて外し、ノードならドラッグで線から抜く。
    private func beginDetaching(_ hit: Hit?, at point: CGPoint) -> Bool {
        switch hit {
        case .output(let id): studio.document.updateGraph { $0.disconnectAll(from: id) }
        case .input(let socket): studio.document.updateGraph { $0.disconnect(socket) }
        case .link, nil: return false
        default:
            guard let id = hit?.node else { return false }
            if !studio.selectedNodeIDs.contains(id) { studio.selectedNodeIDs = [id] }
            drag = .detach(start: point, clicked: id)
        }
        return true
    }

    override func mouseDragged(with event: NSEvent) {
        let view = location(event), point = state.toModel(view)
        if case .detach(let start, let clicked) = drag {
            guard hypot(point.x - start.x, point.y - start.y) * state.zoom >= Self.detachThreshold else { return }
            studio.document.updateGraph { $0.detach(studio.selectedNodeIDs) }
            drag = .move(start: start, positions: selectedPositions, clicked: clicked, moved: true)
        }
        if case .stage(let stage, let node, let start, let moved) = drag { dragStage(stage, of: node, from: start, to: point, moved: moved) }
        switch drag {
        case .pan(let last):
            state.offset.x += view.x - last.x
            state.offset.y += view.y - last.y
            drag = .pan(last: view)
        case .select(let start, let original):
            let box = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                             width: abs(point.x - start.x), height: abs(point.y - start.y))
            state.selectionBox = box
            studio.selectedNodeIDs = original.union(studio.nodeLayouts.filter { $0.frame.intersects(box) }.map(\.node.id))
        case .move(let start, let positions, let clicked, _):
            let delta = CGPoint(x: point.x - start.x, y: point.y - start.y)
            studio.document.updateGraph { graph in
                for (id, position) in positions {
                    graph.update(id) {
                        $0.x = (position.x + delta.x).rounded()
                        $0.y = (position.y + delta.y).rounded()
                    }
                }
            }
            // 外したばかりの線に、また挟まないようにする
            let isDetaching = event.modifierFlags.contains(.option)
            state.stackTarget = positions.count == 1 && !isDetaching ? stackTarget(for: clicked, at: point, from: start) : nil
            state.insertionTarget = positions.count == 1 && !isDetaching && state.stackTarget == nil ? linkUnder(clicked) : nil
            drag = .move(start: start, positions: positions, clicked: clicked, moved: true)
        case .link: state.pending?.end = point
        case .reorder(let id, let old):
            guard let index = studio.nodeLayouts.first(where: { $0.node.id == id })?.inputIndex(atY: point.y), index != old else { return }
            studio.document.updateGraph { $0.moveInput(of: id, from: old, to: index) }
            drag = .reorder(id, index: index)
            state.movingInput = InputSocket(node: id, index: index)
        case .parameter(let parameter, let filter, let start, let value):
            let new = value + change(from: start, to: view, span: parameter.maximum - parameter.minimum, event)
            studio.document.updateFilter(filter) {
                $0.values[parameter.name] = min(max(new, parameter.minimum), parameter.maximum)
            }
        case .value(let id, let start, let value):
            let new = value + change(from: start, to: view, span: studio.valueSpan(id), event)
            // 画面に出る桁で止める
            let scale: Double = (studio.isCoarseValue(id) ? 1 : 100) * (event.modifierFlags.contains(.shift) ? 10 : 1)
            studio.document.updateValue(id, to: (new * scale).rounded() / scale)
        case .cycle(let id, let field, let start, let value):
            let scale = studio.dragScale(of: field, node: id, from: value)
            let steps = 1 / scale.step * (event.modifierFlags.contains(.shift) ? 10 : 1)
            let new = value + change(from: start, to: view, span: scale.span, event)
            studio.document.updateCycle(id, field, to: (new * steps).rounded() / steps)
        case .detach, .stage, nil: break
        }
    }

    /// エフェクトの見出しをつかんだまま動かす。ノードの中なら順を変え、外へ出したら別のノードに分ける。
    private func dragStage(_ stage: UUID, of node: UUID, from start: CGPoint, to point: CGPoint, moved: Bool) {
        guard moved || start.distance(to: point) * state.zoom >= Self.detachThreshold,
              let layout = studio.nodeLayouts.first(where: { $0.node.id == node }) else { return }
        if layout.node.stages.count == 1 {
            // 1 つだけなら、分けるものがないので、ノードごと動かす
            drag = .move(start: start, positions: selectedPositions, clicked: node, moved: true)
        } else if layout.frame.insetBy(dx: -Self.pullOutReach, dy: -Self.pullOutReach).contains(point) {
            drag = .stage(stage, node: node, start: start, moved: true)
            state.movingStage = stage
            state.stackTarget = .init(node: node, index: layout.stageIndex(atY: point.y) ?? 0)
        } else {
            state.movingStage = nil
            state.stackTarget = nil
            var new: UUID?
            studio.document.updateGraph {
                new = $0.split(stage, x: (point.x - NodeLayout.width / 2).rounded(), y: (point.y - NodeLayout.header / 2).rounded())
            }
            guard let new else { return }
            studio.selectedNodeIDs = [new]
            drag = .move(start: point, positions: selectedPositions, clicked: new, moved: true)
        }
    }

    /// 動かしているフィルターのノードを、離すと積めるところ。
    /// - Parameter start: 動かし始めたところ。もともと重なっていたノードには積まない
    private func stackTarget(for id: UUID, at point: CGPoint, from start: CGPoint) -> NodeEditorState.StackTarget? {
        guard graph[id]?.isFilter == true, let layout = studio.nodeLayouts.last(where: { layout in
            layout.node.id != id && layout.node.isFilter && layout.frame.contains(point) && !layout.frame.contains(start)
        }) else { return nil }
        // 見出しの上で離したら、今のつなぎ方と同じ順になるようにする
        let natural = graph.isUsed(id, by: layout.node.id) ? 0 : layout.node.stages.count
        return .init(node: layout.node.id, index: layout.stageIndex(atY: point.y) ?? natural)
    }

    /// 横にドラッグしたぶんの、数の変化。端から端までで `span` だけ動く。Shift を押している間は細かく動く。
    private func change(from start: CGPoint, to end: CGPoint, span: Double, _ event: NSEvent) -> Double {
        (end.x - start.x) / ((NodeLayout.width - 20) * state.zoom) * span * (event.modifierFlags.contains(.shift) ? 0.1 : 1)
    }

    override func mouseUp(with event: NSEvent) {
        let point = state.toModel(location(event))
        switch drag {
        case .move(_, _, let clicked, let moved):
            if !moved { studio.selectedNodeIDs = [clicked] }
            if let target = state.stackTarget {
                studio.document.updateGraph { $0.stack(clicked, onto: target.node, at: target.index) }
                studio.selectedNodeIDs = [target.node]
            } else if let link = state.insertionTarget {
                studio.document.updateGraph { $0.insert(existing: clicked, into: link) }
            }
        case .detach(_, let clicked): studio.selectedNodeIDs = [clicked]
        case .stage(let stage, let node, _, let moved):
            studio.document.updateGraph { graph in
                if !moved {
                    graph.updateStage(stage) { $0.isExpanded.toggle() }
                } else if let target = state.stackTarget {
                    graph.moveStage(stage, in: node, to: target.index)
                }
            }
        case .link: finishLink(at: point, event: event)
        default: break
        }
        studio.endDrag()
        drag = nil
        state.pending = nil
        state.selectionBox = nil
        state.insertionTarget = nil
        state.movingInput = nil
        state.movingStage = nil
        state.stackTarget = nil
    }

    private func finishLink(at point: CGPoint, event: NSEvent) {
        guard let pending = state.pending else { return }
        guard let from = pending.from else {
            // 入口から逆向きに引いた線
            guard let socket = pending.socket else { return }
            if let source = node(at: point) {
                if source != socket.node { studio.document.updateGraph { $0.moveLink(from: source, at: nil, to: socket) } }
            } else {
                popUpAddMenu(addEntries(at: point, feeding: socket), at: point)
            }
            return
        }
        if let socket = dropSocket(point, from: from), socket.node != from {
            studio.document.updateGraph { $0.moveLink(from: from, at: pending.socket, to: socket) }
        } else if node(at: point) == nil {
            if let old = pending.socket {
                studio.document.updateGraph { $0.moveLink(from: from, at: old, to: nil) }
            } else {
                // 何もないところで離したら、その先につなぐノードを選べるようにする
                popUpAddMenu(addEntries(at: point, connecting: from), at: point)
            }
        }
    }

    /// 動かしているノードの下を通っていて、間に挟める線。
    private func linkUnder(_ id: UUID) -> NodeLink? {
        guard let node = graph[id], let frame = studio.nodeLayouts.first(where: { $0.node.id == id })?.frame,
              !graph.links.contains(where: { $0.from == id }) else { return nil }
        let layouts = Dictionary(uniqueKeysWithValues: studio.nodeLayouts.map { ($0.node.id, $0) })
        let candidates = graph.links.compactMap { link -> (link: NodeLink, distance: CGFloat)? in
            guard let start = layouts[link.from]?.outputSocket, let end = layouts[link.to.node]?.point(of: link.to),
                  let distance = LinkCurve(start: start, end: end).distance(through: frame) else { return nil }
            var copy = graph
            return copy.insert(existing: node.id, into: link) ? (link, distance) : nil
        }
        return candidates.min { $0.distance < $1.distance }?.link
    }

    override func otherMouseDown(with event: NSEvent) { drag = .pan(last: location(event)) }
    override func otherMouseDragged(with event: NSEvent) { mouseDragged(with: event) }
    override func otherMouseUp(with event: NSEvent) { drag = nil }

    override func scrollWheel(with event: NSEvent) {
        inlineField?.finish()
        // トラックパッドは移動、マウスのホイールは Blender と同じく拡大縮小
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            state.zoom(by: exp(min(max(amount, -0.5), 0.5)), at: location(event))
        } else {
            state.offset.x += event.scrollingDeltaX
            state.offset.y += event.scrollingDeltaY
        }
    }

    override func magnify(with event: NSEvent) {
        inlineField?.finish()
        state.zoom(by: 1 + event.magnification, at: location(event))
    }

    // MARK: ノードの上の設定

    private func change(_ setting: NodeLayout.SourceSetting, of node: UUID, frame: CGRect) {
        guard let source = graph[node]?.item.flatMap({ studio.document.source($0.sourceID) }) else { return }
        switch (setting, source.kind) {
        case (.choice(let choice, _, _), .syphon(let settings)):
            let menu = choice == .server ? serverMenu(settings, source: source.id) : alphaMenu(settings, source: source.id)
            menu.minimumWidth = frame.width
            menu.popUp(positioning: menu.items.first { $0.state == .on }, at: CGPoint(x: frame.minX, y: frame.minY), in: self)
        case (.flip(let isOn), .syphon(var settings)):
            settings.flipsVertically = !isOn
            studio.document.updateSource(source.id) { $0.kind = .syphon(settings) }
        case (.image, .image):
            guard let url = studio.chooseImage() else { return }
            studio.document.updateSource(source.id) { $0.kind = .image(ImageSettings(path: url.path)) }
        case (.color, .color(let color)):
            let anchor = window?.convertToScreen(convert(frame, to: nil))
            SourceColorPanel.shared.show(color, source: source.id, studio: studio, near: anchor, on: window?.screen)
        default: break
        }
    }

    private func serverMenu(_ settings: SyphonSettings, source: UUID) -> NSMenu {
        let current = SyphonServer(appName: settings.appName, serverName: settings.serverName)
        let menu = NSMenu()
        if !settings.isUnselected, !studio.syphonServers.contains(current) {
            let item = NSMenuItem(title: "\(current.label)（起動していません）", action: nil, keyEquivalent: "")
            item.state = .on
            menu.addItem(item)
        }
        for server in studio.syphonServers {
            let item = ClosureMenuItem(title: server.label) { [studio] in
                var new = settings
                new.appName = server.appName
                new.serverName = server.serverName
                studio.document.updateSource(source) { $0.kind = .syphon(new) }
            }
            item.state = server == current ? .on : .off
            menu.addItem(item)
        }
        if menu.items.isEmpty {
            menu.addItem(NSMenuItem(title: "Syphonで出力しているアプリがありません。アプリ側の出力をオンにしてください", action: nil, keyEquivalent: ""))
        }
        return menu
    }

    private func alphaMenu(_ settings: SyphonSettings, source: UUID) -> NSMenu {
        let menu = NSMenu()
        for alpha in AlphaMode.allCases {
            let item = ClosureMenuItem(title: alpha.label) { [studio] in
                var new = settings
                new.alpha = alpha
                studio.document.updateSource(source) { $0.kind = .syphon(new) }
            }
            item.state = alpha == settings.alpha ? .on : .off
            menu.addItem(item)
        }
        return menu
    }

    private func showSharedMenu(_ stage: FilterStage, at point: CGPoint) {
        let menu = NSMenu()
        menu.addItem(NSMenuItem(
            title: "\(studio.document.users(ofFilter: stage.filterID))か所で同じ設定を使っています", action: nil, keyEquivalent: ""))
        menu.addItem(ClosureMenuItem(title: "設定の共有を解除") { [studio] in studio.document.makeFilterIndependent(stage.id) })
        menu.popUp(positioning: nil, at: point, in: self)
    }

    private func showMessage(_ text: String, at frame: CGRect) {
        let popover = NSPopover()
        popover.behavior = .transient
        let content = NSHostingController(rootView: Text(text).textSelection(.enabled).padding(12))
        popover.contentViewController = content
        popover.contentSize = content.sizeThatFits(in: CGSize(width: 440, height: 600))
        popover.show(relativeTo: frame, of: self, preferredEdge: .maxY)
    }

    private func editValue(_ parameter: FilterDefinition.Parameter, filter: FilterInstance, frame: CGRect) {
        editNumber(parameter.value(in: filter.values), label: "\(parameter.label) の値", frame: frame) { [studio] value in
            studio.document.updateFilter(filter.id) {
                $0.values[parameter.name] = min(max(value, parameter.minimum), parameter.maximum)
            }
        }
    }

    private func editNumber(_ value: Double, label: String, frame: CGRect, onCommit: @escaping (Double) -> Void) {
        let text = value.formatted(.number.precision(.fractionLength(0...3)).grouping(.never))
        edit(text, label: label, frame: frame, isNumber: true) { text in
            // 全角で打っても読めるようにする
            let text = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
            guard let value = Double(text), value.isFinite else { return }
            onCommit(value)
        }
    }

    private func editName(of node: UUID) {
        guard let layout = studio.nodeLayouts.first(where: { $0.node.id == node }), let frame = layout.nameFrame else { return }
        studio.selectedNodeIDs = [node]
        let title = studio.title(of: layout.node)
        edit(title, label: "ノードの名前", frame: state.toView(frame.insetBy(dx: 0, dy: 3)), isNumber: false) { [studio] name in
            if let item = layout.node.item {
                if !name.isEmpty { studio.document.updateSource(item.sourceID) { $0.name = name } }
            } else {
                studio.document.renameNode(node, to: name == studio.defaultTitle(of: layout.node) ? "" : name)
            }
        }
    }

    /// ノードの上に入力欄を出す。
    private func edit(_ text: String, label: String, frame: CGRect, isNumber: Bool, onCommit: @escaping (String) -> Void) {
        inlineField?.finish()
        let field = InlineField(frame: frame.insetBy(dx: 0, dy: 1), text: text, isNumber: isNumber) { [weak self] text in
            guard let self else { return }
            inlineField = nil
            if let text { onCommit(text) }
            window?.makeFirstResponder(self)
        }
        field.setAccessibilityLabel(label)
        inlineField = field
        addSubview(field)
        window?.makeFirstResponder(field)
    }

    // MARK: キー

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        switch event.specialKey {
        case .delete, .deleteForward: return studio.removeSelection()
        case .home: return state.fit(studio.nodeLayouts)
        default: break
        }
        // 日本語入力や Option の記号に左右されないように、キーの刻印で判定する
        switch (event.characters(byApplyingModifiers: [])?.lowercased(), flags) {
        case ("x", []): studio.removeSelection()
        case ("m", []): studio.toggleSwitches(studio.selectedNodeIDs)
        case ("a", []): selectAll(nil)
        case ("a", .shift): popUpAddMenu(addEntries(at: mousePoint), at: mousePoint)
        case ("d", .shift): studio.duplicateSelectedNodes(linked: false)
        case ("d", .option): studio.duplicateSelectedNodes(linked: true)
        case (" ", []): isSpaceDown = true
        default: super.keyDown(with: event)
        }
    }

    override func keyUp(with event: NSEvent) {
        if event.charactersIgnoringModifiers == " " { isSpaceDown = false } else { super.keyUp(with: event) }
    }

    override func resignFirstResponder() -> Bool {
        isSpaceDown = false
        return super.resignFirstResponder()
    }

    // MARK: 編集メニュー

    override func selectAll(_ sender: Any?) { studio.selectedNodeIDs = Set(graph.nodes.map(\.id)) }

    @objc func copy(_ sender: Any?) { studio.copySelectedNodes() }

    @objc func cut(_ sender: Any?) {
        studio.copySelectedNodes()
        studio.removeSelection()
    }

    @objc func paste(_ sender: Any?) { studio.pasteNodes(centeredAt: mousePoint) }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)): studio.selectedNodeIDs.contains { graph[$0].map { $0.kind != .output } ?? false }
        case #selector(paste(_:)): studio.canPasteNodes
        default: true
        }
    }

    // MARK: ファイルを落とす

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        sender.imageURLs.isEmpty && sender.filterURLs.isEmpty ? [] : .copy
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let images = sender.imageURLs, filters = sender.filterURLs
        let point = state.toModel(convert(sender.draggingLocation, from: nil))
        let place = CGPoint(x: point.x - NodeLayout.width / 2, y: point.y - NodeLayout.header / 2)
        if !images.isEmpty { studio.addImages(images, at: place) }
        if !filters.isEmpty { studio.addFilterFiles(filters, at: place) }
        return !images.isEmpty || !filters.isEmpty
    }

    // MARK: メニュー

    private var mousePoint: CGPoint {
        guard let window else { return .zero }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return state.toModel(bounds.contains(point) ? point : CGPoint(x: bounds.midX, y: bounds.midY))
    }

    /// 名前で絞り込める追加メニューを出す。
    private func popUpAddMenu(_ entries: [AddEntry], at point: CGPoint) {
        addPopover?.close()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let height = (window?.screen?.visibleFrame.height ?? 700) - 40
        popover.contentViewController = NSHostingController(
            rootView: AddMenu(studio: studio, entries: entries, maximumHeight: height) { [weak popover] entry in
                popover?.close()
                entry?.action()
            })
        addPopover = popover
        popover.show(relativeTo: CGRect(origin: state.toView(point), size: CGSize(width: 1, height: 1)), of: self, preferredEdge: .maxX)
    }

    /// フィルターのノード `node` に積めるもの。
    private func stageEntries(_ node: UUID) -> [AddEntry] {
        studio.filterEntries.map { entry in
            AddEntry(.filter(entry)) { [studio] in studio.document.addStage(entry.id, to: node) }
        }
    }

    /// - Parameters:
    ///   - from: このノードから出るものを、足したノードにつなぐ
    ///   - socket: 足したノードから出るものを、ここにつなぐ
    ///   - previous: このノードのすぐ後（最終出力なら直前）に挟む
    ///   - link: この線の途中に挟む
    private func addEntries(
        at point: CGPoint, connecting from: UUID? = nil, feeding socket: InputSocket? = nil, after previous: UUID? = nil,
        into link: NodeLink? = nil
    ) -> [AddEntry] {
        // 逆向きに引いた線の先に置くときは、ノードの右端がマウスの位置に来るようにする
        let place = CGPoint(x: point.x - (socket == nil ? 0 : NodeLayout.width), y: point.y - NodeLayout.header / 2)
        var entries: [AddEntry] = []
        let addsAnywhere = from == nil && previous == nil && link == nil
        if addsAnywhere, socket == nil || socket?.signal == .number {
            entries.append(AddEntry(.value) { [studio] in studio.addValue(at: place, to: socket) })
            entries.append(AddEntry(.cycle) { [studio] in studio.addCycle(at: place, to: socket) })
        }
        if addsAnywhere, socket == nil || socket?.signal == .toggle {
            entries.append(AddEntry(.switchCycle) { [studio] in studio.addSwitchCycle(at: place, to: socket) })
        }
        if let socket, socket.signal != .image { return entries }
        if let from, graph[from]?.signal == .number {
            // どの設定につなぐかまで選べるようにする
            for entry in studio.filterEntries {
                for parameter in entry.definition?.parameters ?? [] {
                    entries.append(AddEntry(.filter(entry, parameter: parameter)) { [studio] in
                        let id = studio.addNode(.filter(file: entry.id), at: place)
                        studio.document.updateGraph { graph in
                            guard let stage = graph[id]?.stages.first else { return }
                            graph.connect(from, to: InputSocket(node: id, stage: stage.id, parameter: parameter.name))
                        }
                    })
                }
            }
            return entries
        }
        // オン・オフを出すノードから引いた線は、足したノードのスイッチにつなぐ
        let togglesNew = from.flatMap { graph[$0] }?.signal == .toggle
        func addNode(_ content: AddEntry.Content, _ new: Studio.NewNode) {
            entries.append(AddEntry(content) { [studio] in
                let id = studio.addNode(new, after: previous, at: place)
                studio.document.updateGraph { graph in
                    if let from { graph.connect(from, to: togglesNew ? InputSocket(switchOf: id) : InputSocket(node: id, index: 0)) }
                    if let socket { graph.connect(id, to: socket) }
                    if let link { graph.insert(existing: id, into: link) }
                }
            })
        }
        func addSource(_ content: AddEntry.Content, _ new: Studio.NewSource) {
            entries.append(AddEntry(content) { [studio] in
                guard let id = studio.addSource(new, at: place, to: socket), let from else { return }
                studio.document.updateGraph { $0.connect(from, to: InputSocket(switchOf: id)) }
            })
        }

        // ソースには映像の入口がないので、映像の線の先や途中には置けない
        if addsAnywhere || togglesNew {
            addSource(.syphon, .syphon)
            addSource(.image, .image)
            addSource(.color, .color)
            for source in studio.sourcesInOtherScenes { addSource(.source(source), .existing(source.id)) }
        }
        for entry in studio.filterEntries { addNode(.filter(entry), .filter(file: entry.id)) }
        addNode(.merge, .merge)
        return entries
    }

    /// 右クリックの「挟む」の中に出す一覧。
    private func insertItem(_ title: String, _ entries: [AddEntry]) -> NSMenuItem {
        let menu = NSMenu()
        for (section, entries) in AddEntry.grouped(entries) {
            let items = entries.map { entry in
                let item = ClosureMenuItem(title: entry.content.title, action: entry.action)
                item.toolTip = entry.content.about
                return item
            }
            if section.isNested {
                let submenu = NSMenu()
                items.forEach(submenu.addItem)
                let holder = NSMenuItem(title: section.title, action: nil, keyEquivalent: "")
                holder.submenu = submenu
                menu.addItem(holder)
            } else {
                menu.addItem(.sectionHeader(title: section.title))
                items.forEach(menu.addItem)
            }
        }
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.submenu = menu
        return item
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let point = state.toModel(location(event))
        let id: UUID
        let menu = NSMenu()
        menu.autoenablesItems = false
        func add(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ClosureMenuItem(title: title, action: action)) }
        let hit = hit(point)
        switch hit {
        case nil:
            popUpAddMenu(addEntries(at: point), at: point)
            return nil
        case .link(let link):
            studio.selectedLink = link
            add("線を削除（X）") { [studio] in studio.removeSelection() }
            if link.to.signal == .image {
                // ノードの中央が線の上に来るようにする
                menu.addItem(insertItem("ここに挟む", addEntries(at: CGPoint(x: point.x - NodeLayout.width / 2, y: point.y), into: link)))
            }
            return menu
        case .output(let node), .toggle(let node), .original(let node, _), .shared(let node, _), .stage(let node, _),
             .stageToggle(let node, _), .addStage(let node, _), .node(let node),
             .lock(let node), .name(let node, _), .setting(let node, _, _), .message(let node, _, _),
             .value(let node, _, _), .cycle(let node, _, _), .fire(let node), .entry(let node, _): id = node
        case .input(let socket): id = socket.node
        case .parameter(let node, let stage, let parameter, _):
            id = node
            add("「\(parameter.label)」を初期値に戻す") { [studio] in
                studio.document.updateFilter(stage.filterID) { $0.values[parameter.name] = nil }
            }
            menu.addItem(.separator())
        }
        if !studio.selectedNodeIDs.contains(id) { studio.selectedNodeIDs = [id] }
        guard let node = graph[id] else { return nil }

        if node.name != nil {
            // 名前を付けたあとも、何のノードかわかるようにする
            let kind = NSMenuItem(title: studio.defaultTitle(of: node), action: nil, keyEquivalent: "")
            kind.isEnabled = false
            menu.insertItem(kind, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        // エフェクトが 1 つだけなら、ノードのどこを押しても、そのエフェクトの操作を出す
        if let stage = hit?.stage ?? (node.stages.count == 1 ? node.stages.first : nil) {
            addStageItems(stage, of: node, to: menu)
        }
        if !node.isControl {
            menu.addItem(insertItem(node.kind == .output ? "この前に挟む" : "この後に挟む", addEntries(at: point, after: id)))
            menu.addItem(.separator())
            guard node.kind != .output else {
                add("ノードを整列（⌥⌘L）") { [studio] in studio.arrangeNodes() }
                return menu
            }
            if node.switchInput == nil {
                add(node.isSwitchedOn ? "オフにする（M）" : "オンにする（M）") { [studio] in studio.toggleSwitches([id]) }
            }
        }
        add("複製（⇧D）") { [studio] in studio.duplicateSelectedNodes(linked: false) }
        if !node.isControl {
            add("設定を共有して複製（⌥D）") { [studio] in studio.duplicateSelectedNodes(linked: true) }
        }
        add("名前を変更") { [weak self] in self?.editName(of: id) }
        if let item = node.item {
            menu.addItem(.separator())
            menu.addPlacementItems(for: item, studio: studio)
        }
        menu.addItem(.separator())
        add("ノードを整列（⌥⌘L）") { [studio] in studio.arrangeNodes() }
        menu.addItem(.separator())
        add(node.stages.count > 1 ? "ノードごと削除（X）" : "削除（X）") { [studio] in studio.removeSelection() }
        return menu
    }

    /// エフェクト 1 つの操作を足す。
    private func addStageItems(_ stage: FilterStage, of node: Node, to menu: NSMenu) {
        let count = menu.items.count
        func add(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ClosureMenuItem(title: title, action: action)) }
        let title = studio.filterTitle(stage.filterID)
        if node.stages.count > 1 {
            add("「\(title)」を別のノードに分ける") { [studio] in
                let bottom = studio.nodeLayouts.first { $0.node.id == node.id }?.frame.maxY ?? CGFloat(node.y)
                var new: UUID?
                studio.document.updateGraph { new = $0.split(stage.id, x: node.x + 40, y: Double(bottom) + 30) }
                if let new { studio.selectedNodeIDs = [new] }
            }
            add("「\(title)」を削除") { [studio] in studio.document.removeStage(stage.id, from: node.id) }
        }
        if studio.document.users(ofFilter: stage.filterID) > 1 {
            add("設定の共有を解除") { [studio] in studio.document.makeFilterIndependent(stage.id) }
        }
        if let entry = studio.document.filter(stage.filterID).flatMap({ studio.filterEntry($0.file) }) {
            if entry.isBuiltIn {
                add("コピーを作って編集…") { [studio] in studio.copyFilterForEditing(entry) }
            } else {
                add("ファイルを開く…") { [studio] in studio.openFilter(entry) }
            }
        }
        if menu.items.count > count { menu.addItem(.separator()) }
    }
}

/// ダブルクリックしたところに出す入力欄。Return か、ほかを触ると決まり、Escape でやめる。
@MainActor
private final class InlineField: NSTextField, NSTextFieldDelegate {
    private var onEnd: ((String?) -> Void)?
    private let original: String

    /// - Parameter onEnd: 変えなかったときと、やめたときは nil が渡る
    init(frame: CGRect, text: String, isNumber: Bool, onEnd: @escaping (String?) -> Void) {
        self.onEnd = onEnd
        original = text
        super.init(frame: frame)
        stringValue = text
        let size = min(max(frame.height * 0.52, 9), 20)
        alignment = isNumber ? .right : .left
        font = isNumber ? .monospacedDigitSystemFont(ofSize: size, weight: .regular) : .systemFont(ofSize: size)
        cell?.isScrollable = true
        delegate = self
    }

    required init?(coder: NSCoder) { fatalError("使わない") }

    func finish() { end(commits: true) }

    private func end(commits: Bool) {
        guard let onEnd else { return }
        self.onEnd = nil
        let text = (currentEditor()?.string ?? stringValue).trimmingCharacters(in: .whitespacesAndNewlines)
        removeFromSuperview()
        onEnd(commits && text != original ? text : nil)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): end(commits: true)
        case #selector(NSResponder.cancelOperation(_:)): end(commits: false)
        default: return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) { end(commits: true) }
}

/// 単色のソースの色を選ぶ、macOS 標準のパネル。
@MainActor
private final class SourceColorPanel: NSObject {
    static let shared = SourceColorPanel()
    private var source: UUID?
    private weak var studio: Studio?

    func show(_ color: ColorSettings, source: UUID, studio: Studio, near anchor: CGRect?, on screen: NSScreen?) {
        let panel = NSColorPanel.shared
        // 前に選んでいたソースの色を変えてしまわないように、先に外しておく
        panel.setTarget(nil)
        panel.setAction(nil)
        self.source = source
        self.studio = studio
        panel.showsAlpha = true
        panel.color = NSColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        panel.setTarget(self)
        panel.setAction(#selector(changed))
        if !panel.isVisible, let anchor, let area = screen?.visibleFrame {
            // ノードの右に出し、画面からはみ出すときは収める
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(
                x: max(area.minX, min(anchor.maxX + 24, area.maxX - size.width)),
                y: max(area.minY, min(anchor.maxY - size.height, area.maxY - size.height))))
        }
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let source, let studio, let value = panel.color.usingColorSpace(.sRGB),
              case .color(var color) = studio.document.source(source)?.kind else { return }
        color.red = value.redComponent
        color.green = value.greenComponent
        color.blue = value.blueComponent
        color.alpha = value.alphaComponent
        studio.setColor(color, ofSource: source)
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
