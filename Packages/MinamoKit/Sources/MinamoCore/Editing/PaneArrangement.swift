import CoreGraphics

/// How the preview and the nodes are laid out in the editor window.
public enum PaneArrangement: String, CaseIterable, Sendable {
    case previewTop, previewBottom, previewLeft, previewRight, previewOnly, nodesOnly

    public enum Axis: String, CaseIterable, Sendable { case horizontal, vertical }

    /// The direction they are laid out in. nil when only one is shown
    public var axis: Axis? {
        switch self {
        case .previewTop, .previewBottom: .vertical
        case .previewLeft, .previewRight: .horizontal
        case .previewOnly, .nodesOnly: nil
        }
    }

    private var isPreviewFirst: Bool { self == .previewTop || self == .previewLeft }

    /// Where each one goes. nil if it is hidden
    public struct Panes: Equatable, Sendable {
        public var preview: CGRect?
        public var nodes: CGRect?
        /// The divider line
        public var divider: CGRect?
    }

    public static let dividerWidth: CGFloat = 1

    /// Anything smaller than this gets hard to use
    private static func minimum(_ axis: Axis) -> (preview: CGFloat, nodes: CGFloat) {
        axis == .vertical ? (200, 200) : (320, 400)
    }

    /// - Parameter fraction: The preview's share. Clamped so that neither side gets too small
    public func panes(in size: CGSize, fraction: Double) -> Panes {
        let bounds = CGRect(origin: .zero, size: size)
        guard let axis else {
            return self == .previewOnly ? Panes(preview: bounds) : Panes(nodes: bounds)
        }
        let length = Self.available(size, axis)
        let preview = (length * Self.clamp(fraction, length, axis)).rounded()
        let first = isPreviewFirst ? preview : length - preview
        func pane(_ start: CGFloat, _ length: CGFloat) -> CGRect {
            axis == .vertical ? CGRect(x: 0, y: start, width: size.width, height: length)
                : CGRect(x: start, y: 0, width: length, height: size.height)
        }
        let head = pane(0, first), tail = pane(first + Self.dividerWidth, length - first)
        return Panes(preview: isPreviewFirst ? head : tail, nodes: isPreviewFirst ? tail : head, divider: pane(first, Self.dividerWidth))
    }

    /// The preview's share after moving the divider by `offset` toward the bottom right.
    public func fraction(dragging fraction: Double, by offset: CGSize, in size: CGSize) -> Double {
        guard let axis else { return fraction }
        let length = Self.available(size, axis)
        guard length > 0 else { return fraction }
        let delta = (axis == .vertical ? offset.height : offset.width) / length
        return Self.clamp(Self.clamp(fraction, length, axis) + (isPreviewFirst ? delta : -delta), length, axis)
    }

    private static func available(_ size: CGSize, _ axis: Axis) -> CGFloat {
        max((axis == .vertical ? size.height : size.width) - dividerWidth, 0)
    }

    private static func clamp(_ fraction: Double, _ length: CGFloat, _ axis: Axis) -> Double {
        let minimum = minimum(axis)
        // When there isn't room for both minimum sizes, split in proportion to them
        guard length > minimum.preview + minimum.nodes else { return minimum.preview / (minimum.preview + minimum.nodes) }
        return min(max(fraction, minimum.preview / length), 1 - minimum.nodes / length)
    }
}
