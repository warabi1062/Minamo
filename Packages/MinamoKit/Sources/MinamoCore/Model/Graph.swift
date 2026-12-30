import CoreGraphics
import Foundation

/// シーンの映像の作り方。ソース → フィルター → レイヤー合成 → 出力 を、ノードと線で表す。
///
/// どのノードも出口は 1 つで、線はつなぎ先のノードが持つ。線を流れるのは映像か、「値」「周期」ノードの数。
public struct Graph: Codable, Equatable, Sendable {
    public private(set) var nodes: [Node]

    /// 「レイヤー合成」と「出力」がつながった、最初の状態
    public init() {
        let merge = Node(kind: .merge, x: 0, y: 0)
        var output = Node(kind: .output, x: 280, y: 0)
        output.inputs = [merge.id]
        nodes = [merge, output]
    }

    public subscript(_ id: UUID) -> Node? { nodes.first { $0.id == id } }

    public var output: Node? { nodes.first { $0.kind == .output } }

    public var links: [NodeLink] {
        nodes.flatMap { node in
            node.inputs.enumerated().compactMap { index, from in
                from.map { NodeLink(from: $0, to: InputSocket(node: node.id, index: index)) }
            } + node.valueInputs.sorted { $0.key < $1.key }.map { name, from in
                NodeLink(from: from, to: InputSocket(node: node.id, parameter: name))
            }
        }
    }

    public mutating func update(_ id: UUID, _ change: (inout Node) -> Void) {
        guard let index = nodes.firstIndex(where: { $0.id == id }) else { return }
        change(&nodes[index])
    }

    public mutating func add(_ node: Node) { nodes.append(node) }

    // MARK: 線

    /// `id` の映像を、直接または間接に `target` が使っているか。
    public func isUsed(_ id: UUID, by target: UUID) -> Bool {
        var visited = Set<UUID>()
        var rest = [target]
        while let next = rest.popLast() {
            if next == id { return true }
            guard visited.insert(next).inserted else { continue }
            rest += self[next]?.inputs.compactMap { $0 } ?? []
        }
        return false
    }

    /// `socket` につながっているノード。
    public func source(of socket: InputSocket) -> UUID? {
        guard let node = self[socket.node] else { return nil }
        switch socket.port {
        case .value(let name): return node.valueInputs[name]
        case .image(let index): return node.inputs.indices.contains(index) ? node.inputs[index] : nil
        }
    }

