import AppKit
import AVFoundation
import MinamoCore
import MinamoShared
import Observation
import ServiceManagement
import UniformTypeIdentifiers

/// The state of the whole app. Every action in the UI goes through here on its way to rendering and saving.
@MainActor
@Observable
final class Studio {
    var document: Document {
        didSet { if document != oldValue { documentChanged(from: oldValue) } }
    }

    /// The nodes selected in the node editor. The preview selection is derived from this too
    var selectedNodeIDs: Set<UUID> = [] { didSet { if !selectedNodeIDs.isEmpty { selectedLink = nil } } }

    /// The selected link. Never selected together with nodes
    var selectedLink: NodeLink? { didSet { if selectedLink != nil, !selectedNodeIDs.isEmpty { selectedNodeIDs = [] } } }

    /// The selected source in the scene
    var selectedItemID: UUID? {
        get { selectedNodeIDs.count == 1 ? selectedNodeIDs.first.flatMap { document.currentScene.graph[$0]?.item?.id } : nil }
        set { selectedNodeIDs = newValue.map { [$0] } ?? [] }
    }

    private(set) var frameInfo = RenderEngine.FrameInfo()
    /// The current state of the cycle nodes, rounded to the precision shown on screen
    private(set) var cycles: [UUID: CycleReading] = [:]
    private(set) var cameraState = CameraSink.State.disconnected
    /// The camera can't be reached, probably because camera access was denied
    private(set) var isCameraDenied = false
    /// The camera is still missing after a relaunch. macOS failed to start the extension, and only restarting the Mac fixes it
    private(set) var needsRestart = false
    private(set) var filterEntries: [FilterLibrary.Entry] = []
    private(set) var syphonServers: [SyphonServer] = []
    /// The size and frame rate of the virtual camera. Shared by all scenes, so that switching scenes never interrupts a call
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
    /// A message to show on screen
    var notice: String?

