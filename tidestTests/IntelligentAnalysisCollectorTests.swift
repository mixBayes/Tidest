import Foundation
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisCollectorTests: XCTestCase {
    private let editor = AnalysisApplication(bundleIdentifier: "test.editor", name: "Editor")
    private let browser = AnalysisApplication(bundleIdentifier: "test.browser", name: "Browser")
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    func testFirstSampleEstablishesBaselineWithoutInventingEarlierActivity() {
        var timeline = AnalysisObservationTimeline()
        let step = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        XCTAssertNil(step.interval)
        XCTAssertNil(step.transition)
    }

    func testActivationClosesDepartingApplicationAndCountsOneTransition() throws {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let step = timeline.advance(application: browser, state: .foreground, at: start.addingTimeInterval(10), uptime: 110)
        let interval = try XCTUnwrap(step.interval)
        XCTAssertEqual(interval.application, editor)
        XCTAssertEqual(interval.state, .foreground)
        XCTAssertEqual(interval.end.timeIntervalSince(interval.start), 10)
        XCTAssertEqual(step.transition?.from, editor)
        XCTAssertEqual(step.transition?.to, browser)
    }

    func testExcludedApplicationBreaksTransitionChainAndHasNoStoredIdentity() throws {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let excluded = timeline.advance(application: nil, state: .excluded, at: start.addingTimeInterval(10), uptime: 110)
        let resumed = timeline.advance(application: browser, state: .foreground, at: start.addingTimeInterval(20), uptime: 120)
        XCTAssertNil(excluded.transition)
        XCTAssertNil(resumed.transition)
        let excludedInterval = try XCTUnwrap(resumed.interval)
        XCTAssertEqual(excludedInterval.state, .excluded)
        XCTAssertNil(excludedInterval.application)
    }

    func testIdleRetainsApplicationInsteadOfEquatingNoInputWithNoWork() throws {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .idle, at: start, uptime: 100)
        let step = timeline.advance(application: editor, state: .idle, at: start.addingTimeInterval(15), uptime: 115)
        XCTAssertEqual(try XCTUnwrap(step.interval).application, editor)
        XCTAssertEqual(step.interval?.state, .idle)
        XCTAssertNil(step.transition)
    }

    func testLongForegroundSchedulingGapIsUnavailableAndDoesNotCountSwitch() throws {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let gap = timeline.advance(application: browser, state: .foreground, at: start.addingTimeInterval(120), uptime: 220)
        XCTAssertEqual(try XCTUnwrap(gap.interval).state, .unavailable)
        XCTAssertNil(gap.interval?.application)
        XCTAssertNil(gap.transition)
        let resumed = timeline.advance(application: browser, state: .foreground, at: start.addingTimeInterval(135), uptime: 235)
        XCTAssertEqual(resumed.interval?.application, browser)
        XCTAssertEqual(resumed.interval?.state, .foreground)
    }

    func testKnownLockAndSleepRemainDistinctAndNeverRetainForegroundApplication() throws {
        for state in [AnalysisObservationState.locked, .sleeping] {
            var timeline = AnalysisObservationTimeline()
            _ = timeline.advance(application: nil, state: state, at: start, uptime: 100)
            let resumed = timeline.advance(application: editor, state: .foreground,
                                           at: start.addingTimeInterval(3_600), uptime: 3_700)
            XCTAssertEqual(try XCTUnwrap(resumed.interval).state, state)
            XCTAssertNil(resumed.interval?.application)
            XCTAssertNil(resumed.transition)
        }
    }

    func testWallClockJumpDoesNotProduceInventedForegroundOrUnavailableDuration() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let jump = timeline.advance(application: browser, state: .foreground,
                                    at: start.addingTimeInterval(3_615), uptime: 115)
        XCTAssertNil(jump.interval)
        XCTAssertNil(jump.transition)
        let next = timeline.advance(application: browser, state: .foreground,
                                    at: start.addingTimeInterval(3_630), uptime: 130)
        XCTAssertEqual(next.interval?.application, browser)
        XCTAssertEqual(next.interval?.end.timeIntervalSince(next.interval!.start), 15)
    }

    func testMonthsLongWallClockJumpCreatesNoFictionalBuckets() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let jump = timeline.advance(application: editor, state: .foreground,
                                    at: start.addingTimeInterval(120 * 86_400), uptime: 115)
        XCTAssertNil(jump.interval)
        XCTAssertNil(jump.transition)
    }

    func testBackwardClockHasNoNegativeDurationAndNextSampleHasFreshBaseline() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let jump = timeline.advance(application: editor, state: .foreground,
                                    at: start.addingTimeInterval(-100), uptime: 115)
        XCTAssertNil(jump.interval)
        let next = timeline.advance(application: editor, state: .foreground,
                                    at: start.addingTimeInterval(-85), uptime: 130)
        XCTAssertEqual(next.interval?.end.timeIntervalSince(next.interval!.start), 15)
    }

    func testMissedActivationDoesNotAttributeUnknownSpanToDepartingApplication() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let step = timeline.advance(application: browser, state: .foreground,
                                    at: start.addingTimeInterval(15), uptime: 115,
                                    allowTransition: false, intervalStateOverride: .unavailable)
        XCTAssertEqual(step.interval?.state, .unavailable)
        XCTAssertNil(step.interval?.application)
        XCTAssertNil(step.transition)
    }

    func testPauseDeletionAndRestartCannotBridgeEarlierObservation() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        timeline.reset()
        let resumed = timeline.advance(application: browser, state: .foreground,
                                       at: start.addingTimeInterval(300), uptime: 400)
        XCTAssertNil(resumed.interval)
        XCTAssertNil(resumed.transition)
    }

    func testRepeatedFocusInSameApplicationDoesNotCountApplicationSwitch() {
        var timeline = AnalysisObservationTimeline()
        _ = timeline.advance(application: editor, state: .foreground, at: start, uptime: 100)
        let renamed = AnalysisApplication(bundleIdentifier: editor.bundleIdentifier, name: "Changed display name")
        let step = timeline.advance(application: renamed, state: .foreground,
                                    at: start.addingTimeInterval(5), uptime: 105)
        XCTAssertNil(step.transition)
    }

    func testWindowChangeRequiresConsecutiveObservedGeometry() {
        var baseline = AnalysisWindowObservationBaseline()
        let id = UUID()
        let frame = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        XCTAssertFalse(baseline.observe(windowID: id, frame: frame, displayID: 1))
        XCTAssertFalse(baseline.observe(windowID: id, frame: frame, displayID: 1))
        XCTAssertTrue(baseline.observe(windowID: id, frame: frame.offsetBy(dx: 0.1, dy: 0), displayID: 1))
    }

    func testUnobservableBoundaryDoesNotCountUnseenWindowChangesOnResume() {
        var baseline = AnalysisWindowObservationBaseline()
        let id = UUID()
        _ = baseline.observe(windowID: id, frame: CGRect(x: 0, y: 0, width: 0.5, height: 1), displayID: 1)
        baseline.reset()
        XCTAssertFalse(baseline.observe(windowID: id, frame: CGRect(x: 0, y: 0, width: 1, height: 1), displayID: 1))
    }

    func testAnotherFocusedWindowEstablishesItsOwnBaseline() {
        var baseline = AnalysisWindowObservationBaseline()
        let first = UUID()
        let frame = CGRect(x: 0, y: 0, width: 0.5, height: 1)
        _ = baseline.observe(windowID: first, frame: frame, displayID: 1)
        XCTAssertFalse(baseline.observe(windowID: UUID(), frame: frame.offsetBy(dx: 0.5, dy: 0), displayID: 1))
        XCTAssertFalse(baseline.observe(windowID: first, frame: frame, displayID: 1))
    }

    func testProgrammaticLayoutRefreshesBaselineWithoutRecordingExternalChange() {
        var baseline = AnalysisWindowObservationBaseline()
        let id = UUID()
        _ = baseline.observe(windowID: id, frame: CGRect(x: 0, y: 0, width: 0.5, height: 1), displayID: 1)
        let applied = CGRect(x: 0.5, y: 0, width: 0.5, height: 1)
        XCTAssertFalse(baseline.observe(windowID: id, frame: applied, displayID: 1, recordChange: false))
        XCTAssertFalse(baseline.observe(windowID: id, frame: applied, displayID: 1))
    }
}
