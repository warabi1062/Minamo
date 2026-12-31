import MinamoCore
import SwiftUI

/// 追加の一覧の 1 項目。
struct AddEntry: Identifiable {
    enum Section: Hashable {
        case source, otherScenes, merge, value, file
        /// 分類ごとに分ける。分類のないものは nil
        case filter(String?)

        var title: String {
            switch self {
            case .source: "ソース"
            case .otherScenes: "ほかのシーンのソース"
            case .filter(let category): "フィルター › \(category ?? "その他")"
            case .merge: "合成"
            case .value: "値と周期"
            case .file: "フィルターのファイル"
            }
        }

        /// 数が増えやすいので、右クリックのメニューでは 1 段下げる
        var isNested: Bool {
            switch self {
            case .otherScenes, .filter: true
            case .source, .merge, .value, .file: false
            }
        }
    }

    /// 見出しごとにまとめて、出す順に並べる
    static func grouped(_ entries: [AddEntry]) -> [(section: Section, entries: [AddEntry])] {
        let groups = Dictionary(grouping: entries, by: \.content.section)
        let categories = groups.keys.compactMap { section -> String?? in
            if case .filter(let category) = section { .some(category) } else { nil }
        }
        let order: [Section] = [.source, .otherScenes] + FilterLibrary.orderedCategories(categories).map { .filter($0) } + [.merge, .value, .file]
        return order.compactMap { section in groups[section].map { (section, $0) } }
    }

    /// 何を足すか。名前と説明は、どこから足すときも同じものを出す
    struct Content {
        var title: String
        var section: Section
        var symbol: String
        /// 日本語入力にしなくても探せるように、名前のほかに照らす文字
        var keyword: String
        var about: String
        /// 見本を出すフィルターのファイル名
        var sample: String?

        static let syphon = Content(
            title: "Syphon", section: .source, symbol: "antenna.radiowaves.left.and.right", keyword: "syphon",
            about: "Syphonで映像を送っているアプリの画面を映す")
        static let image = Content(title: "画像…", section: .source, symbol: "photo", keyword: "image", about: "画像のファイルを映す")
        static let color = Content(title: "単色", section: .source, symbol: "paintpalette", keyword: "color", about: "1色で塗りつぶす。背景に使う")
        static let merge = Content(
            title: "レイヤー合成", section: .merge, symbol: "square.3.layers.3d", keyword: "merge",
            about: "いくつかの映像を1枚に重ねる。まとめてエフェクトをかけたいときに使う")
        static let stack = Content(
            title: "エフェクト合成", section: .merge, symbol: "wand.and.stars", keyword: "effect stack",
            about: "1つの映像に、つないだエフェクトを上から順にかける。まとめてオン・オフできる")
        static let value = Content(
            title: "値", section: .value, symbol: "number", keyword: "value number", about: "1つの数で、いくつもの設定をまとめて動かす")
        static let cycle = Content(
            title: "数値の周期", section: .value, symbol: "metronome", keyword: "cycle timer random",
            about: "決めた間隔ごとに、値をランダムに選び直す。エフェクトの設定につなぐ")
        static let switchCycle = Content(
            title: "オン・オフの周期", section: .value, symbol: "switch.2", keyword: "cycle timer random switch toggle",
            about: "決めた間隔ごとに、少しの間だけオンにする。ノードのスイッチにつなぐ")

        static func source(_ source: Source) -> Content {
            Content(title: source.name, section: .otherScenes, symbol: source.kind.symbolName, keyword: "", about: "ほかのシーンと同じソースを、このシーンにも置く")
        }

        /// - Parameter parameter: つなぐ設定まで選ぶときの、その設定
        static func filter(_ entry: FilterLibrary.Entry, parameter: FilterDefinition.Parameter? = nil) -> Content {
            Content(
                title: parameter.map { "\(entry.name) › \($0.label)" } ?? entry.name, section: .filter(entry.definition?.category),
                symbol: "camera.filters", keyword: "\(entry.id) \(entry.definition?.category ?? "")", about: about(entry), sample: entry.definition == nil ? nil : entry.id)
        }

