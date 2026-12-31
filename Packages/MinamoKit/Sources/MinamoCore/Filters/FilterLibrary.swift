import CoreServices
import Foundation
import Metal

/// 同梱フィルターと自作フィルターを読み込み、フォルダの変更に合わせて差し替える。
///
/// コンパイルは専用のキューで行い、成功したものだけを差し替えるので、描画は止まらない。
public final class FilterLibrary: @unchecked Sendable {
    public struct Entry: Identifiable, Equatable, Sendable {
        /// ファイル名
        public var id: String
        public var url: URL
        public var isBuiltIn: Bool
        /// 最後に成功した版の設定項目。まだ一度も成功していなければ nil
        public var definition: FilterDefinition?
        /// 今のファイルのエラー。直前の版がある間は、その版で動き続ける
        public var error: String?

        /// 画面に出す名前。`@name` がなければファイル名
        public var name: String { definition?.name ?? (id as NSString).deletingPathExtension }
    }

    public static let fileExtension = "metal"

    /// 同梱のフィルターの分類。追加の一覧に、この順で出す
    public static let categories = ["基本", "光", "色と質感", "動きと変形", "背景"]

    /// 一覧に出す分類を、出す順に並べる。自作の分類は同梱の後、分類のないもの（nil）は最後
    public static func orderedCategories(_ categories: [String?]) -> [String?] {
        let used = Set(categories)
        let own = used.compactMap { $0 }.filter { !Self.categories.contains($0) }
        return Self.categories.filter(used.contains) + own.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            + (used.contains(nil) ? [nil] : [])
    }

    public let userFolder: URL
    private let builtInFolder: URL?
    private let compiler: FilterCompiler
    private let queue = DispatchQueue(label: "minamo.filters", qos: .userInitiated)
    private let lock = NSLock()

    private struct Loaded {
        var entry: Entry
        var text: String
        var compiled: CompiledFilter?
    }

    private var loaded: [String: Loaded] = [:]
    private var stream: FSEventStreamRef?
    private var changeHandler: (@Sendable ([Entry]) -> Void)?

    public init(device: MTLDevice, userFolder: URL, builtInFolder: URL? = FilterLibrary.bundledFolder) {
        compiler = FilterCompiler(device: device)
        self.userFolder = userFolder
        self.builtInFolder = builtInFolder
    }

    deinit { stopWatching() }

    public static var bundledFolder: URL? { Bundle.module.url(forResource: "Filters", withExtension: nil) }

    public static var standardUserFolder: URL {
        DocumentStore.applicationSupport.appending(path: "Filters", directoryHint: .isDirectory)
    }

    public var entries: [Entry] {
        lock.withLock { sortedEntries() }
    }

    func compiled(_ file: String) -> CompiledFilter? {
        lock.withLock { loaded[file]?.compiled }
    }

    /// 変更のたびに、専用のキューから呼ばれる。
    public func start(onChange: @escaping @Sendable ([Entry]) -> Void) {
        try? FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        lock.withLock { changeHandler = onChange }
        startWatching()
        queue.async { self.reload() }
    }

    /// 読み込みが終わるまで待つ（テスト用）
    func reloadAndWait() {
        queue.sync { self.reload() }
    }

    // MARK: 読み込み

    private func reload() {
        // 同じファイル名なら自作を優先する
        var files: [String: (url: URL, isBuiltIn: Bool)] = [:]
        for url in Self.filterFiles(in: builtInFolder) { files[Self.key(url)] = (url, true) }
        for url in Self.filterFiles(in: userFolder) { files[Self.key(url)] = (url, false) }

        var changed = false
        let previous = lock.withLock { loaded }
        for file in previous.keys where files[file] == nil {
            lock.withLock { loaded[file] = nil }
            changed = true
        }
        for (file, location) in files {
            // 保存の途中で読めなかったときは、次の通知で読み直す
            guard let text = try? String(contentsOf: location.url, encoding: .utf8) else { continue }
            let old = previous[file]
            if let old, old.text == text, old.entry.url == location.url { continue }

            var entry = Entry(id: file, url: location.url, isBuiltIn: location.isBuiltIn)
            var compiled: CompiledFilter?
            do {
                compiled = try compiler.compile(text)
            } catch {
                entry.error = error.localizedDescription
                compiled = old?.compiled
            }
            entry.definition = compiled?.definition
            let result = Loaded(entry: entry, text: text, compiled: compiled)
            lock.withLock { loaded[file] = result }
            changed = true
        }
        guard changed else { return }
        let (handler, entries) = lock.withLock { (changeHandler, sortedEntries()) }
        handler?(entries)
    }

