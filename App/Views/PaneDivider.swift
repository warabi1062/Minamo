import AppKit
import MinamoCore
import SwiftUI

/// The divider between the preview and the nodes. Drag to resize, double-click to reset.
struct PaneDivider: NSViewRepresentable {
    /// The line is thin, but its hit area is wide enough to grab easily
    static let reach: CGFloat = 4

    let axis: PaneArrangement.Axis
    let onStart: () -> Void
    /// The distance moved toward the bottom right from where it was grabbed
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
