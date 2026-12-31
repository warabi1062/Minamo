import AppKit
import MinamoCore
import SwiftUI

/// 仮想カメラに出したものと同じフレームを表示し、その上でソースを動かす。
///
/// 選択枠はこの画面にだけ重ねて描くので、仮想カメラの映像には映り込まない。
struct PreviewView: NSViewRepresentable {
    let studio: Studio

    func makeNSView(context: Context) -> PreviewCanvas { PreviewCanvas(studio: studio) }
    func updateNSView(_ view: PreviewCanvas, context: Context) {}
}

@MainActor
final class PreviewCanvas: NSView {
    private static let handleSize: CGFloat = 9
    private static let hitSize: CGFloat = 14
    private static let snapDistance: CGFloat = 8
    /// クリックのときの手ぶれを、ドラッグとみなさない距離
    private static let dragThreshold: CGFloat = 3

    private let studio: Studio
    private let video = CALayer()
    private let outline = CAShapeLayer()
    /// 切り抜いた辺
    private let croppedEdges = CAShapeLayer()
    private let handles = CAShapeLayer()
    private var refresh: CADisplayLink?
    private var drag: Drag?

    private struct Drag {
        var item: SceneItem
        var frame: CGRect
        /// 切り抜いたあとの大きさ
        var size: CGSize
        var start: CGPoint
        /// nil なら移動
        var handle: ResizeHandle?
        /// 動かさずに離したときに選ぶソース
        var clicked: UUID?
        var isMoved = false
    }

