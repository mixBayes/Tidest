import Foundation
import XCTest
@testable import tidest

@MainActor
final class AnalysisActivityChartTests: XCTestCase {
    private let date = ISO8601DateFormatter().date(from: "2026-11-03T04:00:00Z")!
    private let editor = AnalysisApplication(bundleIdentifier: "test.editor", name: "Editor")
    private let browser = AnalysisApplication(bundleIdentifier: "test.browser", name: "Browser")
    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }
    private func summary() -> AnalysisDaySummary {
        AnalysisDaySummary(dateKey: "2026-11-03", date: calendar.startOfDay(for: date))
    }
    private func data(_ summary: AnalysisDaySummary, _ metric: AnalysisActivityMetric = .opened) -> AnalysisActivityChartData {
        AnalysisActivityChartData(summary: summary, metric: metric, now: date.addingTimeInterval(3600), calendar: calendar)
    }

    func testCountsAndConcurrentPeaksHaveSeparateSeriesWithoutChangingDailyTotals() throws {
        var statistics = AnalysisOpenStatistics()
        statistics.record(AnalysisOpenSnapshot(applications: [editor, browser], windows: [editor.bundleIdentifier: ["e1"], browser.bundleIdentifier: ["b1"]]))
        statistics.record(AnalysisOpenSnapshot(applications: [editor, browser], windows: [editor.bundleIdentifier: ["e2"], browser.bundleIdentifier: ["b1"]]))
        var summary = summary()
        summary.openStatistics = statistics
        summary.openPeriods = [AnalysisOpenPeriod(start: date, statistics: statistics)]
        XCTAssertEqual(try XCTUnwrap(data(summary).bin(at: date)).values, [2, 3])
        XCTAssertEqual(try XCTUnwrap(data(summary, .concurrent).bin(at: date)).values, [2, 2])
        XCTAssertEqual(summary.openStatistics?.windowCount, 3)
        XCTAssertEqual(data(summary).bins.count, 48)
    }

    func testUnknownWindowsAndMissingIntervalsAreNotZero() throws {
        var statistics = AnalysisOpenStatistics()
        statistics.record(AnalysisOpenSnapshot(applications: [editor], windows: nil))
        var summary = summary()
        summary.openPeriods = [AnalysisOpenPeriod(start: date, statistics: statistics)]
        let chart = data(summary)
        XCTAssertEqual(try XCTUnwrap(chart.bin(at: date)).values, [1, nil])
        XCTAssertEqual(try XCTUnwrap(chart.bin(at: date.addingTimeInterval(-1800))).values, [nil, nil])
        XCTAssertEqual(try XCTUnwrap(data(summary, .duration).bin(at: date)).values, [nil])
        XCTAssertEqual(try XCTUnwrap(data(summary, .switches).bin(at: date)).values, [nil])
    }

    func testConfirmedZeroRemainsARealChartValue() throws {
        var statistics = AnalysisOpenStatistics()
        statistics.record(AnalysisOpenSnapshot(applications: [], windows: [:]))
        var summary = summary()
        summary.openPeriods = [AnalysisOpenPeriod(start: date, statistics: statistics)]
        let chart = data(summary)
        XCTAssertTrue(chart.hasValues)
        XCTAssertEqual(try XCTUnwrap(chart.bin(at: date)).values, [0, 0])
        XCTAssertFalse(data(self.summary()).hasValues)
    }

    func testDurationAndSwitchesUseExistingFiveMinuteRecordsWithTheirOwnUnits() throws {
        var summary = summary()
        summary.buckets = [AnalysisTimeBucket(start: date, applicationSeconds: [editor.bundleIdentifier: 90],
            stateSeconds: ["foreground": 90], transitionPairCounts: ["pair": 2]),
            AnalysisTimeBucket(start: date.addingTimeInterval(300), applicationSeconds: [browser.bundleIdentifier: 60],
            stateSeconds: ["foreground": 60], transitionPairCounts: ["pair": 3])]
        XCTAssertEqual(try XCTUnwrap(data(summary, .duration).bin(at: date)).values, [2.5])
        XCTAssertEqual(try XCTUnwrap(data(summary, .switches).bin(at: date)).values, [5])
        XCTAssertEqual(try XCTUnwrap(data(summary).bin(at: date)).values, [nil, nil])
        XCTAssertEqual(data(summary, .duration).upperBound, 30)
        XCTAssertEqual(AnalysisActivityMetric.duration.unitKey, "分钟")
    }

    func testIsolatedBarKeepsItsHalfHourWidthAndSeriesDoNotOverlap() throws {
        let bin = AnalysisActivityBin(start: date, end: date.addingTimeInterval(1800), values: [8, 15])
        let apps = bin.barInterval(for: 0)
        let windows = bin.barInterval(for: 1)
        XCTAssertGreaterThan(apps.start, bin.start)
        XCTAssertLessThan(apps.end, windows.start)
        XCTAssertLessThan(windows.end, bin.end)
        XCTAssertEqual(apps.duration, windows.duration, accuracy: 0.001)
        XCTAssertLessThan(apps.duration, 900)
    }

    func testActualLocalDayHandlesBothDaylightSavingChanges() throws {
        var calendar = self.calendar
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        for (instant, expected) in [("2026-11-01T15:00:00Z", 50), ("2026-03-08T15:00:00Z", 46)] {
            let date = try XCTUnwrap(ISO8601DateFormatter().date(from: instant))
            let summary = AnalysisDaySummary(dateKey: "day", date: date)
            let chart = AnalysisActivityChartData(summary: summary, metric: .opened, now: date, calendar: calendar)
            XCTAssertEqual(chart.bins.count, expected)
            XCTAssertEqual(Set(chart.bins.map(\.id)).count, expected)
            XCTAssertEqual(chart.bins.last?.end, chart.day.end)
            XCTAssertEqual(chart.axisDates.last, chart.day.end)
            XCTAssertNil(chart.bin(at: chart.day.end))
            XCTAssertNil(chart.bin(at: chart.day.start.addingTimeInterval(-1)))
        }
    }

    func testFuturePeriodsAreBlankAndHoverUsesHalfOpenTimeIntervals() throws {
        var statistics = AnalysisOpenStatistics()
        statistics.record(AnalysisOpenSnapshot(applications: [editor], windows: [editor.bundleIdentifier: ["e1"]]))
        var summary = summary()
        summary.openPeriods = [AnalysisOpenPeriod(start: date, statistics: statistics),
            AnalysisOpenPeriod(start: date.addingTimeInterval(1800), statistics: statistics)]
        let chart = AnalysisActivityChartData(summary: summary, metric: .opened, now: date.addingTimeInterval(900), calendar: calendar)
        XCTAssertEqual(chart.bin(at: date.addingTimeInterval(1799))?.start, date)
        XCTAssertEqual(chart.bin(at: date.addingTimeInterval(1800))?.start, date.addingTimeInterval(1800))
        XCTAssertEqual(chart.bin(at: date.addingTimeInterval(1800))?.values, [nil, nil])
    }

    func testQuantityScaleStartsAtZeroAndHasIntegerTicks() {
        var statistics = AnalysisOpenStatistics()
        statistics.record(AnalysisOpenSnapshot(applications: [editor], windows: [editor.bundleIdentifier: Set((0..<31).map(String.init))]))
        var summary = summary()
        summary.openPeriods = [AnalysisOpenPeriod(start: date, statistics: statistics)]
        let chart = data(summary)
        XCTAssertEqual(chart.ticks.first, 0)
        XCTAssertGreaterThanOrEqual(chart.upperBound, 31)
        XCTAssertTrue(chart.ticks.allSatisfy { $0.rounded() == $0 })
        XCTAssertLessThanOrEqual(chart.ticks.count, 6)
    }
}
