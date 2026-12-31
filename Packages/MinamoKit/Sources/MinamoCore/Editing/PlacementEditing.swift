import CoreGraphics
import Foundation

/// プレビュー上での移動・拡大縮小・吸着の計算。座標はすべて 1920×1080、左上原点。実際に出す大きさには、描いた後で合わせる。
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
    /// 切り抜いても、元の映像のこれだけの画素は残す
    static let minimumPixels = 2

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
    ///
    /// 辺をつかんで比率を保つときは、OBS と同じく、もう片方の向きは左上を動かさずに変える。
    /// - Parameter aspect: 保つ縦横比（幅 ÷ 高さ）。今の比率が違えば、これに揃える。nil なら縦横を別々に変える
    public static func resize(
        _ frame: CGRect, handle: ResizeHandle, by delta: CGSize, aspect: CGFloat?,
        snap: SnapLines?, distance: CGFloat
    ) -> CGRect {
        let h = CGFloat(handle.horizontal), v = CGFloat(handle.vertical)
        var width = frame.width + delta.width * h
        var height = frame.height + delta.height * v
        let anchorX = h < 0 ? frame.maxX : frame.minX
        let anchorY = v < 0 ? frame.maxY : frame.minY
        /// つかんだ辺が吸着するまでの、幅と高さの変化
        func snapX(_ width: CGFloat) -> CGFloat? {
            h == 0 ? nil : snap.flatMap { offset(from: [anchorX + h * width], to: $0.x, within: distance) }.map { $0 * h }
        }
        func snapY(_ height: CGFloat) -> CGFloat? {
            v == 0 ? nil : snap.flatMap { offset(from: [anchorY + v * height], to: $0.y, within: distance) }.map { $0 * v }
        }

        if let aspect, aspect > 0 {
            // 角は大きく動かした方向に合わせる
            if handle.isCorner { height = max(width / aspect, height) } else if h != 0 { height = width / aspect }
            // 吸着は縦横どちらか近いほうだけに効かせ、比率を崩さない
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

    // MARK: 切り抜き

    /// つかんだ辺や角を動かして、切り抜く範囲を変える。残るところの、画面の上での位置と大きさは変わらない。
    /// - Parameters:
    ///   - size: 切り抜く前の、元の映像の大きさ
    ///   - delta: 動かした量。元の映像の端より外へは広がらない
    public static func crop(
        _ crop: Crop, placement: Placement, size: CGSize, handle: ResizeHandle, by delta: CGSize
    ) -> (crop: Crop, placement: Placement) {
        guard placement.scaleX > 0, placement.scaleY > 0 else { return (crop, placement) }
        let old = crop.clamped(to: size)
        var new = old
        /// 反対側の `opposite` を残して、`minimumPixels` は見えるようにする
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

    /// 切り抜きをやめる。見えていたところの位置と大きさは変わらない。
    public static func uncrop(_ crop: Crop, placement: Placement, size: CGSize) -> Placement {
        shifted(placement, from: crop.clamped(to: size), to: Crop())
    }

    private static func shifted(_ placement: Placement, from old: Crop, to new: Crop) -> Placement {
        var placement = placement
        placement.x += Double(new.left - old.left) * placement.scaleX
        placement.y += Double(new.top - old.top) * placement.scaleY
        return placement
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
