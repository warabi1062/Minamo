import CoreGraphics
import Foundation

/// How the video of a scene is made: source → effect → merge → output, as nodes and links.
///
/// Links are stored in the node they lead to. `Signal` is the kind of thing that flows through a link.
/// The kind of input also tells which of an effect's two outputs a link comes from.
public struct Graph: Codable, Equatable, Sendable {
    /// The distance between columns when nodes are laid out
    public static let columnWidth: Double = 280

    public private(set) var nodes: [Node]

    /// The initial state, with a merge node connected to the output
    public init() {
        let merge = Node(kind: .merge, x: 0, y: 0)
        var output = Node(kind: .output, x: 280, y: 0)
        output.inputs = [merge.id]
        nodes = [merge, output]
    }

    public subscript(_ id: UUID) -> Node? { nodes.first { $0.id == id } }

    public var output: Node? { nodes.first { $0.kind == .output } }

    public var links: [NodeLink] {
        nodes.flatMap { node -> [NodeLink] in
            let images = node.inputs.enumerated().compactMap { index, from in
                from.map { NodeLink(from: $0, to: InputSocket(node: node.id, index: index)) }
            }
            let toggle = node.switchInput.map { NodeLink(from: $0, to: InputSocket(switchOf: node.id)) }
            let effects = node.effects.enumerated().map { NodeLink(from: $1, to: InputSocket(node: node.id, effect: $0)) }
            let values = node.valueInputs.sorted { $0.key < $1.key }
                .map { NodeLink(from: $1, to: InputSocket(node: node.id, parameter: $0)) }
            return images + (toggle.map { [$0] } ?? []) + effects + values
        }
    }

    public mutating func update(_ id: UUID, _ change: (inout Node) -> Void) {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        change(&nodes[index])
    }

    public mutating func add(_ node: Node) { nodes.append(node) }

    // MARK: Links

    /// Whether `target` uses the video of `id`, directly or indirectly.
    public func isUsed(_ id: UUID, by target: UUID) -> Bool {
        var visited = Set<UUID>()
        var rest = [target]
        while let next = rest.popLast() {
            if next == id { return true }
            guard visited.insert(next).inserted else { continue }
            rest += self[next]?.contentInputs ?? []
        }
        return false
    }

    /// The node connected to `socket`.
    public func source(of socket: InputSocket) -> UUID? {
        guard let node = self[socket.node] else { return nil }
        switch socket.port {
        case .toggle: return node.switchInput
        case .value(let name): return node.valueInputs[name]
        case .effect(let index): return node.effects.indices.contains(index) ? node.effects[index] : nil
        case .image(let index): return node.inputs.indices.contains(index) ? node.inputs[index] : nil
        }
    }

    /// The outputs of `node` that can be connected now. An effect is used either in a video link or in a stack node, never both
    public func availableOutputs(of node: Node) -> [Signal] {
        guard node.isEffect else { return node.outputs }
        if isOnImagePath(node.id) { return [.image] }
        return links.contains { $0.from == node.id } ? [.effect] : node.outputs
    }