    let cameraExtension = CameraExtensionManager()
    @ObservationIgnored let engine: RenderEngine
    /// Filter samples for the add menu. Created the first time the menu opens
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
        // Keep power saving from slowing down rendering while the window is closed
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiatedAllowingIdleSystemSleep, .latencyCritical], reason: "Sending video to the virtual camera")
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

    // MARK: Applying changes

    private func documentChanged(from old: Document) {
        engine.setDocument(document)
        registerUndo(old)
        let remaining = selectedNodeIDs.intersection(document.currentScene.graph.nodes.map(\.id))
        if remaining != selectedNodeIDs { selectedNodeIDs = remaining }
        if let link = selectedLink, !document.currentScene.graph.links.contains(link) { selectedLink = nil }
        // Save once things settle down, instead of writing over and over during a drag
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    // MARK: Undo

    @ObservationIgnored let undoManager = UndoManager()
    @ObservationIgnored private var editGrouping = EditGrouping()

    /// The start of a drag. All changes until `endDrag` are undone in one step.
    func beginDrag() { editGrouping.begin() }
    func endDrag() { editGrouping.end() }

    /// Makes a run of changes in the color panel undoable in one step.
    func setColor(red: Double, green: Double, blue: Double, alpha: Double, ofSource id: UUID) {
        editGrouping.begin(continuing: id, at: ProcessInfo.processInfo.systemUptime)
        document.updateSource(id) { source in
            switch source.kind {
            case .color(var settings):
                (settings.red, settings.green, settings.blue, settings.alpha) = (red, green, blue, alpha)
                source.kind = .color(settings)
            case .text(var settings):
                (settings.red, settings.green, settings.blue, settings.alpha) = (red, green, blue, alpha)
                source.kind = .text(settings)
            case .syphon, .image, .pattern: break
            }
        }
        editGrouping.end()
    }

    private func registerUndo(_ old: Document) {
        // Switching scenes is not an edit, so leave it out of undo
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
            if info.sourceSizes != frameInfo.sourceSizes || info.statuses != frameInfo.statuses { frameInfo = info }
            let readings = info.cycles.mapValues(\.rounded)
            if readings != cycles { cycles = readings }
        }
        sink.isEnabled = cameraExtension.state == .installed
        if sink.state != cameraState { cameraState = sink.state }
        requestCameraAccessIfNeeded()
        let servers = SyphonDirectory.servers
        if servers != syphonServers { syphonServers = servers }
    }

    /// Writing to the virtual camera may need camera access too. Ask only when the connection fails.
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

    /// An extension installed after this app read the camera list may stay invisible to it. Relaunches the app, but only once.
    private func recoverCamera() {
        if Self.previousPID > 0 {
            if !needsRestart { needsRestart = true }
        } else if !isRelaunching {
            relaunch()
        }
    }

    /// Launch argument that carries the process ID of the previous instance
    private static let previousPIDKey = "previousPID"
    static var previousPID: pid_t { pid_t(UserDefaults.standard.integer(forKey: previousPIDKey)) }
    /// Whether the window was closed before the relaunch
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

    // MARK: Selected source

    var selectedItem: SceneItem? {
        document.currentScene.items.first { $0.id == selectedItemID }
    }

    func size(of sourceID: UUID) -> CGSize {
        // Let a source be placed even before its first frame arrives
        frameInfo.sourceSizes[sourceID] ?? PlacementEditing.canvas
    }

    /// The size left after cropping
    func croppedSize(of item: SceneItem) -> CGSize { item.crop.size(of: size(of: item.sourceID)) }

    func frame(of item: SceneItem) -> CGRect { item.placement.frame(for: croppedSize(of: item)) }

    // MARK: Source actions

    /// A kind of source to add
    enum NewSource {
        case syphon, image, text, color
        case pattern(file: String)
        /// A source already used in another scene
        case existing(UUID)
    }

    /// Sources that are not in the current scene.
    var sourcesInOtherScenes: [Source] {
        let placed = Set(document.currentScene.items.map(\.sourceID))
        return document.sources.filter { !placed.contains($0.id) }
    }

    /// - Parameters:
    ///     - point: Where to put the node. Chosen automatically if nil
    ///     - socket: What to connect to. Placed in front of everything if nil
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
        case .text:
            let text = TextSettings("テキスト")
            item = document.addSource(
                name: "文字", kind: .text(text), placement: PlacementEditing.initial(for: text), at: point, to: socket)
        case .image:
            guard let url = chooseImage() else { return nil }
            item = document.addSource(
                name: url.deletingPathExtension().lastPathComponent, kind: .image(ImageSettings(path: url.path)),
                placement: PlacementEditing.initial(forImageAt: url), at: point, to: socket)
        case .pattern(let file):
            item = document.addSource(name: filterEntry(file)?.name ?? "模様", kind: .pattern(PatternSettings(file: file)), at: point, to: socket)
        case .existing(let id): item = document.place(id, at: point, to: socket)
        }
        selectedItemID = item.id
        return item.id
    }

    /// Adds images dropped from Finder as sources.
    /// - Parameters:
    ///     - point: Where to put the nodes. Chosen automatically if nil
    ///     - center: Where to put the center of the images in the frame. Chosen automatically if nil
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

    /// Whether the source is visible right now
    func isShown(_ item: SceneItem) -> Bool {
        let graph = document.currentScene.graph
        return graph[item.id].map { graph.isOn($0, cycles: cycles) } ?? false
    }

    /// Whether the source can be moved and resized in the preview. Sources switched by a cycle can be, even while hidden
    func isPlaceable(_ item: SceneItem) -> Bool {
        item.isVisible || document.currentScene.graph[item.id]?.switchInput != nil
    }

    func toggleLock(_ id: UUID) { document.updateItem(id) { $0.isLocked.toggle() } }

    // MARK: Node actions

    /// A kind of node to add
    enum NewNode {
        case filter(file: String)
        case stack
        case merge
    }

    /// Inserts right after the selected node, or right before the final output if nothing is selected. Filters join a neighboring stack node.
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

    /// Applies one effect to the video coming out of `previous`.
    func applyFilter(_ file: String, after previous: UUID) {
        beginDrag()
        defer { endDrag() }
        let new = document.applyFilter(file, after: previous)
        tuck(new.effect, beside: new.stack)
        selectedNodeIDs = [new.effect]
    }

    /// Puts an effect in a free spot in the column to the left of its stack node.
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

    /// Adds a value node. When connected to a parameter, it takes over the current value so that nothing changes on screen.
    func addValue(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        let values = socket.flatMap { document.currentScene.graph[$0.node] }.map { document.values(of: $0) }
        let value = socket.flatMap { parameter(at: $0) }?.value(in: values ?? [:])
        selectedNodeIDs = [document.addValue(value ?? 0.5, at: point, to: socket).id]
    }

    /// Adds a number cycle node. When connected to a parameter, it takes on that parameter's range.
    func addCycle(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        selectedNodeIDs = [document.addCycle(CycleSettings(for: socket.flatMap { parameter(at: $0) }), at: point, to: socket).id]
    }

    /// Adds an on/off cycle node.
    func addSwitchCycle(at point: CGPoint? = nil, to socket: InputSocket? = nil) {
        selectedNodeIDs = [document.addSwitchCycle(at: point, to: socket).id]
    }

    /// Picks a new value, or switches on, right now instead of waiting for the next turn.
    func fireCycle(_ id: UUID) { engine.fireCycle(id) }

    /// Adds a node without connecting it. For a filter, adds only the effect node.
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

    // MARK: Copy and paste

    var canPasteNodes: Bool { NSPasteboard.general.availableType(from: [.minamoNodes]) != nil }

    func copySelectedNodes() {
        guard let clip = document.clip(selectedNodeIDs), let data = try? JSONEncoder().encode(clip) else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .minamoNodes)
    }

    /// - Parameter center: Where to put the center of the pasted nodes
    func pasteNodes(centeredAt center: CGPoint) {
        guard let data = NSPasteboard.general.data(forType: .minamoNodes),
              let clip = try? JSONDecoder().decode(NodeClip.self, from: data) else { return }
        let frames = clip.nodes.map { NodeLayout($0, studio: self).frame }
        guard let first = frames.first else { return }
        let bounds = frames.dropFirst().reduce(first) { $0.union($1) }
        let pasted = document.paste(clip, offset: ((center.x - bounds.midX).rounded(), (center.y - bounds.midY).rounded()))
        if !pasted.isEmpty { selectedNodeIDs = pasted }
    }

    /// Removes the selected link or nodes.
    func removeSelection() {
        if let link = selectedLink {
            document.updateGraph { $0.disconnect(link.to) }
        } else {
            document.removeNodes(selectedNodeIDs)
        }
    }

    /// Leaves switches driven by a cycle alone.
    func toggleSwitches(_ ids: Set<UUID>) {
        document.updateGraph { graph in
            for id in ids { graph.update(id) { if $0.hasSwitch, $0.switchInput == nil { $0.isSwitchedOn.toggle() } } }
        }
    }

    /// Folds or unfolds effect parameters. If any is unfolded, folds them all.
    func toggleFolding(_ ids: Set<UUID>) {
        let graph = document.currentScene.graph
        let isExpanded = !ids.contains { graph[$0]?.effect?.isExpanded == true }
        document.updateGraph { graph in for id in ids { graph.updateEffect(id) { $0.isExpanded = isExpanded } } }
    }

    /// How many times the nodes were arranged. The node editor zooms to fit when this changes
    private(set) var arrangeCount = 0

    func arrangeNodes() {
        document.updateGraph { graph in graph.arrange { NodeLayout($0, studio: self).shape } }
        arrangeCount += 1
    }

    // MARK: Scene actions

    func selectScene(_ id: UUID) {
        guard id != document.currentSceneID, document.scenes.contains(where: { $0.id == id }) else { return }
        selectedItemID = nil
        document.currentSceneID = id
    }

    // MARK: Filters

    func filterEntry(_ file: String) -> FilterLibrary.Entry? { filterEntries.first { $0.id == file } }

    /// The files that can be used as effects
    var effectEntries: [FilterLibrary.Entry] { filterEntries.filter { !$0.isPattern } }

    /// The files that can be used as sources
    var patternEntries: [FilterLibrary.Entry] { filterEntries.filter(\.isPattern) }

    /// The name to show. Numbered when several instances of the same filter exist.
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

    /// Imports filter files picked by the user, and inserts the last one where `insertNode` would.
    func chooseFilterFiles() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: FilterLibrary.fileExtension)].compactMap { $0 }
        panel.allowsMultipleSelection = true
        panel.message = "取り込むフィルターのファイル（.\(FilterLibrary.fileExtension)）を選んでください"
        guard panel.runModal() == .OK, let file = importFilters(panel.urls).last else { return }
        if filterEntry(file)?.isPattern == true { addSource(.pattern(file: file)) } else { insertNode(.filter(file: file)) }
    }

    /// Imports filters dropped from Finder and adds nodes for them, without connecting them.
    func addFilterFiles(_ urls: [URL], at point: CGPoint) {
        beginDrag()
        defer { endDrag() }
        for (index, file) in importFilters(urls).enumerated() {
            let place = CGPoint(x: point.x + CGFloat(index) * 40, y: point.y + CGFloat(index) * 40)
            if filterEntry(file)?.isPattern == true { addSource(.pattern(file: file), at: place) } else { addNode(.filter(file: file), at: place) }
        }
    }

    /// Reports the reasons together if any of the files can't be used.
    private func importFilters(_ urls: [URL]) -> [String] {
        var files: [String] = [], failures: [String] = []
        for url in urls {
            do { files.append(try engine.filters.importFile(url)) } catch { failures.append(error.localizedDescription) }
        }
        // Keep the new node from flashing "not found" for a moment
        filterEntries = engine.filters.entries
        if !failures.isEmpty { notice = failures.joined(separator: "\n\n") }
        return files
    }

    func openFilter(_ entry: FilterLibrary.Entry) { NSWorkspace.shared.open(entry.url) }

    func openFilterFolder() { NSWorkspace.shared.open(engine.filters.userFolder) }

    // MARK: Launch at login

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
    /// Filter files dropped from Finder
    @MainActor var filterURLs: [URL] {
        let urls = draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        return urls.filter { $0.pathExtension.lowercased() == FilterLibrary.fileExtension }
    }

    /// Image files dropped from Finder
    @MainActor var imageURLs: [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true, .urlReadingContentsConformToTypes: [UTType.image.identifier],
        ]
        return draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }
}
