import MinamoCore
import SwiftUI

/// 選択中のノードの設定。
struct Inspector: View {
    let studio: Studio

    var body: some View {
        let graph = studio.document.currentScene.graph
        let selected = graph.nodes.filter { studio.selectedNodeIDs.contains($0.id) }
        if selected.count == 1, let node = selected.first {
            VStack(spacing: 0) {
                Text(studio.title(of: node)).font(.headline).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).frame(height: 32)
                Divider()
                detail(node).id(node.id).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
        } else {
            help(selected.count)
        }
    }

    @ViewBuilder private func detail(_ node: Node) -> some View {
        switch node.kind {
        case .source(let item):
            if let source = studio.document.source(item.sourceID) { SourceSettings(studio: studio, source: source) }
        case .filter(let id):
            if let filter = studio.document.filter(id) { FilterSettings(studio: studio, node: node, filter: filter) }
        case .merge:
            note("上の入力ほど手前に映ります。線の端をつかんで動かすと、順番を変えられます。\n\nまとめて 1 つのフィルターをかけたいソースは、別の「重ねる」に集めてからフィルターにつなぎます。")
        case .output:
            note("ここにつないだ映像が、プレビューと仮想カメラに出ます。\n\n直前にフィルターを挟むと、画面全体にかかります。")
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
    }

    private func help(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(count > 1 ? "\(count)個のノードを選択中" : "ノードを選ぶと、ここで設定できます").font(.headline)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 5) {
                ForEach([
                    ("⇧A・右クリック", "ノードを追加"), ("●から●へドラッグ", "つなぐ"), ("線の端をドラッグ", "つなぎ替え・外す"),
                    ("ノードを線の上へ", "間に挟む"), ("⇧D", "複製"), ("⌥D", "設定を共有して複製"), ("M", "オン・オフ"),
                    ("X・Delete", "消す"), ("Home", "全体を表示"), ("⌘スクロール", "拡大縮小"),
                ], id: \.0) { keys, action in
                    GridRow { Text(keys).foregroundStyle(.primary); Text(action).foregroundStyle(.secondary) }
                }
            }
            .font(.callout)
        }
        .padding(12).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - ソースの設定

struct SourceSettings: View {
    let studio: Studio
    let source: Source

    var body: some View {
        Form {
            switch source.kind {
            case .syphon(let settings): syphon(settings)
            case .image(let settings): image(settings)
            case .color(let settings): color(settings)
            }
            if let message = studio.frameInfo.statuses[source.id]?.message {
                Label(message, systemImage: "exclamationmark.circle").foregroundStyle(.orange)
            }
        }
        .formStyle(.grouped)
    }

    private func set(_ kind: SourceKind) {
        studio.document.updateSource(source.id) { $0.kind = kind }
    }

    @ViewBuilder private func syphon(_ settings: SyphonSettings) -> some View {
        let current = SyphonServer(appName: settings.appName, serverName: settings.serverName)
        Picker("出力元", selection: Binding { current } set: { server in
            var new = settings
            new.appName = server.appName
            new.serverName = server.serverName
            set(.syphon(new))
        }) {
            if settings.isUnselected {
                Text("選んでください").tag(current)
            } else if !studio.syphonServers.contains(current) {
                let isRunning = studio.frameInfo.statuses[source.id]?.message == nil
                Text(isRunning ? current.label : "\(current.label)（起動していません）").tag(current)
            }
            ForEach(studio.syphonServers) { Text($0.label).tag($0) }
        }
        Picker("透過の扱い", selection: Binding { settings.alpha } set: { alpha in
            var new = settings
            new.alpha = alpha
            set(.syphon(new))
        }) {
            ForEach(AlphaMode.allCases, id: \.self) { Text($0.label).tag($0) }
        }
        .help("縁に黒ずみや白い線が出るときは、ここを変えてください")
        Toggle("上下を反転", isOn: Binding { settings.flipsVertically } set: { flips in
            var new = settings
            new.flipsVertically = flips
            set(.syphon(new))
        })
    }

    @ViewBuilder private func image(_ settings: ImageSettings) -> some View {
        LabeledContent("画像") {
            HStack {
                Text((settings.path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle).help(settings.path)
                Button("選ぶ…") { if let url = studio.chooseImage() { set(.image(ImageSettings(path: url.path))) } }
            }
        }
    }

    @ViewBuilder private func color(_ settings: ColorSettings) -> some View {
        ColorPicker("色", selection: Binding {
            Color(.sRGB, red: settings.red, green: settings.green, blue: settings.blue, opacity: settings.alpha)
        } set: { color in
            guard let value = NSColor(color).usingColorSpace(.sRGB) else { return }
            set(.color(ColorSettings(
                red: value.redComponent, green: value.greenComponent, blue: value.blueComponent,
                alpha: value.alphaComponent, width: settings.width, height: settings.height)))
        }, supportsOpacity: true)
    }
}

// MARK: - フィルターの設定

struct FilterSettings: View {
    let studio: Studio
    let node: Node
    let filter: FilterInstance

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                let users = studio.document.users(ofFilter: filter.id)
                if users > 1 {
                    HStack {
                        Label("\(users)か所で同じ設定を使っています", systemImage: "link").font(.callout)
                        Spacer()
                        Button("分ける") { studio.document.makeFilterIndependent(node.id) }
                            .controlSize(.small).help("共有をやめ、このノードだけの設定にする")
                    }
                }
                if let entry = studio.filterEntry(filter.file) {
                    if let error = entry.error { errorView(error, keepsRunning: entry.definition != nil) }
                    ForEach(entry.definition?.parameters ?? []) { slider($0) }
                    if entry.isBuiltIn {
                        Button("コピーを作って編集…") { studio.copyFilterForEditing(entry) }
                    } else {
                        Button("ファイルを開く…") { studio.openFilter(entry) }
                    }
                } else {
                    Label("\(filter.file) が見つかりません。ファイルを戻すと、また使えます。", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        }
    }

    private func errorView(_ error: String, keepsRunning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(keepsRunning ? "エラーがあるため、直前の版で動いています" : "エラーがあるため、かかっていません",
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(error).font(.callout.monospaced()).textSelection(.enabled)
        }
    }

    private func slider(_ parameter: FilterDefinition.Parameter) -> some View {
        let value = Binding { parameter.value(in: filter.values) } set: { new in
            studio.document.updateFilter(filter.id) { $0.values[parameter.name] = min(max(new, parameter.minimum), parameter.maximum) }
        }
        return HStack(spacing: 8) {
            Text(parameter.label).frame(width: 78, alignment: .trailing).lineLimit(1).help(parameter.label)
            Slider(value: value, in: parameter.minimum...parameter.maximum).accessibilityLabel(parameter.label)
            TextField("", value: value, format: parameter.format)
                .textFieldStyle(.plain).multilineTextAlignment(.trailing).monospacedDigit()
                .frame(width: 42).accessibilityLabel("\(parameter.label) の値")
            Button { studio.document.updateFilter(filter.id) { $0.values[parameter.name] = nil } } label: {
                Image(systemName: "arrow.uturn.backward")
            }
            .buttonStyle(.borderless).disabled(filter.values[parameter.name] == nil)
            .help("初期値に戻す").accessibilityLabel("\(parameter.label) を初期値に戻す")
        }
        .controlSize(.small)
    }
}

extension FilterDefinition.Parameter {
    /// 範囲が広い項目は、小数を出さない
    var format: FloatingPointFormatStyle<Double> {
        .number.precision(.fractionLength(maximum - minimum > 20 ? 0 : 2))
    }
}
