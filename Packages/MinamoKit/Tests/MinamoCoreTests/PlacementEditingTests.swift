import Foundation
import Testing
@testable import MinamoCore

struct PlacementEditingTests {
    private let frame = CGRect(x: 100, y: 100, width: 400, height: 200)
    private let lines = SnapLines(canvas: PlacementEditing.canvas, others: [CGRect(x: 1000, y: 500, width: 100, height: 100)])

    @Test func movingSnapsToEdgesAndCenter() {
        func move(_ dx: CGFloat, _ dy: CGFloat, snap: SnapLines?) -> CGPoint {
            PlacementEditing.move(frame, by: CGSize(width: dx, height: dy), snap: snap, distance: 10).origin
        }
        #expect(move(-95, -93, snap: lines) == .zero)
        #expect(move(-95, -93, snap: nil) == CGPoint(x: 5, y: 7))
        // The center of the canvas (centered at 960, 540)
        #expect(move(655, 343, snap: lines) == CGPoint(x: 760, y: 440))
        // Its right edge to the left edge of another source
        #expect(move(504, 0, snap: lines).x == 600)
        #expect(move(-70, 0, snap: lines).x == 30)
    }

    @Test(arguments: ResizeHandle.allCases)
    func oppositeSideStaysInPlace(handle: ResizeHandle) {
        for aspect in [2, nil] as [CGFloat?] {
            let resized = PlacementEditing.resize(
                frame, handle: handle, by: CGSize(width: 37, height: -21), aspect: aspect, snap: nil, distance: 0)
            if handle.horizontal >= 0 { #expect(resized.minX == frame.minX) } else { #expect(resized.maxX == frame.maxX) }
            if handle.vertical >= 0 { #expect(resized.minY == frame.minY) } else { #expect(resized.maxY == frame.maxY) }
        }
    }

    @Test func cornersKeepTheRatioUnlessShiftIsHeld() {
        let delta = CGSize(width: 200, height: 10)
        let kept = PlacementEditing.resize(frame, handle: .bottomRight, by: delta, aspect: 2, snap: nil, distance: 0)
        #expect(kept.size == CGSize(width: 600, height: 300))
        let free = PlacementEditing.resize(frame, handle: .bottomRight, by: delta, aspect: nil, snap: nil, distance: 0)
        #expect(free.size == CGSize(width: 600, height: 210))
    }

    @Test func resizingSnapsAndKeepsTheRatio() {
        let edge = PlacementEditing.resize(
            frame, handle: .right, by: CGSize(width: 455, height: 0), aspect: 2, snap: lines, distance: 10)
        #expect(edge.maxX == 960 && edge.height == 430)
        let corner = PlacementEditing.resize(
            frame, handle: .bottomRight, by: CGSize(width: 455, height: 0), aspect: 2, snap: lines, distance: 10)
        #expect(abs(corner.maxX - 960) < 0.001)
        #expect(abs(corner.width / corner.height - 2) < 0.001)
    }

    @Test func edgesKeepTheRatioUnlessShiftIsHeld() {
        func resize(_ handle: ResizeHandle, _ dx: CGFloat, _ dy: CGFloat, aspect: CGFloat?) -> CGRect {
            PlacementEditing.resize(frame, handle: handle, by: CGSize(width: dx, height: dy), aspect: aspect, snap: nil, distance: 0)
        }
        #expect(resize(.right, 200, 50, aspect: 2) == CGRect(x: 100, y: 100, width: 600, height: 300))
        #expect(resize(.left, 200, 50, aspect: 2) == CGRect(x: 300, y: 100, width: 200, height: 100))
        #expect(resize(.bottom, 50, 100, aspect: 2) == CGRect(x: 100, y: 100, width: 600, height: 300))
        #expect(resize(.top, 50, 100, aspect: 2) == CGRect(x: 100, y: 200, width: 200, height: 100))
        #expect(resize(.right, 200, 50, aspect: nil) == CGRect(x: 100, y: 100, width: 600, height: 200))
        // A distorted one goes back to the original ratio
        #expect(resize(.right, 100, 0, aspect: 1).size == CGSize(width: 500, height: 500))
    }

    @Test func croppingKeepsTheRestInPlace() {
        let size = CGSize(width: 100, height: 50), placement = Placement(x: 10, y: 20, scaleX: 2, scaleY: 4)
        func crop(_ handle: ResizeHandle, _ dx: CGFloat, _ dy: CGFloat, from crop: Crop = Crop()) -> (crop: Crop, placement: Placement) {
            PlacementEditing.crop(crop, placement: placement, size: size, handle: handle, by: CGSize(width: dx, height: dy))
        }
        let corner = crop(.topLeft, 40, 40)
        #expect(corner.crop == Crop(left: 20, top: 10) && corner.placement == Placement(x: 50, y: 60, scaleX: 2, scaleY: 4))
        #expect(corner.placement.frame(for: corner.crop.size(of: size)) == CGRect(x: 50, y: 60, width: 160, height: 160))
        #expect(PlacementEditing.uncrop(corner.crop, placement: corner.placement, size: size) == placement)
        let right = crop(.right, -40, 99)
        #expect(right.crop == Crop(right: 20) && right.placement == placement)
        // Never extends beyond the original edges, and leaves a little even when cropped too far
        #expect(crop(.left, -500, 0, from: Crop(left: 5)).crop == Crop())
        #expect(crop(.left, 5000, 0, from: Crop(right: 30)).crop == Crop(left: 68, right: 30))
        #expect(crop(.bottom, 0, -5000).crop == Crop(bottom: 48))
    }

    @Test func cropLeavesSomethingWhenTheVideoShrinks() {
        #expect(Crop(left: 80, right: 80).size(of: CGSize(width: 100, height: 50)) == CGSize(width: 1, height: 50))
        #expect(Crop(left: 500, top: 500).size(of: CGSize(width: 100, height: 50)) == CGSize(width: 1, height: 1))
    }

    @Test func settingsWithoutCropKeepTheOldFormat() throws {
        var item = SceneItem(sourceID: UUID())
        #expect(!String(decoding: try JSONEncoder().encode(item), as: UTF8.self).contains("crop"))
        item.crop = Crop(left: 3)
        #expect(try JSONDecoder().decode(SceneItem.self, from: JSONEncoder().encode(item)) == item)
    }

    @Test func shrinkingPastZeroLeavesASmallSize() {
        for aspect in [2, nil] as [CGFloat?] {
            let resized = PlacementEditing.resize(
                frame, handle: .topLeft, by: CGSize(width: 900, height: 900), aspect: aspect, snap: nil, distance: 0)
            #expect(resized.width >= 8 && resized.height >= 8)
            #expect(resized.maxX == frame.maxX && resized.maxY == frame.maxY)
        }
    }

    @Test func fittingCentersOnTheCanvas() {
        let size = CGSize(width: 1000, height: 1000)
        #expect(PlacementEditing.fit(size).frame(for: size) == CGRect(x: 420, y: 0, width: 1080, height: 1080))
        #expect(PlacementEditing.center(Placement(x: 5, y: 5), size: size) == Placement(x: 460, y: 40))
    }

    @Test func convertingBetweenFrameAndPlacementIsLossless() {
        let placement = Placement(x: 10, y: 20, scaleX: 0.5, scaleY: 2)
        let size = CGSize(width: 640, height: 480)
        #expect(Placement(frame: placement.frame(for: size), size: size) == placement)
    }
}
