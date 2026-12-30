import CoreGraphics
import Testing
@testable import MinamoCore

struct PlacementEditingTests {
    private let frame = CGRect(x: 100, y: 100, width: 400, height: 200)
    private let lines = SnapLines(canvas: PlacementEditing.canvas, others: [CGRect(x: 1000, y: 500, width: 100, height: 100)])

    @Test func 移動は端と中央に吸着する() {
        func move(_ dx: CGFloat, _ dy: CGFloat, snap: SnapLines?) -> CGPoint {
            PlacementEditing.move(frame, by: CGSize(width: dx, height: dy), snap: snap, distance: 10).origin
        }
        #expect(move(-95, -93, snap: lines) == .zero)
        #expect(move(-95, -93, snap: nil) == CGPoint(x: 5, y: 7))
        // 画面の中央（中心が 960, 540）
        #expect(move(655, 343, snap: lines) == CGPoint(x: 760, y: 440))
        // ほかのソースの左端に、自分の右端
        #expect(move(504, 0, snap: lines).x == 600)
        #expect(move(-70, 0, snap: lines).x == 30)
    }

    @Test(arguments: ResizeHandle.allCases)
    func 反対側は動かない(handle: ResizeHandle) {
        for keepsAspect in [true, false] {
            let resized = PlacementEditing.resize(
                frame, handle: handle, by: CGSize(width: 37, height: -21), keepsAspect: keepsAspect, snap: nil, distance: 0)
            if handle.horizontal >= 0 { #expect(resized.minX == frame.minX) } else { #expect(resized.maxX == frame.maxX) }
            if handle.vertical >= 0 { #expect(resized.minY == frame.minY) } else { #expect(resized.maxY == frame.maxY) }
        }
    }

    @Test func 角は比率を保ちShiftで解除できる() {
        let delta = CGSize(width: 200, height: 10)
        let kept = PlacementEditing.resize(frame, handle: .bottomRight, by: delta, keepsAspect: true, snap: nil, distance: 0)
        #expect(kept.size == CGSize(width: 600, height: 300))
        let free = PlacementEditing.resize(frame, handle: .bottomRight, by: delta, keepsAspect: false, snap: nil, distance: 0)
        #expect(free.size == CGSize(width: 600, height: 210))
    }

    @Test func 拡大縮小も吸着し比率は崩れない() {
        let edge = PlacementEditing.resize(
            frame, handle: .right, by: CGSize(width: 455, height: 0), keepsAspect: true, snap: lines, distance: 10)
        #expect(edge.maxX == 960)
        let corner = PlacementEditing.resize(
            frame, handle: .bottomRight, by: CGSize(width: 455, height: 0), keepsAspect: true, snap: lines, distance: 10)
        #expect(abs(corner.maxX - 960) < 0.001)
        #expect(abs(corner.width / corner.height - 2) < 0.001)
    }

    @Test func 裏返るほど縮めても小さく残る() {
        for keepsAspect in [true, false] {
            let resized = PlacementEditing.resize(
                frame, handle: .topLeft, by: CGSize(width: 900, height: 900), keepsAspect: keepsAspect, snap: nil, distance: 0)
            #expect(resized.width >= 8 && resized.height >= 8)
            #expect(resized.maxX == frame.maxX && resized.maxY == frame.maxY)
        }
    }

    @Test func 画面に合わせると中央に収まる() {
        let size = CGSize(width: 1000, height: 1000)
        #expect(PlacementEditing.fit(size).frame(for: size) == CGRect(x: 420, y: 0, width: 1080, height: 1080))
        #expect(PlacementEditing.center(Placement(x: 5, y: 5), size: size) == Placement(x: 460, y: 40))
    }

    @Test func 枠と配置を行き来しても変わらない() {
        let placement = Placement(x: 10, y: 20, scaleX: 0.5, scaleY: 2)
        let size = CGSize(width: 640, height: 480)
        #expect(Placement(frame: placement.frame(for: size), size: size) == placement)
    }
}
