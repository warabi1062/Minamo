import CoreGraphics
import Foundation

/// Math for moving, resizing and snapping in the preview. All coordinates are in 1920×1080 with the origin at the top left. Scaling to the output size happens after rendering.
public enum ResizeHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    /// The edge that moves. -1 is left or top, 1 is right or bottom, and 0 stays put
    public var horizontal: Int {
        switch self {
        case .topLeft, .left, .bottomLeft: -1
        case .top, .bottom: 0
        case .topRight, .right, .bottomRight: 1
        }
    }

    public var vertical: Int {
        switch self {
        case .topLeft, .top, .topRight: -1
        case .left, .right: 0
        case .bottomLeft, .bottom, .bottomRight: 1
        }
    }

    public var isCorner: Bool { horizontal != 0 && vertical != 0 }

    public func position(in frame: CGRect) -> CGPoint {
        CGPoint(x: frame.midX + CGFloat(horizontal) * frame.width / 2,
                y: frame.midY + CGFloat(vertical) * frame.height / 2)
    }
}

/// Vertical and horizontal lines to snap to.
public struct SnapLines: Equatable, Sendable {
    public var x: [CGFloat]
    public var y: [CGFloat]

    /// The edges and centers of the canvas and the other sources
    public init(canvas: CGSize, others: [CGRect]) {
        let frames = [CGRect(origin: .zero, size: canvas)] + others
        x = frames.flatMap { [$0.minX, $0.midX, $0.maxX] }
        y = frames.flatMap { [$0.minY, $0.midY, $0.maxY] }
    }
}

public enum PlacementEditing {
    public static let canvas = CGSize(width: 1920, height: 1080)
    /// Sources can't get smaller than this
    public static let minimumLength: CGFloat = 8
    /// Cropping always leaves this many pixels of the original video
    static let minimumPixels = 2

    // MARK: Moving

    public static func move(_ frame: CGRect, by delta: CGSize, snap: SnapLines?, distance: CGFloat) -> CGRect {
        var moved = frame.offsetBy(dx: delta.width, dy: delta.height)
        guard let snap else { return moved }
        moved.origin.x += offset(from: [moved.minX, moved.midX, moved.maxX], to: snap.x, within: distance) ?? 0
        moved.origin.y += offset(from: [moved.minY, moved.midY, moved.maxY], to: snap.y, within: distance) ?? 0
        return moved
    }

    // MARK: Resizing

    /// Resizes while keeping the opposite edge or corner in place.
    ///
    /// When an edge is dragged with the aspect ratio kept, the other dimension grows from the top left, as in OBS.
    /// - Parameter aspect: The aspect ratio (width ÷ height) to keep. The result takes this ratio even if the current one differs. nil changes width and height independently
    public static func resize(
        _ frame: CGRect, handle: ResizeHandle, by delta: CGSize, aspect: CGFloat?,
        snap: SnapLines?, distance: CGFloat
    ) -> CGRect {
        let h = CGFloat(handle.horizontal), v = CGFloat(handle.vertical)
        var width = frame.width + delta.width * h
        var height = frame.height + delta.height * v
        let anchorX = h < 0 ? frame.maxX : frame.minX
        let anchorY = v < 0 ? frame.maxY : frame.minY
        /// How much the width and height change for the dragged edge to snap
        func snapX(_ width: CGFloat) -> CGFloat? {
            h == 0 ? nil : snap.flatMap { offset(from: [anchorX + h * width], to: $0.x, within: distance) }.map { $0 * h }
        }
        func snapY(_ height: CGFloat) -> CGFloat? {
            v == 0 ? nil : snap.flatMap { offset(from: [anchorY + v * height], to: $0.y, within: distance) }.map { $0 * v }
        }

        if let aspect, aspect > 0 {
            // A corner follows whichever direction moved more
            if handle.isCorner { height = max(width / aspect, height) } else if h != 0 { height = width / aspect }
            // Snap only to the nearer of the two directions, so that the aspect ratio is kept
            let snaps = [snapX(height * aspect).map { (change: $0 / aspect, distance: abs($0)) }, snapY(height).map { ($0, abs($0)) }]
            height += snaps.compactMap { $0 }.min { $0.distance < $1.distance }?.change ?? 0
            height = max(height, minimumLength / min(aspect, 1))
            width = height * aspect
        } else {
            width = max(width + (snapX(width) ?? 0), h == 0 ? frame.width : minimumLength)
            height = max(height + (snapY(height) ?? 0), v == 0 ? frame.height : minimumLength)
        }
        return CGRect(x: h < 0 ? anchorX - width : anchorX, y: v < 0 ? anchorY - height : anchorY,
                      width: width, height: height)
    }

