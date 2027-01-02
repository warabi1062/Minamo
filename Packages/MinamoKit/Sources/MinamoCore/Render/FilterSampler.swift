import CoreVideo
import Foundation
import Metal
import MinamoShared

/// Draws a moving sample that shows what a filter does.
///
/// Applies the real filter to a fixed scene, so it works for custom filters as well.
public final class FilterSampler: @unchecked Sendable {
    public static let width = 640
    public static let height = 360

    public struct Frame: @unchecked Sendable {
        /// Before the filter
        public let original: CVPixelBuffer
        /// After the filter
        public let filtered: CVPixelBuffer
    }

    private let filters: FilterLibrary
    private let commandQueue: MTLCommandQueue
    private let frames: FramePool
    /// Separate for before and after, so that filters using the previous image keep their trails
    private let originalCompositor: Compositor
    private let filteredCompositor: Compositor
    private let scene: SampleScene
    private let queue = DispatchQueue(label: "minamo.sample", qos: .userInitiated)
    private var timer: DispatchSourceTimer?

    private let lock = NSLock()
    private var latest: Frame?
    /// Counts the samples shown, so that an old sample never passes for the new one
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

    /// The last image drawn. nil until drawing starts
    public var latestFrame: Frame? { lock.withLock { latest } }

    /// Keeps drawing a sample of the filter `file`. Stops if nil.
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

    /// nil while the images or the filter haven't loaded yet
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

/// The sample scene: a character moving left and right in front of a background.
private struct SampleScene {
    private let background: Source
    private let character: Source
    /// A circle for the second and later inputs of filters that apply to the whole image
    private let shape: Source
    private let backgroundItem: SceneItem
    private let characterItem: SceneItem
    private let shapeItem: SceneItem
    /// Always the same ID, for filters that use the previous image
    private let stackID = UUID()
    private let effectID = UUID()
    private let rotationID = UUID()
    private let patternItem = SceneItem(sourceID: UUID())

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

    /// A pattern by itself
    private func document(showing file: String, values: [String: Double]) -> Document {
        var document = Document(), source = Source(name: file, kind: .pattern(PatternSettings(file: file, values: values)))
        source.id = patternItem.sourceID
        document.sources = [source]
        document.updateGraph { graph in
            let merge = graph.mainMerge()
            graph.add(Node(item: patternItem, x: 0, y: 0))
            graph.connect(patternItem.id, to: InputSocket(node: merge, index: 0))
        }
        return document
    }

    /// - Parameter isLifted: Makes the character smaller and lifts it, for filters that draw below it
    func document(at time: Double, isLifted: Bool = false, filter: (file: String, definition: FilterDefinition)? = nil) -> Document {
        if let filter, filter.definition.isSource { return document(showing: filter.file, values: filter.definition.sampleValues) }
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
        // Show the sides of an image with a thickness by swinging it
        var rotation: FilterInstance?
        if case .parameter = filter?.definition.depth {
            rotation = FilterInstance(file: "rotate.metal")
            rotation?.values = ["speed": 0, "angle": sin(time * 2 * .pi / 4) * 50]
        }
        document.filters += rotation.map { [$0] } ?? []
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
                // Filters that draw across the whole background apply to the full canvas, before the background is added
                let front = Node(kind: .merge, x: 0, y: 0)
                graph.add(front)
                graph.disconnect(InputSocket(node: merge, index: 0))
                graph.connect(item.id, to: InputSocket(node: front.id, index: 0))
                graph.connect(front.id, to: InputSocket(node: stackID, index: 0))
                graph.connect(stackID, to: InputSocket(node: merge, index: 0))
                return
            }
            if let rotation {
                graph.add(Node(id: rotationID, kind: .effect(Effect(filterID: rotation.id)), x: 0, y: 0))
                graph.update(stackID) { $0.effects.append(rotationID) }
            }
            // Filters that draw outside the shape or make it solid show no effect unless the image has a cutout
            let isCutout = filter.definition.paddingPixels(values: instance.values, size: PlacementEditing.canvas) > 0 || filter.definition.depth != nil
            if isCutout {
                graph.connect(item.id, to: InputSocket(node: stackID, index: 0))
                graph.disconnect(InputSocket(node: merge, index: 0))
                graph.connect(stackID, to: InputSocket(node: merge, index: 0))
            } else {
                graph.connect(merge, to: InputSocket(node: stackID, index: 0))
                graph.connect(stackID, to: InputSocket(node: output, index: 0))
            }
            guard usesShape else { return }
            // Filters that apply to the cutout get what is behind it
            if isCutout {
                for index in filter.definition.inputs.indices { graph.connect(backgroundItem.id, to: InputSocket(node: effectID, index: index + 1)) }
                return
            }
            var mask = shapeItem
            mask.placement = Placement(x: 170 + sway * 60, y: 30)
            graph.add(Node(item: mask, x: 0, y: 0))
            for index in filter.definition.inputs.indices { graph.connect(mask.id, to: InputSocket(node: effectID, index: index + 1)) }
        }
        return document
    }
}
