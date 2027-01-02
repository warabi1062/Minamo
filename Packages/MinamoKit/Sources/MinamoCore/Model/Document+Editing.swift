import CoreGraphics
import Foundation

/// Actions from the UI, kept independent of it so that they can be tested.
extension Document {
    // MARK: Sources

    /// Adds a source to the current scene.
    /// - Parameters:
    ///     - point: Where to put the node. To the left of what it connects to if nil
    ///     - socket: What to connect to. Placed in front of everything if nil
    @discardableResult
    public mutating func addSource(
        name: String, kind: SourceKind, placement: Placement = Placement(), at point: CGPoint? = nil, to socket: InputSocket? = nil
    ) -> SceneItem {
        let source = Source(name: uniqueSourceName(name), kind: kind)
        sources.append(source)
        return place(source.id, placement: placement, at: point, to: socket)
    }

    /// Puts an existing source in the current scene as well. Its contents are shared.
    @discardableResult
    public mutating func place(
        _ sourceID: UUID, placement: Placement = Placement(), at point: CGPoint? = nil, to socket: InputSocket? = nil
    ) -> SceneItem {
        var item = SceneItem(sourceID: sourceID)
        item.placement = placement
        updateGraph { graph in
            let socket = socket ?? InputSocket(node: graph.mainMerge(), index: 0)
            let target = graph[socket.node]
            let x = point.map { Double($0.x) } ?? (target?.x ?? 0) - Graph.columnWidth
            // Put it at the top of its column. The frontmost source is then on top, and the links don't cross
            let column = graph.nodes.filter { abs($0.x - x) < Graph.columnWidth / 2 }
            graph.add(Node(item: item, x: x, y: point.map { Double($0.y) } ?? column.map { $0.y - 160 }.min() ?? target?.y ?? 0))
            graph.connect(item.id, to: socket)
        }
        return item
    }

    /// Removes the source from the current scene, along with effects applied only to it. Sources no longer used in any scene are deleted.
    public mutating func removeItem(_ itemID: UUID) {
        guard currentScene.graph[itemID]?.item != nil else { return }
        let graph = currentScene.graph
        let chain = Set(graph.chain(from: itemID).nodes)
        // Keep effects that are applied to other videos too
        removeNodes(chain.union(chain.flatMap { graph[$0]?.effects ?? [] }.filter { effect in
            graph.links.allSatisfy { $0.from != effect || chain.contains($0.to.node) }
        }))
    }

    /// Changes the stacking order.
    public mutating func moveItem(_ itemID: UUID, _ move: LayerMove) {
        guard let layer = currentScene.graph.layer(of: itemID) else { return }
        updateGraph { $0.moveInput(of: layer.merge, from: layer.index, to: move.target(from: layer.index, count: layer.count)) }
    }

    public mutating func updateItem(_ itemID: UUID, _ change: (inout SceneItem) -> Void) {
        updateGraph { graph in
            graph.update(itemID) { node in
                guard var item = node.item else { return }
                change(&item)
                node.kind = .source(item)
            }
        }
    }

    public mutating func updateSource(_ id: UUID, _ change: (inout Source) -> Void) {
        guard let index = sources.firstIndex(where: { $0.id == id }) else { return }
        change(&sources[index])
    }

    /// Changes a text source. Keeps its center in place in every scene, since the size follows the text.
    public mutating func updateText(_ id: UUID, _ change: (inout TextSettings) -> Void) {
        guard case .text(let old) = source(id)?.kind else { return }
        var new = old
        change(&new)
        updateSource(id) { $0.kind = .text(new) }
        guard let before = TextProvider.size(of: old), let after = TextProvider.size(of: new), before != after else { return }
        for index in scenes.indices {
            for item in scenes[index].items where item.sourceID == id {
                let previous = item.crop.size(of: before), current = item.crop.size(of: after)
                scenes[index].graph.update(item.id) { node in
                    var item = item
                    item.placement.x += (previous.width - current.width) * item.placement.scaleX / 2
                    item.placement.y += (previous.height - current.height) * item.placement.scaleY / 2
                    node.kind = .source(item)
                }
            }
        }
    }

    public func uniqueSourceName(_ base: String) -> String {
        Self.uniqueName(base, among: sources.map(\.name))
    }

    // MARK: Nodes

    public mutating func updateGraph(_ change: (inout Graph) -> Void) {
        change(&scenes[currentSceneIndex].graph)
    }

