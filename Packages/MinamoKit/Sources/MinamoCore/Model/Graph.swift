import CoreGraphics
import Foundation

/// シーンの映像の作り方。ソース → フィルター → レイヤー合成 → 出力 を、ノードと線で表す。
///
/// どのノードも出口は 1 つで、線はつなぎ先のノードが持つ。線を流れるものの種類は `Signal`。
public struct Graph: Codable, Equatable, Sendable {
    /// ノードを並べるときの、列と列の間隔
    public static let columnWidth: Double = 280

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
            } + (node.switchInput.map { [NodeLink(from: $0, to: InputSocket(switchOf: node.id))] } ?? [])
                + node.stages.flatMap { stage in
                    stage.inputs.enumerated().compactMap { index, from in
                        from.map { NodeLink(from: $0, to: InputSocket(node: node.id, stage: stage.id, input: index)) }
                    } + stage.valueInputs.sorted { $0.key < $1.key }.map { name, from in
                        NodeLink(from: from, to: InputSocket(node: node.id, stage: stage.id, parameter: name))
                    }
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
            rest += self[next]?.imageInputs ?? []
        }
        return false
    }

    /// `socket` につながっているノード。
    public func source(of socket: InputSocket) -> UUID? {
        guard let node = self[socket.node] else { return nil }
        switch socket.port {
        case .toggle: return node.switchInput
        case .value(_, let name): return stage(at: socket)?.valueInputs[name]
        case .extra(_, let index): return stage(at: socket).flatMap { $0.inputs.indices.contains(index) ? $0.inputs[index] : nil }
        case .image(let index): return node.inputs.indices.contains(index) ? node.inputs[index] : nil
        }
    }

    /// 種類の違うものはつなげない。輪になるつなぎ方と、自分自身へのつなぎ方もできない。
    public func canConnect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard let source = self[from], let node = self[socket.node], source.signal == socket.signal else { return false }
        switch socket.port {
        case .toggle: return node.hasSwitch
        case .value: return stage(at: socket) != nil
        case .extra(_, let index): return index >= 0 && stage(at: socket) != nil && !isUsed(node.id, by: from)
        case .image(let index): return index >= 0 && node.hasImageInput && !isUsed(node.id, by: from)
        }
    }

    /// 「レイヤー合成」には指定した位置に差し込む。ほかのノードでは、前の線と入れ替わる。
    @discardableResult
    public mutating func connect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard canConnect(from, to: socket) else { return false }
        update(socket.node) { node in
            switch socket.port {
            case .toggle: node.switchInput = from
            case .value(let stage, let name): node.updateStage(stage) { $0.valueInputs[name] = from }
            case .extra(let stage, let index): node.updateStage(stage) { $0.inputs.set(from, at: index) }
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
            case .value(let stage, let name): node.updateStage(stage) { $0.valueInputs[name] = nil }
            case .extra(let stage, let index): node.updateStage(stage) { if $0.inputs.indices.contains(index) { $0.inputs[index] = nil } }
            case .image(let index):
                guard node.inputs.indices.contains(index) else { return }
                if node.kind == .merge { node.inputs.remove(at: index) } else { node.inputs[index] = nil }
            }
        }
    }

    /// `id` の出口から出ている線を、すべて外す。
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

    /// ノードを線から外す。前後はつなぎ直し、外したノードどうしの線は残す。
    ///
    /// フィルターを外しても、スイッチや設定につないだノードはそのまま。映像の通り道ではないため。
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
        if node.isControl { disconnectAll(from: id) }
        for index in nodes.indices {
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

    /// `node` を足し、`previous` の映像を使っていたところすべてが、`node` を通るようにする。
    public mutating func insert(_ node: Node, after previous: UUID) {
        guard self[previous]?.hasImageOutput == true else { return add(node) }
        for index in nodes.indices { nodes[index].mapImageInputs { $0 == previous ? node.id : $0 } }
        var node = node
        node.inputs = [previous]
        nodes.append(node)
    }

    /// 置いてあるノードを、線の途中に挟む。
    @discardableResult
    public mutating func insert(existing id: UUID, into link: NodeLink) -> Bool {
        let entry = InputSocket(node: id, index: 0)
        guard links.contains(link), link.to.signal == .image, let node = self[id], node.hasImageOutput,
              node.mainInput == nil, canConnect(link.from, to: entry), !isUsed(link.to.node, by: id) else { return false }
        connect(link.from, to: entry)
        update(link.to.node) { node in
            switch link.to.port {
            case .image(let index): node.inputs[index] = id
            case .extra(let stage, let index): node.updateStage(stage) { $0.inputs[index] = id }
            case .toggle, .value: break
            }
        }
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
            guard node.isFilter, next[0].to.port == .image(0) else { return (chain, nil) }
            chain.append(node.id)
        }
    }

    /// 数のノードがつながっている設定は、その数に置き換えた設定値。
    /// - Parameter cycles: 「周期」ノードの、今の様子。なければ、幅の真ん中の値を使う
    public func values(of filter: FilterInstance, at stage: FilterStage, cycles: [UUID: CycleReading] = [:]) -> [String: Double] {
        filter.values.merging(stage.valueInputs.compactMapValues { cycles[$0]?.value ?? self[$0]?.number }) { $1 }
    }

    /// ノードがオンか。スイッチに何かつながっていれば、それに従う。
    /// - Parameter cycles: 「周期」ノードの、今の様子。なければオフとみなす
    public func isOn(_ node: Node, cycles: [UUID: CycleReading]) -> Bool {
        node.switchInput.map { cycles[$0]?.isActive ?? false } ?? node.isSwitchedOn
    }

    /// 出力の映像に使われているノード。
    public var usedNodes: Set<UUID> {
        var used = Set<UUID>()
        var rest = output.map { [$0.id] } ?? []
        while let id = rest.popLast() {
            guard used.insert(id).inserted else { continue }
            if let node = self[id] { rest += node.imageInputs + node.controlInputs }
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
            node.imageInputs.forEach(visit)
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

    // MARK: 修復と複製

    /// 参照切れや輪を取り除く。
    /// - Parameter validate: ノードの中の参照切れを直す。ノードごと消すなら false を返す
    mutating func repair(validate: (inout Node) -> Bool) {
        var seen = Set<UUID>()
        var hasOutput = false
        var seenStages = Set<UUID>()
        nodes = nodes.compactMap { node in
            var node = node
            node.stages.removeAll { !seenStages.insert($0.id).inserted }
            guard validate(&node), seen.insert(node.id).inserted else { return nil }
            if node.kind == .output {
                if hasOutput { return nil }
                hasOutput = true
            }
            return node
        }
        if !hasOutput { nodes.append(Node(kind: .output, x: 280, y: 0)) }

        // 線を 1 本ずつつなぎ直し、つなげないものは捨てる
        let old = links
        for index in nodes.indices {
            if nodes[index].kind == .merge { nodes[index].inputs = [] } else { nodes[index].mapImageInputs { _ in nil } }
            nodes[index].disconnectControls { _ in true }
        }
        for link in old {
            var socket = link.to
            if let node = self[socket.node], node.kind == .merge, case .image = socket.port { socket.port = .image(node.inputs.count) }
            connect(link.from, to: socket)
        }
    }

    /// すべての ID を新しくしたコピー。フィルターの設定とソースは、元と共有する。
    func copy() -> Graph {
        let ids = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, UUID()) })
        var copy = self
        copy.nodes = nodes.map { node in
            var node = node
            node.id = ids[node.id]!
            node.mapImageInputs { ids[$0] }
            node.switchInput = node.switchInput.flatMap { ids[$0] }
            for index in node.stages.indices {
                node.stages[index].id = UUID()
                node.stages[index].valueInputs = node.stages[index].valueInputs.compactMapValues { ids[$0] }
            }
            if case .source(var item) = node.kind {
                item.id = node.id
                node.kind = .source(item)
            }
            return node
        }
        return copy
    }
}

