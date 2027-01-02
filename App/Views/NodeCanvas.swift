import AppKit
import MinamoCore
import SwiftUI

/// Mouse and keyboard handling for the node editor. Keys follow Blender.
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
    /// How far a click may wobble without detaching a link or reordering inputs
    private static let detachThreshold: CGFloat = 4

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
        /// About to detach a node from its links with Option held down
        case detach(start: CGPoint, clicked: UUID)
        case link
        case reorder(UUID, index: Int)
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

    required init?(coder: NSCoder) { fatalError("Not used") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var graph: Graph { studio.document.currentScene.graph }

    private func location(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    // MARK: Hit testing

    private enum Hit {
        case output(UUID, Signal)
        case input(InputSocket)
        /// A blocked socket. Grabbing it moves neither a link nor the node
        case blocked(UUID)
        /// Folds and unfolds the effect's parameters
        case fold(UUID)
        case shared(UUID)
        case addEffect(UUID, CGRect)
        case lock(UUID)
        case name(UUID, CGRect)
        /// A row of a merge or stack node that can be dragged up and down
        case entry(InputSocket, index: Int)
        case parameter(UUID, FilterDefinition.Parameter, CGRect)
        case toggle(UUID)
        case original(UUID)
        /// The number on a value node
        case value(UUID, Double, CGRect)
        /// A number on a cycle node
        case cycle(UUID, CycleSettings.Field, CGRect)
        case fire(UUID)
        case setting(UUID, NodeLayout.SourceSetting, CGRect)
        case message(UUID, String, CGRect)
        case node(UUID)
        case link(NodeLink)

        var node: UUID? {
            switch self {
            case .output(let id, _), .blocked(let id), .toggle(let id), .original(let id), .shared(let id), .fold(let id), .addEffect(let id, _),
                 .parameter(let id, _, _), .lock(let id), .name(let id, _), .setting(let id, _, _),
                 .message(let id, _, _), .value(let id, _, _), .cycle(let id, _, _), .fire(let id), .node(let id): id
            case .input(let socket), .entry(let socket, _): socket.node
            case .link: nil
            }
        }
    }

    private func hit(_ point: CGPoint) -> Hit? {
        let reach = Self.socketReach / max(state.zoom, 0.5)
        let layouts = Array(studio.nodeLayouts.reversed())
        for layout in layouts {
            if let nearest = layout.outputSockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }),
               nearest.point.distance(to: point) <= reach { return .output(layout.node.id, nearest.signal) }
            if let nearest = layout.inputSockets.min(by: { $0.point.distance(to: point) < $1.point.distance(to: point) }),
               nearest.point.distance(to: point) <= reach { return .input(nearest.socket) }
            if layout.blockedSockets.contains(where: { $0.point.distance(to: point) <= reach }) { return .blocked(layout.node.id) }
            guard layout.frame.contains(point) else { continue }
            if layout.lockFrame?.contains(point) == true { return .lock(layout.node.id) }
            if layout.foldFrame?.contains(point) == true { return .fold(layout.node.id) }
            if layout.sharedFrame?.contains(point) == true { return .shared(layout.node.id) }
            if let frame = layout.nameFrame, frame.contains(point) { return .name(layout.node.id, frame) }
            for (index, row) in layout.rows.enumerated() {
                let frame = layout.frame(ofRow: index).insetBy(dx: 10, dy: 0)
                guard frame.contains(point) else { continue }
                switch row {
                case .toggle where layout.node.switchInput == nil: return .toggle(layout.node.id)
                case .original: return .original(layout.node.id)
                case .addEffect: return .addEffect(layout.node.id, frame)
                case .effect(let index, _): return .entry(InputSocket(node: layout.node.id, effect: index), index: index)
                case .parameter(let parameter) where layout.node.effect?.valueInputs[parameter.name] == nil:
                    return .parameter(layout.node.id, parameter, frame)
                case .value: return layout.node.value.map { .value(layout.node.id, $0, frame) }
                case .range(_, let minimum, let maximum):
                    let frames = NodeLayout.rangeFrames(in: frame)
                    if frames.minimum.contains(point) { return .cycle(layout.node.id, minimum, frames.minimum) }
                    if frames.maximum.contains(point) { return .cycle(layout.node.id, maximum, frames.maximum) }
                case .fire: return .fire(layout.node.id)
                case .setting(let setting): return .setting(layout.node.id, setting, frame)
                case .message(let text): return .message(layout.node.id, text, frame)
                case .input(let index, _) where layout.node.kind == .merge && layout.node.inputs.indices.contains(index):
                    return .entry(InputSocket(node: layout.node.id, index: index), index: index)
                case .output, .through, .effectOutput, .input, .toggle, .parameter: break
                }
            }
            return .node(layout.node.id)
        }
        return link(at: state.toView(point)).map { .link($0) }
    }

    /// The link at `point`, in view coordinates.
    private func link(at point: CGPoint) -> NodeLink? {
        let layouts = Dictionary(uniqueKeysWithValues: studio.nodeLayouts.map { ($0.node.id, $0) })
        return graph.links.compactMap { link -> (link: NodeLink, distance: CGFloat)? in
            guard let start = layouts[link.from]?.point(of: link.to.signal), let end = layouts[link.to.node]?.point(of: link.to)
            else { return nil }
            let distance = LinkCurve(start: state.toView(start), end: state.toView(end)).distance(to: point)
            return distance <= Self.linkReach ? (link, distance) : nil
        }
        .min { $0.distance < $1.distance }?.link
    }

    /// The input that accepts a link dragged from a `signal` output. Anywhere on a node works: it snaps to the nearest input of the same kind.
    private func dropSocket(_ point: CGPoint, _ signal: Signal) -> InputSocket? {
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

    // MARK: Mouse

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
        case .output(let id, let signal):
            state.pending = .init(from: id, signal: signal, socket: nil, end: point)
            drag = .link
        case .input(let socket):
            state.pending = .init(from: graph.source(of: socket), signal: socket.signal, socket: socket, end: point)
            drag = .link
        case .blocked(let id): studio.selectedNodeIDs = [id]
        case .toggle(let id):
            studio.selectedNodeIDs = [id]
            studio.toggleSwitches([id])
        case .original(let id):
            studio.selectedNodeIDs = [id]
            studio.document.updateGraph { $0.updateEffect(id) { $0.overlaysOriginal.toggle() } }
        case .fold(let id):
            studio.selectedNodeIDs = [id]
            studio.toggleFolding([id])
        case .shared(let id): showSharedMenu(id, at: view)
        case .addEffect(let id, let frame):
            studio.selectedNodeIDs = [id]
            popUpAddMenu(effectEntries(id), at: CGPoint(x: frame.maxX, y: frame.midY))
        case .lock(let id): studio.toggleLock(id)
        case .entry(let socket, let index):
            studio.selectedNodeIDs = [socket.node]
            drag = .reorder(socket.node, index: index)
            state.movingInput = socket
        case .setting(let id, let setting, let frame):
            studio.selectedNodeIDs = [id]
            change(setting, of: id, frame: state.toView(frame))
        case .message(let id, let text, let frame):
            studio.selectedNodeIDs = [id]
            showMessage(text, at: state.toView(frame))
        case .parameter(let id, let parameter, let frame):
            studio.selectedNodeIDs = [id]
            guard let filter = graph[id]?.effect.flatMap({ studio.document.filter($0.filterID) }) else { return }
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

    /// While Option is held, actions detach. A socket loses all its links, and dragging a node pulls it out of its link.
    private func beginDetaching(_ hit: Hit?, at point: CGPoint) -> Bool {
        switch hit {
        case .output(let id, _): studio.document.updateGraph { $0.disconnectAll(from: id) }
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
            // Don't insert the node back into the link it was just pulled out of
            let isDetaching = event.modifierFlags.contains(.option)
            state.insertionTarget = positions.count == 1 && !isDetaching ? linkUnder(clicked) : nil
            drag = .move(start: start, positions: positions, clicked: clicked, moved: true)
        case .link: state.pending?.end = point
        case .reorder(let id, let old):
            guard let index = studio.nodeLayouts.first(where: { $0.node.id == id })?.inputIndex(atY: point.y), index != old else { return }
            studio.document.updateGraph { $0.moveInput(of: id, from: old, to: index) }
            drag = .reorder(id, index: index)
            state.movingInput = graph[id]?.isStack == true ? InputSocket(node: id, effect: index) : InputSocket(node: id, index: index)
        case .parameter(let parameter, let filter, let start, let value):
            let new = value + change(from: start, to: view, span: parameter.maximum - parameter.minimum, event)
            studio.document.updateFilter(filter) {
                $0.values[parameter.name] = min(max(new, parameter.minimum), parameter.maximum)
            }
        case .value(let id, let start, let value):
            let new = value + change(from: start, to: view, span: studio.valueSpan(id), event)
            // Snap to the digits shown on screen
            let scale: Double = (studio.isCoarseValue(id) ? 1 : 100) * (event.modifierFlags.contains(.shift) ? 10 : 1)
            studio.document.updateValue(id, to: (new * scale).rounded() / scale)
        case .cycle(let id, let field, let start, let value):
            let scale = studio.dragScale(of: field, node: id, from: value)
            let steps = 1 / scale.step * (event.modifierFlags.contains(.shift) ? 10 : 1)
            let new = value + change(from: start, to: view, span: scale.span, event)
            studio.document.updateCycle(id, field, to: (new * steps).rounded() / steps)
        case .detach, nil: break
        }
    }

    /// The change for a horizontal drag. The full width covers `span`. Holding Shift makes it finer.
    private func change(from start: CGPoint, to end: CGPoint, span: Double, _ event: NSEvent) -> Double {
        (end.x - start.x) / ((NodeLayout.width - 20) * state.zoom) * span * (event.modifierFlags.contains(.shift) ? 0.1 : 1)
    }

    override func mouseUp(with event: NSEvent) {
        let point = state.toModel(location(event))
        switch drag {
        case .move(_, _, let clicked, let moved):
            if !moved { studio.selectedNodeIDs = [clicked] }
            if let link = state.insertionTarget { studio.document.updateGraph { $0.insert(existing: clicked, into: link) } }
        case .detach(_, let clicked): studio.selectedNodeIDs = [clicked]
        case .link: finishLink(at: point, event: event)
        default: break
        }
        studio.endDrag()
        drag = nil
        state.pending = nil
        state.selectionBox = nil
        state.insertionTarget = nil
        state.movingInput = nil
    }

    private func finishLink(at point: CGPoint, event: NSEvent) {
        guard let pending = state.pending else { return }
        guard let from = pending.from else {
            // A link dragged backward from an input
            guard let socket = pending.socket else { return }
            if let source = node(at: point) {
                if source != socket.node { studio.document.updateGraph { $0.moveLink(from: source, at: nil, to: socket) } }
            } else {
                popUpAddMenu(addEntries(at: point, feeding: socket), at: point)
            }
            return
        }
        if let socket = dropSocket(point, pending.signal), socket.node != from {
            studio.document.updateGraph { $0.moveLink(from: from, at: pending.socket, to: socket) }
        } else if node(at: point) == nil {
            if let old = pending.socket {
                studio.document.updateGraph { $0.moveLink(from: from, at: old, to: nil) }
            } else {
                // When dropped on empty space, offer nodes to connect there
                popUpAddMenu(addEntries(at: point, connecting: from, pending.signal), at: point)
            }
        }
    }

    /// The link passing under the node being moved, if the node can be inserted into it.
    private func linkUnder(_ id: UUID) -> NodeLink? {
        guard let node = graph[id], let frame = studio.nodeLayouts.first(where: { $0.node.id == id })?.frame,
              !graph.links.contains(where: { $0.from == id }) else { return nil }
        let layouts = Dictionary(uniqueKeysWithValues: studio.nodeLayouts.map { ($0.node.id, $0) })
        let candidates = graph.links.compactMap { link -> (link: NodeLink, distance: CGFloat)? in
            guard let start = layouts[link.from]?.point(of: link.to.signal), let end = layouts[link.to.node]?.point(of: link.to),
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
        // Trackpads scroll. Mouse wheels zoom, as in Blender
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

    // MARK: Settings on nodes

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
        case (.color(let red, let green, let blue, let alpha), _):
            let anchor = window?.convertToScreen(convert(frame, to: nil))
            let color = NSColor(srgbRed: red, green: green, blue: blue, alpha: alpha)
            SourceColorPanel.shared.show(color, source: source.id, studio: studio, near: anchor, on: window?.screen)
        case (.choice(.font, _, _), .text(let settings)):
            let menu = fontMenu(settings, source: source.id)
            menu.popUp(positioning: menu.items.first { $0.state == .on }, at: CGPoint(x: frame.minX, y: frame.minY), in: self)
        case (.text, .text(let settings)):
            edit(settings.text, label: "表示する文字", frame: frame, isNumber: false) { [studio] text in
                studio.document.updateText(source.id) { $0.text = text }
            }
        case (.bold(let isOn), .text):
            studio.document.updateText(source.id) { $0.isBold = !isOn }
        case (.textSize(let size), .text):
            editNumber(size, label: "文字の大きさ", frame: frame) { [studio] value in
                let sizes = TextSettings.sizes
                studio.document.updateText(source.id) { $0.size = min(max(value, sizes.lowerBound), sizes.upperBound) }
            }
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

    private func fontMenu(_ settings: TextSettings, source: UUID) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ family: String?) {
            let item = ClosureMenuItem(title: title) { [studio] in studio.document.updateText(source) { $0.family = family } }
            item.state = family == settings.family ? .on : .off
            menu.addItem(item)
        }
        add("標準", nil)
        menu.addItem(.separator())
        var fonts = NSFontManager.shared.availableFontFamilies.map { (family: $0, name: NodeLayout.fontName($0)) }
        // Keep the chosen font in the list even if it is not installed on this Mac
        if let family = settings.family, !fonts.contains(where: { $0.family == family }) { fonts.append((family, "\(family)（ありません）")) }
        for font in fonts.sorted(by: { $0.name.localizedStandardCompare($1.name) == .orderedAscending }) { add(font.name, font.family) }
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

    private func showSharedMenu(_ node: UUID, at point: CGPoint) {
        guard let effect = graph[node]?.effect else { return }
        let menu = NSMenu()
        menu.addItem(NSMenuItem(
            title: "\(studio.document.users(ofFilter: effect.filterID))か所で同じ設定を使っています", action: nil, keyEquivalent: ""))
        menu.addItem(ClosureMenuItem(title: "設定の共有を解除") { [studio] in studio.document.makeFilterIndependent(node) })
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
            // Accept full-width digits as well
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

    /// Shows a text field on top of the node.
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

    // MARK: Keyboard

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection([.shift, .option, .command, .control])
        switch event.specialKey {
        case .delete, .deleteForward: return studio.removeSelection()
        case .home: return state.fit(studio.nodeLayouts)
        default: break
        }
        // Go by the key itself, so that input methods and Option symbols don't interfere
        switch (event.characters(byApplyingModifiers: [])?.lowercased(), flags) {
        case ("x", []): studio.removeSelection()
        case ("h", []): studio.toggleFolding(studio.selectedNodeIDs)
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

    // MARK: Edit menu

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

    // MARK: File drops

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

    // MARK: Menus

    private var mousePoint: CGPoint {
        guard let window else { return .zero }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return state.toModel(bounds.contains(point) ? point : CGPoint(x: bounds.midX, y: bounds.midY))
    }

    /// Shows an add menu that filters by name.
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

    /// What can be applied at the end of a stack node.
    private func effectEntries(_ stack: UUID) -> [AddEntry] {
        studio.filterEntries.map { entry in
            AddEntry(.filter(entry)) { [studio] in studio.applyFilter(entry.id, after: stack) }
        }
    }

    /// - Parameters:
    ///     - from: Connect the `signal` output of this node to the new node
    ///     - socket: Connect the output of the new node here
    ///     - previous: Insert right after this node, or right before it if it is the final output
    ///     - link: Insert into this link
    private func addEntries(
        at point: CGPoint, connecting from: UUID? = nil, _ signal: Signal = .image, feeding socket: InputSocket? = nil,
        after previous: UUID? = nil, into link: NodeLink? = nil
    ) -> [AddEntry] {
        // For a link dragged backward, put the right edge of the node at the mouse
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
        if let socket, socket.signal == .effect {
            return studio.filterEntries.map { entry in
                AddEntry(.filter(entry)) { [studio] in
                    let id = studio.addNode(.filter(file: entry.id), at: place)
                    studio.document.updateGraph { $0.connect(id, to: socket) }
                }
            }
        }
        if let socket, socket.signal != .image { return entries }
        if let previous {
            entries += studio.filterEntries.map { entry in
                AddEntry(.filter(entry)) { [studio] in studio.insertNode(.filter(file: entry.id), after: previous) }
            }
            return entries + [
                AddEntry(.stack) { [studio] in studio.insertNode(.stack, after: previous) },
                AddEntry(.merge) { [studio] in studio.insertNode(.merge, after: previous) },
            ]
        }
        if let from, signal == .number {
            // Offer each parameter as something to connect to
            for entry in studio.filterEntries {
                for parameter in entry.definition?.parameters ?? [] {
                    entries.append(AddEntry(.filter(entry, parameter: parameter)) { [studio] in
                        let id = studio.addNode(.filter(file: entry.id), at: place)
                        studio.document.updateGraph { $0.connect(from, to: InputSocket(node: id, parameter: parameter.name)) }
                    })
                }
            }
            return entries
        }
        // A link from a node that outputs on/off goes to the switch of the new node
        let togglesNew = from != nil && signal == .toggle
        func connect(_ id: UUID) {
            studio.document.updateGraph { graph in
                if let from {
                    let socket = togglesNew ? InputSocket(switchOf: id)
                        : signal == .effect ? InputSocket(node: id, effect: 0) : InputSocket(node: id, index: 0)
                    graph.connect(from, to: socket)
                }
                if let socket { graph.connect(id, to: socket) }
                if let link { graph.insert(existing: id, into: link) }
            }
        }
        func addNode(_ content: AddEntry.Content, _ new: Studio.NewNode) {
            entries.append(AddEntry(content) { [studio] in connect(studio.addNode(new, at: place)) })
        }
        if from != nil, signal == .effect {
            addNode(.stack, .stack)
            return entries
        }
        func addSource(_ content: AddEntry.Content, _ new: Studio.NewSource) {
            entries.append(AddEntry(content) { [studio] in
                guard let id = studio.addSource(new, at: place, to: socket), let from else { return }
                studio.document.updateGraph { $0.connect(from, to: InputSocket(switchOf: id)) }
            })
        }

        // Sources have no video input, so they can't go at the end or in the middle of a video link
        if addsAnywhere || togglesNew {
            addSource(.syphon, .syphon)
            addSource(.image, .image)
            addSource(.text, .text)
            addSource(.color, .color)
            for source in studio.sourcesInOtherScenes { addSource(.source(source), .existing(source.id)) }
        }
        for entry in studio.filterEntries { addNode(.filter(entry), .filter(file: entry.id)) }
        addNode(.stack, .stack)
        addNode(.merge, .merge)
        return entries
    }

    /// The list inside the Insert submenu of the context menu.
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
        switch hit(point) {
        case nil:
            popUpAddMenu(addEntries(at: point), at: point)
            return nil
        case .link(let link):
            studio.selectedLink = link
            add("線を削除（X）") { [studio] in studio.removeSelection() }
            if link.to.signal == .image {
                // Put the center of the node on the link
                menu.addItem(insertItem("ここに挟む", addEntries(at: CGPoint(x: point.x - NodeLayout.width / 2, y: point.y), into: link)))
            }
            return menu
        case .output(let node, _), .blocked(let node), .toggle(let node), .original(let node), .shared(let node), .fold(let node), .addEffect(let node, _),
             .node(let node),
             .lock(let node), .name(let node, _), .setting(let node, _, _), .message(let node, _, _),
             .value(let node, _, _), .cycle(let node, _, _), .fire(let node): id = node
        case .input(let socket), .entry(let socket, _): id = socket.node
        case .parameter(let node, let parameter, _):
            id = node
            add("「\(parameter.label)」を初期値に戻す") { [studio] in
                guard let filter = studio.document.currentScene.graph[node]?.effect?.filterID else { return }
                studio.document.updateFilter(filter) { $0.values[parameter.name] = nil }
            }
            menu.addItem(.separator())
        }
        if !studio.selectedNodeIDs.contains(id) { studio.selectedNodeIDs = [id] }
        guard let node = graph[id] else { return nil }

        if node.name != nil {
            // Keep the kind of node visible even after it has been renamed
            let kind = NSMenuItem(title: studio.defaultTitle(of: node), action: nil, keyEquivalent: "")
            kind.isEnabled = false
            menu.insertItem(kind, at: 0)
            menu.insertItem(.separator(), at: 1)
        }
        if let effect = node.effect { addEffectItems(effect, of: id, to: menu) }
        if node.kind == .output || graph.isOnImagePath(id) {
            menu.addItem(insertItem(node.kind == .output ? "この前に挟む" : "この後に挟む", addEntries(at: point, after: id)))
            menu.addItem(.separator())
            guard node.kind != .output else {
                add("ノードを整列（⌥⌘L）") { [studio] in studio.arrangeNodes() }
                return menu
            }
        }
        if node.hasSwitch, node.switchInput == nil {
            add(node.isSwitchedOn ? "オフにする（M）" : "オンにする（M）") { [studio] in studio.toggleSwitches([id]) }
        }
        add("複製（⇧D）") { [studio] in studio.duplicateSelectedNodes(linked: false) }
        if node.isSource || node.isEffect {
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
        add("削除（X）") { [studio] in studio.removeSelection() }
        return menu
    }

    /// Adds the commands that only effects have.
    private func addEffectItems(_ effect: Effect, of node: UUID, to menu: NSMenu) {
        func add(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ClosureMenuItem(title: title, action: action)) }
        add(effect.isExpanded ? "設定を閉じる（H）" : "設定を開く（H）") { [studio] in studio.toggleFolding([node]) }
        if studio.document.users(ofFilter: effect.filterID) > 1 {
            add("設定の共有を解除") { [studio] in studio.document.makeFilterIndependent(node) }
        }
        if let entry = studio.document.filter(effect.filterID).flatMap({ studio.filterEntry($0.file) }) {
            if entry.isBuiltIn {
                add("コピーを作って編集…") { [studio] in studio.copyFilterForEditing(entry) }
            } else {
                add("ファイルを開く…") { [studio] in studio.openFilter(entry) }
            }
        }
        menu.addItem(.separator())
    }
}

/// The text field shown on double-click. Return or clicking elsewhere confirms, and Escape cancels.
@MainActor
private final class InlineField: NSTextField, NSTextFieldDelegate {
    private var onEnd: ((String?) -> Void)?
    private let original: String

    /// - Parameter onEnd: Receives nil if nothing changed or the edit was canceled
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

    required init?(coder: NSCoder) { fatalError("Not used") }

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

/// The standard macOS panel, used to pick the color of a color or text source.
@MainActor
private final class SourceColorPanel: NSObject {
    static let shared = SourceColorPanel()
    private var source: UUID?
    private weak var studio: Studio?

    func show(_ color: NSColor, source: UUID, studio: Studio, near anchor: CGRect?, on screen: NSScreen?) {
        let panel = NSColorPanel.shared
        // Detach first, so that the previously selected source doesn't change color
        panel.setTarget(nil)
        panel.setAction(nil)
        self.source = source
        self.studio = studio
        panel.showsAlpha = true
        panel.color = color
        panel.setTarget(self)
        panel.setAction(#selector(changed))
        if !panel.isVisible, let anchor, let area = screen?.visibleFrame {
            // Show it to the right of the node, moved back onto the screen if it would run off
            let size = panel.frame.size
            panel.setFrameOrigin(CGPoint(
                x: max(area.minX, min(anchor.maxX + 24, area.maxX - size.width)),
                y: max(area.minY, min(anchor.maxY - size.height, area.maxY - size.height))))
        }
        panel.orderFront(nil)
    }

    @objc private func changed(_ panel: NSColorPanel) {
        guard let source, let studio, let value = panel.color.usingColorSpace(.sRGB) else { return }
        studio.setColor(
            red: value.redComponent, green: value.greenComponent, blue: value.blueComponent, alpha: value.alphaComponent, ofSource: source)
    }
}

private extension CGPoint {
    func distance(to other: CGPoint) -> CGFloat { hypot(x - other.x, y - other.y) }
}
