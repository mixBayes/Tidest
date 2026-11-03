import Foundation
import XCTest
@testable import tidest

@MainActor
final class AnalysisOpenStatisticsTests: XCTestCase {
    private let editor = AnalysisApplication(bundleIdentifier: "test.editor", name: "Editor")
    private let browser = AnalysisApplication(bundleIdentifier: "test.browser", name: "Browser")
    private let date = ISO8601DateFormatter().date(from: "2026-11-03T04:29:50Z")!
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    private func store(now: Date? = nil) -> IntelligentAnalysisStore {
        let value = IntelligentAnalysisStore(persistChanges: false, calendar: calendar, now: { now ?? self.date })
        value.enabled = true
        return value
    }
    private func snapshot(_ editorIDs: Set<String> = ["editor-1"], browserIDs: Set<String> = ["browser-1"]) -> AnalysisOpenSnapshot {
        AnalysisOpenSnapshot(applications: [editor, browser], windows: [editor.bundleIdentifier: editorIDs, browser.bundleIdentifier: browserIDs])
    }

    func testRepeatedObservationsAndReopenedAppDeduplicateButNewWindowsCount() throws {
        let store = store()
        store.recordOpenSnapshot(snapshot(), at: date)
        store.recordOpenSnapshot(snapshot(), at: date.addingTimeInterval(5))
        store.recordOpenSnapshot(AnalysisOpenSnapshot(applications: [browser], windows: [browser.bundleIdentifier: ["browser-1"]]), at: date.addingTimeInterval(10))
        store.recordOpenSnapshot(snapshot(["editor-2"]), at: date.addingTimeInterval(15))
        let statistics = try XCTUnwrap(store.daySummary(for: date).openStatistics)
        XCTAssertEqual(statistics.applicationCount, 2)
        XCTAssertEqual(statistics.windowCount, 3)
        XCTAssertEqual(statistics.peakWindowCount, 2)
        XCTAssertTrue(statistics.isValid)
    }

    func testHalfHourUnionIsNotSummedIntoDailyTotal() throws {
        let store = store()
        store.recordOpenSnapshot(snapshot(), at: date)
        store.recordOpenSnapshot(snapshot(), from: date, at: date.addingTimeInterval(20))
        let summary = store.daySummary(for: date)
        let periods = try XCTUnwrap(summary.openPeriods)
        XCTAssertEqual(periods.map { calendar.component(.minute, from: $0.start) }, [0, 30])
        XCTAssertEqual(periods.map { $0.statistics.windowCount }, [2, 2])
        XCTAssertEqual(summary.openStatistics?.windowCount, 2)
        XCTAssertEqual(summary.openStatistics?.applicationCount, 2)
    }

    func testClosingExactlyAtBoundaryDoesNotLeakIntoNextPeriod() throws {
        let store = store()
        store.recordOpenSnapshot(snapshot(), from: date, at: date.addingTimeInterval(10))
        store.recordOpenSnapshot(AnalysisOpenSnapshot(applications: [editor], windows: [editor.bundleIdentifier: []]), at: date.addingTimeInterval(10))
        let periods = try XCTUnwrap(store.daySummary(for: date).openPeriods)
        XCTAssertEqual(periods.map { $0.statistics.applicationCount }, [2, 1])
        XCTAssertEqual(periods.map { $0.statistics.windowCount }, [2, 0])
    }

    func testContinuousObservationSplitsAtMidnightWithoutCopyingPreviousDaysWindows() throws {
        let midnight = ISO8601DateFormatter().date(from: "2026-11-03T16:00:00Z")!
        let store = store(now: midnight)
        store.recordOpenSnapshot(snapshot(), from: midnight.addingTimeInterval(-10), at: midnight.addingTimeInterval(10))
        XCTAssertEqual(store.daySummary(for: midnight.addingTimeInterval(-1)).openStatistics?.windowCount, 2)
        XCTAssertEqual(store.daySummary(for: midnight).openStatistics?.windowCount, 2)
        XCTAssertEqual(store.daySummary(for: midnight).openPeriods?.count, 1)
    }