    /// Only the same kinds connect. Loops and links from a node to itself aren't allowed.
    public func canConnect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard let source = self[from], let node = self[socket.node], availableOutputs(of: source).contains(socket.signal) else { return false }
        switch socket.port {
        case .toggle: return node.hasSwitch
        case .value: return node.isEffect || node.isSource
        case .effect(let index): return index >= 0 && node.isStack && !isUsed(node.id, by: from)
        case .image(0) where node.isEffect && !availableOutputs(of: node).contains(.image): return false
        case .image(let index): return index >= 0 && node.hasImageInput && !isUsed(node.id, by: from)
        }
    }

    /// Videos of a merge node and effects of a stack node are inserted at the given position. Other inputs replace their link.
    @discardableResult
    public mutating func connect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard canConnect(from, to: socket) else { return false }
        update(socket.node) { node in
            switch socket.port {
            case .toggle: node.switchInput = from
            case .value(let name): node.valueInputs[name] = from
            case .effect(let index): node.effects.insert(from, at: min(index, node.effects.count))
            case .image(let index) where node.kind == .merge: node.inputs.insert(from, at: min(index, node.inputs.count))
            case .image(let index): node.inputs.set(from, at: index)
            }
        }
        return true
    }

    public mutating func disconnect(_ socket: InputSocket) {
        update(socket.node) { node in
            switch socket.port {
            case .toggle: node.switchInput = nil
            case .value(let name): node.valueInputs[name] = nil
            case .effect(let index): if node.effects.indices.contains(index) { node.effects.remove(at: index) }
            case .image(let index):
                guard node.inputs.indices.contains(index) else { return }
                if node.kind == .merge { node.inputs.remove(at: index) } else { node.inputs[index] = nil }
            }
        }
    }

    /// Removes all links from the outputs of `id`.
    public mutating func disconnectAll(from id: UUID) {
        for index in nodes.indices {
            nodes[index].disconnectControls { $0 == id }
            if nodes[index].kind == .merge {
                nodes[index].inputs.removeAll { $0 == id }
            } else {
                nodes[index].mapImageInputs { $0 == id ? nil : $0 }
            }
        }
    }

    /// Takes nodes out of their links. The two sides are reconnected, and links among the removed nodes stay.
    ///
    /// Effects and cycles connected to a detached stack node stay connected, because no video passes through them.
    public mutating func detach(_ ids: Set<UUID>) {
        let ids = ids.filter { self[$0].map { $0.kind != .output } ?? false }
        let old = self
        // Skip the detached nodes and find the video that comes before them
        func upstream(_ id: UUID) -> [UUID] {
            guard ids.contains(id), let node = old[id] else { return [id] }
            let inputs = node.kind == .merge ? node.inputs : [node.mainInput]
            return inputs.compactMap { $0 }.flatMap(upstream)
        }
        for index in nodes.indices {
            let isDetached = ids.contains(nodes[index].id)
            if !isDetached { nodes[index].disconnectControls(where: ids.contains) }
            if nodes[index].kind == .merge {
                nodes[index].inputs = nodes[index].inputs.flatMap { input -> [UUID?] in
                    guard let input, ids.contains(input) != isDetached else { return [input] }
                    return isDetached ? [] : upstream(input)
                }
            } else {
                nodes[index].mapImageInputs { ids.contains($0) == isDetached ? $0 : isDetached ? nil : upstream($0).first }
            }
        }
    }

    /// What happens when the end of a link is dragged and released.
    /// - Parameters:
    ///     - old: Where it was connected. nil for a new link
    ///     - socket: Where it was released. nil for empty space, which removes the link from `old`
    /// - Returns: false, with nothing changed, if it can't be connected there
    @discardableResult
    public mutating func moveLink(from: UUID, at old: InputSocket?, to socket: InputSocket?) -> Bool {
        if let old, old == socket { return true }
        var copy = self
        if let old { copy.disconnect(old) }
        if var socket {
            // When moving within a list of inputs, the ones after the removed link shift up
            if let old, old.node == socket.node {
                switch (old.port, socket.port) {
                case (.image(let from), .image(let to)) where from < to && self[old.node]?.kind == .merge: socket.port = .image(to - 1)
                case (.effect(let from), .effect(let to)) where from < to: socket.port = .effect(to - 1)
                default: break
                }
            }
            guard copy.connect(from, to: socket) else { return false }
        }
        self = copy
        return true
    }

    // MARK: Adding and removing nodes

    /// Removes a node. If video passed through it, its two sides are reconnected to keep the video flowing.
    public mutating func remove(_ id: UUID) {
        guard let node = self[id], node.kind != .output else { return }
        for index in nodes.indices {
            nodes[index].disconnectControls { $0 == id }
            if nodes[index].kind == .merge {
                nodes[index].inputs = nodes[index].inputs.flatMap { input -> [UUID?] in
                    guard input == id else { return [input] }
                    return node.kind == .merge ? node.inputs : node.mainInput.map { [$0] } ?? []
                }
            } else {
                nodes[index].mapImageInputs { $0 == id ? node.mainInput : $0 }
            }
        }
        nodes.removeAll { $0.id == id }
    }

    /// Adds `node` so that everything that used the video of `previous` goes through it.
    public mutating func insert(_ node: Node, after previous: UUID) {
        guard self[previous]?.hasImageOutput == true else { return add(node) }
        for index in nodes.indices { nodes[index].mapImageInputs { $0 == previous ? node.id : $0 } }
        var node = node
        node.inputs = [previous]
        nodes.append(node)
    }

    /// Inserts an existing node into a video link.
    /// - Returns: false, with nothing changed, if it can't be inserted
    @discardableResult
    public mutating func insert(existing id: UUID, into link: NodeLink) -> Bool {
        let entry = InputSocket(node: id, index: 0)
        guard links.contains(link), case .image(let index) = link.to.port, let node = self[id], node.hasImageOutput,
              node.mainInput == nil, canConnect(link.from, to: entry), !isUsed(link.to.node, by: id) else { return false }
        connect(link.from, to: entry)
        update(link.to.node) { $0.inputs[index] = id }
        return true
    }

    /// Whether the node is in a video link, or can be inserted into one. Excludes effects connected only to a stack node
    public func isOnImagePath(_ id: UUID) -> Bool {
        guard let node = self[id], node.hasImageOutput else { return false }
        return !node.isEffect || node.mainInput != nil || links.contains { $0.from == id && $0.to.signal == .image }
    }

    /// The source, and the effects and stack nodes that carry only its video. `merge` is where that chain enters a merge node.
    func chain(from item: UUID) -> (nodes: [UUID], merge: InputSocket?) {
        let links = links
        var chain = [item]
        while true {
            let next = links.filter { $0.from == chain.last && $0.to.signal == .image }
            guard next.count == 1, let node = self[next[0].to.node] else { return (chain, nil) }
            if node.kind == .merge { return (chain, next[0].to) }
            guard node.isStack || node.isEffect, next[0].to.port == .image(0) else { return (chain, nil) }
            chain.append(node.id)
        }
    }

    /// Parameter values, with those that have a number node connected replaced by its number.
    /// - Parameter cycles: The current state of the cycle nodes. Those missing use the middle of their range
    public func values(_ saved: [String: Double], at node: Node, cycles: [UUID: CycleReading] = [:]) -> [String: Double] {
        saved.merging(node.valueInputs.compactMapValues { cycles[$0]?.value ?? self[$0]?.number }) { $1 }
    }

    /// Whether the node is on. Follows whatever is connected to its switch, if anything.
    /// - Parameter cycles: The current state of the cycle nodes. Those missing count as off
    public func isOn(_ node: Node, cycles: [UUID: CycleReading]) -> Bool {
        node.switchInput.map { cycles[$0]?.isActive ?? false } ?? node.isSwitchedOn
    }

    /// The nodes used for the output video.
    public var usedNodes: Set<UUID> {
        var used = Set<UUID>()
        var rest = output.map { [$0.id] } ?? []
        while let id = rest.popLast() {
            guard used.insert(id).inserted else { continue }
            if let node = self[id] { rest += node.contentInputs + node.controlInputs }
        }
        return used
    }

    /// The merge node closest to the output. Created right before the output if there is none.
    mutating func mainMerge() -> UUID {
        var next = output?.mainInput
        while let id = next, let node = self[id] {
            if node.kind == .merge { return id }
            next = node.mainInput
        }
        let output = output!
        var merge = Node(kind: .merge, x: output.x, y: output.y)
        merge.inputs = output.mainInput.map { [$0] } ?? []
        update(output.id) {
            $0.inputs = [merge.id]
            $0.x += Self.columnWidth
        }
        nodes.append(merge)
        return merge.id
    }

    // MARK: Stacking order

    /// The sources from front to back. Those not connected to the output come last.
    public var items: [SceneItem] {
        var result: [SceneItem] = []
        var visited = Set<UUID>()
        func visit(_ id: UUID) {
            guard visited.insert(id).inserted, let node = self[id] else { return }
            if case .source(let item) = node.kind { result.append(item) }
            node.contentInputs.forEach(visit)
        }
        if let output { visit(output.id) }
        for case .source(let item) in nodes.map(\.kind) where !visited.contains(item.id) { result.append(item) }
        return result
    }

    /// Moves a video of a merge node, or an effect of a stack node, up or down. Higher videos are drawn in front, and effects apply from the top down.
    public mutating func moveInput(of id: UUID, from: Int, to: Int) {
        update(id) { node in
            if node.isStack { node.effects.move(from, to: to) } else if node.kind == .merge { node.inputs.move(from, to: to) }
        }
    }

    /// The merge input that decides the source's stacking order, and how many inputs that merge node has.
    ///
    /// With nested merge nodes, the source moves within the innermost one. nil if there is no order to change
    public func layer(of item: UUID) -> (merge: UUID, index: Int, count: Int)? {
        var id = item
        while let socket = chain(from: id).merge, case .image(let index) = socket.port, let count = self[socket.node]?.inputs.count {
            if count > 1 { return (socket.node, index, count) }
            id = socket.node
        }
        return nil
    }

    // MARK: Repairing and copying

    /// Removes dangling references and loops.
    /// - Parameter validate: Repairs dangling references inside a node. Returns false to remove the whole node
    mutating func repair(validate: (inout Node) -> Bool) {
        var seen = Set<UUID>()
        var hasOutput = false
        nodes = nodes.compactMap { node in
            var node = node
            guard validate(&node), seen.insert(node.id).inserted else { return nil }
            if node.kind == .output {
                if hasOutput { return nil }
                hasOutput = true
            }
            return node
        }
        if !hasOutput { nodes.append(Node(kind: .output, x: 280, y: 0)) }

        // Reconnect the links one at a time, and drop those that can't be connected
        let old = links
        for index in nodes.indices {
            if nodes[index].kind == .merge { nodes[index].inputs = [] } else { nodes[index].mapImageInputs { _ in nil } }
            nodes[index].disconnectControls { _ in true }
        }
        for link in old {
            var socket = link.to
            // Dropping an earlier link shifts the numbers
            switch (socket.port, self[socket.node]) {
            case (.image, let node?) where node.kind == .merge: socket.port = .image(node.inputs.count)
            case (.effect, let node?): socket.port = .effect(node.effects.count)
            default: break
            }
            connect(link.from, to: socket)
        }
    }

    /// A copy with all new IDs. Filter settings and sources are shared with the original.
    func copy() -> Graph {
        let ids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UUID()) })
        var copy = self
        copy.nodes = nodes.map { node in
            var node = node
            node.id = ids[node.id]!
            node.mapImageInputs { ids[$0] }
            node.switchInput = node.switchInput.flatMap { ids[$0] }
            node.effects = node.effects.compactMap { ids[$0] }
            node.valueInputs = node.valueInputs.compactMapValues { ids[$0] }
            if case .source(var item) = node.kind {
                item.id = node.id
                node.kind = .source(item)
            }
            return node
        }
        return copy
    }
}

