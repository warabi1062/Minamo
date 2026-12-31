import MinamoCore
import SwiftUI

/// Blender と同じ考え方のノード編集。左から右へ映像が流れる。
///
/// ここでは描くだけで、マウスとキーの操作は `NodeCanvas` がまとめて受け取る。
struct NodeEditor: View {
    let studio: Studio
    let arrangement: PaneArrangement
    @State private var state = NodeEditorState()
    /// 最後に表示した並べ方
    @State private var shownArrangement: PaneArrangement?

    private struct Shape: Equatable {
        var size: CGSize
        var arrangement: PaneArrangement
    }
    @State private var showsHelp = false
    @State private var showsAddMenu = false

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            Divider()
            canvas
        }
    }

    // MARK: 上の並び

    private var toolbar: some View {
        HStack(spacing: 4) {
            Text("ノード").font(.headline).padding(.trailing, 6)
            Button { showsAddMenu = true } label: {
                Label("追加", systemImage: "plus")
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold))
            }
            .buttonStyle(.borderless)
            .popover(isPresented: $showsAddMenu, arrowEdge: .bottom) {
                AddMenu(studio: studio, entries: addEntries, maximumHeight: addMenuHeight) { entry in
                    showsAddMenu = false
                    entry?.action()
                }
            }
                .help("ソースは、いちばん手前に重ねます。フィルターは、選択中のノードの後（なければ最終出力の直前）に挟みます")
            Spacer()
            IconButton("plus.square.on.square", "複製（⇧D）") { studio.duplicateSelectedNodes(linked: false) }
                .disabled(studio.selectedNodeIDs.isEmpty)
            IconButton("link", "設定を共有して複製（⌥D）") { studio.duplicateSelectedNodes(linked: true) }
                .disabled(studio.selectedNodeIDs.isEmpty)
            IconButton("trash", "削除（X）") { studio.removeSelection() }
                .disabled(studio.selectedNodeIDs.isEmpty && studio.selectedLink == nil)
            Divider().frame(height: 16)
            IconButton("rectangle.3.group", "ノードを整列（⌥⌘L）") { studio.arrangeNodes() }
            IconButton("arrow.up.left.and.down.right.magnifyingglass", "全体を表示（Home）") { state.fit(studio.nodeLayouts) }
            IconButton("questionmark.circle", "ノードの操作") { showsHelp.toggle() }
                .popover(isPresented: $showsHelp, arrowEdge: .top) { NodeHelp() }
        }
        .padding(.horizontal, 10).frame(height: 32)
    }

    /// 「追加」ボタンの下から、画面の下端まで
    private var addMenuHeight: CGFloat {
        guard let window = NSApp.keyWindow, let screen = window.screen else { return 600 }
        return window.frame.maxY - screen.visibleFrame.minY - 90
    }

    private var addEntries: [AddEntry] {
        func entry(_ content: AddEntry.Content, _ action: @escaping () -> Void) -> AddEntry { AddEntry(content) { add(action) } }
        func file(_ title: String, _ symbol: String, _ about: String) -> AddEntry.Content {
            .init(title: title, section: .file, symbol: symbol, keyword: "file", about: about)
        }
        return [
            entry(.syphon) { studio.addSource(.syphon) }, entry(.image) { studio.addSource(.image) }, entry(.color) { studio.addSource(.color) },
        ]
            + studio.sourcesInOtherScenes.map { source in entry(.source(source)) { studio.addSource(.existing(source.id)) } }
            + studio.filterEntries.map { filter in entry(.filter(filter)) { studio.insertNode(.filter(file: filter.id)) } }
            + [
                entry(.merge) { studio.insertNode(.merge) },
                entry(.value) { studio.addValue() }, entry(.cycle) { studio.addCycle() }, entry(.switchCycle) { studio.addSwitchCycle() },
                AddEntry(file("新しく作る…", "doc.badge.plus", "ひな形のファイルを作って、編集するアプリで開く")) { studio.createFilter() },
                entry(file("取り込む…", "square.and.arrow.down", "もらったフィルターのファイルを選んで、使えるようにする")) { studio.chooseFilterFiles() },
                AddEntry(file("フォルダを開く", "folder", "自作のフィルターが入っているフォルダを開く")) { studio.openFilterFolder() },
            ]
    }

    private func add(_ action: () -> Void) {
        action()
        state.reveal(studio.selectedNodeIDs.first, in: studio.nodeLayouts)
    }

    // MARK: ノードと線

    private var canvas: some View {
        let layouts = studio.nodeLayouts
        let graph = studio.document.currentScene.graph
        let used = graph.usedNodes
        return ZStack(alignment: .topLeading) {
            Canvas { context, size in
                drawGrid(context, size)
                drawLinks(context, layouts, graph, used)
            }
            ForEach(layouts, id: \.node.id) { layout in
                let origin = state.toView(layout.frame.origin)
                NodeView(studio: studio, layout: layout, zoom: state.zoom, isUsed: used.contains(layout.node.id),
                         movingInput: state.movingInput.flatMap { $0.node == layout.node.id ? $0.port : nil },
                         movingStage: state.movingStage)
                    // 積む先が見えるように、重ねようとしているノードを透かす
                    .opacity(state.stackTarget.map { $0.node != layout.node.id } == true && studio.selectedNodeIDs.contains(layout.node.id) ? 0.45 : 1)
                    .offset(x: origin.x, y: origin.y)
            }
            Canvas { context, _ in drawOverlay(context, layouts) }.allowsHitTesting(false)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: Theme.canvas))
        .clipped()
        .overlay(alignment: .top) {
            if studio.document.currentScene.items.isEmpty {
                Text("「追加」か右クリックから、ソースを置いてください").font(.callout).foregroundStyle(.secondary).padding(14)
            }
        }
        .overlay { NodeCanvas(studio: studio, state: state) }
        .overlay(alignment: .bottomTrailing) { ZoomControl(state: state).padding(10) }
        .onGeometryChange(for: Shape.self) { [arrangement] in Shape(size: $0.size, arrangement: arrangement) } action: { shape in
            // 並べ方を変えて形が変わると、ノードが見えないところに行ってしまうことがある
            let needsFit = shownArrangement != shape.arrangement && state.size != shape.size
            shownArrangement = shape.arrangement
            state.size = shape.size
            if needsFit { state.fit(studio.nodeLayouts) }
        }
        .onChange(of: studio.document.currentSceneID) { state.fit(studio.nodeLayouts) }
        .onChange(of: studio.arrangeCount) { state.fit(studio.nodeLayouts) }
        // フィルターの読み込みが終わるとノードの高さが決まる
        .onChange(of: studio.filterEntries.isEmpty) { state.fit(studio.nodeLayouts) }
    }

    private func drawGrid(_ context: GraphicsContext, _ size: CGSize) {
        let step = 40 * state.zoom * (state.zoom < 0.5 ? 2 : 1)
        var path = Path()
        for x in stride(from: state.offset.x.truncatingRemainder(dividingBy: step), to: size.width, by: step) {
            for y in stride(from: state.offset.y.truncatingRemainder(dividingBy: step), to: size.height, by: step) {
                path.addRect(CGRect(x: x - 0.75, y: y - 0.75, width: 1.5, height: 1.5))
            }
        }
        context.fill(path, with: .color(.primary.opacity(0.16)))
    }

    private func drawLinks(_ context: GraphicsContext, _ layouts: [NodeLayout], _ graph: Graph, _ used: Set<UUID>) {
        let layouts = Dictionary(uniqueKeysWithValues: layouts.map { ($0.node.id, $0) })
        for link in graph.links {
            // 引き直している線は、マウスの先に描く
            if let pending = state.pending, pending.from != nil, pending.socket == link.to { continue }
            guard let start = layouts[link.from]?.outputSocket, let end = layouts[link.to.node]?.point(of: link.to)
            else { continue }
            let path = LinkCurve(start: state.toView(start), end: state.toView(end)).path
            let isTarget = state.insertionTarget == link || studio.selectedLink == link
            let color: Color = isTarget ? .accentColor : .primary.opacity(used.contains(link.to.node) ? 0.6 : 0.25)
            context.stroke(path, with: .color(color), lineWidth: (isTarget ? 4 : 2) * max(state.zoom, 0.5))
        }
    }

    private func drawOverlay(_ context: GraphicsContext, _ layouts: [NodeLayout]) {
        if let pending = state.pending {
            let end = state.toView(pending.end)
            func point(_ id: UUID?) -> NodeLayout? { layouts.first { $0.node.id == id } }
            let curve = if let from = pending.from {
                point(from)?.outputSocket.map { LinkCurve(start: state.toView($0), end: end) }
            } else {
                pending.socket.flatMap { point($0.node)?.point(of: $0) }.map { LinkCurve(start: end, end: state.toView($0)) }
            }
            if let curve { context.stroke(curve.path, with: .color(.accentColor), lineWidth: 2.5) }
        }
        if let target = state.stackTarget, let layout = layouts.first(where: { $0.node.id == target.node }),
           layout.stageEdges.indices.contains(target.index) {
            let start = state.toView(CGPoint(x: layout.frame.minX, y: layout.stageEdges[target.index]))
            let line = CGRect(x: start.x, y: start.y - 2, width: NodeLayout.width * state.zoom, height: 4)
            context.fill(Path(roundedRect: line, cornerRadius: 2), with: .color(.accentColor))
        }
        if let box = state.selectionBox {
            let path = Path(state.toView(box))
            context.fill(path, with: .color(.accentColor.opacity(0.12)))
            context.stroke(path, with: .color(.accentColor), lineWidth: 1)
        }
    }
}

