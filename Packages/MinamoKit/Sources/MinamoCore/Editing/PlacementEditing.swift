import CoreGraphics
import Foundation

/// プレビュー上での移動・拡大縮小・吸着の計算。座標はすべて出力（1920×1080、左上原点）。
public enum ResizeHandle: CaseIterable, Sendable {
    case topLeft, top, topRight, left, right, bottomLeft, bottom, bottomRight

    /// 動かす辺。-1 は左・上、1 は右・下、0 は動かさない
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

/// 吸着する縦線・横線。
public struct SnapLines: Equatable, Sendable {
    public var x: [CGFloat]
    public var y: [CGFloat]

    /// 画面と、ほかのソースの端と中央
    public init(canvas: CGSize, others: [CGRect]) {
        let frames = [CGRect(origin: .zero, size: canvas)] + others
        x = frames.flatMap { [$0.minX, $0.midX, $0.maxX] }
        y = frames.flatMap { [$0.minY, $0.midY, $0.maxY] }
    }
}

public enum PlacementEditing {
    public static let canvas = CGSize(width: 1920, height: 1080)
    /// これより小さくはできない
    public static let minimumLength: CGFloat = 8

    // MARK: 移動

    public static func move(_ frame: CGRect, by delta: CGSize, snap: SnapLines?, distance: CGFloat) -> CGRect {
        var moved = frame.offsetBy(dx: delta.width, dy: delta.height)
        guard let snap else { return moved }
        moved.origin.x += offset(from: [moved.minX, moved.midX, moved.maxX], to: snap.x, within: distance) ?? 0
        moved.origin.y += offset(from: [moved.minY, moved.midY, moved.maxY], to: snap.y, within: distance) ?? 0
        return moved
    }

    // MARK: 拡大縮小

    /// 反対側の辺や角を動かさずに、大きさを変える。
    public static func resize(
        _ frame: CGRect, handle: ResizeHandle, by delta: CGSize, keepsAspect: Bool,
        snap: SnapLines?, distance: CGFloat
    ) -> CGRect {
        let h = CGFloat(handle.horizontal), v = CGFloat(handle.vertical)
        var width = frame.width + delta.width * h
        var height = frame.height + delta.height * v
        let anchorX = h < 0 ? frame.maxX : frame.minX
        let anchorY = v < 0 ? frame.maxY : frame.minY

        let snapX = h == 0 ? nil : snap.flatMap { offset(from: [anchorX + h * width], to: $0.x, within: distance) }
        let snapY = v == 0 ? nil : snap.flatMap { offset(from: [anchorY + v * height], to: $0.y, within: distance) }

        if handle.isCorner, keepsAspect, frame.width > 0, frame.height > 0 {
            // 大きく動かした方向に合わせる。吸着も縦横どちらか近いほうだけに効かせ、比率を崩さない
            var scale = max(width / frame.width, height / frame.height)
            let snapScaleX = snap.flatMap { offset(from: [anchorX + h * frame.width * scale], to: $0.x, within: distance) }
                .map { (scale * frame.width + $0 * h, abs($0)) }.map { ($0.0 / frame.width, $0.1) }
            let snapScaleY = snap.flatMap { offset(from: [anchorY + v * frame.height * scale], to: $0.y, within: distance) }
                .map { (scale * frame.height + $0 * v, abs($0)) }.map { ($0.0 / frame.height, $0.1) }
            if let nearest = [snapScaleX, snapScaleY].compactMap({ $0 }).min(by: { $0.1 < $1.1 }) { scale = nearest.0 }
            scale = max(scale, minimumLength / min(frame.width, frame.height))
            width = frame.width * scale
            height = frame.height * scale
        } else {
            width = max(width + (snapX ?? 0) * h, h == 0 ? frame.width : minimumLength)
            height = max(height + (snapY ?? 0) * v, v == 0 ? frame.height : minimumLength)
        }
        return CGRect(x: h < 0 ? anchorX - width : anchorX, y: v < 0 ? anchorY - height : anchorY,
                      width: width, height: height)
    }

    // MARK: ワンタッチ配置

    /// 縦横比を保って、画面いっぱいに収める。
    public static func fit(_ size: CGSize) -> Placement {
        guard size.width > 0, size.height > 0 else { return Placement() }
        let scale = min(canvas.width / size.width, canvas.height / size.height)
        return centered(size, scaleX: scale, scaleY: scale)
    }

    /// 足したばかりの画像の配置。画面からはみ出す大きさなら、最初から画面に合わせる。
    public static func initial(forImageAt url: URL) -> Placement {
        guard let size = ImageProvider.loadedSize(of: url),
              size.width > canvas.width || size.height > canvas.height else { return Placement() }
        return fit(size)
    }

    /// 画像を `point` に落としたときの配置。はみ出す大きさなら、落とした場所によらず画面に合わせる。
    public static func initial(forImageAt url: URL, centeredAt point: CGPoint) -> Placement {
        var placement = initial(forImageAt: url)
        guard placement == Placement(), let size = ImageProvider.loadedSize(of: url) else { return placement }
        placement.x = (point.x - size.width / 2).rounded()
        placement.y = (point.y - size.height / 2).rounded()
        return placement
    }

    /// 大きさは変えずに中央へ。
    public static func center(_ placement: Placement, size: CGSize) -> Placement {
        centered(size, scaleX: placement.scaleX, scaleY: placement.scaleY)
    }

    private static func centered(_ size: CGSize, scaleX: Double, scaleY: Double) -> Placement {
        Placement(x: (canvas.width - size.width * scaleX) / 2, y: (canvas.height - size.height * scaleY) / 2,
                  scaleX: scaleX, scaleY: scaleY)
    }

    // MARK: 吸着

    /// いちばん近い線までのずれ。
    private static func offset(from edges: [CGFloat], to lines: [CGFloat], within distance: CGFloat) -> CGFloat? {
        var best: CGFloat?
        for edge in edges {
            for line in lines where abs(line - edge) <= min(distance, abs(best ?? .infinity)) { best = line - edge }
        }
        return best
    }
}
