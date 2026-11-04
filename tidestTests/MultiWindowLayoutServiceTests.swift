import ApplicationServices
import CoreGraphics
import XCTest
@testable import tidest

final class MultiWindowLayoutServiceTests: XCTestCase {
    @MainActor
    func testBatchRaisesEachWindowOnceThenFocusesOnlyTheLastWindow() async {
        let choices = (0..<3).map { _ in verificationOutcome().choice }
        var events: [String] = []
        await MultiWindowLayoutService.performReveal(choices, isAvailable: { _ in true }, raise: { choice in
            events.append("raise:\(choice.id)")
            return true
        }, activate: { choice in events.append("focus:\(choice.id)") })
        XCTAssertEqual(events, choices.map { "raise:\($0.id)" } + ["focus:\(choices[2].id)"])
    }

    @MainActor
    func testBatchContinuesAfterUnavailableWindowAndFailedRaise() async {
        let choices = (0..<4).map { _ in verificationOutcome().choice }
        var raised: [UUID] = []
        var focused: [UUID] = []
        await MultiWindowLayoutService.performReveal(choices, isAvailable: { $0.id != choices[1].id }, raise: { choice in
            raised.append(choice.id)
            return choice.id != choices[2].id
        }, activate: { focused.append($0.id) })
        XCTAssertEqual(raised, [choices[0].id, choices[2].id, choices[3].id])
        XCTAssertEqual(focused, [choices[3].id])
    }

    @MainActor
    func testBatchDoesNotFocusAWindowThatClosesAfterBeingRaised() async {
        let choice = verificationOutcome().choice
        var raised = false
        var focused = false
        await MultiWindowLayoutService.performReveal([choice], isAvailable: { _ in !raised }, raise: { _ in
            raised = true
            return true
        }, activate: { _ in focused = true })
        XCTAssertTrue(raised)
        XCTAssertFalse(focused)
    }

    @MainActor
    func testCancelledBatchDoesNotRaiseOrActivateWindows() async {
        let choice = verificationOutcome().choice
        var events = 0
        let task = Task {
            await MultiWindowLayoutService.performReveal([choice], isAvailable: { _ in true },
                raise: { _ in events += 1; return true }, activate: { _ in events += 1 })
        }
        task.cancel()
        await task.value
        XCTAssertEqual(events, 0)
    }

