import AppKit
import AVFoundation
import MinamoCore
import MinamoShared
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// アプリ全体の状態。画面からの操作はすべてここを通り、描画と保存に伝わる。
@MainActor
@Observable
final class Studio {
    var document: Document {
        didSet { if document != oldValue { documentChanged(from: oldValue) } }
    }

    /// ノード編集で選択中のノード。プレビューの選択も、ここから決まる
    var selectedNodeIDs: Set<UUID> = [] { didSet { if !selectedNodeIDs.isEmpty { selectedLink = nil } } }

    /// 選択中の線。ノードとは同時に選ばない
    var selectedLink: NodeLink? { didSet { if selectedLink != nil, !selectedNodeIDs.isEmpty { selectedNodeIDs = [] } } }

    /// 選択中の、シーン上のソース
    var selectedItemID: UUID? {
        get { selectedNodeIDs.count == 1 ? selectedNodeIDs.first.flatMap { document.currentScene.graph[$0]?.item?.id } : nil }
        set { selectedNodeIDs = newValue.map { [$0] } ?? [] }
    }

    private(set) var frameInfo = RenderEngine.FrameInfo()
    /// 「周期」ノードの今の様子。画面に出す細かさに丸めてある
    private(set) var cycles: [UUID: CycleReading] = [:]
    private(set) var cameraState = CameraSink.State.disconnected
    /// カメラの許可がなく、つなげないと思われる状態
    private(set) var isCameraDenied = false
    /// 開き直してもカメラが見えない。macOS が拡張を起動できていないので、Mac の再起動で直す
    private(set) var needsRestart = false
    private(set) var filterEntries: [FilterLibrary.Entry] = []
    private(set) var syphonServers: [SyphonServer] = []
    var showsTestPattern = false { didSet { engine.setShowsTestPattern(showsTestPattern) } }
    /// 仮想カメラに出す大きさとコマ数。シーンの切り替えで通話の映像が途切れないように、アプリ全体で 1 つにする
    var outputSize = UserDefaults.standard.string(forKey: outputSizeKey).flatMap(OutputSize.init) ?? .fullHD {
        didSet {
            UserDefaults.standard.set(outputSize.rawValue, forKey: Self.outputSizeKey)
            engine.setFormat(OutputFormat(outputSize, outputRate))
        }
    }
    var outputRate = OutputRate(rawValue: UserDefaults.standard.integer(forKey: outputRateKey)) ?? .standard {
        didSet {
            UserDefaults.standard.set(outputRate.rawValue, forKey: Self.outputRateKey)
            engine.setFormat(OutputFormat(outputSize, outputRate))
        }
    }
    private static let outputSizeKey = "outputSize"
    private static let outputRateKey = "outputRate"
    /// 画面に出す知らせ
    var notice: String?

    let cameraExtension = CameraExtensionManager()
    @ObservationIgnored let engine: RenderEngine
    /// 追加の一覧に出す、フィルターの見本。初めて一覧を開いたときに用意する
    @ObservationIgnored private(set) lazy var sampler = try? engine.makeSampler()
    @ObservationIgnored private let sink = CameraSink()
    @ObservationIgnored private let store = DocumentStore.standard
    @ObservationIgnored private var canSave = true
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var statusTimer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var disconnectedSince: Date?
    @ObservationIgnored private var asksCameraAccess = false
    @ObservationIgnored private var isRelaunching = false

    init() throws {
        engine = try RenderEngine()
        switch store.load() {
        case .loaded(let document): self.document = document
        case .missing: document = Document()
        case .locked:
            document = Document()
            canSave = false
            notice = "設定を読み込めませんでした。元の設定を守るため、今回の変更は保存しません。Macを再起動してから、もう一度開いてください。"
        case .broken(let backup):
            document = Document()
            notice = "設定を読み込めなかったので、新しく始めました。元の設定は \(backup.lastPathComponent) に残してあります。"
        }
    }