/// 今の拡大率と、それを変えるボタン。
private struct ZoomControl: View {
    let state: NodeEditorState

    private var percent: Int { Int((state.zoom * 100).rounded()) }

    var body: some View {
        HStack(spacing: 2) {
            IconButton("minus", "縮小") { state.stepZoom(.out) }
                .disabled(state.zoom <= NodeEditorState.zoomRange.lowerBound)
            Text("\(percent)%").font(.callout.monospacedDigit()).frame(width: 44)
                .accessibilityLabel("拡大率 \(percent)%")
            IconButton("plus", "拡大") { state.stepZoom(.in) }
                .disabled(state.zoom >= NodeEditorState.zoomRange.upperBound)
            Divider().frame(height: 16)
            IconButton("arrow.counterclockwise", "100%に戻す") { state.resetZoom() }
                .disabled(percent == 100)
        }
        .padding(.horizontal, 4).padding(.vertical, 2)
        .background(Color(nsColor: Theme.node), in: .rect(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: Theme.nodeBorder)) }
    }
}

/// ノード 1 つの見た目。
private struct NodeView: View {
    let studio: Studio
    let layout: NodeLayout
    let zoom: CGFloat
    let isUsed: Bool
    let movingInput: InputSocket.Port?
    let movingStage: UUID?

