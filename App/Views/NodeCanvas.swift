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
final class NodeCanvasView: NSView {
    private static let socketReach: CGFloat = 13

    private let studio: Studio
    private let state: NodeEditorState
    private var drag: Drag?
    private var isSpaceDown = false

    private enum Drag {
        case pan(last: CGPoint)
        case select(start: CGPoint, original: Set<UUID>)
        case move(start: CGPoint, positions: [UUID: CGPoint], clicked: UUID, moved: Bool)
        case link
        case value(FilterDefinition.Parameter, filter: UUID, start: CGPoint, value: Double)
    }

    init(studio: Studio, state: NodeEditorState) {
        self.studio = studio
        self.state = state
        super.init(frame: .zero)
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
        case mute(UUID)
        case parameter(NodeLayout, FilterDefinition.Parameter)
        case node(UUID)
    }

    private func hit(_ point: CGPoint) -> Hit? {
        let reach = Self.socketReach / max(state.zoom, 0.5)
        let layouts = Array(studio.nodeLayouts.reversed())
        for layout in layouts {
            if let socket = layout.outputSocket, socket.distance(to: point) <= reach { return .output(layout.node.id) }
            if let nearest = layout.inputSockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }),
               nearest.point.distance(to: point) <= reach { return .input(nearest.socket) }
            guard layout.frame.contains(point) else { continue }
            if layout.muteFrame?.contains(point) == true { return .mute(layout.node.id) }
            for (index, row) in layout.rows.enumerated() {
                if case .parameter(let parameter) = row, layout.frame(ofRow: index).insetBy(dx: 10, dy: 0).contains(point) {
                    return .parameter(layout, parameter)
                }
            }
            return .node(layout.node.id)
        }
        return nil
    }

    /// 線を離せる入口。ノードの上ならどこで離しても、いちばん近い入口につなぐ。
    private func dropSocket(_ point: CGPoint) -> InputSocket? {
        let reach = Self.socketReach * 1.5 / max(state.zoom, 0.5)
        for layout in studio.nodeLayouts.reversed() where layout.frame.insetBy(dx: -reach, dy: 0).contains(point) {
            if let nearest = layout.inputSockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }) {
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
        let view = location(event), point = state.toModel(view)
        if isSpaceDown {
            drag = .pan(last: view)
            return
        }
        let extends = event.modifierFlags.contains(.shift)
        switch hit(point) {
        case .output(let id):
            state.pending = .init(from: id, socket: nil, end: point)
            drag = .link
        case .input(let socket):
            let inputs = graph[socket.node]?.inputs ?? []
            let from = inputs.indices.contains(socket.index) ? inputs[socket.index] : nil
            state.pending = .init(from: from, socket: socket, end: point)
            drag = .link
        case .mute(let id): studio.toggleMute([id])
        case .parameter(let layout, let parameter):
            studio.selectedNodeIDs = [layout.node.id]
            guard let id = layout.node.filterID, let filter = studio.document.filter(id) else { return }
            drag = .value(parameter, filter: id, start: view, value: parameter.value(in: filter.values))
        case .node(let id):
            if extends {
                studio.selectedNodeIDs.formSymmetricDifference([id])
            } else if !studio.selectedNodeIDs.contains(id) {
                studio.selectedNodeIDs = [id]
            }
            let moving = graph.nodes.filter { studio.selectedNodeIDs.contains($0.id) }
            drag = .move(
                start: point, positions: Dictionary(uniqueKeysWithValues: moving.map { ($0.id, CGPoint(x: $0.x, y: $0.y)) }),
                clicked: id, moved: extends)
        case nil:
            drag = .select(start: point, original: extends ? studio.selectedNodeIDs : [])
            if !extends { studio.selectedNodeIDs = [] }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let view = location(event), point = state.toModel(view)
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
            state.insertionTarget = positions.count == 1 ? linkUnder(clicked) : nil
            drag = .move(start: start, positions: positions, clicked: clicked, moved: true)
        case .link: state.pending?.end = point
        case .value(let parameter, let filter, let start, let value):
            // Shift を押している間は細かく動く
            let speed = event.modifierFlags.contains(.shift) ? 0.1 : 1
            let range = parameter.maximum - parameter.minimum
            let new = value + (view.x - start.x) / ((NodeLayout.width - 20) * state.zoom) * range * speed
            studio.document.updateFilter(filter) {
                $0.values[parameter.name] = min(max(new, parameter.minimum), parameter.maximum)
            }
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        let point = state.toModel(location(event))
        switch drag {
        case .move(_, _, let clicked, let moved):
            if !moved { studio.selectedNodeIDs = [clicked] }
            if let link = state.insertionTarget {
                studio.document.updateGraph { $0.insert(existing: clicked, into: link) }
            }
        case .link: finishLink(at: point, event: event)
        default: break
        }
        drag = nil
        state.pending = nil
        state.selectionBox = nil
        state.insertionTarget = nil
    }

    private func finishLink(at point: CGPoint, event: NSEvent) {
        guard let pending = state.pending else { return }
        guard let from = pending.from else {
            // 入口から逆向きに引いた線
            if let socket = pending.socket, let source = node(at: point), source != socket.node {
                studio.document.updateGraph { $0.moveLink(from: source, at: nil, to: socket) }
            }
            return
        }
        if let socket = dropSocket(point), socket.node != from {
            studio.document.updateGraph { $0.moveLink(from: from, at: pending.socket, to: socket) }
        } else if node(at: point) == nil {
            if let old = pending.socket {
                studio.document.updateGraph { $0.moveLink(from: from, at: old, to: nil) }
            } else {
                // 何もないところで離したら、その先につなぐノードを選べるようにする
                popUpAddMenu(at: point, connecting: from, event: event)
            }
        }
    }

    /// 動かしているノードの下を通っていて、間に挟める線。
    private func linkUnder(_ id: UUID) -> NodeLink? {
        guard let node = graph[id], let frame = studio.nodeLayouts.first(where: { $0.node.id == id })?.frame,
              !graph.links.contains(where: { $0.from == id }) else { return nil }
        let layouts = Dictionary(uniqueKeysWithValues: studio.nodeLayouts.map { ($0.node.id, $0) })
        let candidates = graph.links.compactMap { link -> (link: NodeLink, distance: CGFloat)? in
            guard let start = layouts[link.from]?.outputSocket, let end = layouts[link.to.node]?.inputSocket(link.to.index),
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
        // トラックパッドは移動、マウスのホイールは Blender と同じく拡大縮小
        if event.modifierFlags.contains(.command) || !event.hasPreciseScrollingDeltas {
            let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.1
            state.zoom(by: exp(min(max(amount, -0.5), 0.5)), at: location(event))
        } else {
            state.offset.x += event.scrollingDeltaX
            state.offset.y += event.scrollingDeltaY
        }
    }

    override func magnify(with event: NSEvent) { state.zoom(by: 1 + event.magnification, at: location(event)) }

    // MARK: キー

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        switch event.specialKey {
        case .delete, .deleteForward: return studio.removeSelectedNodes()
        case .home: return state.fit(studio.nodeLayouts)
        default: break
        }
        // 日本語入力や Option の記号に左右されないように、キーの刻印で判定する
        switch (event.characters(byApplyingModifiers: [])?.lowercased(), flags) {
        case ("x", []): studio.removeSelectedNodes()
        case ("m", []): studio.toggleMute(studio.selectedNodeIDs)
        case ("a", []): selectAll(nil)
        case ("a", .shift): popUpAddMenu(at: mousePoint, event: event)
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

    override func selectAll(_ sender: Any?) { studio.selectedNodeIDs = Set(graph.nodes.map(\.id)) }

    // MARK: メニュー

    private var mousePoint: CGPoint {
        guard let window else { return .zero }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return state.toModel(bounds.contains(point) ? point : CGPoint(x: bounds.midX, y: bounds.midY))
    }

    private func popUpAddMenu(at point: CGPoint, connecting from: UUID? = nil, event: NSEvent) {
        addMenu(at: point, connecting: from).popUp(positioning: nil, at: state.toView(point), in: self)
    }

    /// - Parameter from: このノードの映像を、足したノードにつなぐ
    private func addMenu(at point: CGPoint, connecting from: UUID? = nil, after previous: UUID? = nil) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, to menu: NSMenu, _ new: Studio.NewNode) {
            menu.addItem(ClosureMenuItem(title: title) { [studio] in
                let id = studio.addNode(new, after: previous, at: CGPoint(x: point.x, y: point.y - NodeLayout.header / 2))
                guard let from else { return }
                studio.document.updateGraph { $0.connect(from, to: InputSocket(node: id, index: 0)) }
            })
        }
        for entry in studio.filterEntries { add(entry.name, to: menu, .filter(file: entry.id)) }
        add("重ねる", to: menu, .merge)
        if !studio.document.filters.isEmpty {
            let shared = NSMenu()
            for filter in studio.document.filters {
                add(studio.document.title(ofFilter: filter.id), to: shared, .sharedFilter(filter.id))
            }
            let item = NSMenuItem(title: "使っている設定を共有", action: nil, keyEquivalent: "")
            item.submenu = shared
            menu.addItem(item)
        }
        return menu
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        let point = state.toModel(location(event))
        let id: UUID
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ClosureMenuItem(title: title, action: action)) }
        switch hit(point) {
        case nil: return addMenu(at: point)
        case .output(let node), .mute(let node), .node(let node): id = node
        case .input(let socket): id = socket.node
        case .parameter(let layout, let parameter):
            id = layout.node.id
            if let filter = layout.node.filterID {
                add("「\(parameter.label)」を初期値に戻す") { [studio] in
                    studio.document.updateFilter(filter) { $0.values[parameter.name] = nil }
                }
                menu.addItem(.separator())
            }
        }
        if !studio.selectedNodeIDs.contains(id) { studio.selectedNodeIDs = [id] }
        guard let node = graph[id] else { return nil }

        let insert = NSMenuItem(title: node.kind == .output ? "この前に挟む" : "この後に挟む", action: nil, keyEquivalent: "")
        insert.submenu = addMenu(at: point, after: id)
        menu.addItem(insert)
        guard node.kind != .output else { return menu }
        menu.addItem(.separator())
        let isOff = node.item.map { !$0.isVisible } ?? node.isMuted
        add(isOff ? "オンにする（M）" : "オフにする（M）") { [studio] in studio.toggleMute([id]) }
        add("複製（⇧D）") { [studio] in studio.duplicateSelectedNodes(linked: false) }
        add("設定を共有して複製（⌥D）") { [studio] in studio.duplicateSelectedNodes(linked: true) }
        if let filter = node.filterID {
            if studio.document.users(ofFilter: filter) > 1 {
                add("共有をやめて分ける") { [studio] in studio.document.makeFilterIndependent(id) }
            }
            if let entry = studio.document.filter(filter).flatMap({ studio.filterEntry($0.file) }) {
                menu.addItem(.separator())
                if entry.isBuiltIn {
                    add("コピーを作って編集…") { [studio] in studio.copyFilterForEditing(entry) }
                } else {
                    add("ファイルを開く…") { [studio] in studio.openFilter(entry) }
                }
            }
        }
        menu.addItem(.separator())
        add("消す（X）") { [studio] in studio.removeSelectedNodes() }
        return menu
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