    init(studio: Studio) {
        self.studio = studio
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        video.backgroundColor = .black
        video.contentsGravity = .resize
        outline.fillColor = nil
        outline.strokeColor = NSColor.systemRed.cgColor
        outline.lineWidth = 1.5
        croppedEdges.fillColor = nil
        croppedEdges.strokeColor = NSColor.systemGreen.cgColor
        croppedEdges.lineWidth = 2
        croppedEdges.lineDashPattern = [6, 4]
        handles.fillColor = NSColor.systemRed.cgColor
        for sublayer in [video, outline, croppedEdges, handles] {
            sublayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "path": NSNull(), "lineDashPattern": NSNull()]
            layer?.addSublayer(sublayer)
        }
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("プレビュー")
    }

    required init?(coder: NSCoder) { fatalError("使わない") }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var wantsUpdateLayer: Bool { true }

    /// 外観が変わったときにも呼ばれる。
    override func updateLayer() { layer?.backgroundColor = Theme.canvas.cgColor }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        refresh?.invalidate()
        refresh = nil
        guard window != nil else { return }
        let link = displayLink(target: self, selector: #selector(update))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        link.add(to: .main, forMode: .common)
        refresh = link
    }

    // MARK: 表示

    /// 16:9 の映像を、余白を残して収める場所
    private var videoFrame: CGRect {
        let available = bounds.insetBy(dx: 16, dy: 16)
        let canvas = PlacementEditing.canvas
        let scale = max(min(available.width / canvas.width, available.height / canvas.height), 0.01)
        let size = CGSize(width: canvas.width * scale, height: canvas.height * scale)
        return CGRect(x: (bounds.midX - size.width / 2).rounded(), y: (bounds.midY - size.height / 2).rounded(),
                      width: size.width, height: size.height)
    }

    private var scale: CGFloat { videoFrame.width / PlacementEditing.canvas.width }

    @objc private func update() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        video.frame = videoFrame
        if let buffer = studio.engine.latestFrame?.buffer {
            video.contents = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue()
        }
        guard let item = studio.selectedItem, studio.isPlaceable(item) else {
            outline.path = nil
            croppedEdges.path = nil
            handles.path = nil
            return
        }
        let frame = toView(studio.frame(of: item))
        let corners = [CGPoint(x: frame.minX, y: frame.minY), CGPoint(x: frame.maxX, y: frame.minY),
                       CGPoint(x: frame.maxX, y: frame.maxY), CGPoint(x: frame.minX, y: frame.maxY)]
        let edges = CGMutablePath(), cropped = CGMutablePath()
        for (index, amount) in [item.crop.top, item.crop.right, item.crop.bottom, item.crop.left].enumerated() {
            (amount > 0 ? cropped : edges).addLines(between: [corners[index], corners[(index + 1) % 4]])
        }
        outline.path = edges
        croppedEdges.path = cropped
        outline.lineDashPattern = item.isLocked ? [5, 4] : nil
        let path = CGMutablePath()
        if !item.isLocked {
            for handle in ResizeHandle.allCases {
                let point = handle.position(in: frame)
                path.addRect(CGRect(x: point.x - Self.handleSize / 2, y: point.y - Self.handleSize / 2,
                                    width: Self.handleSize, height: Self.handleSize))
            }
        }
        handles.path = path
    }

    private func toView(_ rect: CGRect) -> CGRect {
        CGRect(x: videoFrame.minX + rect.minX * scale, y: videoFrame.minY + rect.minY * scale,
               width: rect.width * scale, height: rect.height * scale)
    }

    private func toCanvas(_ point: CGPoint) -> CGPoint {
        CGPoint(x: (point.x - videoFrame.minX) / scale, y: (point.y - videoFrame.minY) / scale)
    }

    // MARK: 操作

    private func handle(at point: CGPoint) -> ResizeHandle? {
        guard let item = studio.selectedItem, studio.isPlaceable(item), !item.isLocked else { return nil }
        let frame = toView(studio.frame(of: item))
        return ResizeHandle.allCases
            .map { (handle: $0, position: $0.position(in: frame)) }
            .filter { abs($0.position.x - point.x) <= Self.hitSize / 2 && abs($0.position.y - point.y) <= Self.hitSize / 2 }
            .min { hypot($0.position.x - point.x, $0.position.y - point.y) < hypot($1.position.x - point.x, $1.position.y - point.y) }?
            .handle
    }

    /// 手前にあるソースを選ぶ。ロック中のものは、後ろのソースを触れるように素通りする。
    private func item(at point: CGPoint) -> SceneItem? {
        let location = toCanvas(point)
        let scene = studio.document.currentScene
        let used = scene.graph.usedNodes
        return scene.items.first {
            used.contains($0.id) && studio.isShown($0) && !$0.isLocked && studio.frame(of: $0).contains(location)
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if let handle = handle(at: point), let item = studio.selectedItem {
            begin(item, at: point, handle: handle)
            return
        }
        // OBS と同じく、選択中のソースは隠れていてもドラッグで動かせる。動かさずに離したら、手前のものを選ぶ
        let hit = item(at: point)
        if let selected = studio.selectedItem, studio.isPlaceable(selected), !selected.isLocked,
           studio.frame(of: selected).contains(toCanvas(point)) {
            begin(selected, at: point, handle: nil, clicked: hit?.id)
            return
        }
        studio.selectedItemID = hit?.id
        if let hit { begin(hit, at: point, handle: nil) }
    }

    private func begin(_ item: SceneItem, at point: CGPoint, handle: ResizeHandle?, clicked: UUID? = nil) {
        studio.beginDrag()
        drag = Drag(item: item, frame: studio.frame(of: item), size: studio.croppedSize(of: item),
                    start: toCanvas(point), handle: handle, clicked: clicked)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let location = toCanvas(convert(event.locationInWindow, from: nil))
        let delta = CGSize(width: location.x - drag.start.x, height: location.y - drag.start.y)
        guard drag.isMoved || hypot(delta.width, delta.height) * scale >= Self.dragThreshold else { return }
        self.drag?.isMoved = true
        // OBS と同じく、Option を押している間は切り抜く。途中で放したら、つかんだときの切り抜きに戻る
        if let handle = drag.handle, event.modifierFlags.contains(.option) {
            // 映像が届くまでは、元の大きさがわからないので切り抜けない
            guard let size = studio.frameInfo.sourceSizes[drag.item.sourceID] else { return }
            let new = PlacementEditing.crop(drag.item.crop, placement: drag.item.placement, size: size, handle: handle, by: delta)
            studio.document.updateItem(drag.item.id) {
                $0.crop = new.crop
                $0.placement = new.placement
            }
            return
        }
        // Command を押している間は吸着しない
        let snap = event.modifierFlags.contains(.command) ? nil : SnapLines(
            canvas: PlacementEditing.canvas,
            others: studio.document.currentScene.items
                .filter { $0.id != drag.item.id && studio.isPlaceable($0) }.map(studio.frame(of:)))
        let distance = Self.snapDistance / scale
        let frame: CGRect
        if let handle = drag.handle {
            frame = PlacementEditing.resize(
                drag.frame, handle: handle, by: delta, aspect: event.modifierFlags.contains(.shift) ? nil : drag.size.width / drag.size.height,
                snap: snap, distance: distance)
        } else {
            frame = PlacementEditing.move(drag.frame, by: delta, snap: snap, distance: distance)
        }
        studio.document.updateItem(drag.item.id) {
            $0.crop = drag.item.crop
            $0.placement = Placement(frame: frame, size: drag.size)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if let drag, !drag.isMoved, let clicked = drag.clicked { studio.selectedItemID = clicked }
        drag = nil
        studio.endDrag()
    }

    /// 矢印キーで 1 ピクセル（Shift で 10 ピクセル）ずつ動かし、Delete で消す。
    override func keyDown(with event: NSEvent) {
        guard let item = studio.selectedItem else { return super.keyDown(with: event) }
        let step: Double = event.modifierFlags.contains(.shift) ? 10 : 1
        let offset: (Double, Double)
        switch event.specialKey {
        case .leftArrow: offset = (-step, 0)
        case .rightArrow: offset = (step, 0)
        case .upArrow: offset = (0, -step)
        case .downArrow: offset = (0, step)
        case .delete, .deleteForward:
            studio.document.removeItem(item.id)
            return
        default: return super.keyDown(with: event)
        }
        guard !item.isLocked else { return }
        studio.document.updateItem(item.id) {
            $0.placement.x += offset.0
            $0.placement.y += offset.1
        }
    }

    // MARK: 画像を落とす

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { sender.imageURLs.isEmpty ? [] : .copy }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = sender.imageURLs
        studio.addImages(urls, centeredAt: toCanvas(convert(sender.draggingLocation, from: nil)))
        return !urls.isEmpty
    }

    // MARK: 右クリック

    override func menu(for event: NSEvent) -> NSMenu? {
        let point = convert(event.locationInWindow, from: nil)
        if let hit = item(at: point) { studio.selectedItemID = hit.id }
        guard let item = studio.selectedItem else { return nil }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addPlacementItems(for: item, studio: studio)
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: "複製") { [studio] in studio.duplicate(item) })
        menu.addItem(ClosureMenuItem(title: "削除") { [studio] in studio.document.removeItem(item.id) })
        return menu
    }
}

