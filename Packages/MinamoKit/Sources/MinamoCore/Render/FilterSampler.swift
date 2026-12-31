import CoreVideo
import Foundation
import Metal
import MinamoShared

/// フィルターの効果がわかる、動く見本を描く。
///
/// 決まった絵に本物のフィルターをかけるので、自作のフィルターにもそのまま使える。
public final class FilterSampler: @unchecked Sendable {
    public static let width = 640
    public static let height = 360

    public struct Frame: @unchecked Sendable {
        /// かける前
        public let original: CVPixelBuffer
        /// かけた後
        public let filtered: CVPixelBuffer
    }

    private let filters: FilterLibrary
    private let commandQueue: MTLCommandQueue
    private let frames: FramePool
    /// 前の絵を使うフィルターの跡が消えないように、かける前と後で分ける
    private let originalCompositor: Compositor
    private let filteredCompositor: Compositor
    private let scene: SampleScene
    private let queue = DispatchQueue(label: "minamo.sample", qos: .userInitiated)
    private var timer: DispatchSourceTimer?

    private let lock = NSLock()
    private var latest: Frame?
    /// 今の見本を描き始めた回。古い見本の絵を、新しい見本として出さないようにする
    private var generation = 0

    init(device: MTLDevice, filters: FilterLibrary) throws {
        guard let commandQueue = device.makeCommandQueue(),
              let frames = FramePool(device: device, width: Self.width, height: Self.height), let scene = SampleScene()
        else { throw RenderEngine.SetupError.unavailable }
        self.filters = filters
        self.commandQueue = commandQueue
        self.frames = frames
        self.scene = scene
        originalCompositor = try Compositor(device: device, filters: filters)
        filteredCompositor = try Compositor(device: device, filters: filters)
    }

    /// 最後に描いた 1 枚。描き始めるまでは nil
    public var latestFrame: Frame? { lock.withLock { latest } }

    /// `file` のフィルターの見本を描き続ける。nil なら止める。
    public func show(_ file: String?) {
        let generation = lock.withLock { () -> Int in
            latest = nil
            self.generation += 1
            return self.generation
        }
        queue.async { [self] in
            timer?.cancel()
            timer = nil
            guard let file else { return }
            let start = ProcessInfo.processInfo.systemUptime
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(OutputFormat.standard.framesPerSecond))
            timer.setEventHandler { [weak self] in
                autoreleasepool {
                    guard let self, let frame = self.draw(file, time: ProcessInfo.processInfo.systemUptime - start) else { return }
                    self.lock.withLock { if self.generation == generation { self.latest = frame } }
                }
            }
            timer.resume()
            self.timer = timer
        }
    }

    /// 絵やフィルターをまだ読み込めていなければ nil
    func draw(_ file: String, time: Double) -> Frame? {
        guard let definition = filters.compiled(file)?.definition,
              let original = frames.next(), let filtered = frames.next(), let commands = commandQueue.makeCommandBuffer() else { return nil }
        let isLifted = definition.drawsBehind && definition.padding != .pixels(0)
        let canvas = CGSize(width: Self.width, height: Self.height)
        let before = originalCompositor.render(scene.document(at: time, isLifted: isLifted), time: time, canvas: canvas, into: original.texture, commands: commands)
        let after = filteredCompositor.render(
            scene.document(at: time, isLifted: isLifted, filter: (file, definition)),
            time: time, canvas: canvas, into: filtered.texture, commands: commands)
        commands.commit()
        commands.waitUntilCompleted()
        guard commands.status == .completed, [before, after].allSatisfy({ $0.values.allSatisfy { $0.size != nil } }) else { return nil }
        return Frame(original: original.buffer, filtered: filtered.buffer)
    }
}