    func testMovePrecedesResizeWhenGrowingAtTheOldScreenEdge() {
        let requested = CGRect(x: 0, y: 24, width: 1200, height: 800)
        var frame = CGRect(x: 600, y: 24, width: 600, height: 800)
        var writes: [String] = []
        let written = MultiWindowLayoutService.writePlacement(in: requested,
            isSettable: { _ in true }, setSize: { size in
                writes.append("size")
                // Model resizing being capped by the room to the right.
                frame.size = CGSize(width: min(size.width, 1200 - frame.minX), height: size.height)
                return .success
            }, setPosition: { point in
                writes.append("position")
                frame.origin = point
                return .success
            })
        XCTAssertTrue(written)
        XCTAssertEqual(writes, ["position", "size"])
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: frame), .exact)
    }

    func testUnifiedCheckDoesNotRetryOrReanchorAnIncorrectFrame() {
        let requested = CGRect(x: 432, y: 33, width: 432, height: 1084)
        var frame = CGRect(x: 900, y: 60, width: 800, height: 600)
        var writes = 0
        let written = MultiWindowLayoutService.writePlacement(in: requested,
            isSettable: { _ in true }, setSize: { size in
                writes += 1
                frame.size = CGSize(width: 442, height: size.height)
                // An app can also change the origin while resizing.
                frame.origin.x += 10
                return .success
            }, setPosition: { point in writes += 1; frame.origin = point; return .success })
        XCTAssertTrue(written, "The write result must not claim the frame matches")
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: frame), .constrained)
        XCTAssertEqual(writes, 2)
        XCTAssertEqual(frame, CGRect(x: 442, y: 33, width: 442, height: 1084))
    }

    func testUnifiedCheckSeparatesExactMismatchAndUnreadableFrames() {
        let requested = CGRect(x: 432, y: 33, width: 432, height: 1084)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested,
            actual: requested.offsetBy(dx: 2, dy: -2)), .exact)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested,
            actual: CGRect(x: 432, y: 33, width: 435, height: 1084)), .constrained)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested,
            actual: requested.offsetBy(dx: 3, dy: 0)), .constrained)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: nil), .unavailable)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: .zero), .unavailable)
        XCTAssertTrue(LayoutWindowOutcome.Status.constrained.wasApplied)
        XCTAssertFalse(LayoutWindowOutcome.Status.constrained.isSuccess)
    }

    func testVerificationIsQuietWhenAlignedAndOnlyWindowsBehindItOverlap() {
        let outcome = verificationOutcome()
        let findings = MultiWindowLayoutService.verificationFindings(for: outcome, actual: outcome.requested,
            stack: [screenWindow(1, order: 0), screenWindow(2, order: 1)], ownProcessID: 999)
        XCTAssertTrue(findings.reasons.isEmpty)
        XCTAssertTrue(findings.occluders.isEmpty)
    }

    func testVerificationDetectsWrongPositionAndWrongSize() {
        let outcome = verificationOutcome()
        for frame in [outcome.requested.offsetBy(dx: 20, dy: 0),
                      CGRect(x: 0, y: 24, width: 800, height: 800)] {
            let findings = MultiWindowLayoutService.verificationFindings(for: outcome, actual: frame,
                stack: [screenWindow(1, order: 0)], ownProcessID: 999)
            XCTAssertEqual(findings.reasons, ["frameMismatch"])
        }
    }

    func testVerificationDetectsCoveredChromeEvenWhenItsFrameIsCorrect() {
        let outcome = verificationOutcome()
        let findings = MultiWindowLayoutService.verificationFindings(for: outcome, actual: outcome.requested,
            stack: [screenWindow(2, pid: 88, order: 0), screenWindow(1, order: 1)], ownProcessID: 999)
        XCTAssertEqual(findings.reasons, ["windowAheadOverlaps"])
        XCTAssertEqual(findings.occluders.map(\.id), [2])
        XCTAssertEqual(findings.occluders.map(\.processID), [88])
        // Another window from the same app can also cover the selected one.
        let sameApp = MultiWindowLayoutService.verificationFindings(for: outcome, actual: outcome.requested,
            stack: [screenWindow(2, order: 0), screenWindow(1, order: 1)], ownProcessID: 999)
        XCTAssertEqual(sameApp.reasons, ["windowAheadOverlaps"])
    }

    func testVerificationIgnoresOurOverlaysSystemPanelsAndSharedEdges() {
        let outcome = verificationOutcome()
        let neighbor = CGRect(x: 399, y: 24, width: 400, height: 800)
        let findings = MultiWindowLayoutService.verificationFindings(for: outcome,
            actual: outcome.requested.offsetBy(dx: 1, dy: -1),
            stack: [screenWindow(2, pid: 999, order: 0), screenWindow(3, order: 1, layer: 100),
                    screenWindow(4, order: 2, frame: neighbor), screenWindow(1, order: 3)], ownProcessID: 999)
        XCTAssertTrue(findings.reasons.isEmpty)
        XCTAssertTrue(findings.occluders.isEmpty)
    }

    func testVerificationSeparatesUnreadableObservationFromOffscreenWindow() {
        let outcome = verificationOutcome()
        let unreadable = MultiWindowLayoutService.verificationFindings(for: outcome, actual: nil,
            stack: nil, ownProcessID: 999)
        XCTAssertEqual(unreadable.reasons, ["frameUnavailable", "windowListUnavailable"])
        let offscreen = MultiWindowLayoutService.verificationFindings(for: outcome, actual: outcome.requested,
            stack: [], ownProcessID: 999)
        XCTAssertEqual(offscreen.reasons, ["notOnScreen"])
    }

    func testVerificationDoesNotMatchAReusedWindowNumberFromAnotherProcess() {
        let outcome = verificationOutcome()
        let findings = MultiWindowLayoutService.verificationFindings(for: outcome, actual: nil,
            stack: [screenWindow(1, pid: 88, order: 0)], ownProcessID: 999)
        XCTAssertEqual(findings.reasons, ["frameUnavailable", "notOnScreen"])
    }

    func testVerificationIncludesFailedPlacementEvenIfTheFrameHappensToMatch() {
        let outcome = verificationOutcome(status: .unavailable)
        let findings = MultiWindowLayoutService.verificationFindings(for: outcome, actual: outcome.requested,
            stack: [screenWindow(1, order: 0)], ownProcessID: 999)
        XCTAssertEqual(findings.reasons, ["placementFailed"])
    }

    private func verificationOutcome(status: LayoutWindowOutcome.Status = .placed) -> LayoutWindowOutcome {
        let frame = CGRect(x: 0, y: 24, width: 400, height: 800)
        let window = WindowItem(element: AXUIElementCreateApplication(42), processID: 42,
            applicationName: "Chrome", icon: nil, title: "", frame: frame,
            minimized: false, captureID: 1, stackOrder: 0)
        return LayoutWindowOutcome(choice: LayoutWindowChoice(window: window, processLaunchDate: nil),
            requested: frame, actual: frame, status: status)
    }

    private func screenWindow(_ id: UInt32, pid: Int32 = 42, order: Int, layer: Int = 0,
        frame: CGRect = CGRect(x: 0, y: 24, width: 400, height: 800)) -> WindowLayoutService.ScreenWindow {
        WindowLayoutService.ScreenWindow(id: id, processID: pid, frame: frame, layer: layer, order: order)
    }

    func testNonResizableWindowIsSkippedWithoutMovingOrResizing() async {
        var writes = 0
        let written = MultiWindowLayoutService.writePlacement(
            in: CGRect(x: 0, y: 24, width: 400, height: 800),
            isSettable: { $0 != kAXSizeAttribute },
            setSize: { _ in writes += 1; return .success },
            setPosition: { _ in writes += 1; return .success })

        XCTAssertFalse(written)
        XCTAssertEqual(writes, 0)
    }

    func testSizeLimitDiscoveredAfterResizingKeepsClosestTargetPositionAndSize() async {
        let original = CGRect(x: 500, y: 60, width: 800, height: 600)
        var frame = original
        let requested = CGRect(x: 0, y: 24, width: 400, height: 800)
        let written = MultiWindowLayoutService.writePlacement(
            in: requested, isSettable: { _ in true },
            setSize: {
                frame.size = CGSize(width: max(760, $0.width), height: max(560, $0.height))
                return .success
            },
            setPosition: { frame.origin = $0; return .success })

        XCTAssertTrue(written)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: frame), .constrained)
        XCTAssertEqual(frame, CGRect(x: 0, y: 24, width: 760, height: 800))
    }

    func testOperableWindowStillReachesItsRequestedRegion() async {
        let original = CGRect(x: 500, y: 60, width: 800, height: 600)
        let requested = CGRect(x: 0, y: 24, width: 400, height: 800)
        var frame = original
        let written = MultiWindowLayoutService.writePlacement(in: requested,
            isSettable: { _ in true },
            setSize: { frame.size = $0; return .success },
            setPosition: { frame.origin = $0; return .success })

        XCTAssertTrue(written)
        XCTAssertEqual(MultiWindowLayoutService.placementResult(in: requested, actual: frame), .exact)
        XCTAssertEqual(frame, requested)
    }

    func testUnavailablePermissionDoesNotAttemptWindowWrites() async {
        var writes = 0
        let written = MultiWindowLayoutService.writePlacement(
            in: CGRect(x: 0, y: 24, width: 400, height: 800),
            isSettable: { _ in nil },
            setSize: { _ in writes += 1; return .apiDisabled },
            setPosition: { _ in writes += 1; return .apiDisabled })

        XCTAssertFalse(written)
        XCTAssertEqual(writes, 0)
    }

    func testFailedMoveDoesNotResizeAndFailedResizeIsNotRetried() {
        let requested = CGRect(x: 432, y: 33, width: 432, height: 1084)
        var writes: [String] = []
        let moveFailed = MultiWindowLayoutService.writePlacement(in: requested,
            isSettable: { _ in true }, setSize: { _ in writes.append("size"); return .success },
            setPosition: { _ in writes.append("position"); return .cannotComplete })
        XCTAssertFalse(moveFailed)
        XCTAssertEqual(writes, ["position"])
        writes = []
        let resizeFailed = MultiWindowLayoutService.writePlacement(in: requested,
            isSettable: { _ in true }, setSize: { _ in writes.append("size"); return .cannotComplete },
            setPosition: { _ in writes.append("position"); return .success })
        XCTAssertFalse(resizeFailed)
        XCTAssertEqual(writes, ["position", "size"])
    }

    func testCancellationBetweenMoveAndResizeStopsFurtherWrites() async {
        let task = Task {
            var writes: [String] = []
            let written = MultiWindowLayoutService.writePlacement(
                in: CGRect(x: 0, y: 24, width: 400, height: 800), isSettable: { _ in true },
                setSize: { _ in writes.append("size"); return .success },
                setPosition: { _ in
                    writes.append("position")
                    withUnsafeCurrentTask { $0?.cancel() }
                    return .success
                })
            return (written, writes)
        }
        let result = await task.value
        XCTAssertFalse(result.0)
        XCTAssertEqual(result.1, ["position"])
    }
}