    private func sortedEntries() -> [Entry] {
        loaded.values.map(\.entry).sorted {
            let order = $0.name.localizedStandardCompare($1.name)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    /// ファイルシステムは濁点を分解した名前を返すことがあるので、比べる前にそろえる。
    private static func key(_ url: URL) -> String {
        url.lastPathComponent.precomposedStringWithCanonicalMapping
    }

    private static func filterFiles(in folder: URL?) -> [URL] {
        guard let folder else { return [] }
        let urls = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
        return (urls ?? []).filter { $0.pathExtension.lowercased() == fileExtension }
    }

    // MARK: 監視

    /// 置き換え保存でも追えるように、ファイルではなくフォルダを FSEvents で見る。
    private func startWatching() {
        guard stream == nil else { return }
        var context = FSEventStreamContext()
        context.info = Unmanaged.passUnretained(self).toOpaque()
        let callback: FSEventStreamCallback = { _, info, _, _, _, _ in
            guard let info else { return }
            Unmanaged<FilterLibrary>.fromOpaque(info).takeUnretainedValue().reload()
        }
        guard let stream = FSEventStreamCreate(
            nil, callback, &context, [userFolder.path] as CFArray,
            FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05,
            FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        ) else { return }
        FSEventStreamSetDispatchQueue(stream, queue)
        FSEventStreamStart(stream)
        self.stream = stream
    }

    private func stopWatching() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    // MARK: 自作の手助け

    /// 見本などを自作フォルダにコピーして、編集できるようにする。
    public func copyForEditing(_ entry: Entry) throws -> URL {
        try writeNewFile(
            baseName: (entry.id as NSString).deletingPathExtension + "-copy", title: entry.name + " のコピー",
            text: String(contentsOf: entry.url, encoding: .utf8))
    }

    public func createNew() throws -> URL {
        try writeNewFile(baseName: "new-filter", title: "新しいフィルター", text: Self.template)
    }

    /// ファイルを自作フォルダにコピーして、使えるようにする。使えないファイルなら、理由を投げてコピーしない。
    /// - Returns: 取り込んだフィルターの `Entry.id`
    public func importFile(_ url: URL) throws -> String {
        func failure(_ reason: String) -> FilterError {
            FilterError(message: "「\(url.lastPathComponent)」を取り込めませんでした。\n\n\(reason)")
        }
        // まちがえて巨大なファイルを選んでも、固まらないようにする
        let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, size <= 1_000_000, let text = try? String(contentsOf: url, encoding: .utf8) else {
            throw failure("テキストのファイルとして読めません。")
        }
        guard text.contains(/\bfilter\s*\(/) else {
            throw failure("\(Self.appName)用に書かれたフィルターではないようです。拡張子が同じでも、ほかのアプリ用のファイルは使えません。")
        }
        let definition: FilterDefinition
        do { definition = try compiler.compile(text).definition } catch { throw failure(error.localizedDescription) }

        // 同じ中身がもうあれば、増やさずにそれを使う
        if let same = lock.withLock({ loaded.first { $0.value.text == text }?.key }) { return same }

        // ファイル名には英数字だけを使う。元の名前は、画面に出す名前として残す
        let original = url.deletingPathExtension().lastPathComponent.precomposedStringWithCanonicalMapping
        let isPlain = original.wholeMatch(of: /[A-Za-z0-9_-]+/) != nil
        let new = try newFile(baseName: isPlain ? original : "imported-filter").url
        // 画面の名前がそのままでよければ、中身は変えない
        let shown = definition.name ?? new.deletingPathExtension().lastPathComponent
        let title = Document.uniqueName(definition.name ?? original, among: entries.map(\.name))
        try (title == shown ? text : FilterDefinition.settingName(title, in: text)).write(to: new, atomically: true, encoding: .utf8)
        queue.sync { reload() }
        return Self.key(new)
    }

    private static var appName: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? "このアプリ" }

    private func writeNewFile(baseName: String, title: String, text: String) throws -> URL {
        let (url, number) = try newFile(baseName: baseName)
        let numberedTitle = number == 1 ? title : "\(title) \(number)"
        try FilterDefinition.settingName(numberedTitle, in: text).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// まだ使っていないファイル名。同じ名前があれば番号を付ける。同梱のフィルターも、知らないうちに置き換えない。
    private func newFile(baseName: String) throws -> (url: URL, number: Int) {
        try FileManager.default.createDirectory(at: userFolder, withIntermediateDirectories: true)
        let builtIn = Set(Self.filterFiles(in: builtInFolder).map { Self.key($0).lowercased() })
        var number = 1
        while true {
            let url = userFolder.appending(path: "\(number == 1 ? baseName : "\(baseName)-\(number)").\(Self.fileExtension)")
            if !builtIn.contains(url.lastPathComponent.lowercased()), !FileManager.default.fileExists(atPath: url.path) { return (url, number) }
            number += 1
        }
    }

    static let template = """
    // @about "色を反転する"
    //
    // 保存すると、すぐ映像に反映されます。@about の説明は、追加の一覧に出ます。

    // @param strength "強さ" 0.0 1.0 0.5

    float4 filter(float2 uv, Input in) {
        float4 c = in.source(uv);
        // 例: 色を反転する
        c.rgb = mix(c.rgb, 1.0 - c.rgb, strength);
        return c;
    }

    """
}