extension NSMenu {
    /// ソースの位置と重なりの順、ロックの操作。プレビューとノードの右クリックで共通に使う。
    @MainActor
    func addPlacementItems(for item: SceneItem, studio: Studio) {
        let moves = [
            ClosureMenuItem(title: "画面に合わせる") { studio.fitToScreen(item) },
            ClosureMenuItem(title: "中央に置く") { studio.center(item) },
            ClosureMenuItem(title: "位置・大きさ・切り抜きをリセット") { studio.resetPlacement(item) },
        ] + (item.crop == Crop() ? [] : [ClosureMenuItem(title: "切り抜きを解除") { studio.removeCrop(item) }])
        for move in moves {
            move.isEnabled = !item.isLocked
            addItem(move)
        }
        let layer = studio.document.currentScene.graph.layer(of: item.id)
        let order = NSMenu()
        order.autoenablesItems = false
        for move in LayerMove.allCases {
            let entry = ClosureMenuItem(title: move.label) { studio.document.moveItem(item.id, move) }
            entry.isEnabled = layer.map { move.target(from: $0.index, count: $0.count) != $0.index } ?? false
            order.addItem(entry)
        }
        let holder = NSMenuItem(title: "重なりの順", action: nil, keyEquivalent: "")
        holder.submenu = order
        addItem(holder)
        addItem(ClosureMenuItem(title: item.isLocked ? "ロックを解除" : "ロック") { studio.toggleLock(item.id) })
    }
}

private extension LayerMove {
    var label: String {
        switch self {
        case .front: "最前面へ"
        case .forward: "前へ"
        case .backward: "後ろへ"
        case .back: "最背面へ"
        }
    }
}

final class ClosureMenuItem: NSMenuItem {
    private let closure: () -> Void

    init(title: String, action: @escaping () -> Void) {
        closure = action
        super.init(title: title, action: #selector(run), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("使わない") }

    @objc private func run() { closure() }
}
