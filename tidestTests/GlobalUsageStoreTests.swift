import Foundation
import XCTest
@testable import tidest

@MainActor
final class GlobalUsageStoreTests: XCTestCase {
    private let editor = UsageApplication(bundleIdentifier: "example.editor", name: "Editor")
    private let browser = UsageApplication(bundleIdentifier: "example.browser", name: "Browser")

    func testExistingAnalysisStatisticsAndCollectionPreferencesStillLoad() throws {
        let (defaults, suite, url) = persistence()
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
        }
        let date = instant("2026-11-03T04:00:00Z")
        defaults.set(["enabled": true, "paused": true, "excludedBundleIDs": ["example.excluded"]],
                     forKey: "intelligentAnalysis.preferences.v1")
        // A literal version-1 archive from the former analysis feature. It must
        // load without migration, including before inventory counts existed.
        let archive: [String: Any] = ["version": 1, "days": [[
            "dateKey": "2026-11-03", "date": calendar().startOfDay(for: date).timeIntervalSinceReferenceDate,
            "applications": [["application": ["bundleIdentifier": "example.editor", "name": "Editor"],
                              "foregroundSeconds": 120, "idleSeconds": 20]],
            "transitions": [], "layouts": [], "patterns": [],
            "stateSeconds": ["foreground": 100, "idle": 20], "buckets": []
        ]]]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: archive).write(to: url)
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertNil(store.storageError)
        XCTAssertTrue(store.enabled)
        XCTAssertTrue(store.paused)
        XCTAssertEqual(store.excludedBundleIDs, ["example.excluded"])
        XCTAssertEqual(store.daySummary(for: date).foregroundSeconds, 120)
        XCTAssertEqual(store.daySummary(for: date).applications.first?.idleSeconds, 20)
        XCTAssertNil(store.daySummary(for: date).openStatistics)
        store.flush()
        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertEqual(restarted.daySummary(for: date), store.daySummary(for: date))
    }

    func testSwitchingDetailsCombineBothDirectionsAndExcludeSelfTransitions() {
        let date = instant("2026-11-03T04:00:00Z")
        let notes = UsageApplication(bundleIdentifier: "example.notes", name: "Notes")
        var summary = UsageDaySummary(dateKey: "2026-11-03", date: date)
        summary.transitions = [
            UsageTransitionCount(from: editor, to: browser, count: 4),
            UsageTransitionCount(from: browser, to: editor, count: 3),
            UsageTransitionCount(from: notes, to: browser, count: 2),
            UsageTransitionCount(from: editor, to: editor, count: 20)
        ]
        XCTAssertEqual(summary.switchingPairs.map(\.count), [7, 2])
        XCTAssertEqual(Set(summary.switchingPairs[0].applications), [editor, browser])
    }

    func testCollectionRequiresOptInAndPauseStopsEveryKindOfStatistic() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        XCTAssertFalse(store.enabled)
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.recordTransition(from: editor, to: browser, at: date)
        XCTAssertTrue(store.daySummary(for: date).isEmpty)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.paused = true
        store.recordForegroundInterval(application: browser, from: date, to: date.addingTimeInterval(30))
        store.recordTransition(from: editor, to: browser, at: date)
        store.recordLayoutOutcome(outcome(), at: date)
        let day = store.daySummary(for: date)
        XCTAssertEqual(day.foregroundSeconds, 30)
        XCTAssertEqual(day.applications.map(\.id), [editor.bundleIdentifier])
        XCTAssertEqual(day.switchCount, 0)
        XCTAssertEqual(day.layoutCount, 0)
    }

    func testIntervalsSplitAtLocalMidnightAndFiveMinuteBoundaries() {
        let end = instant("2026-11-03T16:02:00Z")
        let store = makeStore(now: end)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: instant("2026-11-03T15:58:00Z"), to: end)
        let before = store.daySummary(for: end.addingTimeInterval(-300))
        let after = store.daySummary(for: end)
        XCTAssertEqual(before.dateKey, "2026-11-03")
        XCTAssertEqual(after.dateKey, "2026-11-04")
        XCTAssertEqual(before.foregroundSeconds, 120)
        XCTAssertEqual(after.foregroundSeconds, 120)
        XCTAssertEqual(before.buckets.count, 1)
        XCTAssertEqual(after.buckets.count, 1)
        store.recordForegroundInterval(application: editor, from: end, to: end.addingTimeInterval(240))
        XCTAssertEqual(store.daySummary(for: end).buckets.map { $0.applicationSeconds[editor.bundleIdentifier, default: 0] }, [300, 60])
    }

    func testIdleIsStillForegroundWhileSleepLockAndMissingAreSeparate() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        let states: [UsageObservationState] = [.foreground, .idle, .locked, .sleeping, .unavailable]
        for (index, state) in states.enumerated() {
            let start = date.addingTimeInterval(Double(index) * 60)
            store.recordForegroundInterval(application: editor, state: state, from: start, to: start.addingTimeInterval(60))
        }
        let day = store.daySummary(for: date)
        XCTAssertEqual(day.foregroundSeconds, 120)
        XCTAssertEqual(day.applications.first?.idleSeconds, 60)
        XCTAssertEqual(day.observedSeconds, 120)
        for state in states { XCTAssertEqual(day.stateSeconds[state.rawValue], 60) }
    }

    func testUnknownAppIsUnavailableAndCannotCreateAnApplicationRecord() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordForegroundInterval(application: nil, from: date, to: date.addingTimeInterval(60))
        XCTAssertEqual(store.daySummary(for: date).stateSeconds["unavailable"], 60)
        XCTAssertTrue(store.daySummary(for: date).applications.isEmpty)
    }

    func testExclusionRemovesExistingIdentityAndPreventsNewTransitions() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.recordForegroundInterval(application: editor, state: .idle, from: date.addingTimeInterval(30), to: date.addingTimeInterval(60))
        store.recordTransition(from: editor, to: browser, at: date)
        store.recordLayoutOutcome(outcome(windows: [geometry(editor), geometry(browser, x: 0.5)]), at: date)
        let privacyRevision = store.privacyRevision
        store.excludedBundleIDs.insert(editor.bundleIdentifier)
        store.recordTransition(from: editor, to: browser, at: date)
        store.recordForegroundInterval(application: editor, from: date.addingTimeInterval(60), to: date.addingTimeInterval(90))
        let day = store.daySummary(for: date)
        XCTAssertTrue(day.applications.isEmpty)
        XCTAssertTrue(day.transitions.isEmpty)
        XCTAssertTrue(day.layouts.isEmpty)
        XCTAssertEqual(day.stateSeconds["foreground"], 0)
        XCTAssertEqual(day.stateSeconds["idle"], 0)
        XCTAssertEqual(day.stateSeconds["excluded"], 90)
        XCTAssertGreaterThan(store.privacyRevision, privacyRevision)
        XCTAssertEqual(day.buckets.first?.transitionCount, 0)
        XCTAssertEqual(day.buckets.first?.layoutCount, 0)
        XCTAssertNil(day.buckets.first?.applicationSeconds[editor.bundleIdentifier])
    }

    func testExclusionPreservesOtherAppsAndTheirBucketContributions() {
        let date = instant("2026-11-03T04:00:00Z")
        let terminal = UsageApplication(bundleIdentifier: "example.terminal", name: "Terminal")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.recordForegroundInterval(application: browser, state: .idle, from: date.addingTimeInterval(30), to: date.addingTimeInterval(60))
        store.recordTransition(from: editor, to: browser, at: date)
        store.recordTransition(from: browser, to: terminal, at: date)
        store.excludedBundleIDs = [editor.bundleIdentifier]
        let day = store.daySummary(for: date)
        XCTAssertEqual(day.foregroundSeconds, 30)
        XCTAssertEqual(day.switchCount, 1)
        XCTAssertEqual(day.buckets.first?.transitionCount, 1)
        XCTAssertEqual(day.buckets.first?.applicationSeconds[browser.bundleIdentifier], 30)
        XCTAssertEqual(day.buckets.first?.applicationIdleSeconds[browser.bundleIdentifier], 30)
        XCTAssertEqual(day.buckets.first?.stateSeconds["excluded"], 30)
        XCTAssertEqual(day.buckets.first?.stateSeconds["idle"], 30)
    }

    func testWindowChangesAreDistinctFromTidestActionsAndDoNotClaimManualSource() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordLayoutOutcome(outcome(), at: date)
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "single", source: "tidest", status: "partial", successfulWindowCount: 1, failedWindowCount: 0), at: date)
        store.recordObservedWindowChange(for: editor, at: date)
        let day = store.daySummary(for: date)
        XCTAssertEqual(day.layoutCount, 2)
        XCTAssertEqual(day.observedWindowChangeCount, 1)
        XCTAssertEqual(day.layouts.first { $0.action == "windowChange" }?.source, "observed")
        XCTAssertEqual(day.buckets.first?.layoutCount, 2)
        XCTAssertEqual(day.buckets.first?.windowChangeCount, 1)
    }

    func testWindowChangeCountsWithoutGeometrySurviveRestartAndRespectExclusion() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        store.enabled = true
        store.recordObservedWindowChange(for: editor, at: date)
        store.recordObservedWindowChange(for: editor, at: date)
        store.recordObservedWindowChange(for: browser, at: date)
        store.flush()

        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertEqual(restarted.daySummary(for: date).observedWindowChangeCount, 3)
        XCTAssertTrue(restarted.daySummary(for: date).layouts.allSatisfy { $0.windows.isEmpty })
        restarted.excludedBundleIDs = [editor.bundleIdentifier]
        restarted.recordObservedWindowChange(for: editor, at: date)
        let day = restarted.daySummary(for: date)
        XCTAssertEqual(day.observedWindowChangeCount, 1)
        XCTAssertEqual(day.buckets.first?.windowChangeCount, 1)
        XCTAssertEqual(day.layouts.first?.participants, [browser])
        restarted.paused = true
        restarted.recordObservedWindowChange(for: browser, at: date)
        XCTAssertEqual(restarted.daySummary(for: date).observedWindowChangeCount, 1)
    }

    func testExclusionRemovesFailedActionsWithoutGeometryAndPreservesOtherAppsAfterRestart() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        store.enabled = true
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "single", source: "tidest", status: "failure",
            successfulWindowCount: 0, failedWindowCount: 1, participants: [editor]), at: date)
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "single", source: "tidest", status: "failure",
            successfulWindowCount: 0, failedWindowCount: 1, participants: [browser]), at: date)
        XCTAssertEqual(store.daySummary(for: date).layouts.count, 2)
        store.flush()
        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertEqual(restarted.daySummary(for: date).layoutCount, 2)
        restarted.excludedBundleIDs = [editor.bundleIdentifier]
        let day = restarted.daySummary(for: date)
        XCTAssertEqual(day.layoutCount, 1)
        XCTAssertEqual(day.layouts.first?.participants, [browser])
        XCTAssertEqual(day.layouts.first?.failedWindowCount, 1)
        XCTAssertEqual(day.buckets.first?.layoutCount, 1)
        XCTAssertEqual(day.buckets.first?.layoutOutcomeCounts.count, 1)
        restarted.recordLayoutOutcome(UsageLayoutMeasurement(action: "single", source: "tidest", status: "failure",
            successfulWindowCount: 0, failedWindowCount: 1, participants: [editor]), at: date)
        XCTAssertEqual(restarted.daySummary(for: date).layoutCount, 1)
        restarted.flush()
        let saved = try String(contentsOf: url, encoding: .utf8)
        XCTAssertFalse(saved.contains(editor.bundleIdentifier))
        XCTAssertFalse(saved.contains(editor.name))
        XCTAssertTrue(saved.contains(browser.bundleIdentifier))
    }

    func testLayoutParticipantOrderAndRepeatedAppsDoNotSplitTheSameAggregate() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "combination", source: "tidest", status: "failure",
            successfulWindowCount: 0, failedWindowCount: 2, participants: [editor, browser]), at: date)
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "combination", source: "tidest", status: "failure",
            successfulWindowCount: 0, failedWindowCount: 2, participants: [browser, editor, editor]), at: date)
        let day = store.daySummary(for: date)
        XCTAssertEqual(day.layouts.count, 1)
        XCTAssertEqual(day.layouts.first?.count, 2)
        XCTAssertEqual(day.layouts.first?.participants.count, 2)
        XCTAssertEqual(day.buckets.first?.layoutOutcomeCounts.count, 1)
    }

    func testOriginalSplitProportionsSurviveRestartAndDoNotMergeNearbyLayouts() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        store.enabled = true
        let frames = [0.58, 0.581].map { ratio in
            [CGRect(x: 0, y: 0, width: ratio, height: 1), CGRect(x: ratio, y: 0, width: 1 - ratio, height: 1)]
        }
        for layout in frames {
            store.recordLayoutOutcome(UsageLayoutMeasurement(action: "combination", source: "tidest", status: "success",
                successfulWindowCount: 2, failedWindowCount: 0, windows: [geometry(editor), geometry(browser, x: 0.5)],
                layoutFrames: layout), at: date)
        }
        store.flush()
        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        let layouts = restarted.daySummary(for: date).layouts
        XCTAssertEqual(layouts.count, 2)
        XCTAssertEqual(layouts.map(\.layoutFrames), frames)
        XCTAssertEqual(layouts.map(\.count), [1, 1])
    }

    func testLargeLayoutsStillRecordResultsOutsideTheSuggestionSizeLimit() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        let frames = (0..<13).map { index in
            CGRect(x: Double(index) / 13, y: 0, width: 1.0 / 13, height: 1)
        }
        store.recordLayoutOutcome(UsageLayoutMeasurement(action: "combination", source: "tidest", status: "success",
            successfulWindowCount: 13, failedWindowCount: 0, participants: [editor], layoutFrames: frames), at: date)
        XCTAssertEqual(store.daySummary(for: date).layoutCount, 1)
        XCTAssertEqual(store.daySummary(for: date).layouts.first?.layoutFrames, frames)
    }

    func testRetentionKeepsDailyTotalsAfterBucketsExpireThenDeletesOldDay() {
        var current = instant("2026-07-01T04:00:00Z")
        let start = current
        let store = GlobalUsageStore(persistChanges: false, calendar: calendar(), now: { current })
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: start, to: start.addingTimeInterval(60))
        current = instant("2026-08-15T04:00:00Z")
        store.recordLayoutOutcome(outcome(), at: current)
        XCTAssertEqual(store.daySummary(for: start).foregroundSeconds, 60)
        XCTAssertTrue(store.daySummary(for: start).buckets.isEmpty)
        current = instant("2026-10-01T04:00:00Z")
        store.recordLayoutOutcome(outcome(), at: current)
        XCTAssertTrue(store.daySummary(for: start).isEmpty)
    }

    func testFallBackDayContainsBothRepeatedHoursWithoutDoubleCountingElapsedTime() {
        let start = instant("2026-11-01T07:00:00Z")
        let end = instant("2026-11-02T08:00:00Z")
        let store = GlobalUsageStore(persistChanges: false, calendar: calendar("America/Los_Angeles"), now: { end })
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: start, to: end)
        let day = store.daySummary(for: start)
        XCTAssertEqual(day.foregroundSeconds, 25 * 3600)
        XCTAssertEqual(day.buckets.count, 25 * 12)
    }

    func testHistoryAndSettingsSurviveRestartAndOnlyWhitelistedFieldsAreSaved() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(60))
        store.recordObservedWindowChange(for: editor, at: date)
        store.flush()
        let saved = try String(contentsOf: url, encoding: .utf8)
        for forbidden in ["sessionWindowID", "captureID", "title", "path", "urls", "screenshot", "keyCode"] {
            XCTAssertFalse(saved.contains("\"\(forbidden)\""))
        }
        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertTrue(restarted.enabled)
        XCTAssertEqual(restarted.daySummary(for: date).foregroundSeconds, 60)
        XCTAssertEqual(restarted.daySummary(for: date).observedWindowChangeCount, 1)
        XCTAssertTrue(restarted.deleteHistory())
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertTrue(restarted.daySummary(for: date).isEmpty)
    }

    func testUnreadableHistoryIsPreservedUntilExplicitDeletion() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let original = Data("unreadable archive".utf8)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try original.write(to: url)
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertNotNil(store.storageError)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.flush()
        XCTAssertEqual(try Data(contentsOf: url), original)
        XCTAssertEqual(store.daySummary(for: date).foregroundSeconds, 30)
        XCTAssertTrue(store.deleteHistory())
        XCTAssertNil(store.storageError)
        store.recordForegroundInterval(application: editor, from: date, to: date.addingTimeInterval(30))
        store.flush()
        XCTAssertNotEqual(try Data(contentsOf: url), original)
    }

    func testNonFiniteAndInvalidGeometryNeverReachesAggregation() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        store.recordForegroundInterval(application: editor, from: date, to: Date(timeIntervalSince1970: .infinity))
        store.recordLayoutOutcome(outcome(windows: [UsageWindowGeometry(application: editor, x: .greatestFiniteMagnitude, y: 0,
            width: 0.5, height: 1, displayGroup: 0, isFocused: true)]), at: date)
        XCTAssertTrue(store.daySummary(for: date).isEmpty)
    }

    func testGeometryMustBeInsideNormalizedDisplayBeforeCreatingSignature() {
        let date = instant("2026-11-03T04:00:00Z")
        let store = makeStore(now: date)
        store.enabled = true
        let invalidFrames: [(Double, Double, Double, Double)] = [
            (1e300, 0, 0.5, 1), (-0.1, 0, 0.5, 1), (0, -0.1, 0.5, 1),
            (0, 0, 1.1, 1), (0, 0, 0.5, 1.1), (0.6, 0, 0.5, 1), (0, 0.6, 0.5, 0.5)
        ]
        for frame in invalidFrames {
            let invalid = UsageWindowGeometry(application: editor, x: frame.0, y: frame.1,
                width: frame.2, height: frame.3, displayGroup: 0, isFocused: true)
            XCTAssertFalse(invalid.isValid)
            store.recordLayoutOutcome(UsageLayoutMeasurement(action: "single", source: "tidest", status: "success",
                successfulWindowCount: 1, failedWindowCount: 0, windows: [invalid], participants: [editor]), at: date)
        }
        XCTAssertTrue(store.daySummary(for: date).isEmpty)
        XCTAssertTrue(UsageWindowGeometry(application: editor, x: 0, y: 0, width: 1, height: 1,
            displayGroup: 0, isFocused: true).isValid)
    }

    func testArchiveWithHugeFiniteGeometryIsPreservedAsUnreadable() throws {
        let (defaults, suite, url) = persistence()
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let date = instant("2026-11-03T04:00:00Z")
        let store = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        store.enabled = true
        store.recordLayoutOutcome(outcome(windows: [geometry(editor)]), at: date)
        store.flush()
        var archive = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var days = try XCTUnwrap(archive["days"] as? [[String: Any]])
        var layouts = try XCTUnwrap(days[0]["layouts"] as? [[String: Any]])
        var windows = try XCTUnwrap(layouts[0]["windows"] as? [[String: Any]])
        windows[0]["x"] = 1e300
        layouts[0]["windows"] = windows
        days[0]["layouts"] = layouts
        archive["days"] = days
        let corrupt = try JSONSerialization.data(withJSONObject: archive)
        try corrupt.write(to: url)
        let restarted = GlobalUsageStore(defaults: defaults, storageURL: url, calendar: calendar(), now: { date })
        XCTAssertNotNil(restarted.storageError)
        XCTAssertTrue(restarted.daySummary(for: date).isEmpty)
        restarted.flush()
        XCTAssertEqual(try Data(contentsOf: url), corrupt)
    }

    private func makeStore(now: Date) -> GlobalUsageStore {
        GlobalUsageStore(persistChanges: false, calendar: calendar(), now: { now })
    }

    private func calendar(_ zone: String = "Asia/Shanghai") -> Calendar {
        var result = Calendar(identifier: .gregorian)
        result.timeZone = TimeZone(identifier: zone)!
        return result
    }

    private func instant(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }

    private func outcome(windows: [UsageWindowGeometry] = []) -> UsageLayoutMeasurement {
        UsageLayoutMeasurement(action: "combination", source: "tidest", status: "success",
            successfulWindowCount: 2, failedWindowCount: 0, windows: windows)
    }

    private func geometry(_ app: UsageApplication, x: Double = 0) -> UsageWindowGeometry {
        UsageWindowGeometry(application: app, x: x, y: 0, width: 0.5, height: 1, displayGroup: 0, isFocused: x == 0)
    }

    private func persistence() -> (UserDefaults, String, URL) {
        let suite = "GlobalUsageStoreTests.\(UUID().uuidString)"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("history.json")
        return (UserDefaults(suiteName: suite)!, suite, url)
    }
}