    /// Adds an effect node.
    /// - Parameters:
    ///     - point: Where to put it. If nil, at the top of the column to the left of what it connects to, or of the output
    ///     - socket: The input of a stack node to connect to
    @discardableResult
    public mutating func addEffect(_ file: String, at point: CGPoint? = nil, to socket: InputSocket? = nil) -> Node {
        let filter = FilterInstance(file: file)
        filters.append(filter)
        return addControl(.effect(Effect(filterID: filter.id)), at: point, to: socket)
    }

    /// Applies one effect to the video coming out of `previous`.
    ///
    /// Joins a neighboring stack node if the result looks the same, or creates one.
    /// - Parameter previous: For a stack node, the effect goes at its end. For an effect in a stack node, right after it. For the output, right before it
    @discardableResult
    public mutating func applyFilter(_ file: String, after previous: UUID) -> (stack: UUID, effect: UUID) {
        let graph = currentScene.graph
        /// Whether this is a stack node that is always on
        func isPlain(_ id: UUID?) -> Bool {
            id.flatMap { graph[$0] }.map { $0.isStack && $0.switchInput == nil && $0.isSwitchedOn } ?? false
        }
        let links = graph.links.filter { $0.from == previous }, users = links.filter { $0.to.signal == .image }
        let isOnImagePath = graph.isOnImagePath(previous)
        let socket: InputSocket
        if let stack = graph[previous], stack.isStack {
            socket = InputSocket(node: previous, effect: stack.effects.count)
        } else if !isOnImagePath, let user = links.first(where: { $0.to.signal == .effect }), case .effect(let index) = user.to.port {
            socket = InputSocket(node: user.to.node, effect: index + 1)
        } else if let output = graph[previous], output.kind == .output, let last = output.mainInput, isPlain(last) {
            socket = InputSocket(node: last, effect: graph[last]!.effects.count)
        } else if users.count == 1, users[0].to.port == .image(0), isPlain(users[0].to.node) {
            socket = InputSocket(node: users[0].to.node, effect: 0)
        } else {
            let place = isOnImagePath ? previous : graph.output?.id
            socket = InputSocket(node: addStack(after: place).id, effect: 0)
        }
        return (socket.node, addEffect(file, to: socket).id)
    }

    /// Adds a stack node.
    /// - Parameter previous: Inserts right after this node, or right before it if it is the output. Left unconnected if nil
    @discardableResult
    public mutating func addStack(after previous: UUID? = nil, x: Double = 0, y: Double = 0) -> Node {
        add(.stack([]), after: previous, x: x, y: y)
    }

    @discardableResult
    public mutating func addMerge(after previous: UUID? = nil, x: Double = 0, y: Double = 0) -> Node {
        add(.merge, after: previous, x: x, y: y)
    }

    @discardableResult
    public mutating func addValue(_ value: Double, at point: CGPoint? = nil, to socket: InputSocket? = nil) -> Node {
        addControl(.value(value), at: point, to: socket)
    }

    @discardableResult
    public mutating func addCycle(
        _ settings: CycleSettings = CycleSettings(for: nil), at point: CGPoint? = nil, to socket: InputSocket? = nil
    ) -> Node {
        addControl(.cycle(settings), at: point, to: socket)
    }

    @discardableResult
    public mutating func addSwitchCycle(
        _ settings: CycleSettings = CycleSettings(), at point: CGPoint? = nil, to socket: InputSocket? = nil
    ) -> Node {
        addControl(.switchCycle(settings), at: point, to: socket)
    }

    /// Adds a node that isn't part of a video link: a number, an on/off or an effect.
    /// - Parameters:
    ///     - point: Where to put it. If nil, at the top of the column to the left of what it connects to, or of the output
    ///     - socket: What to connect to
    private mutating func addControl(_ kind: Node.Kind, at point: CGPoint?, to socket: InputSocket?) -> Node {
        let graph = currentScene.graph
        let target = socket.flatMap { graph[$0.node] } ?? graph.output
        let x = point.map { Double($0.x) } ?? (target?.x ?? 0) - Graph.columnWidth
        let column = graph.nodes.filter { abs($0.x - x) < Graph.columnWidth / 2 }
        // Leave enough space not to overlap the node above
        let height: Double = switch kind {
        case .cycle, .switchCycle, .effect: 160
        default: 110
        }
        let node = Node(kind: kind, x: x, y: point.map { Double($0.y) } ?? column.map { $0.y - height }.min() ?? target?.y ?? 0)
        updateGraph { graph in
            graph.add(node)
            if let socket { graph.connect(node.id, to: socket) }
        }
        return node
    }