/// What flows through a link. Only outputs and inputs of the same kind connect.
public enum Signal: Hashable, Sendable {
    case image
    /// An effect, to be applied by a stack node
    case effect
    /// A number that drives a parameter
    case number
    /// On or off, which flips a node's switch
    case toggle
}

public struct Node: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        /// A source in the scene. `SceneItem.id` is the same as the node's ID
        case source(SceneItem)
        /// A single effect. Goes into a video link, or connects to a stack node
        case effect(Effect)
        /// Applies the connected effects to a video, from the top down
        case stack([UUID])
        /// Draws higher inputs in front
        case merge
        case output
        /// Outputs a number. Connects to a parameter of an effect or a pattern
        case value(Double)
        /// Outputs a number that changes over time. Connects to the same places as a value
        case cycle(CycleSettings)
        /// Switches on and off over time. Connects to a node's switch. Uses only the interval and the length
        case switchCycle(CycleSettings)
    }

    public internal(set) var id: UUID
    public internal(set) var kind: Kind
    /// A name given by the user. If nil, the name of its kind is shown. Unused for sources, which are named by `Source`
    public internal(set) var name: String?
    /// The position of the top left corner in the editor
    public var x: Double
    public var y: Double
    /// The switch is off. For sources, `SceneItem.isVisible` is the switch
    var isMuted = false
    /// The node connected to the switch. While there is one, `isSwitchedOn` isn't used
    public internal(set) var switchInput: UUID?
    /// Video inputs. For effects, the first is the video to process, and the rest are the extra inputs declared with `@input`
    public internal(set) var inputs: [UUID?] = []

    init(id: UUID = UUID(), kind: Kind, x: Double, y: Double) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
    }

    init(item: SceneItem, x: Double, y: Double) { self.init(id: item.id, kind: .source(item), x: x, y: y) }

    /// The input whose video passes through this node
    public var mainInput: UUID? { inputs.first ?? nil }

    public var item: SceneItem? { if case .source(let item) = kind { item } else { nil } }
    public internal(set) var effect: Effect? {
        get { if case .effect(let effect) = kind { effect } else { nil } }
        set { if isEffect, let newValue { kind = .effect(newValue) } }
    }
    /// The effects connected to a stack node, applied from the top down
    public internal(set) var effects: [UUID] {
        get { if case .stack(let effects) = kind { effects } else { [] } }
        set { if isStack { kind = .stack(newValue) } }
    }
    /// The number nodes connected to the parameters of an effect or a pattern, by `@param` name
    public internal(set) var valueInputs: [String: UUID] {
        get { effect?.valueInputs ?? item?.valueInputs ?? [:] }
        set {
            effect?.valueInputs = newValue
            if case .source(var item) = kind {
                item.valueInputs = newValue
                kind = .source(item)
            }
        }
    }
    public var isEffect: Bool { effect != nil }
    public var isStack: Bool { if case .stack = kind { true } else { false } }
    public var value: Double? { if case .value(let value) = kind { value } else { nil } }
    /// The settings of a number cycle or an on/off cycle
    public var cycle: CycleSettings? {
        switch kind {
        case .cycle(let settings), .switchCycle(let settings): settings
        default: nil
        }
    }
    /// The number that a number node outputs regardless of time. For a number cycle, the middle of its range. nil for other nodes
    public var number: Double? { outputs.contains(.number) ? value ?? cycle.map { ($0.valueMinimum + $0.valueMaximum) / 2 } : nil }
    public var isSource: Bool { item != nil }

    /// What comes out of the node. Effects have one output for the processed video and one for a stack node. `Graph.availableOutputs` tells which can be connected now
    public var outputs: [Signal] {
        switch kind {
        case .source, .stack, .merge: [.image]
        case .effect: [.image, .effect]
        case .output: []
        case .value, .cycle: [.number]
        case .switchCycle: [.toggle]
        }
    }
    public var hasImageInput: Bool { !isSource && !isControl }
    public var hasImageOutput: Bool { outputs.contains(.image) }
    /// Whether it can be switched on and off
    public var hasSwitch: Bool { hasImageOutput }
    /// The switch operated by hand. While off, sources are hidden, effects aren't applied, and merge and stack nodes pass their first input through
    public var isSwitchedOn: Bool {
        get { item?.isVisible ?? !isMuted }
        set {
            if case .source(var item) = kind {
                item.isVisible = newValue
                kind = .source(item)
            } else {
                isMuted = !newValue
            }
        }
    }
    /// Whether the node drives other nodes instead of carrying video
    public var isControl: Bool { !hasImageOutput && kind != .output }

    /// The nodes connected to make the video itself. Excludes the switch and the parameters
    var contentInputs: [UUID] { inputs.compactMap { $0 } + effects }

    /// The nodes connected to the switch and the parameters
    var controlInputs: [UUID] { (switchInput.map { [$0] } ?? []) + valueInputs.values }

    /// Replaces the nodes connected to the video inputs.
    mutating func mapImageInputs(_ transform: (UUID) -> UUID?) { inputs = inputs.map { $0.flatMap(transform) } }

    /// Removes links to the switch, the effects and the parameters.
    mutating func disconnectControls(where shouldRemove: (UUID) -> Bool) {
        if let id = switchInput, shouldRemove(id) { switchInput = nil }
        effects.removeAll(where: shouldRemove)
        valueInputs = valueInputs.filter { !shouldRemove($0.value) }
    }
}

