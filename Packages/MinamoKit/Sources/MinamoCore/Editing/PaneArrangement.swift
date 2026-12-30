import CoreGraphics

/// 編集画面での、プレビューとノードの並べ方。
public enum PaneArrangement: String, CaseIterable, Sendable {
    case previewTop, previewBottom, previewLeft, previewRight, previewOnly, nodesOnly

    public enum Axis: String, CaseIterable, Sendable { case horizontal, vertical }

    /// 並べる向き。片方だけを出すときは nil
    public var axis: Axis? {
        switch self {
        case .previewTop, .previewBottom: .vertical
        case .previewLeft, .previewRight: .horizontal
        case .previewOnly, .nodesOnly: nil
        }
    }

    private var isPreviewFirst: Bool { self == .previewTop || self == .previewLeft }

    /// それぞれを置く場所。出さないものは nil
    public struct Panes: Equatable, Sendable {
        public var preview: CGRect?
        public var nodes: CGRect?
        /// 境界の線
        public var divider: CGRect?
    }

    public static let dividerWidth: CGFloat = 1

    /// これより小さくすると、操作しにくくなる大きさ
    private static func minimum(_ axis: Axis) -> (preview: CGFloat, nodes: CGFloat) {
        axis == .vertical ? (200, 200) : (320, 400)
    }

    /// - Parameter fraction: プレビューが占める割合。どちらも小さくなりすぎないように収める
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

    /// 境界を `offset` だけ右下へ動かしたときの、プレビューの割合。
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
        // 両方の最小の大きさが入らないほど狭いときは、その比で分ける
        guard length > minimum.preview + minimum.nodes else { return minimum.preview / (minimum.preview + minimum.nodes) }
        return min(max(fraction, minimum.preview / length), 1 - minimum.nodes / length)
    }
}