/// 見本に映す、背景の前で左右に動くキャラクター。
private struct SampleScene {
    private let background: Source
    private let character: Source
    /// 入力が 2 本以上あるフィルターの、2 本目以降につなぐ丸
    private let shape: Source
    private let backgroundItem: SceneItem
    private let characterItem: SceneItem
    private let shapeItem: SceneItem
    /// 前の絵を使うフィルターのために、毎回同じ ID にする
    private let stackID = UUID()
    private let effectID = UUID()

    init?() {
        guard let folder = Bundle.module.url(forResource: "Samples", withExtension: nil) else { return nil }
        func source(_ name: String) -> Source {
            Source(name: name, kind: .image(ImageSettings(path: folder.appending(path: "\(name).png").path)))
        }
        background = source("background")
        character = source("character")
        shape = source("shape")
        backgroundItem = SceneItem(sourceID: background.id)
        characterItem = SceneItem(sourceID: character.id)
        shapeItem = SceneItem(sourceID: shape.id)
    }

    /// - Parameter isLifted: 下にも描くフィルターのために、キャラクターを小さくして持ち上げる
    func document(at time: Double, isLifted: Bool = false, filter: (file: String, definition: FilterDefinition)? = nil) -> Document {
        let sway = sin(time * 2 * .pi / 4)
        var item = characterItem
        let hop = abs(cos(time * 2 * .pi / 2)) * 8
        item.placement = isLifted
            ? Placement(x: 230 + sway * 110, y: 56 + hop, scaleX: 0.72, scaleY: 0.72) : Placement(x: 200 + sway * 110, y: 92 + hop)

        var document = Document()
        document.sources = [background, character]
        var instance = filter.map { FilterInstance(file: $0.file) }
        instance?.values = filter?.definition.sampleValues ?? [:]
        document.filters = instance.map { [$0] } ?? []
        let usesShape = filter?.definition.inputs.isEmpty == false
        if usesShape { document.sources.append(shape) }
        document.updateGraph { graph in
            let merge = graph.mainMerge(), output = graph.output!.id
            graph.add(Node(item: item, x: 0, y: 0))
            graph.add(Node(item: backgroundItem, x: 0, y: 0))
            graph.connect(item.id, to: InputSocket(node: merge, index: 0))
            graph.connect(backgroundItem.id, to: InputSocket(node: merge, index: 1))
            guard let filter, let instance else { return }

            graph.add(Node(id: effectID, kind: .effect(Effect(filterID: instance.id)), x: 0, y: 0))
            graph.add(Node(id: stackID, kind: .stack([effectID]), x: 0, y: 0))
            if filter.definition.drawsBehind, filter.definition.padding == .pixels(0) {
                // 後ろ全体に描くフィルターは、背景を入れる前の、画面いっぱいの絵にかける
                let front = Node(kind: .merge, x: 0, y: 0)
                graph.add(front)
                graph.disconnect(InputSocket(node: merge, index: 0))
                graph.connect(item.id, to: InputSocket(node: front.id, index: 0))
                graph.connect(front.id, to: InputSocket(node: stackID, index: 0))
                graph.connect(stackID, to: InputSocket(node: merge, index: 0))
                return
            }
            // 外側にも描くフィルターは、切り抜かれた絵にかけないと効果が見えない
            if filter.definition.paddingPixels(values: instance.values) > 0 {
                graph.connect(item.id, to: InputSocket(node: stackID, index: 0))
                graph.disconnect(InputSocket(node: merge, index: 0))
                graph.connect(stackID, to: InputSocket(node: merge, index: 0))
            } else {
                graph.connect(merge, to: InputSocket(node: stackID, index: 0))
                graph.connect(stackID, to: InputSocket(node: output, index: 0))
            }
            guard usesShape else { return }
            var mask = shapeItem
            mask.placement = Placement(x: 170 + sway * 60, y: 30)
            graph.add(Node(item: mask, x: 0, y: 0))
            for index in filter.definition.inputs.indices { graph.connect(mask.id, to: InputSocket(node: effectID, index: index + 1)) }
        }
        return document
    }
}