    func testPauseDisabledAndExcludedAppsCannotEnterInventory() throws {
        let store = store()
        store.enabled = false
        store.recordOpenSnapshot(snapshot(), at: date)
        XCTAssertTrue(store.daySummary(for: date).isEmpty)
        store.enabled = true
        store.paused = true
        store.recordOpenSnapshot(snapshot(), at: date)
        XCTAssertNil(store.daySummary(for: date).openStatistics)
        store.paused = false
        store.excludedBundleIDs = [browser.bundleIdentifier]
        store.recordOpenSnapshot(snapshot(), at: date)
        let statistics = try XCTUnwrap(store.daySummary(for: date).openStatistics)
        XCTAssertEqual(statistics.applicationCount, 1)
        XCTAssertEqual(statistics.windowCount, 1)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(statistics), as: UTF8.self).contains(browser.bundleIdentifier))
    }

    func testExclusionRecomputesActualConcurrentPeaksInsteadOfSummingPerAppPeaks() throws {
        let store = store()
        store.recordOpenSnapshot(snapshot(["e1", "e2", "e3", "e4"], browserIDs: ["b1"]), at: date)
        store.recordOpenSnapshot(snapshot(["e1"], browserIDs: ["b1", "b2", "b3"]), at: date.addingTimeInterval(1))
        XCTAssertEqual(store.daySummary(for: date).openStatistics?.peakWindowCount, 5)
        store.excludedBundleIDs = [editor.bundleIdentifier]
        let summary = store.daySummary(for: date)
        XCTAssertEqual(summary.openStatistics?.windowCount, 3)
        XCTAssertEqual(summary.openStatistics?.peakWindowCount, 3)
        XCTAssertEqual(summary.openStatistics?.peakApplicationCount, 1)
        XCTAssertEqual(summary.openPeriods?.first?.statistics.peakWindowCount, 3)
        XCTAssertTrue(try XCTUnwrap(summary.openStatistics).isValid)
    }

    func testUnreadableWindowsAreUnknownWhileConfirmedEmptyWindowsAreZero() {
        let store = store()
        store.recordOpenSnapshot(AnalysisOpenSnapshot(applications: [editor], windows: nil), at: date)
        XCTAssertEqual(store.daySummary(for: date).openStatistics?.applicationCount, 1)
        XCTAssertNil(store.daySummary(for: date).openStatistics?.windowCount)
        XCTAssertNil(store.daySummary(for: date).openStatistics?.peakWindowCount)
        store.recordOpenSnapshot(AnalysisOpenSnapshot(applications: [editor], windows: [editor.bundleIdentifier: []]), at: date)
        XCTAssertEqual(store.daySummary(for: date).openStatistics?.windowCount, 0)
        XCTAssertEqual(store.daySummary(for: date).openStatistics?.peakWindowCount, 0)
    }

    func testExcludingOnlyReadableAppDoesNotTurnRemainingUnknownWindowsIntoZero() {
        let store = store()
        store.recordOpenSnapshot(AnalysisOpenSnapshot(applications: [editor, browser], windows: [editor.bundleIdentifier: []]), at: date)
        store.excludedBundleIDs = [editor.bundleIdentifier]
        XCTAssertNil(store.daySummary(for: date).openStatistics?.windowCount)
        XCTAssertNil(store.daySummary(for: date).openStatistics?.peakWindowCount)
    }

    func testLongGapsDoNotCreateInterveningHalfHours() {
        let store = store()
        store.recordOpenSnapshot(snapshot(), from: date, at: date.addingTimeInterval(7200))
        XCTAssertEqual(store.daySummary(for: date).openPeriods?.count, 1)
    }

    func testLegacyArchiveDoesNotInventInventoryAndRoundTripPreservesNewDeduplication() throws {
        let legacy = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        let encoder = JSONEncoder()
        let decoded = try JSONDecoder().decode(AnalysisDaySummary.self, from: encoder.encode(legacy))
        XCTAssertNil(decoded.openStatistics)
        XCTAssertNil(decoded.openPeriods)
        let store = store()
        store.recordOpenSnapshot(snapshot(), at: date)
        let summary = store.daySummary(for: date)
        var statistics = try XCTUnwrap(JSONDecoder().decode(AnalysisDaySummary.self, from: encoder.encode(summary)).openStatistics)
        statistics.record(snapshot())
        XCTAssertEqual(statistics.windowCount, 2)
        XCTAssertEqual(statistics.peakWindowCount, 2)
        XCTAssertTrue(statistics.isValid)
    }

    func testRestartDeduplicatesPersistedWindowHashesAndKeepsHalfHours() throws {
        let suite = "AnalysisOpenStatisticsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        let url = directory.appendingPathComponent("history.json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: directory)
        }
        let original = IntelligentAnalysisStore(defaults: defaults, storageURL: url, calendar: calendar, now: { self.date })
        original.enabled = true
        original.recordOpenSnapshot(snapshot(), at: date)
        original.flush()
        let restarted = IntelligentAnalysisStore(defaults: defaults, storageURL: url, calendar: calendar, now: { self.date })
        XCTAssertNil(restarted.storageError)
        restarted.recordOpenSnapshot(snapshot(), at: date.addingTimeInterval(20))
        XCTAssertEqual(restarted.daySummary(for: date).openStatistics?.windowCount, 2)
        XCTAssertEqual(restarted.daySummary(for: date).openPeriods?.count, 2)
        restarted.excludedBundleIDs = [editor.bundleIdentifier]
        restarted.flush()
        let archive = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertFalse(archive.contains(editor.bundleIdentifier))
        XCTAssertFalse(archive.contains("editor-1"))
        XCTAssertEqual(restarted.daySummary(for: date).openStatistics?.windowCount, 1)
    }

    func testRepeatedDaylightSavingHourUsesSeparateHalfHours() {
        var calendar = self.calendar
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let first = ISO8601DateFormatter().date(from: "2026-11-01T05:15:00Z")!
        let second = first.addingTimeInterval(3600)
        let store = IntelligentAnalysisStore(persistChanges: false, calendar: calendar, now: { second })
        store.enabled = true
        store.recordOpenSnapshot(snapshot(), at: first)
        store.recordOpenSnapshot(snapshot(), at: second)
        let summary = store.daySummary(for: second)
        XCTAssertEqual(summary.openPeriods?.count, 2)
        XCTAssertEqual(summary.openPeriods?.last?.start.timeIntervalSince(summary.openPeriods!.first!.start), 3600)
        XCTAssertEqual(summary.openStatistics?.windowCount, 2)
    }

    func testHalfHourRetentionDoesNotRemoveDailyCountsAndDeletionClearsBoth() {
        let now = date.addingTimeInterval(31 * 86400)
        let store = store(now: now)
        store.recordOpenSnapshot(snapshot(), at: date)
        XCTAssertEqual(store.daySummary(for: date).openStatistics?.windowCount, 2)
        XCTAssertTrue(store.daySummary(for: date).openPeriods?.isEmpty == true)
        XCTAssertTrue(store.deleteHistory())
        XCTAssertNil(store.daySummary(for: date).openStatistics)
    }

    func testReportIncludesOnlyCountsAndHalfHourTimesInUpload() throws {
        let store = store()
        store.recordOpenSnapshot(snapshot(), at: date)
        let report = AnalysisReviewBuilder.make(summary: store.daySummary(for: date), calendar: calendar)
        XCTAssertEqual(report.observations.filter { $0.kind == .openInventory }.count, 2)
        let request = try AnalysisReportClient.makeRequest(review: report,
            configuration: AnalysisAPIConfiguration(endpoint: "https://api.openai.com/v1/chat/completions", model: "test-model"), key: "test-key")
        let body = try XCTUnwrap(request.httpBody)
        let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(envelope["messages"] as? [[String: Any]])
        let content = try XCTUnwrap(messages.last?["content"] as? String)
        XCTAssertTrue(content.contains("opened_application_count"))
        XCTAssertTrue(content.contains("opened_window_count"))
        XCTAssertTrue(content.contains("peak_concurrent_window_count"))
        XCTAssertTrue(content.contains("1800"))
        for forbidden in ["editor-1", "browser-1", "concurrency", "windowIDs", "test-key"] {
            XCTAssertFalse(content.contains(forbidden), forbidden)
        }
    }

    func testSwitchingAnalysisCombinesFiveMinuteRecordsIntoHalfHours() throws {
        let store = store()
        let start = date.addingTimeInterval(-1200)
        for offset in [0.0, 301, 602, 903] {
            store.recordTransition(from: editor, to: browser, at: start.addingTimeInterval(offset))
        }
        let report = AnalysisReviewBuilder.make(summary: store.daySummary(for: date), calendar: calendar)
        let period = try XCTUnwrap(report.observations.first { $0.kind == .switchingPeriod })
        XCTAssertEqual(period.count, 4)
        XCTAssertEqual(period.periodSeconds, 1800)
        XCTAssertEqual(calendar.component(.minute, from: try XCTUnwrap(period.periodStart)), 0)
    }

    func testHalfHourTableCombinesExistingTimeAndSwitchesWithoutInventingLegacyCounts() throws {
        let store = store()
        let start = date.addingTimeInterval(-600)
        store.recordForegroundInterval(application: editor, from: start, to: date.addingTimeInterval(20))
        store.recordTransition(from: editor, to: browser, at: date)
        let legacy = store.daySummary(for: date).halfHourSummaries(calendar: calendar)
        XCTAssertEqual(legacy.count, 2)
        XCTAssertEqual(legacy.map(\.foregroundSeconds), [610, 10])
        XCTAssertEqual(legacy.map(\.switchCount), [1, 0])
        XCTAssertTrue(legacy.allSatisfy { $0.openStatistics == nil })
        store.recordOpenSnapshot(snapshot(), at: date)
        let periods = store.daySummary(for: date).halfHourSummaries(calendar: calendar)
        XCTAssertEqual(periods.first?.openStatistics?.windowCount, 2)
        XCTAssertEqual(periods.first?.foregroundSeconds, 610)
        let facts = AnalysisReviewBuilder.make(summary: store.daySummary(for: date), calendar: calendar).observations
        let fact = try XCTUnwrap(facts.first { $0.kind == .openInventory && $0.periodStart != nil })
        XCTAssertEqual(fact.seconds, 610)
        XCTAssertEqual(fact.count, 1)
    }
}
