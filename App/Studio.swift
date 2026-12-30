import AppKit
import AVFoundation
import MinamoCore
import Observation
import ServiceManagement

/// アプリ全体の状態。画面からの操作はすべてここを通り、描画と保存に伝わる。
@MainActor
@Observable
final class Studio {
    var document: Document {
        didSet { if document != oldValue { documentChanged(from: oldValue) } }
    }

    /// 選択中の、シーン上のソース
    var selectedItemID: UUID?

    private(set) var frameInfo = RenderEngine.FrameInfo()
    private(set) var cameraState = CameraSink.State.disconnected
    /// カメラの許可がなく、つなげないと思われる状態
    private(set) var isCameraDenied = false
    private(set) var filterEntries: [FilterLibrary.Entry] = []
    private(set) var syphonServers: [SyphonServer] = []
    var showsTestPattern = false { didSet { engine.setShowsTestPattern(showsTestPattern) } }
    /// 画面に出す知らせ
    var notice: String?

    let cameraExtension = CameraExtensionManager()
    @ObservationIgnored let engine: RenderEngine
    @ObservationIgnored private let sink = CameraSink()
    @ObservationIgnored private let store = DocumentStore.standard
    @ObservationIgnored private let hotKeys = HotKeyCenter()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var statusTimer: Timer?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var disconnectedSince: Date?
    @ObservationIgnored private var asksCameraAccess = false

    init() throws {
        engine = try RenderEngine()
        switch store.load() {
        case .loaded(let document): self.document = document
        case .missing: document = Document()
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
        engine.filters.start { [weak self] entries in
            Task { @MainActor in self?.filterEntries = entries }
        }
        let sink = sink
        engine.start { sink.send($0) }
        cameraExtension.refresh()

        hotKeys.onPress = { [weak self] id in self?.selectScene(id) }
        updateHotKeys()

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
        if let selectedItemID, !document.currentScene.items.contains(where: { $0.id == selectedItemID }) {
            self.selectedItemID = nil
        }
        if document.scenes.map(\.hotKey) != old.scenes.map(\.hotKey) || document.scenes.map(\.id) != old.scenes.map(\.id) {
            updateHotKeys()
        }
        // ドラッグ中に何度も書き込まないように、落ち着いてから保存する
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    private func save() {
        do {
            try store.save(document)
        } catch {
            notice = "設定を保存できませんでした: \(error.localizedDescription)"
        }
    }

    private func refreshStatus() {
        if let info = engine.latestFrame?.info {
            if info.sourceSizes != frameInfo.sourceSizes || info.statuses != frameInfo.statuses
                || info.framesPerSecond != frameInfo.framesPerSecond { frameInfo = info }
        }
        if sink.state != cameraState { cameraState = sink.state }
        requestCameraAccessIfNeeded()
        let servers = SyphonDirectory.servers
        if servers != syphonServers { syphonServers = servers }
    }

    /// 仮想カメラに書き込むにも、カメラの許可がいることがある。つながらないときだけ許可を求める。
    private func requestCameraAccessIfNeeded() {
        guard cameraExtension.state == .installed, cameraState != .connected else {
            disconnectedSince = nil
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
        default: isCameraDenied = false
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

    func frame(of item: SceneItem) -> CGRect { item.placement.frame(for: size(of: item.sourceID)) }

    // MARK: ソースの操作

    func addSyphon() {
        let server = SyphonDirectory.servers.first
        let settings = SyphonSettings(appName: server?.appName ?? "", serverName: server?.serverName ?? "")
        let name = server.map { $0.appName.isEmpty ? $0.serverName : $0.appName } ?? "Syphon"
        selectedItemID = document.addSource(name: name, kind: .syphon(settings)).id
    }

    func addColor() {
        selectedItemID = document.addSource(name: "単色", kind: .color(ColorSettings(red: 0.16, green: 0.32, blue: 0.4))).id
    }

    func addImage() {
        guard let url = chooseImage() else { return }
        let size = NSImageRep(contentsOf: url).map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }
        // 画面からはみ出す大きさなら、最初から画面に合わせて置く
        let fits = size.map { $0.width <= PlacementEditing.canvas.width && $0.height <= PlacementEditing.canvas.height } ?? true
        let item = document.addSource(
            name: url.deletingPathExtension().lastPathComponent, kind: .image(ImageSettings(path: url.path)),
            placement: fits ? Placement() : PlacementEditing.fit(size!))
        selectedItemID = item.id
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
        let size = size(of: item.sourceID)
        document.updateItem(item.id) { $0.placement = PlacementEditing.fit(size) }
    }

    func center(_ item: SceneItem) {
        let size = size(of: item.sourceID)
        document.updateItem(item.id) { $0.placement = PlacementEditing.center($0.placement, size: size) }
    }

    func resetPlacement(_ item: SceneItem) {
        document.updateItem(item.id) { $0.placement = Placement() }
    }

    // MARK: シーンの操作

    func selectScene(_ id: UUID) {
        guard id != document.currentSceneID, document.scenes.contains(where: { $0.id == id }) else { return }
        selectedItemID = nil
        document.currentSceneID = id
    }

    /// 重複や登録の失敗があれば、その理由を返す。
    func setHotKey(_ hotKey: HotKey?, for sceneID: UUID) -> String? {
        guard let index = document.scenes.firstIndex(where: { $0.id == sceneID }) else { return nil }
        if let hotKey {
            if let other = document.sceneUsing(hotKey, except: sceneID) {
                return "\(hotKey.label) は「\(other.name)」で使っています"
            }
            document.scenes[index].hotKey = nil
            guard hotKeys.canRegister(hotKey) else { return "\(hotKey.label) はほかのアプリが使っているため、設定できません" }
        }
        document.scenes[index].hotKey = hotKey
        return nil
    }

    /// 設定中に、ほかのシーンのキーを押しても切り替わらず、重複を知らせられるようにする
    @ObservationIgnored var isSettingHotKey = false { didSet { updateHotKeys() } }

    private func updateHotKeys() {
        guard !isSettingHotKey else { return hotKeys.register([]) }
        hotKeys.register(document.scenes.compactMap { scene in scene.hotKey.map { (scene.id, $0) } })
    }

    // MARK: フィルター

    func perform(_ work: () throws -> Void) {
        do { try work() } catch { notice = error.localizedDescription }
    }

    func createFilter() {
        perform { NSWorkspace.shared.open(try engine.filters.createNew()) }
    }

    func copyFilterForEditing(_ entry: FilterLibrary.Entry) {
        perform { NSWorkspace.shared.open(try engine.filters.copyForEditing(entry)) }
    }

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