    private var node: Node { layout.node }
    private var isSelected: Bool { studio.selectedNodeIDs.contains(node.id) }
    /// 周期で切り替わるノードは、点滅して読みにくくならないように、オフの間も薄くしない
    private var isOff: Bool { node.hasSwitch && node.switchInput == nil && !node.isSwitchedOn }

    var body: some View {
        VStack(spacing: 0) {
            header
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { row($0.element).frame(height: NodeLayout.row * zoom) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 11 * zoom))
        .frame(width: NodeLayout.width * zoom, height: layout.height * zoom)
        .background(Color(nsColor: Theme.node))
        // 下のノードが透けて読みにくくならないように、透明にはせず色を薄くする
        .overlay { Color(nsColor: Theme.node).opacity(isUsed && !isOff ? 0 : 0.5) }
        .clipShape(.rect(cornerRadius: 7 * zoom))
        .overlay {
            RoundedRectangle(cornerRadius: 7 * zoom)
                .strokeBorder(isSelected ? Color.accentColor : Color(nsColor: Theme.nodeBorder), lineWidth: isSelected ? 2 : 1)
        }
        .overlay(alignment: .topLeading) { sockets }
        .shadow(color: .black.opacity(0.25), radius: 4 * zoom, y: 2 * zoom)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(studio.title(of: node))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var header: some View {
        HStack(spacing: 5 * zoom) {
            Image(systemName: symbol)
            Text(studio.title(of: node)).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            if let item = node.item {
                Image(systemName: item.isLocked ? "lock.fill" : "lock.open").opacity(item.isLocked ? 1 : 0.5)
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8 * zoom)
        .frame(height: NodeLayout.header * zoom)
        .background(color)
    }

    private var symbol: String {
        switch node.kind {
        case .source(let item): studio.document.source(item.sourceID)?.kind.symbolName ?? "photo"
        case .filter: "camera.filters"
        case .merge: "square.3.layers.3d"
        case .output: "video"
        case .value: "number"
        case .cycle: "metronome"
        case .switchCycle: "switch.2"
        }
    }

    private var color: Color {
        switch node.kind {
        case .source: Color(red: 0.16, green: 0.45, blue: 0.42)
        case .filter: Color(red: 0.36, green: 0.31, blue: 0.58)
        case .merge: Color(red: 0.27, green: 0.38, blue: 0.55)
        case .output: Color(red: 0.55, green: 0.25, blue: 0.27)
        case .value, .cycle, .switchCycle: Color(white: 0.38)
        }
    }

    @ViewBuilder private func row(_ row: NodeLayout.Row) -> some View {
        switch row {
        case .output(let label):
            Text(label).foregroundStyle(.secondary).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 12 * zoom)
        case .message(let message):
            Label(message.split(separator: "\n").last.map(String.init) ?? "", systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12 * zoom)
        case .setting(let setting): settingBar(setting)
        case .toggle:
            let isOn = studio.document.currentScene.graph.isOn(node, cycles: studio.cycles)
            switchBar(isOn ? "オン" : "オフ", isOn: isOn, isLinked: node.switchInput != nil)
        case .stage(let stage): stageHeader(stage)
        case .extra(let stage, _, let label):
            Text(label).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 17 * zoom)
                .opacity(stage.isSwitchedOn ? 1 : 0.5)
        case .original(let stage): switchBar("元の絵も重ねる", isOn: stage.overlaysOriginal).opacity(stage.isSwitchedOn ? 1 : 0.5)
        case .parameter(let stage, let parameter): parameterBar(parameter, of: stage).opacity(stage.isSwitchedOn ? 1 : 0.5)
        case .addStage:
            Label("エフェクトを追加", systemImage: "plus").foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        case .value(let text): valueBar("", text, ratio: 0)
        case .range(let label, let minimum, let maximum):
            HStack(spacing: 0) {
                Text(label).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 2 * zoom)
                numberBox(minimum)
                Text("〜").foregroundStyle(.secondary).frame(width: NodeLayout.rangeGap * zoom)
                numberBox(maximum)
            }
            .padding(.leading, 17 * zoom).padding(.trailing, 10 * zoom)
        case .fire(let label, let symbol):
            Label(label, systemImage: symbol)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(.primary.opacity(0.14)).clipShape(.rect(cornerRadius: 4 * zoom))
                .padding(.horizontal, 10 * zoom).padding(.vertical, 2 * zoom)
        case .input(let index, let label):
            HStack(spacing: 4 * zoom) {
                Text(label).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
                if node.kind == .merge, node.inputs.count > 1, node.inputs.indices.contains(index) {
                    Image(systemName: "line.3.horizontal").foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12 * zoom).frame(maxHeight: .infinity)
            .background(Color.accentColor.opacity(movingInput == .image(index) ? 0.25 : 0))
        }
    }

