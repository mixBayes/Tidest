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

    func testTracingRecordsUnmatchedResizeWithoutChangingWindowOperations() async {
        let requested = CGRect(x: 432, y: 33, width: 432, height: 1084)
        func run(traced: Bool) async -> (WindowLayoutResult, [String], [String]) {
            var frame = CGRect(x: 900, y: 60, width: 800, height: 600)
            var operations: [String] = []
            var events: [String] = []
            let diagnose: ((String, CGRect?, String) -> Void)? = traced ? { event, actual, detail in
                events.append("\(event) \(detail) width=\(actual?.width ?? -1)")
            } : nil
            let result = await MultiWindowLayoutService.performPlacement(in: requested,
                readFrame: { operations.append("read"); return frame },
                isSettable: { operations.append("settable:\($0)"); return true },
                setSize: {
                    operations.append("size:\($0)")
                    frame.size = CGSize(width: 442, height: $0.height)
                    return .success
                },
                setPosition: { operations.append("position:\($0)"); frame.origin = $0; return .success },
                pause: { operations.append("pause"); return true }, diagnose: diagnose)
            return (result, operations, events)
        }
        let plain = await run(traced: false)
        let traced = await run(traced: true)
        XCTAssertEqual(plain.0, traced.0)
        XCTAssertEqual(plain.1, traced.1)
        XCTAssertEqual(traced.0, .constrained)
        XCTAssertTrue(traced.2.contains { $0.contains("wait.exhausted phase=resize.initial") && $0.contains("width=442.0") })
        XCTAssertTrue(traced.2.contains { $0.contains("wait.exhausted phase=resize.afterMove") })
        XCTAssertTrue(traced.2.contains { $0.contains("wait.poll phase=move.initial poll=1 matched=true") })
        XCTAssertTrue(traced.2.contains { $0.contains("layout.end result=constrained") })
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
        let original = CGRect(x: 100, y: 100, width: 800, height: 600)
        var writes = 0
        let result = await MultiWindowLayoutService.performPlacement(
            in: CGRect(x: 0, y: 24, width: 400, height: 800),
            readFrame: { original }, isSettable: { $0 != kAXSizeAttribute },
            setSize: { _ in writes += 1; return .success },
            setPosition: { _ in writes += 1; return .success }, pause: { true })

        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(writes, 0)
    }

    func testSizeLimitDiscoveredAfterResizingKeepsClosestTargetPositionAndSize() async {
        let original = CGRect(x: 500, y: 60, width: 800, height: 600)
        var frame = original
        let result = await MultiWindowLayoutService.performPlacement(
            in: CGRect(x: 0, y: 24, width: 400, height: 800),
            readFrame: { frame }, isSettable: { _ in true },
            setSize: {
                frame.size = CGSize(width: max(760, $0.width), height: max(560, $0.height))
                return .success
            },
            setPosition: { frame.origin = $0; return .success }, pause: { true })

        XCTAssertEqual(result, .constrained)
        XCTAssertEqual(frame, CGRect(x: 0, y: 24, width: 760, height: 800))
    }

    func testOperableWindowStillReachesItsRequestedRegion() async {
        let original = CGRect(x: 500, y: 60, width: 800, height: 600)
        let requested = CGRect(x: 0, y: 24, width: 400, height: 800)
        var frame = original
        let result = await MultiWindowLayoutService.performPlacement(in: requested,
            readFrame: { frame }, isSettable: { _ in true },
            setSize: { frame.size = $0; return .success },
            setPosition: { frame.origin = $0; return .success }, pause: { true })

        XCTAssertEqual(result, .exact)
        XCTAssertEqual(frame, requested)
    }

    func testUnavailablePermissionDoesNotAttemptWindowWrites() async {
        let original = CGRect(x: 100, y: 100, width: 800, height: 600)
        var writes = 0
        let result = await MultiWindowLayoutService.performPlacement(
            in: CGRect(x: 0, y: 24, width: 400, height: 800),
            readFrame: { original }, isSettable: { _ in nil },
            setSize: { _ in writes += 1; return .apiDisabled },
            setPosition: { _ in writes += 1; return .apiDisabled }, pause: { true })

        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(writes, 0)
    }
}
