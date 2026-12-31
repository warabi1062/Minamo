import CoreGraphics
import Testing
@testable import MinamoCore

struct PaneArrangementTests {
    private let size = CGSize(width: 1201, height: 801)

    @Test func previewGoesToTheChosenSideWithoutGaps() {
        #expect(PaneArrangement.previewTop.panes(in: size, fraction: 0.5) == .init(
            preview: CGRect(x: 0, y: 0, width: 1201, height: 400), nodes: CGRect(x: 0, y: 401, width: 1201, height: 400),
            divider: CGRect(x: 0, y: 400, width: 1201, height: 1)))
        #expect(PaneArrangement.previewBottom.panes(in: size, fraction: 0.25) == .init(
            preview: CGRect(x: 0, y: 601, width: 1201, height: 200), nodes: CGRect(x: 0, y: 0, width: 1201, height: 600),
            divider: CGRect(x: 0, y: 600, width: 1201, height: 1)))
        #expect(PaneArrangement.previewLeft.panes(in: size, fraction: 0.5).preview == CGRect(x: 0, y: 0, width: 600, height: 801))
        #expect(PaneArrangement.previewRight.panes(in: size, fraction: 0.4).preview == CGRect(x: 721, y: 0, width: 480, height: 801))
    }

    @Test func singlePaneFillsEverything() {
        let bounds = CGRect(origin: .zero, size: size)
        #expect(PaneArrangement.previewOnly.panes(in: size, fraction: 0.5) == .init(preview: bounds))
        #expect(PaneArrangement.nodesOnly.panes(in: size, fraction: 0.5) == .init(nodes: bounds))
    }

    @Test(arguments: PaneArrangement.allCases.filter { $0.axis != nil })
    func neitherPaneGetsTooSmall(arrangement: PaneArrangement) throws {
        for fraction in [-1.0, 0, 1, 2] {
            for size in [size, CGSize(width: 900, height: 600), CGSize(width: 300, height: 100), .zero] {
                let panes = arrangement.panes(in: size, fraction: fraction)
                let preview = try #require(panes.preview), nodes = try #require(panes.nodes)
                let lengths = arrangement.axis == .vertical ? [preview.height, nodes.height] : [preview.width, nodes.width]
                #expect(lengths.allSatisfy { $0 >= (size.width >= 900 ? 200 : 0) })
            }
        }
    }

    @Test func dividerFollowsTheDrag() {
        let move = CGSize(width: 120, height: 80)
        #expect(abs(PaneArrangement.previewTop.fraction(dragging: 0.5, by: move, in: size) - 0.6) < 0.0001)
        #expect(abs(PaneArrangement.previewBottom.fraction(dragging: 0.5, by: move, in: size) - 0.4) < 0.0001)
        #expect(abs(PaneArrangement.previewLeft.fraction(dragging: 0.5, by: move, in: size) - 0.6) < 0.0001)
        #expect(abs(PaneArrangement.previewRight.fraction(dragging: 0.5, by: move, in: size) - 0.4) < 0.0001)
        #expect(PaneArrangement.nodesOnly.fraction(dragging: 0.5, by: move, in: size) == 0.5)
    }
}