    /// Names a node. An empty name brings back the name of its kind.
    public mutating func renameNode(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        updateGraph { graph in
            graph.update(id) { if !$0.isSource, $0.kind != .output { $0.name = name.isEmpty ? nil : name } }
        }
    }

    public mutating func updateValue(_ id: UUID, to value: Double) {
        guard value.isFinite else { return }
        updateGraph { graph in
            graph.update(id) { if $0.value != nil { $0.kind = .value(value) } }
        }
    }

    public mutating func updateCycle(_ id: UUID, _ field: CycleSettings.Field, to value: Double) {
        updateGraph { graph in
            graph.update(id) { node in
                guard var settings = node.cycle else { return }
                settings[field] = value
                node.kind = node.outputs == [.toggle] ? .switchCycle(settings) : .cycle(settings)
            }
        }
    }

    private mutating func add(_ kind: Node.Kind, after previous: UUID?, x: Double, y: Double) -> Node {
        var node = Node(kind: kind, x: x, y: y)
        updateGraph { graph in
            guard let previous, let place = graph[previous] else { return graph.add(node) }
            if place.kind == .output {
                node.x = place.x
                node.y = place.y
            } else {
                node.x = place.x + Graph.columnWidth
                node.y = place.y
            }
            // Shift what is on the right to make room
            for other in graph.nodes where other.x >= node.x - 1 {
                graph.update(other.id) { $0.x += Graph.columnWidth }
            }
            if place.kind != .output {
                graph.insert(node, after: previous)
            } else {
                graph.add(node)
                if let input = place.mainInput { graph.connect(input, to: InputSocket(node: node.id, index: 0)) }
                graph.connect(node.id, to: InputSocket(node: place.id, index: 0))
            }
        }
        return currentScene.graph[node.id]!
    }

    public mutating func removeNodes(_ ids: Set<UUID>) {
        updateGraph { graph in ids.forEach { graph.remove($0) } }
        removeUnused()
    }

    /// Duplicates several nodes together.
    /// - Parameter linked: Shares filter settings and source contents with the originals, and keeps links from cycles, values and effects.
    ///     If false, only links among the duplicated nodes are kept
    /// - Returns: The duplicated nodes
    @discardableResult
    public mutating func duplicateNodes(
        _ ids: Set<UUID>, linked: Bool, offset: (x: Double, y: Double) = (40, 40)
    ) -> Set<UUID> {
        clip(ids).map { paste($0, linked: linked, offset: offset) } ?? []
    }

    /// Puts an independent copy right in front of the original. Its effects, and the cycles and values connected to it, are duplicated too.
    @discardableResult
    public mutating func duplicateItem(_ itemID: UUID) -> SceneItem? {
        guard currentScene.graph[itemID]?.item != nil else { return nil }
        let (chain, target) = currentScene.graph.chain(from: itemID)
        let before = Set(currentScene.graph.nodes.map(\.id))
        let content = Set(chain + chain.flatMap { currentScene.graph[$0]?.effects ?? [] })
        let original = content.union(content.flatMap { currentScene.graph[$0]?.controlInputs ?? [] })
        let bottom = currentScene.graph.nodes.map(\.y).max() ?? 0
        let top = original.compactMap { currentScene.graph[$0]?.y }.min() ?? 0
        duplicateNodes(original, linked: false, offset: (0, bottom - top + 240))
        let copied = currentScene.graph.nodes.filter { !before.contains($0.id) }
        guard let item = copied.compactMap(\.item).first else { return nil }
        updateGraph { graph in
            // The end of the duplicated chain is the one that no other node uses
            guard let end = copied.first(where: { node in
                node.hasImageOutput && !copied.contains { $0.contentInputs.contains(node.id) }
            }) else { return }
            let socket = target ?? InputSocket(node: graph.mainMerge(), index: 0)
            graph.connect(end.id, to: socket)
        }
        return item
    }

    // MARK: Filter settings

    public mutating func updateFilter(_ id: UUID, _ change: (inout FilterInstance) -> Void) {
        guard let index = filters.firstIndex(where: { $0.id == id }) else { return }
        change(&filters[index])
    }

