import AppKit
import MinamoCore
import SwiftUI

/// プレビューとノードの境界。ドラッグで大きさを変え、ダブルクリックで元に戻す。
struct PaneDivider: NSViewRepresentable {
    /// 線は細くても、つかみやすいように判定は広く取る
    static let reach: CGFloat = 4

    let axis: PaneArrangement.Axis
    let onStart: () -> Void
    /// つかんだところから、右下へ動いた量
    let onDrag: (CGSize) -> Void
    let onReset: () -> Void

    func makeNSView(context: Context) -> DividerView { DividerView() }

    func updateNSView(_ view: DividerView, context: Context) {
        view.divider = self
        view.needsDisplay = true
        view.window?.invalidateCursorRects(for: view)
    }

    final class DividerView: NSView {
        var divider: PaneDivider?
        private var start: CGPoint?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            let isVertical = divider?.axis == .vertical
            bounds.insetBy(dx: isVertical ? 0 : PaneDivider.reach, dy: isVertical ? PaneDivider.reach : 0).fill()
        }

        override func resetCursorRects() {
            addCursorRect(bounds, cursor: divider?.axis == .vertical ? .resizeUpDown : .resizeLeftRight)
        }

        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                divider?.onReset()
                return
            }
            start = event.locationInWindow
            divider?.onStart()
        }

        override func mouseDragged(with event: NSEvent) {
            guard let start else { return }
            divider?.onDrag(CGSize(width: event.locationInWindow.x - start.x, height: start.y - event.locationInWindow.y))
        }

        override func mouseUp(with event: NSEvent) { start = nil }
    }
}