        private static func about(_ entry: FilterLibrary.Entry) -> String {
            guard let definition = entry.definition else { return "エラーのため、見本を出せません。足すと、ノードにエラーの内容が出ます" }
            return definition.about ?? "説明はありません。ファイルに @about を書くと、ここに出ます"
        }
    }

    let id = UUID()
    let content: Content
    let action: () -> Void

    init(_ content: Content, action: @escaping () -> Void) {
        self.content = content
        self.action = action
    }
}

/// 名前を打って絞り込める追加の一覧。↑↓ で選び、Return で決める。右側に、選んでいるものの説明と見本を出す。
struct AddMenu: View {
    let studio: Studio
    let entries: [AddEntry]
    /// これより高くはしない。すべて並べてもこれより低ければ、その高さにする
    let maximumHeight: CGFloat
    /// 選んだもの。Escape でやめたときは nil
    let onChoose: (AddEntry?) -> Void

    @State private var query = ""
    @State private var selection = 0
    @State private var scrolled: CGFloat = 0
    @FocusState private var isFocused: Bool

    private static let searchHeight: CGFloat = 36
    private static let headingHeight: CGFloat = 26
    private static let rowHeight: CGFloat = 24
    private static let moreHeight: CGFloat = 26
    private static let bottom: CGFloat = 6
    private static let minimumHeight: CGFloat = 320

    private var matches: [AddEntry] {
        AddEntry.grouped(entries).flatMap(\.entries).filter {
            SearchText.matches(query, in: [$0.content.title, $0.content.keyword, $0.content.about])
        }
    }

    /// それぞれの項目の下端
    private static func rowEnds(_ entries: [AddEntry]) -> [CGFloat] {
        var y: CGFloat = 0
        return entries.indices.map { index in
            if startsSection(index, in: entries) { y += headingHeight }
            y += rowHeight
            return y
        }
    }

    private static func startsSection(_ index: Int, in entries: [AddEntry]) -> Bool {
        index == 0 || entries[index - 1].content.section != entries[index].content.section
    }

    var body: some View {
        let matches = matches
        // 絞り込んでも大きさが変わらないように、全部を並べたときの高さにする
        let full = Self.searchHeight + 1 + (Self.rowEnds(AddEntry.grouped(entries).flatMap(\.entries)).last ?? 0) + Self.bottom
        let height = min(max(full, Self.minimumHeight), max(maximumHeight, Self.minimumHeight))
        HStack(spacing: 0) {
            list(matches, height: height).frame(width: 240)
            Divider()
            AddDetail(studio: studio, content: matches.indices.contains(selection) ? matches[selection].content : nil)
        }
        .frame(height: height)
        // 後ろのノードが透けて、文字が読みにくくならないようにする
        .background(Color(nsColor: Theme.node).opacity(0.9))
        .onAppear { isFocused = true }
        .onChange(of: query) { selection = 0 }
    }