    /// The filter file that an effect or a pattern uses. nil for other nodes
    public func file(of node: Node) -> String? {
        if let effect = node.effect { return filter(effect.filterID)?.file }
        return pattern(of: node)?.file
    }

    /// The parameter values set on an effect or a pattern, without those from connected nodes
    public func values(of node: Node) -> [String: Double] {
        node.effect.flatMap { filter($0.filterID) }?.values ?? pattern(of: node)?.values ?? [:]
    }

    private func pattern(of node: Node) -> PatternSettings? {
        if case .pattern(let settings) = node.item.flatMap({ source($0.sourceID) })?.kind { settings } else { nil }
    }

    /// Changes a parameter of an effect or a pattern. nil brings back the default.
    public mutating func setValue(_ value: Double?, of name: String, at node: UUID) {
        guard let node = currentScene.graph[node] else { return }
        if let effect = node.effect {
            updateFilter(effect.filterID) { $0.values[name] = value }
        } else if let item = node.item, var settings = pattern(of: node) {
            settings.values[name] = value
            updateSource(item.sourceID) { $0.kind = .pattern(settings) }
        }
    }

    /// The position among settings of the same filter, starting at 1. Tells them apart on screen.
    public func number(ofFilter id: UUID) -> Int {
        guard let filter = filter(id) else { return 1 }
        return (filters.filter { $0.file == filter.file }.firstIndex { $0.id == id } ?? 0) + 1
    }

    /// The number of effect nodes using the same settings, in all scenes.
    public func users(ofFilter id: UUID) -> Int {
        scenes.flatMap(\.graph.nodes).count { $0.effect?.filterID == id }
    }

    /// Stops sharing, and gives this effect settings of its own.
    public mutating func makeFilterIndependent(_ node: UUID) {
        guard let id = currentScene.graph[node]?.effect?.filterID, users(ofFilter: id) > 1, let copy = copyFilter(id) else { return }
        updateGraph { $0.updateEffect(node) { $0.filterID = copy } }
    }

    private mutating func copyFilter(_ id: UUID) -> UUID? {
        guard var filter = filter(id) else { return nil }
        filter.id = UUID()
        filters.append(filter)
        return filter.id
    }

    // MARK: Scenes

    @discardableResult
    public mutating func addScene() -> Scene {
        let scene = Scene(name: Self.uniqueName("シーン \(scenes.count + 1)", among: scenes.map(\.name)))
        scenes.append(scene)
        currentSceneID = scene.id
        return scene
    }

    /// Copies the placement and the links. Source contents and filter settings are shared with the original scene.
    @discardableResult
    public mutating func duplicateScene(_ id: UUID) -> Scene? {
        guard let index = scenes.firstIndex(where: { $0.id == id }) else { return nil }
        var scene = scenes[index]
        scene.id = UUID()
        scene.name = Self.uniqueName(scene.name, among: scenes.map(\.name))
        scene.graph = scene.graph.copy()
        scenes.insert(scene, at: index + 1)
        currentSceneID = scene.id
        return scene
    }

    /// Never leaves the name empty.
    public mutating func renameScene(_ id: UUID, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes[index].name = name
    }

    /// Moves up or down in the list, stopping at the ends.
    public mutating func moveScene(_ id: UUID, by offset: Int) {
        guard let index = scenes.firstIndex(where: { $0.id == id }), scenes.indices.contains(index + offset) else { return }
        scenes.insert(scenes.remove(at: index), at: index + offset)
    }

    /// The last scene can't be removed.
    public mutating func removeScene(_ id: UUID) {
        guard scenes.count > 1, let index = scenes.firstIndex(where: { $0.id == id }) else { return }
        scenes.remove(at: index)
        if currentSceneID == id { currentSceneID = scenes[min(index, scenes.count - 1)].id }
        removeUnused()
    }

    static func uniqueName(_ base: String, among names: [String]) -> String {
        guard names.contains(base) else { return base }
        // Duplicating "Name 2" gives "Name 3", not "Name 2 2"
        var stem = base
        if let match = base.range(of: #" \d+$"#, options: .regularExpression) { stem.removeSubrange(match) }
        var number = 2
        while names.contains("\(stem) \(number)") { number += 1 }
        return "\(stem) \(number)"
    }
}