    @ViewBuilder private func settingBar(_ setting: NodeLayout.SourceSetting) -> some View {
        switch setting {
        case .choice(_, let label, let value):
            bar(label) {
                Text(value).lineLimit(1).truncationMode(.middle)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 8 * zoom)).foregroundStyle(.secondary)
            }
        case .flip(let isOn):
            bar("上下を反転") {
                Image(systemName: isOn ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13 * zoom)).foregroundStyle(isOn ? Color.accentColor : .secondary)
            }
        case .image(let path):
            bar("画像") {
                Text(path.isEmpty ? "選んでください" : (path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                Image(systemName: "folder").font(.system(size: 9 * zoom)).foregroundStyle(.secondary)
            }
        case .color(let color):
            bar("色") {
                RoundedRectangle(cornerRadius: 3 * zoom)
                    .fill(Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha))
                    .overlay { RoundedRectangle(cornerRadius: 3 * zoom).strokeBorder(.primary.opacity(0.3), lineWidth: 1) }
                    .frame(width: 100 * zoom, height: 14 * zoom)
            }
        }
    }

    private func text(_ field: CycleSettings.Field) -> String {
        node.cycle.map { studio.text(of: field, in: $0, node: node.id) } ?? ""
    }

    private func numberBox(_ field: CycleSettings.Field) -> some View {
        Text(text(field)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 3 * zoom)
            .frame(width: NodeLayout.rangeWidth * zoom, height: (NodeLayout.row - 4) * zoom)
            .background(.primary.opacity(0.08)).clipShape(.rect(cornerRadius: 4 * zoom))
    }

    private func bar(_ label: String, @ViewBuilder value: () -> some View) -> some View {
        HStack(spacing: 5 * zoom) {
            Text(label).foregroundStyle(.secondary).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            value()
        }
        .padding(.horizontal, 7 * zoom)
        .frame(maxHeight: .infinity)
        .background(.primary.opacity(0.08))
        .clipShape(.rect(cornerRadius: 4 * zoom))
        .padding(.horizontal, 10 * zoom).padding(.vertical, 2 * zoom)
    }

    /// 周期をつないだスイッチは、ここでは変えられないので、枠をなくして今の様子だけを見せる。
    private func switchBar(_ label: String, isOn: Bool, isLinked: Bool = false) -> some View {
        HStack(spacing: 5 * zoom) {
            Text(label).lineLimit(1)
            Spacer(minLength: 0)
            switchMark(isOn: isOn).opacity(isLinked ? 0.6 : 1)
        }
        .padding(.horizontal, 7 * zoom)
        .frame(maxHeight: .infinity)
        .background(.primary.opacity(isLinked ? 0 : 0.08))
        .clipShape(.rect(cornerRadius: 4 * zoom))
        .padding(.horizontal, 10 * zoom).padding(.vertical, 2 * zoom)
    }

    private func switchMark(isOn: Bool) -> some View {
        Capsule().fill(isOn ? Color.accentColor : .primary.opacity(0.25))
            .frame(width: 26 * zoom, height: 14 * zoom)
            .overlay(alignment: isOn ? .trailing : .leading) { Circle().fill(.white).padding(2 * zoom) }
    }

    /// 積んだエフェクトの見出し。押せる場所は `NodeLayout.stageFrames` と合わせる。
    private func stageHeader(_ stage: FilterStage) -> some View {
        let users = studio.document.users(ofFilter: stage.filterID)
        return HStack(spacing: 0) {
            Image(systemName: stage.isExpanded ? "chevron.down" : "chevron.right")
                .font(.system(size: 8 * zoom, weight: .bold)).foregroundStyle(.secondary).frame(width: 14 * zoom)
            Text(studio.filterTitle(stage.filterID)).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                .opacity(stage.isSwitchedOn ? 1 : 0.5)
            Spacer(minLength: 0)
            if users > 1 {
                Label("\(users)", systemImage: "link").labelStyle(.titleAndIcon).font(.system(size: 9 * zoom))
                    .foregroundStyle(.secondary).frame(width: NodeLayout.sharedWidth * zoom)
            }
            switchMark(isOn: stage.isSwitchedOn).padding(.trailing, 7 * zoom)
                .frame(width: NodeLayout.stageSwitchWidth * zoom, alignment: .trailing)
        }
        .padding(.horizontal, 10 * zoom)
        .frame(maxHeight: .infinity)
        .background(movingStage == stage.id ? Color.accentColor.opacity(0.25) : color.opacity(0.22))
        .overlay(alignment: .top) { Color(nsColor: Theme.nodeBorder).frame(height: 1) }
    }

    /// 「値」や「周期」をつないだ設定は、ここでは変えられないので、枠をなくして数だけを見せる。
    @ViewBuilder private func parameterBar(_ parameter: FilterDefinition.Parameter, of stage: FilterStage) -> some View {
        let graph = studio.document.currentScene.graph
        let filter = studio.document.filter(stage.filterID)
        let value = parameter.value(in: filter.map { graph.values(of: $0, at: stage, cycles: studio.cycles) } ?? [:])
        let text = value.formatted(parameter.format)
        if stage.valueInputs[parameter.name] != nil {
            HStack(spacing: 4 * zoom) {
                Text(parameter.label).lineLimit(1)
                Spacer(minLength: 0)
                Text(text).monospacedDigit().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 17 * zoom)
        } else {
            valueBar(parameter.label, text, ratio: (value - parameter.minimum) / (parameter.maximum - parameter.minimum))
        }
    }

    /// Blender と同じ、横にドラッグして変える値。
    private func valueBar(_ label: String, _ text: String, ratio: Double) -> some View {
        HStack(spacing: 4 * zoom) {
            Text(label).lineLimit(1)
            Spacer(minLength: 0)
            Text(text).monospacedDigit()
        }
        .padding(.horizontal, 7 * zoom)
        .frame(maxHeight: .infinity)
        .background(alignment: .leading) {
            GeometryReader { Color.accentColor.opacity(0.4).frame(width: $0.size.width * ratio) }
        }
        .background(.primary.opacity(0.08))
        .clipShape(.rect(cornerRadius: 4 * zoom))
        .padding(.horizontal, 10 * zoom).padding(.vertical, 2 * zoom)
    }

    private var sockets: some View {
        let graph = studio.document.currentScene.graph
        return ZStack(alignment: .topLeading) {
            if let point = layout.outputSocket, let signal = node.signal {
                dot(point, signal, isFilled: graph.links.contains { $0.from == node.id })
            }
            ForEach(layout.inputSockets + layout.foldedSockets, id: \.socket) { socket, point in
                dot(point, socket.signal, isFilled: graph.source(of: socket) != nil)
            }
        }
    }

    /// 同じ色の●どうしをつなげる。色は Blender に合わせ、映像は黄色、数は灰色、オン・オフは桃色
    private func dot(_ point: CGPoint, _ signal: Signal, isFilled: Bool) -> some View {
        let size = 11 * zoom
        let color: Color = switch signal {
        case .image: .yellow
        case .number: Color(white: 0.6)
        case .toggle: Color(red: 0.9, green: 0.5, blue: 0.75)
        }
        return Circle().fill(isFilled ? color : Color(nsColor: Theme.node))
            .overlay { Circle().strokeBorder(isFilled ? .black.opacity(0.5) : color, lineWidth: 1.5 * zoom) }
            .frame(width: size, height: size)
            .offset(x: (point.x - node.x) * zoom - size / 2, y: (point.y - node.y) * zoom - size / 2)
    }
}