/// 線を流れるもの。同じ種類の出口と入口だけがつながる。
public enum Signal: Sendable {
    case image
    /// フィルターの設定を動かす数
    case number
    /// ノードのスイッチを切り替える、オンかオフ
    case toggle
}

public struct Node: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        /// シーンに置いたソース。`SceneItem.id` はノードの ID と同じ
        case source(SceneItem)
        /// 積んだエフェクト。上から順にかける。空にはしない
        case filter([FilterStage])
        /// 上の入力ほど手前に重ねる
        case merge
        case output
        /// 数を 1 つ出す。フィルターの設定につなぐ
        case value(Double)
        /// 時間に合わせて変わる数を出す。「値」と同じところにつなぐ
        case cycle(CycleSettings)
        /// 時間に合わせてオンとオフを切り替える。ノードのスイッチにつなぐ。設定のうち、間隔と長さだけを使う
        case switchCycle(CycleSettings)
    }

    public internal(set) var id: UUID
    public internal(set) var kind: Kind
    /// 自分で付けた名前。nil なら、種類の名前を出す。ソースの名前は `Source` が持つので使わない
    public internal(set) var name: String?
    /// 編集画面での左上の位置
    public var x: Double
    public var y: Double
    /// フィルターか「レイヤー合成」のスイッチがオフ。ソースのスイッチは `SceneItem.isVisible` が持つ
    var isMuted = false
    /// スイッチにつないだノード。つないでいる間は `isSwitchedOn` を使わない
    public internal(set) var switchInput: UUID?
    /// 映像の入力。エフェクトの追加の入力は `FilterStage.inputs` が持つ
    public internal(set) var inputs: [UUID?] = []

    init(id: UUID = UUID(), kind: Kind, x: Double, y: Double) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
    }

    init(item: SceneItem, x: Double, y: Double) { self.init(id: item.id, kind: .source(item), x: x, y: y) }

    public var mainInput: UUID? { inputs.first ?? nil }

    public var item: SceneItem? { if case .source(let item) = kind { item } else { nil } }
    /// 積んだエフェクト。フィルターのノードでなければ空
    public internal(set) var stages: [FilterStage] {
        get { if case .filter(let stages) = kind { stages } else { [] } }
        set { if case .filter = kind { kind = .filter(newValue) } }
    }
    public var isFilter: Bool { if case .filter = kind { true } else { false } }
    public var value: Double? { if case .value(let value) = kind { value } else { nil } }
    /// 数の周期と、オン・オフの周期の設定
    public var cycle: CycleSettings? {
        switch kind {
        case .cycle(let settings), .switchCycle(let settings): settings
        default: nil
        }
    }
    /// 数を出すノードの、時間で変わらない数。数値の周期では、幅の真ん中の値。数を出さないノードなら nil
    public var number: Double? { signal == .number ? value ?? cycle.map { ($0.valueMinimum + $0.valueMaximum) / 2 } : nil }
    public var isSource: Bool { item != nil }

    /// 出口から出るもの。出口がなければ nil
    public var signal: Signal? {
        switch kind {
        case .source, .filter, .merge: .image
        case .output: nil
        case .value, .cycle: .number
        case .switchCycle: .toggle
        }
    }
    public var hasImageInput: Bool { !isSource && !isControl }
    public var hasImageOutput: Bool { signal == .image }
    /// オン・オフできるか
    public var hasSwitch: Bool { hasImageOutput }
    /// 手で切り替えるスイッチ。オフの間、ソースは映らず、フィルターと「レイヤー合成」は最初の入力をそのまま通す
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
    /// 映像の通り道ではなく、ほかのノードを動かすためのノードか
    public var isControl: Bool { signal == .number || signal == .toggle }

    /// 映像の入力につないだノードのすべて。エフェクトの追加の入力も含む
    var imageInputs: [UUID] { (inputs + stages.flatMap(\.inputs)).compactMap { $0 } }

    /// スイッチと設定につないだノード
    var controlInputs: [UUID] { (switchInput.map { [$0] } ?? []) + stages.flatMap(\.valueInputs.values) }

    mutating func updateStage(_ id: UUID, _ change: (inout FilterStage) -> Void) {
        if let index = stages.firstIndex(where: { $0.id == id }) { change(&stages[index]) }
    }

    /// 映像の入力につないだノードを、エフェクトの追加の入力も含めて置き換える。
    mutating func mapImageInputs(_ transform: (UUID) -> UUID?) {
        inputs = inputs.map { $0.flatMap(transform) }
        for index in stages.indices { stages[index].inputs = stages[index].inputs.map { $0.flatMap(transform) } }
    }

    mutating func disconnectControls(where shouldRemove: (UUID) -> Bool) {
        if let id = switchInput, shouldRemove(id) { switchInput = nil }
        for index in stages.indices { stages[index].valueInputs = stages[index].valueInputs.filter { !shouldRemove($0.value) } }
    }
}

