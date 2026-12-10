import AppKit
import Carbon
import XCTest
@testable import tidest

@MainActor
final class SwitcherPlacementTests: XCTestCase {
    func testEveryDirectionPlacesTargetAndSourceOnOppositeHalves() throws {
        let area = CGRect(x: -1280, y: 37, width: 1280, height: 800)
        XCTAssertNil(SwitcherPlacement.original.frames(in: area))
        for (direction, source, target) in [(SwitcherPlacement.left, QuickLayout.right, QuickLayout.left),
                                            (.right, .left, .right), (.top, .bottom, .top), (.bottom, .top, .bottom)] {
            let pair = try XCTUnwrap(direction.frames(in: area))
            XCTAssertEqual(pair.selected, target.frame(in: area))
            XCTAssertEqual(pair.source, source.frame(in: area))
            XCTAssertEqual(pair.selected.union(pair.source), area)
        }
    }

    func testDisplayComesFromLargestPartOfOriginalWindowInAccessibilityCoordinates() {
        let displays = [CGRect(x: 0, y: 0, width: 1200, height: 800),
                        CGRect(x: -100, y: 800, width: 1200, height: 800)].enumerated().map { i, frame in
            LayoutDisplay(id: UInt32(i + 1), name: "", frame: frame, visibleFrame: frame, scale: 1, primaryTop: 800)
        }
        XCTAssertEqual(SwitcherPlacement.display(for: CGRect(x: 100, y: -240, width: 400, height: 300), in: displays)?.id, 2)
        XCTAssertNil(SwitcherPlacement.display(for: CGRect(x: 2000, y: 0, width: 40, height: 60), in: displays))
    }

    func testReleaseCommitsSecondWindowOrChosenSplitAndRefreshedIdentity() {
        let model = SwitcherController()
        defer { model.stop() }
        model.showPreview(count: 3)
        let ids = model.windows.map(\.id)
        model.commit()
        XCTAssertEqual(model.lastPreviewCommit?.target, ids[1])
        XCTAssertEqual(model.lastPreviewCommit?.placement, .original)
        model.showPreview(count: 3)
        let pair = model.windows
        model.move(1)
        model.pressPlacementArrow(.right)
        model.replaceWindowSnapshot(Array(pair.reversed()))
        XCTAssertNil(model.lastPreviewCommit)
        XCTAssertEqual(model.placement, .right)
        model.commit()
        XCTAssertEqual(model.lastPreviewCommit?.source, pair[0].id)
        XCTAssertEqual(model.lastPreviewCommit?.target, pair[2].id)
        XCTAssertEqual(model.lastPreviewCommit?.placement, .right)
    }

    func testOppositeArrowReturnsToCenterBeforeCrossingToTheOtherHalf() {
        let model = SwitcherController()
        defer { model.stop() }
        model.showPreview(count: 2)
        for (first, opposite) in [(SwitcherPlacement.right, SwitcherPlacement.left), (.left, .right),
                                  (.top, .bottom), (.bottom, .top)] {
            model.choosePlacement(.original)
            model.pressPlacementArrow(first)
            XCTAssertEqual(model.placement, first)
            model.pressPlacementArrow(opposite)
            XCTAssertEqual(model.placement, .original)
            model.pressPlacementArrow(opposite)
            XCTAssertEqual(model.placement, opposite)
        }
        model.choosePlacement(.right)
        model.pressPlacementArrow(.top)
        XCTAssertEqual(model.placement, .top)
        model.choosePlacement(.bottom) // A mouse click selects its destination directly.
        XCTAssertEqual(model.placement, .bottom)
        model.pressPlacementArrow(.top)
        model.commit()
        XCTAssertEqual(model.lastPreviewCommit?.placement, .original)
    }

    func testDirectionToggleRetargetPlainClickEscapeAndSingleWindow() {
        let model = SwitcherController()
        defer { model.stop() }
        model.showPreview(count: 3)
        model.pressPlacementArrow(.top)
        model.pressPlacementArrow(.top)
        XCTAssertEqual(model.placement, .original)
        model.pressPlacementArrow(.bottom)
        model.move(1)
        XCTAssertEqual(model.placement, .original)
        model.choosePlacement(.left)
        let chosen = model.windows[1].id
        model.chooseWindow(chosen)
        XCTAssertEqual(model.lastPreviewCommit?.target, chosen)
        XCTAssertEqual(model.lastPreviewCommit?.placement, .original)
        model.showPreview(count: 2)
        model.choosePlacement(.left)
        model.dismiss()
        XCTAssertNil(model.lastPreviewCommit)
        model.showPreview(count: 1)
        model.choosePlacement(.right)
        XCTAssertFalse(model.canChoosePlacement)
        XCTAssertEqual(model.placement, .original)
    }
}
