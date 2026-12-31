import Foundation

/// The dimensions of a node, used for arranging. All are measured from its top edge.
public struct NodeShape: Sendable {
    public var height: Double
    /// The heights of the output sockets
    public var outputs: [Signal: Double]
    /// The heights of the input sockets
    public var inputs: [InputSocket.Port: Double]

    public init(height: Double, outputs: [Signal: Double], inputs: [InputSocket.Port: Double]) {
        self.height = height
        self.outputs = outputs
        self.inputs = inputs
    }
}

extension Graph {
    private static let gap: Double = 24

    /// Puts the output at the right end and keeps the video links as straight as possible.
    ///
    /// A node and everything connected to its inputs form a block, and each block moves up or down as a whole.
    /// Packing each column separately would make distant branches push each other, bending links that could have been straight.
    public mutating func arrange(shape: (Node) -> NodeShape) {
        let columns = columns()
        let shapes = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, shape($0)) })
        let children = children(columns, shapes)

        func block(_ id: UUID) -> Block {
            let shape = shapes[id]!
            var result = Block(id, column: columns.depths[id]!, height: shape.height)
            let feeds = children[id] ?? []
            // Keep the first video link straight, and put the rest above and below it in the order of the inputs
            let main = feeds.firstIndex { $0.to.signal == .image } ?? 0
            var placed = Block()
            func place(_ feed: Feed, above: Bool?) {
                var child = block(feed.from)
                child.move(by: feed.height - (shapes[feed.from]!.outputs[feed.to.signal] ?? 0))
                if let above { child.avoid(placed, above: above, gap: Self.gap) }
                placed.merge(child)
            }
            if !feeds.isEmpty { place(feeds[main], above: nil) }
            for feed in feeds[..<main].reversed() { place(feed, above: true) }
            for feed in feeds.dropFirst(main + 1) { place(feed, above: false) }
            result.merge(placed)
            return result
        }

        var all = Block()
        for root in columns.roots {
            var next = block(root)
            // Unconnected nodes go below everything else
            if let bottom = all.bottom, let top = next.top { next.move(by: bottom + Self.gap - top) }
            all.merge(next)
        }
        for (id, y) in all.positions {
            update(id) {
                $0.x = -Double(columns.depths[id]!) * Self.columnWidth
                $0.y = y
            }
        }
    }

    // MARK: Columns and connections

    private struct Columns {
        /// The column, counted from the output. Always larger than that of the nodes it connects to
        var depths: [UUID: Int] = [:]
        /// The output, followed by the dead ends of the unconnected nodes
        var roots: [UUID] = []
        /// Nodes that lead to the output
        var used: Set<UUID> = []
    }

    private func columns() -> Columns {
        var result = Columns()
        func visit(_ id: UUID, _ depth: Int) {
            guard let node = self[id] else { return }
            if let known = result.depths[id], known >= depth { return }
            result.depths[id] = depth
            node.contentInputs.forEach { visit($0, depth + 1) }
            node.controlInputs.forEach { visit($0, depth + 1) }
        }
        if let output {
            result.roots.append(output.id)
            visit(output.id, 0)
        }
        result.used = Set(result.depths.keys)
        let sources = Set(links.map(\.from))
        for node in nodes where result.depths[node.id] == nil && !sources.contains(node.id) {
            result.roots.append(node.id)
            visit(node.id, 1)
        }
        return result
    }

    private struct Feed {
        var from: UUID
        var to: InputSocket
        /// The height of the socket it connects to
        var height: Double
    }

    /// What is connected to the inputs of each node, from the top input down.
    ///
    /// A node connected to several inputs is listed under only one of them. Those leading to the output come first, then the nearest column.
    private func children(_ columns: Columns, _ shapes: [UUID: NodeShape]) -> [UUID: [Feed]] {
        var chosen: [UUID: NodeLink] = [:]
        func priority(_ link: NodeLink) -> (Int, Int) {
            (columns.used.contains(link.to.node) ? 1 : 0, columns.depths[link.to.node] ?? 0)
        }
        for link in links where chosen[link.from].map({ priority($0) < priority(link) }) ?? true { chosen[link.from] = link }

        var result: [UUID: [Feed]] = [:]
        for link in links where chosen[link.from] == link {
            let shape = shapes[link.to.node]!
            result[link.to.node, default: []].append(
                Feed(from: link.from, to: link.to, height: shape.inputs[link.to.port] ?? shape.height / 2))
        }
        return result.mapValues { feeds in
            feeds.enumerated().sorted { ($0.element.height, $0.offset) < ($1.element.height, $1.offset) }.map(\.element)
        }
    }

    /// A group of nodes that move together.
    private struct Block {
        var positions: [UUID: Double] = [:]
        /// The top and bottom edges in each column
        private var extents: [Int: (top: Double, bottom: Double)] = [:]

        init() {}

        init(_ id: UUID, column: Int, height: Double) {
            positions = [id: 0]
            extents = [column: (0, height)]
        }

        var top: Double? { extents.values.map(\.top).min() }
        var bottom: Double? { extents.values.map(\.bottom).max() }

        mutating func move(by offset: Double) {
            positions = positions.mapValues { $0 + offset }
            extents = extents.mapValues { ($0.top + offset, $0.bottom + offset) }
        }

        /// Moves up or down until no column overlaps with `other`.
        mutating func avoid(_ other: Block, above: Bool, gap: Double) {
            var offset = 0.0
            for (column, extent) in extents {
                guard let taken = other.extents[column] else { continue }
                offset = above ? min(offset, taken.top - gap - extent.bottom) : max(offset, taken.bottom + gap - extent.top)
            }
            move(by: offset)
        }

        mutating func merge(_ other: Block) {
            positions.merge(other.positions) { $1 }
            extents.merge(other.extents) { (min($0.top, $1.top), max($0.bottom, $1.bottom)) }
        }
    }
}