// MARK: Reading saved settings

extension Graph {
    public init(from decoder: any Decoder) throws {
        nodes = try decoder.container(keyedBy: CodingKeys.self).decode([StoredNode].self, forKey: .nodes).flatMap(\.nodes)
    }
}

private extension Array {
    mutating func move(_ from: Int, to: Int) {
        if indices.contains(from), indices.contains(to) { insert(remove(at: from), at: to) }
    }
}

private extension [UUID?] {
    /// Sets the input at `index`, filling any gap with empty ones.
    mutating func set(_ id: UUID, at index: Int) {
        while count <= index { append(nil) }
        self[index] = id
    }
}

/// Where a link leads.
public struct InputSocket: Hashable, Sendable {
    public enum Port: Hashable, Sendable {
        /// A video input, counted from the top. For effects, 0 is the video to process, and 1 and up follow the order of `@input`
        case image(Int)
        /// An effect of a stack node, counted from the top
        case effect(Int)
        /// The node's switch
        case toggle
        /// A parameter of an effect or a pattern, by `@param` name
        case value(String)
    }

    public var node: UUID
    public var port: Port

    public init(node: UUID, index: Int) {
        self.node = node
        port = .image(index)
    }

    public init(node: UUID, effect index: Int) {
        self.node = node
        port = .effect(index)
    }

    public init(node: UUID, parameter: String) {
        self.node = node
        port = .value(parameter)
    }

    public init(switchOf node: UUID) {
        self.node = node
        port = .toggle
    }

    /// What it accepts
    public var signal: Signal {
        switch port {
        case .image: .image
        case .effect: .effect
        case .toggle: .toggle
        case .value: .number
        }
    }
}

public struct NodeLink: Hashable, Sendable {
    public var from: UUID
    public var to: InputSocket

    public init(from: UUID, to: InputSocket) {
        self.from = from
        self.to = to
    }
}

/// A way to change the stacking order.
public enum LayerMove: CaseIterable, Sendable {
    case front, forward, backward, back

    /// The first (0) is frontmost
    public func target(from index: Int, count: Int) -> Int {
        switch self {
        case .front: 0
        case .forward: max(index - 1, 0)
        case .backward: min(index + 1, count - 1)
        case .back: count - 1
        }
    }
}