/// ノードの操作の一覧。
private struct NodeHelp: View {
    private let rows = [
        ("値を横にドラッグ", "変える（⇧で細かく）"), ("値をダブルクリック", "数を打ち込む"), ("値を右クリック", "初期値に戻す"),
        ("●から●へドラッグ", "同じ色どうしをつなぐ"), ("設定の灰色の●", "「値」や「数値の周期」をつないで変える"), ("オン・オフの桃色の●", "「オン・オフの周期」をつないで切り替える"), ("線の端をドラッグ", "つなぎ替え・外す"), ("線をクリックしてDelete", "線を削除"),
        ("●を⌥クリック", "その●の線をすべて外す"), ("ノードを⌥ドラッグ", "線から外す"), ("ノードを線の上へ", "間に挟む"),
        ("エフェクトの見出しをクリック", "設定を開く・閉じる"), ("エフェクトの見出しを上下にドラッグ", "かける順を変える（上から順）"),
        ("エフェクトを外へドラッグ", "別のノードに分ける"), ("フィルターを別のフィルターへドラッグ", "1つのノードにまとめる"),
        ("ノードの名前をダブルクリック", "名前を変更（空にすると元の名前）"), ("レイヤー合成の行を上下にドラッグ", "重なりの順を変える（上ほど手前）"),
        ("⇧A・右クリック", "ソースやフィルターを追加"), ("⇧D", "複製"), ("⌘C・⌘V", "コピー・ペースト（別のシーンにも貼れる）"), ("⌥D", "設定を共有して複製"),
        ("M", "オン・オフ"), ("X・Delete", "削除"), ("⌥⌘L", "ノードを整列"), ("Home", "全体を表示"), ("⌘スクロール", "拡大縮小"),
    ]

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
            ForEach(rows, id: \.0) { keys, action in
                GridRow { Text(keys); Text(action).foregroundStyle(.secondary) }
            }
        }
        .font(.callout).padding(14)
    }
}

extension FilterDefinition.Parameter {
    static let coarseSpan: Double = 20

    /// 範囲が広い項目は、小数を出さない
    var format: FloatingPointFormatStyle<Double> {
        .number.precision(.fractionLength(maximum - minimum > Self.coarseSpan ? 0 : 2))
    }
}
