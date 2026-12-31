import CoreGraphics
import Foundation

/// シーンの映像の作り方。ソース → エフェクト → レイヤー合成 → 出力 を、ノードと線で表す。
///
/// 線はつなぎ先のノードが持つ。線を流れるものの種類は `Signal` で、出口が 2 つあるエフェクトも、つなぎ先の種類でどちらから出た線かがわかる。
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
        nodes.flatMap { node -> [NodeLink] in
            let images = node.inputs.enumerated().compactMap { index, from in
                from.map { NodeLink(from: $0, to: InputSocket(node: node.id, index: index)) }
            }
            let toggle = node.switchInput.map { NodeLink(from: $0, to: InputSocket(switchOf: node.id)) }
            let effects = node.effects.enumerated().map { NodeLink(from: $1, to: InputSocket(node: node.id, effect: $0)) }
            let values = (node.effect?.valueInputs ?? [:]).sorted { $0.key < $1.key }
                .map { NodeLink(from: $1, to: InputSocket(node: node.id, parameter: $0)) }
            return images + (toggle.map { [$0] } ?? []) + effects + values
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
            rest += self[next]?.contentInputs ?? []
        }
        return false
    }

    /// `socket` につながっているノード。
    public func source(of socket: InputSocket) -> UUID? {
        guard let node = self[socket.node] else { return nil }
        switch socket.port {
        case .toggle: return node.switchInput
        case .value(let name): return node.effect?.valueInputs[name]
        case .effect(let index): return node.effects.indices.contains(index) ? node.effects[index] : nil
        case .image(let index): return node.inputs.indices.contains(index) ? node.inputs[index] : nil
        }
    }

    /// 種類の違うものはつなげない。輪になるつなぎ方と、自分自身へのつなぎ方もできない。
    public func canConnect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard let source = self[from], let node = self[socket.node], source.outputs.contains(socket.signal) else { return false }
        switch socket.port {
        case .toggle: return node.hasSwitch
        case .value: return node.isEffect
        case .effect(let index): return index >= 0 && node.isStack && !isUsed(node.id, by: from)
        case .image(let index): return index >= 0 && node.hasImageInput && !isUsed(node.id, by: from)
        }
    }

    /// 「レイヤー合成」の映像と「エフェクト合成」のエフェクトは、指定した位置に差し込む。ほかの入口では、前の線と入れ替わる。
    @discardableResult
    public mutating func connect(_ from: UUID, to socket: InputSocket) -> Bool {
        guard canConnect(from, to: socket) else { return false }
        update(socket.node) { node in
            switch socket.port {
            case .toggle: node.switchInput = from
            case .value(let name): node.effect?.valueInputs[name] = from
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
            case .value(let name): node.effect?.valueInputs[name] = nil
            case .effect(let index): if node.effects.indices.contains(index) { node.effects.remove(at: index) }
            case .image(let index):
                guard node.inputs.indices.contains(index) else { return }
                if node.kind == .merge { node.inputs.remove(at: index) } else { node.inputs[index] = nil }
            }
        }
    }

    /// `id` の出口のうち、`signal` を出すものから出ている線を、すべて外す。
    public mutating func disconnectAll(from id: UUID, _ signal: Signal) {
        for index in nodes.indices {
            guard signal == .image else {
                nodes[index].disconnectControls { $0 == id }
                continue
            }
            if nodes[index].kind == .merge {
                nodes[index].inputs.removeAll { $0 == id }
            } else {
                nodes[index].mapImageInputs { $0 == id ? nil : $0 }
            }
        }
    }

    /// ノードを線から外す。前後はつなぎ直し、外したノードどうしの線は残す。
    ///
    /// 「エフェクト合成」を外しても、つないだエフェクトや周期はそのまま。映像の通り道ではないため。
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
            // 差し込む入口の中で動かすと、外したぶん番号が詰まる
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

    // MARK: ノードの出し入れ

    /// ノードを消す。通り道だったノードは前後をつなぎ直し、映像が途切れないようにする。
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

    /// `node` を足し、`previous` の映像を使っていたところすべてが、`node` を通るようにする。
    public mutating func insert(_ node: Node, after previous: UUID) {
        guard self[previous]?.hasImageOutput == true else { return add(node) }
        for index in nodes.indices { nodes[index].mapImageInputs { $0 == previous ? node.id : $0 } }
        var node = node
        node.inputs = [previous]
        nodes.append(node)
    }

    /// 置いてあるノードを、映像の線の途中に挟む。
    /// - Returns: 挟めなければ、何も変えずに false
    @discardableResult
    public mutating func insert(existing id: UUID, into link: NodeLink) -> Bool {
        let entry = InputSocket(node: id, index: 0)
        guard links.contains(link), case .image(let index) = link.to.port, let node = self[id], node.hasImageOutput,
              node.mainInput == nil, canConnect(link.from, to: entry), !isUsed(link.to.node, by: id) else { return false }
        connect(link.from, to: entry)
        update(link.to.node) { $0.inputs[index] = id }
        return true
    }

    /// 映像の線の途中にあるか、そこに挟めるノードか。「エフェクト合成」だけにつないだエフェクトは含まない
    public func isOnImagePath(_ id: UUID) -> Bool {
        guard let node = self[id], node.hasImageOutput else { return false }
        return !node.isEffect || node.mainInput != nil || links.contains { $0.from == id && $0.to.signal == .image }
    }

    /// ソースと、そのソースだけの映像が通るエフェクトと「エフェクト合成」。`merge` は、その先で「レイヤー合成」に入るところ。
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

    /// 数のノードがつながっている設定は、その数に置き換えた設定値。
    /// - Parameter cycles: 「周期」ノードの、今の様子。なければ、幅の真ん中の値を使う
    public func values(of filter: FilterInstance, at effect: Effect, cycles: [UUID: CycleReading] = [:]) -> [String: Double] {
        filter.values.merging(effect.valueInputs.compactMapValues { cycles[$0]?.value ?? self[$0]?.number }) { $1 }
    }

    /// ノードがオンか。スイッチに何かつながっていれば、それに従う。
    /// - Parameter cycles: 「周期」ノードの、今の様子。なければオフとみなす
    public func isOn(_ node: Node, cycles: [UUID: CycleReading]) -> Bool {
        node.switchInput.map { cycles[$0]?.isActive ?? false } ?? node.isSwitchedOn
    }

    /// 出力の映像に使われているノード。
    public var usedNodes: Set<UUID> {
        var used = Set<Output>()
        var rest = output.map { [Output(node: $0.id, signal: .image)] } ?? []
        while let next = rest.popLast() {
            guard used.insert(next).inserted, let node = self[next.node] else { continue }
            rest += node.contents(for: next.signal) + node.controlInputs.map { Output(node: $0, signal: .number) }
        }
        return Set(used.map(\.node))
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
        var visited = Set<Output>()
        func visit(_ next: Output) {
            guard visited.insert(next).inserted, let node = self[next.node] else { return }
            if case .source(let item) = node.kind { result.append(item) }
            node.contents(for: next.signal).forEach(visit)
        }
        if let output { visit(Output(node: output.id, signal: .image)) }
        for case .source(let item) in nodes.map(\.kind) where !result.contains(where: { $0.id == item.id }) { result.append(item) }
        return result
    }

    /// 「レイヤー合成」の映像か、「エフェクト合成」のエフェクトを上下に動かす。映像は上ほど手前に映り、エフェクトは上から順にかかる。
    public mutating func moveInput(of id: UUID, from: Int, to: Int) {
        update(id) { node in
            if node.isStack { node.effects.move(from, to: to) } else if node.kind == .merge { node.inputs.move(from, to: to) }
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

        // 線を 1 本ずつつなぎ直し、つなげないものは捨てる
        let old = links
        for index in nodes.indices {
            if nodes[index].kind == .merge { nodes[index].inputs = [] } else { nodes[index].mapImageInputs { _ in nil } }
            nodes[index].disconnectControls { _ in true }
        }
        for link in old {
            var socket = link.to
            // 前の線を捨てていると、番号がずれている
            switch (socket.port, self[socket.node]) {
            case (.image, let node?) where node.kind == .merge: socket.port = .image(node.inputs.count)
            case (.effect, let node?): socket.port = .effect(node.effects.count)
            default: break
            }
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
            node.effects = node.effects.compactMap { ids[$0] }
            if let inputs = node.effect?.valueInputs { node.effect?.valueInputs = inputs.compactMapValues { ids[$0] } }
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
public enum Signal: Hashable, Sendable {
    case image
    /// 「エフェクト合成」でかけるエフェクト
    case effect
    /// エフェクトの設定を動かす数
    case number
    /// ノードのスイッチを切り替える、オンかオフ
    case toggle
}

/// ノードの出口 1 つ
struct Output: Hashable {
    var node: UUID
    var signal: Signal
}

public struct Node: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: Codable, Equatable, Sendable {
        /// シーンに置いたソース。`SceneItem.id` はノードの ID と同じ
        case source(SceneItem)
        /// エフェクト 1 つ。映像の線の途中に挟むか、「エフェクト合成」につなぐ
        case effect(Effect)
        /// 映像に、つないだエフェクトを上から順にかける
        case stack([UUID])
        /// 上の入力ほど手前に重ねる
        case merge
        case output
        /// 数を 1 つ出す。エフェクトの設定につなぐ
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
    /// スイッチがオフ。ソースのスイッチは `SceneItem.isVisible` が持つ
    var isMuted = false
    /// スイッチにつないだノード。つないでいる間は `isSwitchedOn` を使わない
    public internal(set) var switchInput: UUID?
    /// 映像の入力。エフェクトでは、1 本目がかける映像で、2 本目からが `@input` に書いた追加の入力
    public internal(set) var inputs: [UUID?] = []

    init(id: UUID = UUID(), kind: Kind, x: Double, y: Double) {
        self.id = id
        self.kind = kind
        self.x = x
        self.y = y
    }

    init(item: SceneItem, x: Double, y: Double) { self.init(id: item.id, kind: .source(item), x: x, y: y) }

    /// 映像の通り道になっている入力
    public var mainInput: UUID? { inputs.first ?? nil }

    public var item: SceneItem? { if case .source(let item) = kind { item } else { nil } }
    public internal(set) var effect: Effect? {
        get { if case .effect(let effect) = kind { effect } else { nil } }
        set { if isEffect, let newValue { kind = .effect(newValue) } }
    }
    /// 「エフェクト合成」につないだエフェクト。上から順にかかる
    public internal(set) var effects: [UUID] {
        get { if case .stack(let effects) = kind { effects } else { [] } }
        set { if isStack { kind = .stack(newValue) } }
    }
    public var isEffect: Bool { effect != nil }
    public var isStack: Bool { if case .stack = kind { true } else { false } }
    public var value: Double? { if case .value(let value) = kind { value } else { nil } }
    /// 数の周期と、オン・オフの周期の設定
    public var cycle: CycleSettings? {
        switch kind {
        case .cycle(let settings), .switchCycle(let settings): settings
        default: nil
        }
    }
    /// 数を出すノードの、時間で変わらない数。数値の周期では、幅の真ん中の値。数を出さないノードなら nil
    public var number: Double? { outputs.contains(.number) ? value ?? cycle.map { ($0.valueMinimum + $0.valueMaximum) / 2 } : nil }
    public var isSource: Bool { item != nil }

    /// 出口から出るもの。エフェクトには、かけた後の映像と、「エフェクト合成」でかけるための出口がある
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
    /// オン・オフできるか
    public var hasSwitch: Bool { hasImageOutput }
    /// 手で切り替えるスイッチ。オフの間、ソースは映らず、エフェクトはかからず、合成のノードは最初の入力をそのまま通す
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
    public var isControl: Bool { !hasImageOutput && kind != .output }

    /// 映像の中身を作るのにつないだノード。スイッチと設定は含まない
    var contentInputs: [UUID] { inputs.compactMap { $0 } + effects }

    /// `signal` の出口から出すものを作るのに、実際に使うもの。「エフェクト合成」でかけるときは、エフェクトの 1 本目の映像を使わない
    func contents(for signal: Signal) -> [Output] {
        (signal == .effect ? inputs.dropFirst() : inputs[...]).compactMap { $0.map { Output(node: $0, signal: .image) } }
            + effects.map { Output(node: $0, signal: .effect) }
    }

    /// スイッチと設定につないだノード
    var controlInputs: [UUID] { (switchInput.map { [$0] } ?? []) + (effect.map { Array($0.valueInputs.values) } ?? []) }

    /// 映像の入力につないだノードを置き換える。
    mutating func mapImageInputs(_ transform: (UUID) -> UUID?) { inputs = inputs.map { $0.flatMap(transform) } }

    /// スイッチ・エフェクト・設定の線を外す。
    mutating func disconnectControls(where shouldRemove: (UUID) -> Bool) {
        if let id = switchInput, shouldRemove(id) { switchInput = nil }
        effects.removeAll(where: shouldRemove)
        if let inputs = effect?.valueInputs { effect?.valueInputs = inputs.filter { !shouldRemove($0.value) } }
    }
}

// MARK: 保存した設定の読み込み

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
    /// 足りないところは空にして、`index` 番目に入れる。
    mutating func set(_ id: UUID, at index: Int) {
        while count <= index { append(nil) }
        self[index] = id
    }
}

/// 線のつなぎ先。
public struct InputSocket: Hashable, Sendable {
    public enum Port: Hashable, Sendable {
        /// 映像の入力。上から何番目か。エフェクトでは、0 がかける映像で、1 からが `@input` の順
        case image(Int)
        /// 「エフェクト合成」のエフェクト。上から何番目か
        case effect(Int)
        /// ノードのスイッチ
        case toggle
        /// エフェクトの設定。`@param` の名前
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

    /// 受け取るもの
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