    func start() {
        SyphonDirectory.start()
        // 画面を閉じていても、省電力のために描画を遅らされないようにする
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "仮想カメラに映像を送り続けるため")
        engine.setDocument(document)
        engine.setFormat(OutputFormat(outputSize, outputRate))
        engine.filters.start { [weak self] entries in
            Task { @MainActor in self?.filterEntries = entries }
        }
        let sink = sink
        engine.start { sink.send($0, format: $1) }
        cameraExtension.refresh()
        undoManager.levelsOfUndo = 100

        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshStatus() }
        }
        RunLoop.main.add(timer, forMode: .common)
        statusTimer = timer
    }

    func stop() {
        statusTimer?.invalidate()
        engine.stop()
        sink.stop()
        saveTask?.cancel()
        save()
    }

    // MARK: 変更の反映

    private func documentChanged(from old: Document) {
        engine.setDocument(document)
        registerUndo(old)
        let remaining = selectedNodeIDs.intersection(document.currentScene.graph.nodes.map(\.id))
        if remaining != selectedNodeIDs { selectedNodeIDs = remaining }
        if let link = selectedLink, !document.currentScene.graph.links.contains(link) { selectedLink = nil }
        // ドラッグ中に何度も書き込まないように、落ち着いてから保存する
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: 取り消し

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var editGrouping = EditGrouping()

    /// ドラッグの始まり。`endDrag` までの変更は、まとめて 1 回で取り消せる。
    func beginDrag() { editGrouping.begin() }
    func endDrag() { editGrouping.end() }

    /// カラーパネルで続けて色を変えている間は、まとめて 1 回で取り消せるようにする。
    func setColor(_ color: ColorSettings, ofSource id: UUID) {
        editGrouping.begin(continuing: id, at: ProcessInfo.processInfo.systemUptime)
        document.updateSource(id) { $0.kind = .color(color) }
        editGrouping.end()
    }

    private func registerUndo(_ old: Document) {
        // シーンの切り替えは編集ではないので、取り消しの対象にしない
        var sameScene = old
        sameScene.currentSceneID = document.currentSceneID
        guard sameScene != document else { return }

        if undoManager.isUndoing || undoManager.isRedoing {
            editGrouping = EditGrouping()
        } else if !editGrouping.shouldRecord() {
            return
        }
        undoManager.registerUndo(withTarget: self) { studio in
            MainActor.assumeIsolated {
                var restored = old
                let current = studio.document.currentSceneID
                if restored.scenes.contains(where: { $0.id == current }) { restored.currentSceneID = current }
                studio.document = restored
            }
        }
    }

    private func save() {
        guard canSave else { return }
        do {
            try store.save(document)
        } catch {
            notice = "設定を保存できませんでした。ディスクの空き容量を確かめてください。\n\n\(error.localizedDescription)"
        }
    }

    private func refreshStatus() {
        if let info = engine.latestFrame?.info {
            if info.sourceSizes != frameInfo.sourceSizes || info.statuses != frameInfo.statuses
                || info.framesPerSecond != frameInfo.framesPerSecond { frameInfo = info }
            let readings = info.cycles.mapValues(\.rounded)
            if readings != cycles { cycles = readings }
        }
        sink.isEnabled = cameraExtension.state == .installed
        if sink.state != cameraState { cameraState = sink.state }
        requestCameraAccessIfNeeded()
        let servers = SyphonDirectory.servers
        if servers != syphonServers { syphonServers = servers }
    }

    /// 仮想カメラに書き込むにも、カメラの許可がいることがある。つながらないときだけ許可を求める。
    private func requestCameraAccessIfNeeded() {
        guard cameraExtension.state == .installed, cameraState != .connected else {
            disconnectedSince = nil
            if needsRestart { needsRestart = false }
            return
        }
        let since = disconnectedSince ?? Date()
        disconnectedSince = since
        guard Date().timeIntervalSince(since) > 3 else { return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .notDetermined:
            guard !asksCameraAccess else { return }
            asksCameraAccess = true
            AVCaptureDevice.requestAccess(for: .video) { _ in }
        case .denied, .restricted: isCameraDenied = true
        default:
            isCameraDenied = false
            if cameraState == .disconnected, Date().timeIntervalSince(since) > 6 { recoverCamera() }
        }
    }

    /// カメラの一覧を読んだ後に入った拡張は、起動したままのアプリからは見えないことがある。まず 1 回だけ開き直す。
    private func recoverCamera() {
        if Self.previousPID > 0 {
            if !needsRestart { needsRestart = true }
        } else if !isRelaunching {
            relaunch()
        }
    }

    /// 起動時の引数で渡す、前の自分のプロセス番号
    private static let previousPIDKey = "previousPID"
    static var previousPID: pid_t { pid_t(UserDefaults.standard.integer(forKey: previousPIDKey)) }
    /// 開き直す前に、画面を閉じて常駐だけしていたか
    private static let isHiddenKey = "isHidden"
    static var isHidden: Bool { UserDefaults.standard.bool(forKey: isHiddenKey) }

    private func relaunch() {
        isRelaunching = true
        save()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.arguments = ["-\(Self.previousPIDKey)", "\(ProcessInfo.processInfo.processIdentifier)",
            "-\(Self.isHiddenKey)", NSApp.activationPolicy() == .regular ? "NO" : "YES"]
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error {
                    self.notice = "開き直せませんでした。\(AppInfo.name)を終了してから、もう一度開いてください。\n\n\(error.localizedDescription)"
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }

    // MARK: 選択中のソース

    var selectedItem: SceneItem? {
        document.currentScene.items.first { $0.id == selectedItemID }
    }

    func size(of sourceID: UUID) -> CGSize {
        // まだ映像が届いていないソースも、置き場所は決められるようにする
        frameInfo.sourceSizes[sourceID] ?? PlacementEditing.canvas
    }

    /// 切り抜いて残る大きさ
    func croppedSize(of item: SceneItem) -> CGSize { item.crop.size(of: size(of: item.sourceID)) }

    func frame(of item: SceneItem) -> CGRect { item.placement.frame(for: croppedSize(of: item)) }

    // MARK: ソースの操作

    /// 足すソースの種類
    enum NewSource {
        case syphon, image, color
        /// ほかのシーンで使っているソース
        case existing(UUID)
    }

    /// 今のシーンに置いていないソース。
    var sourcesInOtherScenes: [Source] {
        let placed = Set(document.currentScene.items.map(\.sourceID))
        return document.sources.filter { !placed.contains($0.id) }
    }

    /// - Parameters:
    ///   - point: ノードを置く場所。nil なら自動で決める
    ///   - socket: つなぐところ。nil なら最前面に重ねる
    @discardableResult
    func addSource(_ new: NewSource, at point: CGPoint? = nil, to socket: InputSocket? = nil) -> UUID? {
        let item: SceneItem
        switch new {
        case .syphon:
            let server = SyphonDirectory.servers.first
            let settings = SyphonSettings(appName: server?.appName ?? "", serverName: server?.serverName ?? "")
            let name = server.map { $0.appName.isEmpty ? $0.serverName : $0.appName } ?? "Syphon"
            item = document.addSource(name: name, kind: .syphon(settings), at: point, to: socket)
        case .color:
            let color = ColorSettings(red: 0.16, green: 0.32, blue: 0.4)
            item = document.addSource(name: "単色", kind: .color(color), at: point, to: socket)
        case .image:
            guard let url = chooseImage() else { return nil }
            item = document.addSource(
                name: url.deletingPathExtension().lastPathComponent, kind: .image(ImageSettings(path: url.path)),
                placement: PlacementEditing.initial(forImageAt: url), at: point, to: socket)
        case .existing(let id): item = document.place(id, at: point, to: socket)
        }
        selectedItemID = item.id
        return item.id
    }

    /// Finder から落とした画像を、ソースとして足す。
    /// - Parameters:
    ///   - point: ノードを置く場所。nil なら自動で決める
    ///   - center: 映像の中で、画像の中央を置く場所。nil なら自動で決める
    func addImages(_ urls: [URL], at point: CGPoint? = nil, centeredAt center: CGPoint? = nil) {
        beginDrag()
        defer { endDrag() }
        for (index, url) in urls.enumerated() {
            let placement = center.map { PlacementEditing.initial(forImageAt: url, centeredAt: $0) }
                ?? PlacementEditing.initial(forImageAt: url)
            let item = document.addSource(
                name: url.deletingPathExtension().lastPathComponent, kind: .image(ImageSettings(path: url.path)),
                placement: placement, at: point.map { CGPoint(x: $0.x, y: $0.y + CGFloat(index) * 100) })
            selectedItemID = item.id
        }
    }

    func chooseImage() -> URL? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.message = "画像を選んでください"
        return panel.runModal() == .OK ? panel.url : nil
    }

    func duplicate(_ item: SceneItem) {
        if let copy = document.duplicateItem(item.id) { selectedItemID = copy.id }
    }

    func fitToScreen(_ item: SceneItem) {
        let size = croppedSize(of: item)
        document.updateItem(item.id) { $0.placement = PlacementEditing.fit(size) }
    }

    func center(_ item: SceneItem) {
        let size = croppedSize(of: item)
        document.updateItem(item.id) { $0.placement = PlacementEditing.center($0.placement, size: size) }
    }

    func resetPlacement(_ item: SceneItem) {
        document.updateItem(item.id) {
            $0.placement = Placement()
            $0.crop = Crop()
        }
    }

    func removeCrop(_ item: SceneItem) {
        let size = size(of: item.sourceID)
        document.updateItem(item.id) {
            $0.placement = PlacementEditing.uncrop($0.crop, placement: $0.placement, size: size)
            $0.crop = Crop()
        }
    }

    /// 今、映っているか
    func isShown(_ item: SceneItem) -> Bool {
        let graph = document.currentScene.graph
        return graph[item.id].map { graph.isOn($0, cycles: cycles) } ?? false
    }

    /// プレビューで位置や大きさを変えられるか。周期で切り替わるソースは、消えている間も変えられる
    func isPlaceable(_ item: SceneItem) -> Bool {
        item.isVisible || document.currentScene.graph[item.id]?.switchInput != nil
    }

    func toggleLock(_ id: UUID) { document.updateItem(id) { $0.isLocked.toggle() } }

    // MARK: ノードの操作

    /// 足すノードの種類
    enum NewNode {
        case filter(file: String)
        case stack
        case merge
    }

    /// 選択中のノードのすぐ後に挟む。選んでいなければ、最終出力の直前に挟む。フィルターは、隣の「エフェクト合成」に加える。
    func insertNode(_ new: NewNode) {
        let graph = document.currentScene.graph
        let selected = selectedNodeIDs.count == 1 ? selectedNodeIDs.first.flatMap { graph[$0] } : nil
        if case .filter(let file) = new, let selected, selected.isEffect { return applyFilter(file, after: selected.id) }
        guard let previous = selected.flatMap({ $0.kind == .output || graph.isOnImagePath($0.id) ? $0.id : nil }) ?? graph.output?.id else { return }
        insertNode(new, after: previous)
    }

    func insertNode(_ new: NewNode, after previous: UUID) {
        switch new {
        case .filter(let file): applyFilter(file, after: previous)
        case .stack: selectedNodeIDs = [document.addStack(after: previous).id]
        case .merge: selectedNodeIDs = [document.addMerge(after: previous).id]
        }
    }

    /// `previous` の映像に、エフェクトを 1 つかける。
    func applyFilter(_ file: String, after previous: UUID) {
        beginDrag()
        defer { endDrag() }
        let new = document.applyFilter(file, after: previous)
        tuck(new.effect, beside: new.stack)
        selectedNodeIDs = [new.effect]
    }

    /// エフェクトを、「エフェクト合成」の左の列の、空いているところに置く。
    private func tuck(_ effect: UUID, beside stack: UUID) {
        let layouts = nodeLayouts
        guard let size = layouts.first(where: { $0.node.id == effect })?.frame.size,
              let target = layouts.first(where: { $0.node.id == stack })?.frame else { return }
        var place = CGRect(origin: CGPoint(x: target.minX - Graph.columnWidth, y: target.minY), size: size)
        let taken = layouts.filter { $0.node.id != effect }.map { $0.frame.insetBy(dx: -12, dy: -24) }
        while let bottom = taken.filter({ $0.intersects(place) }).map(\.maxY).max() { place.origin.y = bottom }
        document.updateGraph {
            $0.update(effect) {
                $0.x = place.minX
                $0.y = place.minY
            }
        }
    }

    /// 「値」ノードを足す。つなぐ設定があれば、今の値を引き継いで見た目を変えない。
    func addValue(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        let filter = socket.flatMap { document.currentScene.graph[$0.node]?.effect }.flatMap { document.filter($0.filterID) }
        let value = socket.flatMap { parameter(at: $0) }?.value(in: filter?.values ?? [:])
        selectedNodeIDs = [document.addValue(value ?? 0.5, at: point, to: socket).id]
    }

    /// 「数値の周期」ノードを足す。つなぐ設定があれば、その範囲に合わせる。
    func addCycle(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        selectedNodeIDs = [document.addCycle(CycleSettings(for: socket.flatMap { parameter(at: $0) }), at: point, to: socket).id]
    }

    /// 「オン・オフの周期」ノードを足す。
    func addSwitchCycle(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        selectedNodeIDs = [document.addSwitchCycle(at: point, to: socket).id]
    }

    /// 次を待たずに、今すぐ値を選び直すか、オンにする。
    func fireCycle(_ id: UUID) { engine.fireCycle(id) }

    /// 線につながずに置く。フィルターは、エフェクトのノードだけを置く。
    @discardableResult
    func addNode(_ new: NewNode, at point: CGPoint) -> UUID {
        let node = switch new {
        case .filter(let file): document.addEffect(file, at: point)
        case .stack: document.addStack(x: point.x, y: point.y)
        case .merge: document.addMerge(x: point.x, y: point.y)
        }
        selectedNodeIDs = [node.id]
        return node.id
    }

    func duplicateSelectedNodes(linked: Bool) {
        let copies = document.duplicateNodes(selectedNodeIDs, linked: linked)
        if !copies.isEmpty { selectedNodeIDs = copies }
    }

    // MARK: コピーと貼り付け

    var canPasteNodes: Bool { NSPasteboard.general.availableType(from: [.minamoNodes]) != nil }

    func copySelectedNodes() {
        guard let clip = document.clip(selectedNodeIDs), let data = try? JSONEncoder().encode(clip) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .minamoNodes)
    }

    /// - Parameter center: 貼ったノード全体の中央を置く場所
    func pasteNodes(centeredAt center: CGPoint) {
        guard let data = NSPasteboard.general.data(forType: .minamoNodes),
              let clip = try? JSONDecoder().decode(NodeClip.self, from: data) else { return }
        let frames = clip.nodes.map { NodeLayout($0, studio: self).frame }
        guard let first = frames.first else { return }
        let bounds = frames.dropFirst().reduce(first) { $0.union($1) }
        let pasted = document.paste(clip, offset: ((center.x - bounds.midX).rounded(), (center.y - bounds.midY).rounded()))
        if !pasted.isEmpty { selectedNodeIDs = pasted }
    }

    /// 選択中の線かノードを消す。
    func removeSelection() {
        if let link = selectedLink {
            document.updateGraph { $0.disconnect(link.to) }
        } else {
            document.removeNodes(selectedNodeIDs)
        }
    }

    /// 周期をつないだスイッチは変えない。
    func toggleSwitches(_ ids: Set<UUID>) {
        document.updateGraph { graph in
            for id in ids { graph.update(id) { if $0.hasSwitch, $0.switchInput == nil { $0.isSwitchedOn.toggle() } } }
        }
    }

    /// エフェクトの設定項目を開け閉めする。1 つでも開いていれば、すべて閉じる。
    func toggleFolding(_ ids: Set<UUID>) {
        let graph = document.currentScene.graph
        let isExpanded = !ids.contains { graph[$0]?.effect?.isExpanded == true }
        document.updateGraph { graph in for id in ids { graph.updateEffect(id) { $0.isExpanded = isExpanded } } }
    }

    /// 整列した回数。変わったら、ノード編集が全体を表示する
    private(set) var arrangeCount = 0

    func arrangeNodes() {
        document.updateGraph { graph in graph.arrange { NodeLayout($0, studio: self).shape } }
        arrangeCount += 1
    }

    // MARK: シーンの操作

    func selectScene(_ id: UUID) {
        guard id != document.currentSceneID, document.scenes.contains(where: { $0.id == id }) else { return }
        selectedItemID = nil
        document.currentSceneID = id
    }

    // MARK: フィルター

    func filterEntry(_ file: String) -> FilterLibrary.Entry? { filterEntries.first { $0.id == file } }

    /// 画面に出す名前。同じフィルターの設定がいくつもあるときは、番号で見分ける。
    func filterTitle(_ id: UUID) -> String {
        guard let file = document.filter(id)?.file else { return "" }
        let name = filterEntry(file)?.name ?? (file as NSString).deletingPathExtension
        let number = document.number(ofFilter: id)
        return number == 1 ? name : "\(name) \(number)"
    }

    func perform(_ work: () throws -> Void) {
        do { try work() } catch { notice = error.localizedDescription }
    }

    func createFilter() {
        perform { NSWorkspace.shared.open(try engine.filters.createNew()) }
    }

    func copyFilterForEditing(_ entry: FilterLibrary.Entry) {
        perform { NSWorkspace.shared.open(try engine.filters.copyForEditing(entry)) }
    }

    /// フィルターのファイルを選んで取り込み、最後の 1 つを `insertNode` と同じところに挟む。
    func chooseFilterFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: FilterLibrary.fileExtension)].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.message = "取り込むフィルターのファイル（.\(FilterLibrary.fileExtension)）を選んでください"
        guard panel.runModal() == .OK, let file = importFilters(panel.urls).last else { return }
        insertNode(.filter(file: file))
    }

    /// Finder から落としたフィルターを取り込み、ノードを置く。線にはつながない。
    func addFilterFiles(_ urls: [URL], at point: CGPoint) {
        beginDrag()
        defer { endDrag() }
        for (index, file) in importFilters(urls).enumerated() {
            addNode(.filter(file: file), at: CGPoint(x: point.x + CGFloat(index) * 40, y: point.y + CGFloat(index) * 40))
        }
    }

    /// 使えないファイルがあれば、理由をまとめて知らせる。
    private func importFilters(_ urls: [URL]) -> [String] {
        var files: [String] = [], failures: [String] = []
        for url in urls {
            do { files.append(try engine.filters.importFile(url)) } catch { failures.append(error.localizedDescription) }
        }
        // 足したノードに、一瞬「見つかりません」と出ないようにする
        filterEntries = engine.filters.entries
        if !failures.isEmpty { notice = failures.joined(separator: "\n\n") }
        return files
    }

    func openFilter(_ entry: FilterLibrary.Entry) { NSWorkspace.shared.open(entry.url) }

    func openFilterFolder() { NSWorkspace.shared.open(engine.filters.userFolder) }

    // MARK: 自動起動

    var launchesAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            perform {
                if newValue { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            }
        }
    }
}

extension NSPasteboard.PasteboardType {
    static let minamoNodes = Self("com.warabi1062.minamo.nodes")
}

extension NSDraggingInfo {
    /// Finder から落とされたフィルターのファイル
    @MainActor var filterURLs: [URL] {
        let urls = draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { $0.pathExtension.lowercased() == FilterLibrary.fileExtension }
    }

    /// Finder から落とされた画像ファイル
    @MainActor var imageURLs: [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