// MARK: 保存した設定の読み込み

extension Node {
    /// 1 つのノードにフィルターが 1 つだけだった版の書き方
    private enum SingleFilterKeys: String, CodingKey { case parameterLinks, isEffectOnly }
    private struct SingleFilterKind: Decodable {
        struct Value: Decodable { var _0: UUID }
        var filter: Value
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        x = try container.decode(Double.self, forKey: .x)
        y = try container.decode(Double.self, forKey: .y)
        isMuted = try container.decode(Bool.self, forKey: .isMuted)
        switchInput = try container.decodeIfPresent(UUID.self, forKey: .switchInput)
        inputs = try container.decode([UUID?].self, forKey: .inputs)
        guard let single = try? container.decode(SingleFilterKind.self, forKey: .kind) else {
            kind = try container.decode(Kind.self, forKey: .kind)
            return
        }
        let old = try decoder.container(keyedBy: SingleFilterKeys.self)
        var stage = FilterStage(id: id, filterID: single.filter._0)
        stage.valueInputs = try old.decodeIfPresent([String: UUID].self, forKey: .parameterLinks) ?? [:]
        stage.overlaysOriginal = try old.decodeIfPresent(Bool.self, forKey: .isEffectOnly) != true
        stage.inputs = Array(inputs.dropFirst())
        inputs = Array(inputs.prefix(1))
        kind = .filter([stage])
    }
}

private extension [UUID?] {
    /// 足りないところは空にして、`index` 番目に入れる。
    mutating func set(_ id: UUID, at index: Int) {
        while count <= index { append(nil) }
        self[index] = id
    }
}

/// 線のつなぎ先。
public struct InputSocket: Hashable, Sendable {
    public enum Port: Hashable, Sendable {
        /// 映像の入力。上から何番目か
        case image(Int)
        /// エフェクトの追加の入力（`@input`）。上から何番目か
        case extra(stage: UUID, Int)
        /// ノードのスイッチ
        case toggle
        /// エフェクトの設定。`@param` の名前
        case value(stage: UUID, String)
    }

    public var node: UUID
    public var port: Port

    public init(node: UUID, index: Int) {
        self.node = node
        port = .image(index)
    }

    public init(node: UUID, stage: UUID, input: Int) {
        self.node = node
        port = .extra(stage: stage, input)
    }

    public init(node: UUID, stage: UUID, parameter: String) {
        self.node = node
        port = .value(stage: stage, parameter)
    }

    public init(switchOf node: UUID) {
        self.node = node
        port = .toggle
    }

    /// 受け取るもの
    public var signal: Signal {
        switch port {
        case .image, .extra: .image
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
