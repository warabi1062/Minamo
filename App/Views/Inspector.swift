import MinamoCore
import SwiftUI

/// 選択中のソースの設定とフィルター。何も選んでいなければ、シーン全体のフィルター。
struct Inspector: View {
    @Bindable var studio: Studio
    @State private var tab = Tab.filters

    private enum Tab { case filters, settings }

    var body: some View {
        if let item = studio.selectedItem, let source = studio.document.source(item.sourceID) {
            VStack(spacing: 0) {
                header(source.name) {
                    Picker("", selection: $tab) {
                        Text("フィルター").tag(Tab.filters)
                        Text("設定").tag(Tab.settings)
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
                Divider()
                switch tab {
                case .filters:
                    FilterPanel(studio: studio, filters: sourceFilters(source.id)).id(source.id)
                case .settings:
                    SourceSettings(studio: studio, source: source).id(source.id)
                }
            }
        } else {
            VStack(spacing: 0) {
                header("シーン全体「\(studio.document.currentScene.name)」") { Text("フィルター").foregroundStyle(.secondary) }
                Divider()
                FilterPanel(studio: studio, filters: sceneFilters).id(studio.document.currentSceneID)
            }
        }
    }

    private func header(_ title: String, @ViewBuilder trailing: () -> some View) -> some View {
        HStack {
            Text(title).font(.headline).lineLimit(1)
            Spacer()
            trailing()
        }
        .padding(.horizontal, 12).frame(height: 30)
    }

    private func sourceFilters(_ id: UUID) -> Binding<[FilterInstance]> {
        Binding { studio.document.source(id)?.filters ?? [] } set: { value in
            studio.document.updateSource(id) { $0.filters = value }
        }
    }

    private var sceneFilters: Binding<[FilterInstance]> {
        let id = studio.document.currentSceneID
        return Binding { studio.document.scenes.first { $0.id == id }?.filters ?? [] } set: { value in
            guard let index = studio.document.scenes.firstIndex(where: { $0.id == id }) else { return }
            studio.document.scenes[index].filters = value
        }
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

// MARK: - フィルター

struct FilterPanel: View {
    let studio: Studio
    @Binding var filters: [FilterInstance]
    @State private var selection: UUID?

    private var selected: FilterInstance? { filters.first { $0.id == selection } }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                List(selection: $selection) {
                    ForEach(filters) { filter in row(filter).tag(filter.id).contextMenu { menu(for: filter) } }
                        .onMove { filters.move(fromOffsets: $0, toOffset: $1) }
                }
                .listStyle(.plain)
                .overlay {
                    if filters.isEmpty { Text("フィルターなし").font(.callout).foregroundStyle(.secondary) }
                }
                Divider()
                HStack(spacing: 12) {
                    Menu { addMenu } label: { Image(systemName: "plus") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("フィルターを追加").accessibilityLabel("フィルターを追加")
                    Button { remove(selection) } label: { Image(systemName: "minus") }
                        .disabled(selected == nil).help("フィルターを外す").accessibilityLabel("フィルターを外す")
                    Button { move(by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(!canMove(by: -1)).help("先にかける").accessibilityLabel("先にかける")
                    Button { move(by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(!canMove(by: 1)).help("後にかける").accessibilityLabel("後にかける")
                    Spacer()
                }
                .buttonStyle(.borderless).padding(.horizontal, 12).frame(height: 30)
            }
            .frame(width: 200)
            Divider()
            detail.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onAppear { if selected == nil { selection = filters.first?.id } }
    }

    private func entry(_ file: String) -> FilterLibrary.Entry? { studio.filterEntries.first { $0.id == file } }

    private func row(_ filter: FilterInstance) -> some View {
        HStack(spacing: 7) {
            Toggle("", isOn: Binding { filter.isEnabled } set: { value in update(filter.id) { $0.isEnabled = value } })
                .toggleStyle(.checkbox).labelsHidden().accessibilityLabel("\(name(filter)) を使う")
            Text(name(filter)).lineLimit(1).opacity(filter.isEnabled ? 1 : 0.45)
            Spacer(minLength: 0)
            if entry(filter.file)?.error != nil || entry(filter.file) == nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("エラーがあります")
            }
        }
    }

    private func name(_ filter: FilterInstance) -> String { (filter.file as NSString).deletingPathExtension }

    // MARK: 設定値

    @ViewBuilder private var detail: some View {
        if let filter = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let entry = entry(filter.file) {
                        if let error = entry.error { errorView(error, keepsRunning: entry.definition != nil) }
                        ForEach(entry.definition?.parameters ?? []) { slider($0, filter) }
                        if entry.definition?.parameters.isEmpty == true {
                            Text("調整できる項目はありません").foregroundStyle(.secondary)
                        }
                    } else {
                        Label("\(filter.file) が見つかりません。ファイルを戻すと、また使えます。", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            }
        } else {
            Text(filters.isEmpty ? "＋ から追加してください" : "フィルターを選ぶと、ここで調整できます")
                .foregroundStyle(.secondary)
        }
    }

    private func errorView(_ error: String, keepsRunning: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(keepsRunning ? "エラーがあるため、直前の版で動いています" : "エラーがあるため、かかっていません",
                  systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text(error).font(.callout.monospaced()).textSelection(.enabled)
        }
    }

    private func slider(_ parameter: FilterDefinition.Parameter, _ filter: FilterInstance) -> some View {
        let value = Binding { parameter.value(in: filter.values) } set: { new in
            update(filter.id) { $0.values[parameter.name] = new }
        }
        return HStack(spacing: 10) {
            Text(parameter.label).frame(width: 90, alignment: .trailing).lineLimit(1)
            Slider(value: value, in: parameter.minimum...parameter.maximum).accessibilityLabel(parameter.label)
            Text(value.wrappedValue, format: .number.precision(.fractionLength(parameter.maximum - parameter.minimum > 20 ? 0 : 2)))
                .monospacedDigit().frame(width: 48, alignment: .trailing)
            Button { update(filter.id) { $0.values[parameter.name] = nil } } label: { Image(systemName: "arrow.uturn.backward") }
                .buttonStyle(.borderless).disabled(filter.values[parameter.name] == nil)
                .help("初期値に戻す").accessibilityLabel("\(parameter.label) を初期値に戻す")
        }
    }

    // MARK: 操作

    @ViewBuilder private var addMenu: some View {
        ForEach(studio.filterEntries) { entry in
            Button(entry.name) {
                let filter = FilterInstance(file: entry.id)
                filters.append(filter)
                selection = filter.id
            }
        }
        Divider()
        Button("新しく作る…") { studio.createFilter() }
        Button("フィルターのフォルダを開く") { studio.openFilterFolder() }
    }

    @ViewBuilder private func menu(for filter: FilterInstance) -> some View {
        if let entry = entry(filter.file) {
            if entry.isBuiltIn {
                Button("コピーを作って編集…") { studio.copyFilterForEditing(entry) }
            } else {
                Button("ファイルを開く…") { NSWorkspace.shared.open(entry.url) }
            }
        }
        Button("外す", role: .destructive) { remove(filter.id) }
    }

    private func update(_ id: UUID, _ change: (inout FilterInstance) -> Void) {
        guard let index = filters.firstIndex(where: { $0.id == id }) else { return }
        change(&filters[index])
    }

    private func remove(_ id: UUID?) {
        guard let index = filters.firstIndex(where: { $0.id == id }) else { return }
        filters.remove(at: index)
        selection = filters.isEmpty ? nil : filters[min(index, filters.count - 1)].id
    }

    private func canMove(by offset: Int) -> Bool {
        filters.firstIndex { $0.id == selection }.map { filters.indices.contains($0 + offset) } ?? false
    }

    private func move(by offset: Int) {
        guard canMove(by: offset), let index = filters.firstIndex(where: { $0.id == selection }) else { return }
        filters.swapAt(index, index + offset)
    }
}