    // MARK: Cropping

    /// Drags an edge or a corner to change the crop. What remains keeps its position and size on screen.
    /// - Parameters:
    ///     - size: The size of the original video, before cropping
    ///     - delta: The distance moved. The crop never extends beyond the original video
    public static func crop(
        _ crop: Crop, placement: Placement, size: CGSize, handle: ResizeHandle, by delta: CGSize
    ) -> (crop: Crop, placement: Placement) {
        guard placement.scaleX > 0, placement.scaleY > 0 else { return (crop, placement) }
        let old = crop.clamped(to: size)
        var new = old
        /// Keeps `minimumPixels` visible, given the crop on the `opposite` side
        func moved(_ side: Int, _ change: Double, opposite: Int, length: Double) -> Int {
            min(max(side + Int(change.rounded()), 0), max(Int(length) - opposite - minimumPixels, 0))
        }
        let x = delta.width / placement.scaleX, y = delta.height / placement.scaleY
        if handle.horizontal < 0 { new.left = moved(old.left, x, opposite: old.right, length: size.width) }
        if handle.horizontal > 0 { new.right = moved(old.right, -x, opposite: old.left, length: size.width) }
        if handle.vertical < 0 { new.top = moved(old.top, y, opposite: old.bottom, length: size.height) }
        if handle.vertical > 0 { new.bottom = moved(old.bottom, -y, opposite: old.top, length: size.height) }
        return (new, shifted(placement, from: old, to: new))
    }

    /// Removes the crop. What was visible keeps its position and size.
    public static func uncrop(_ crop: Crop, placement: Placement, size: CGSize) -> Placement {
        shifted(placement, from: crop.clamped(to: size), to: Crop())
    }

    private static func shifted(_ placement: Placement, from old: Crop, to new: Crop) -> Placement {
        var placement = placement
        placement.x += Double(new.left - old.left) * placement.scaleX
        placement.y += Double(new.top - old.top) * placement.scaleY
        return placement
    }

    // MARK: One-click placement

    /// Fits the canvas while keeping the aspect ratio.
    public static func fit(_ size: CGSize) -> Placement {
        guard size.width > 0, size.height > 0 else { return Placement() }
        let scale = min(canvas.width / size.width, canvas.height / size.height)
        return centered(size, scaleX: scale, scaleY: scale)
    }

    /// The placement of a newly added image. Fits the canvas from the start if it would run off.
    public static func initial(forImageAt url: URL) -> Placement {
        guard let size = ImageProvider.loadedSize(of: url),
              size.width > canvas.width || size.height > canvas.height else { return Placement() }
        return fit(size)
    }

    /// The placement of an image dropped at `point`. Fits the canvas, wherever it was dropped, if it is too large.
    public static func initial(forImageAt url: URL, centeredAt point: CGPoint) -> Placement {
        var placement = initial(forImageAt: url)
        guard placement == Placement(), let size = ImageProvider.loadedSize(of: url) else { return placement }
        placement.x = (point.x - size.width / 2).rounded()
        placement.y = (point.y - size.height / 2).rounded()
        return placement
    }

    /// The initial placement of a text source: the center of the canvas.
    public static func initial(for text: TextSettings) -> Placement {
        TextProvider.size(of: text).map { center(Placement(), size: $0) } ?? Placement()
    }

    /// Moves to the center without resizing.
    public static func center(_ placement: Placement, size: CGSize) -> Placement {
        centered(size, scaleX: placement.scaleX, scaleY: placement.scaleY)
    }

    private static func centered(_ size: CGSize, scaleX: Double, scaleY: Double) -> Placement {
        Placement(x: (canvas.width - size.width * scaleX) / 2, y: (canvas.height - size.height * scaleY) / 2,
                  scaleX: scaleX, scaleY: scaleY)
    }

    // MARK: Snapping

    /// The distance to the nearest line.
    private static func offset(from edges: [CGFloat], to lines: [CGFloat], within distance: CGFloat) -> CGFloat? {
        var best: CGFloat?
        for edge in edges {
            for line in lines where abs(line - edge) <= min(distance, abs(best ?? .infinity)) { best = line - edge }
        }
        return best
    }
}