    private func list(_ matches: [AddEntry], height: CGFloat) -> some View {
        let ends = Self.rowEnds(matches)
        let space = height - Self.searchHeight - 1
        let overflows = (ends.last ?? 0) + Self.bottom > space
        let visible = overflows ? space - Self.moreHeight : space
        let hidden = ends.filter { $0 > scrolled + visible + 1 }.count
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("名前や効果で探す", text: $query)
                    .textFieldStyle(.plain).focused($isFocused)
                    .onSubmit { if matches.indices.contains(selection) { onChoose(matches[selection]) } }
                    .onKeyPress(.downArrow) { move(1, in: matches) }
                    .onKeyPress(.upArrow) { move(-1, in: matches) }
                    .onExitCommand { onChoose(nil) }
            }
            .padding(.horizontal, 10).frame(height: Self.searchHeight)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, entry in
                            if Self.startsSection(index, in: matches) {
                                Text(entry.content.section.title).font(.caption).foregroundStyle(.secondary)
                                    .padding(.horizontal, 8).padding(.bottom, 2)
                                    .frame(height: Self.headingHeight, alignment: .bottom)
                            }
                            row(entry, isSelected: index == selection).onHover { if $0 { selection = index } }
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, Self.bottom)
                    .background {
                        GeometryReader { Color.clear.preference(key: ScrolledKey.self, value: -$0.frame(in: .named("list")).minY) }
                    }
                }
                .coordinateSpace(.named("list"))
                .onPreferenceChange(ScrolledKey.self) { scrolled = $0 }
                .frame(height: visible)
                .onChange(of: selection) { if matches.indices.contains(selection) { reader.scrollTo(matches[selection].id) } }
                if overflows { more(hidden) { if hidden > 0 { reader.scrollTo(matches[matches.count - hidden].id, anchor: .top) } } }
            }
            .overlay { if matches.isEmpty { Text("見つかりません").foregroundStyle(.secondary) } }
        }
    }

    /// 下に続きがあることを知らせる。押すと、続きを出す。
    private func more(_ count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("あと\(count)件", systemImage: "chevron.down")
                .font(.callout.weight(.medium)).opacity(count > 0 ? 1 : 0)
                .frame(maxWidth: .infinity).frame(height: Self.moreHeight - 1)
                .contentShape(.rect)
        }
        .buttonStyle(.plain).disabled(count == 0)
        .frame(height: Self.moreHeight)
        .background(.primary.opacity(count > 0 ? 0.08 : 0))
        .overlay(alignment: .top) { Divider() }
    }

    private func row(_ entry: AddEntry, isSelected: Bool) -> some View {
        Button { onChoose(entry) } label: {
            Text(entry.content.title).lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: Self.rowHeight)
                .foregroundStyle(isSelected ? Color.white : .primary)
                .background(isSelected ? Color.accentColor : .clear, in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func move(_ offset: Int, in matches: [AddEntry]) -> KeyPress.Result {
        selection = min(max(selection + offset, 0), max(matches.count - 1, 0))
        return .handled
    }

    private struct ScrolledKey: PreferenceKey {
        static let defaultValue: CGFloat = 0
        // 位置を伝えない部品は 0 を返すので、足せば位置だけが残る
        static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value += nextValue() }
    }
}

/// 選んでいるものの説明。フィルターなら、動く見本も出す。
private struct AddDetail: View {
    let studio: Studio
    let content: AddEntry.Content?

    private static let size = CGSize(width: 320, height: 180)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let content {
                Group {
                    if content.sample != nil {
                        FilterSampleView(studio: studio, shows: \.filtered)
                    } else {
                        Image(systemName: content.symbol).font(.system(size: 44)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity).background(.primary.opacity(0.06))
                    }
                }
                .frame(width: Self.size.width, height: Self.size.height)
                .clipShape(.rect(cornerRadius: 6))
                Text(content.title).font(.headline)
                Text(content.about).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if content.sample != nil {
                    HStack(alignment: .bottom, spacing: 8) {
                        FilterSampleView(studio: studio, shows: \.original)
                            .frame(width: 96, height: 54).clipShape(.rect(cornerRadius: 4))
                        Text("かける前").font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: Self.size.width + 24, alignment: .leading)
        .onAppear { studio.sampler?.show(content?.sample) }
        .onChange(of: content?.sample) { studio.sampler?.show(content?.sample) }
        .onDisappear { studio.sampler?.show(nil) }
    }
}

/// 見本の映像。
private struct FilterSampleView: NSViewRepresentable {
    let studio: Studio
    let shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>

    func makeNSView(context: Context) -> SampleCanvas { SampleCanvas(sampler: studio.sampler, shows: shows) }
    func updateNSView(_ view: SampleCanvas, context: Context) {}
}

@MainActor
private final class SampleCanvas: NSView {
    private let sampler: FilterSampler?
    private let shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>
    private var refresh: CADisplayLink?

    init(sampler: FilterSampler?, shows: KeyPath<FilterSampler.Frame, CVPixelBuffer>) {
        self.sampler = sampler
        self.shows = shows
        super.init(frame: .zero)
        wantsLayer = true
        layer?.contentsGravity = .resizeAspectFill
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { fatalError("使わない") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh?.invalidate()
        refresh = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(update))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
        link.add(to: .main, forMode: .common)
        refresh = link
    }

    @objc private func update() {
        // 次の見本を描き始めるまでは、前の絵を残してちらつかせない
        guard let frame = sampler?.latestFrame else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.contents = CVPixelBufferGetIOSurface(frame[keyPath: shows])?.takeUnretainedValue()
        CATransaction.commit()
    }
}