    /// 映像と数はつなげない。輪になるつなぎ方と、自分自身へのつなぎ方もできない。
    public func canConnect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard let source = self[from], let node = self[socket.node] else { return false }
        switch socket.port {
        case .value: return source.number != nil && node.filterID != nil
        case .image(let index):
            return index >= 0 && source.hasImageOutput && node.hasImageInput && !isUsed(node.id, by: from)
        }
    }

    /// 「レイヤー合成」には指定した位置に差し込む。ほかのノードでは、前の線と入れ替わる。
    @discardableResult
    public mutating func connect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard canConnect(from, to: socket) else { return false }
        update(socket.node) { node in
            switch socket.port {
            case .value(let name): node.valueInputs[name] = from
            case .image(let index) where node.kind == .merge: node.inputs.insert(from, at: min(index, node.inputs.count))
            case .image(let index):
                while node.inputs.count <= index { node.inputs.append(nil) }
                node.inputs[index] = from
            }
        }
        return true
    }

    public mutating func disconnect(_ socket: InputSocket) {
        update(socket.node) { node in
            switch socket.port {
            case .value(let name): node.valueInputs[name] = nil
            case .image(let index):
                guard node.inputs.indices.contains(index) else { return }
                if node.kind == .merge { node.inputs.remove(at: index) } else { node.inputs[index] = nil }
            }
        }
    }

    /// `id` の出口から出ている線を、すべて外す。
    public mutating func disconnectAll(from id: UUID) {
        for index in nodes.indices {
            nodes[index].valueInputs = nodes[index].valueInputs.filter { $0.value != id }
            if nodes[index].kind == .merge {
                nodes[index].inputs.removeAll { $0 == id }
            } else {
                nodes[index].inputs = nodes[index].inputs.map { $0 == id ? nil : $0 }
            }
        }
    }

    /// ノードを線から外す。前後はつなぎ直し、外したノードどうしの線は残す。
    ///
    /// フィルターを外しても、設定につないだ数のノードはそのまま。映像の通り道ではないため。
    public mutating func detach(_ ids: Set<UUID>) {
        let ids = ids.filter { self[$0].map { $0.kind != .output } ?? false }
        let old = self
        // 外すノードを飛ばして、その手前にある映像を探す
        func upstream(_ id: UUID) -> [UUID] {
            guard ids.contains(id), let node = old[id] else { return [id] }
            let inputs = node.kind == .merge ? node.inputs : [node.mainInput]
            return inputs.compactMap { $0 }.flatMap(upstream)
        }
        for index in nodes.indices {
            let isDetached = ids.contains(nodes[index].id)
            if !isDetached { nodes[index].valueInputs = nodes[index].valueInputs.filter { !ids.contains($0.value) } }
            nodes[index].inputs = nodes[index].inputs.flatMap { input -> [UUID?] in
                let isMerge = nodes[index].kind == .merge
                guard let input, ids.contains(input) != isDetached else { return [input] }
                if isDetached { return isMerge ? [] : [nil] }
                return isMerge ? upstream(input) : [upstream(input).first]
            }
        }
    }

    /// 線の端をつかんで離したときの動き。
    /// - Parameters:
    ///   - old: つかむ前につながっていたところ。新しく引いた線なら nil
    ///   - socket: 離したところ。何もないところなら nil で、`old` の線が外れる
    /// - Returns: つなげないところなら、何も変えずに false
    @discardableResult
    public mutating func moveLink(from: UUID, at old: InputSocket?, to socket: InputSocket?) -> Bool {
        if let old, old == socket { return true }
        var copy = self
        if let old { copy.disconnect(old) }
        if var socket {
            // 同じ「レイヤー合成」の中で動かすと、外したぶん番号が詰まる
            if let old, old.node == socket.node, self[old.node]?.kind == .merge,
               case .image(let from) = old.port, case .image(let to) = socket.port, from < to { socket.port = .image(to - 1) }
            guard copy.connect(from, to: socket) else { return false }
        }
        self = copy
        return true
    }

    // MARK: ノードの出し入れ

    /// ノードを消す。通り道だったノードは前後をつなぎ直し、映像が途切れないようにする。
    public mutating func remove(_ id: UUID) {
        guard let node = self[id], node.kind != .output else { return }
        if node.number != nil { disconnectAll(from: id) }
        for index in nodes.indices {
            if nodes[index].kind == .merge {
                nodes[index].inputs = nodes[index].inputs.flatMap { input -> [UUID?] in
                    guard input == id else { return [input] }
                    return node.kind == .merge ? node.inputs : node.mainInput.map { [$0] } ?? []
                }
            } else {
                nodes[index].inputs = nodes[index].inputs.map { $0 == id ? node.mainInput : $0 }
            }
        }
        nodes.removeAll { $0.id == id }
    }

    /// `node` を足し、`previous` の映像を使っていたところすべてが、`node` を通るようにする。
    public mutating func insert(_ node: Node, after previous: UUID) {
        guard self[previous]?.hasImageOutput == true else { return add(node) }
        for index in nodes.indices { nodes[index].inputs = nodes[index].inputs.map { $0 == previous ? node.id : $0 } }
        var node = node
        node.inputs = [previous]
        nodes.append(node)
    }

    /// 置いてあるノードを、線の途中に挟む。
    @discardableResult
    public mutating func insert(existing id: UUID, into link: NodeLink) -> Bool {
        let entry = InputSocket(node: id, index: 0)
        guard links.contains(link), case .image(let index) = link.to.port, let node = self[id], node.hasImageOutput,
              node.mainInput == nil, canConnect(link.from, to: entry), !isUsed(link.to.node, by: id) else { return false }
        connect(link.from, to: entry)
        update(link.to.node) { $0.inputs[index] = id }
        return true
    }

    /// ソースと、そのソースだけにかかっているフィルター。`merge` は、その先で「レイヤー合成」に入るところ。
    func chain(from item: UUID) -> (nodes: [UUID], merge: InputSocket?) {
        let links = links
        var chain = [item]
        while true {
            let next = links.filter { $0.from == chain.last }
            guard next.count == 1, let node = self[next[0].to.node] else { return (chain, nil) }
            if node.kind == .merge { return (chain, next[0].to) }
            guard node.filterID != nil, next[0].to.port == .image(0) else { return (chain, nil) }
            chain.append(node.id)
        }
    }

    /// 数のノードがつながっている設定は、その数に置き換えた設定値。
    /// - Parameter numbers: 時間で変わるノードの、今の数。なければ、ふだんの値を使う
    public func values(of filter: FilterInstance, at node: Node, numbers: [UUID: Double] = [:]) -> [String: Double] {
        filter.values.merging(node.valueInputs.compactMapValues { numbers[$0] ?? self[$0]?.number }) { $1 }
    }

    /// 出力の映像に使われているノード。
    public var usedNodes: Set<UUID> {
        var used = Set<UUID>()
        var rest = output.map { [$0.id] } ?? []
        while let id = rest.popLast() {
            guard used.insert(id).inserted else { continue }
            if let node = self[id] { rest += node.inputs.compactMap { $0 } + node.valueInputs.values }
        }
        return used
    }

    /// 出力にいちばん近い「レイヤー合成」。なければ出力の直前に作る。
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

    // MARK: 重なりの順

    /// 手前から順に並べたソース。出力につながっていないものは最後に来る。
    public var items: [SceneItem] {
        var result: [SceneItem] = []
        var visited = Set<UUID>()
        func visit(_ id: UUID) {
            guard visited.insert(id).inserted, let node = self[id] else { return }
            if case .source(let item) = node.kind { result.append(item) }
            node.inputs.forEach { $0.map(visit) }
        }
        if let output { visit(output.id) }
        for case .source(let item) in nodes.map(\.kind) where !visited.contains(item.id) { result.append(item) }
        return result
    }

    /// 「レイヤー合成」の入力を上下に動かす。上ほど手前に映る。
    public mutating func moveInput(of merge: UUID, from: Int, to: Int) {
        update(merge) { node in
            guard node.kind == .merge, node.inputs.indices.contains(from), node.inputs.indices.contains(to) else { return }
            node.inputs.insert(node.inputs.remove(at: from), at: to)
        }
    }

    /// ソースの重なりの順を決めている「レイヤー合成」の入力と、その「レイヤー合成」の入力の数。
    ///
    /// 「レイヤー合成」が入れ子なら、いちばん内側のまとまりの中で動かす。順を変えようがなければ nil
    public func layer(of item: UUID) -> (merge: UUID, index: Int, count: Int)? {
        var id = item
        while let socket = chain(from: id).merge, case .image(let index) = socket.port, let count = self[socket.node]?.inputs.count {
            if count > 1 { return (socket.node, index, count) }
            id = socket.node
        }
        return nil
    }

    // MARK: 整列

    public static let columnWidth: Double = 280
    private static let gap: Double = 24

    /// 出力を右端に、手前のソースほど上に来るように並べる。
    public mutating func arrange(height: (Node) -> Double) {
        var depths: [UUID: Int] = [:]
        var order: [UUID] = []
        func visit(_ id: UUID, _ depth: Int) {
            guard let node = self[id] else { return }
            if depths[id] == nil { order.append(id) }
            if let known = depths[id], known >= depth { return }
            depths[id] = depth
            node.inputs.forEach { $0.map { visit($0, depth + 1) } }
            node.valueInputs.sorted { $0.key < $1.key }.forEach { visit($0.value, depth + 1) }
        }
        if let output { visit(output.id, 0) }
        // つながっていないものは、行き止まりから順に下へ並べる
        let used = Set(links.map(\.from))
        for node in nodes where depths[node.id] == nil && !used.contains(node.id) { visit(node.id, 1) }

        var bottoms: [Int: Double] = [:]
        for id in order {
            guard let depth = depths[id], let node = self[id] else { continue }
            let y = bottoms[depth] ?? 0
            update(id) {
                $0.x = -Double(depth) * Self.columnWidth
                $0.y = y
            }
            bottoms[depth] = y + height(node) + Self.gap
        }
    }

    // MARK: 修復と複製

    /// 参照切れや輪を取り除く。
    mutating func repair(isValid: (Node) -> Bool) {
        var seen = Set<UUID>()
        var hasOutput = false
        nodes = nodes.filter { node in
            guard isValid(node), seen.insert(node.id).inserted else { return false }
            if node.kind == .output {
                if hasOutput { return false }
                hasOutput = true
            }
            return true
        }
        if !hasOutput { nodes.append(Node(kind: .output, x: 280, y: 0)) }

        // 線を 1 本ずつつなぎ直し、つなげないものは捨てる
        let old = nodes
        for index in nodes.indices {
            nodes[index].inputs = nodes[index].kind == .merge ? [] : nodes[index].inputs.map { _ in nil }
            nodes[index].valueInputs = [:]
        }
        for node in old {
            for (index, from) in node.inputs.enumerated() {
                guard let from else { continue }
                let end = node.kind == .merge ? self[node.id]!.inputs.count : index
                connect(from, to: InputSocket(node: node.id, index: end))
            }
            for (name, from) in node.valueInputs { connect(from, to: InputSocket(node: node.id, parameter: name)) }
        }
    }

    /// すべての ID を新しくしたコピー。フィルターの設定とソースは、元と共有する。
    func copy() -> Graph {
        let ids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UUID()) })
        var copy = self
        copy.nodes = nodes.map { node in
            var node = node
            node.id = ids[node.id]!
            node.inputs = node.inputs.map { $0.flatMap { ids[$0] } }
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

public struct Node: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        /// シーンに置いたソース。`SceneItem.id` はノードの ID と同じ
        case source(SceneItem)
        /// `Document.filters` にある設定の ID。複数のノードから同じ設定を使える
        case filter(UUID)
        /// 上の入力ほど手前に重ねる
        case merge
        case output
        /// 数を 1 つ出す。フィルターの設定につなぐ
        case value(Double)
        /// 時間に合わせて変わる数を出す。「値」と同じところにつなぐ
        case cycle(CycleSettings)

        var isCycle: Bool { if case .cycle = self { true } else { false } }
    }

    public internal(set) var id: UUID
    public internal(set) var kind: Kind
    /// 自分で付けた名前。nil なら、種類の名前を出す。ソースの名前は `Source` が持つので使わない
    public internal(set) var name: String?
    /// 編集画面での左上の位置
    public var x: Double
    public var y: Double
    /// フィルターをかけずに素通しする
    public var isMuted = false
    /// 映像の入力
    public internal(set) var inputs: [UUID?] = []
    /// 前の版で保存した設定にはないので、Optional で持つ
    private var parameterLinks: [String: UUID]?
    /// フィルターの設定（`@param` の名前）につないだ、数を出すノード
    public internal(set) var valueInputs: [String: UUID] {
        get { parameterLinks ?? [:] }
        set { parameterLinks = newValue.isEmpty ? nil : newValue }
    }

    init(id: UUID = UUID(), kind: Kind, x: Double, y: Double) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
    }

    init(item: SceneItem, x: Double, y: Double) { self.init(id: item.id, kind: .source(item), x: x, y: y) }

    public var mainInput: UUID? { inputs.first ?? nil }

    public var item: SceneItem? { if case .source(let item) = kind { item } else { nil } }
    public var filterID: UUID? { if case .filter(let id) = kind { id } else { nil } }
    public var value: Double? { if case .value(let value) = kind { value } else { nil } }
    public var cycle: CycleSettings? { if case .cycle(let settings) = kind { settings } else { nil } }
    /// 数を出すノードの、時間で変わらない数。「周期」では、ふだんの値。数を出さないノードなら nil
    public var number: Double? { value ?? cycle?.rest }
    public var isSource: Bool { item != nil }
    public var hasImageInput: Bool { !isSource && number == nil }
    public var hasImageOutput: Bool { kind != .output && number == nil }
}

/// 線のつなぎ先。
public struct InputSocket: Hashable, Sendable {
    public enum Port: Hashable, Sendable {
        /// 映像の入力。上から何番目か
        case image(Int)
        /// フィルターの設定。`@param` の名前
        case value(String)
    }

    public var node: UUID
    public var port: Port

    public init(node: UUID, index: Int) {
        self.node = node
        port = .image(index)
    }

    public init(node: UUID, parameter: String) {
        self.node = node
        port = .value(parameter)
    }

    public var isValue: Bool { if case .value = port { true } else { false } }
}

public struct NodeLink: Hashable, Sendable {
    public var from: UUID
    public var to: InputSocket

    public init(from: UUID, to: InputSocket) {
        self.from = from
        self.to = to
    }
}

/// 重なりの順の動かし方。
public enum LayerMove: CaseIterable, Sendable {
    case front, forward, backward, back

    /// 先頭（0）が最前面
    public func target(from index: Int, count: Int) -> Int {
        switch self {
        case .front: 0
        case .forward: max(index - 1, 0)
        case .backward: min(index + 1, count - 1)
        case .back: count - 1
        }
    }
}
