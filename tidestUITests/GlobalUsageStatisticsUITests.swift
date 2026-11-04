import XCTest

final class GlobalUsageStatisticsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testStatisticsAreOptInAndSettingsOnlyContainLocalControls() {
        let app = launchGlobalUsage()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["globalUsageEnableButton"].exists)
        XCTAssertEqual(app.staticTexts["globalUsageForegroundTime"].value as? String, "—")
        app.buttons["globalUsageEnableButton"].click()
        app.buttons["globalUsagePauseButton"].click()
        XCTAssertTrue(app.staticTexts["统计已暂停"].exists)
        app.buttons["globalUsageSettingsButton"].click()
        XCTAssertTrue(app.descendants(matching: .any)["globalUsageSettingsPanel"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.checkBoxes["globalUsageStatisticsToggle"].exists)
        XCTAssertTrue(app.checkBoxes["globalUsagePauseToggle"].exists)
        XCTAssertTrue(app.buttons["globalUsageDeleteHistory"].exists)
        XCTAssertEqual(app.secureTextFields.count, 0)
        XCTAssertFalse(app.staticTexts["模型分析"].exists)
        saveScreenshot(app, name: "global-usage-settings")
    }

    @MainActor
    func testDeletingGlobalHistoryKeepsTidestActionCountsAndBothTabsWork() {
        let app = launchGlobalUsage(sample: true, actionSample: true)
        defer { app.terminate() }
        app.buttons["globalUsageSettingsButton"].click()
        app.buttons["globalUsageDeleteHistory"].click()
        app.buttons["取消"].click()
        app.buttons["完成"].click()
        XCTAssertEqual(app.staticTexts["globalUsageOpenedApplicationCount"].value as? String, "2")
        app.buttons["globalUsageSettingsButton"].click()
        app.buttons["globalUsageDeleteHistory"].click()
        app.buttons["globalUsageConfirmDeleteHistory"].click()
        app.buttons["完成"].click()
        XCTAssertEqual(app.staticTexts["globalUsageOpenedApplicationCount"].value as? String, "—")
        app.buttons["statisticsActionsTab"].click()
        XCTAssertEqual(app.staticTexts["statisticsToday"].value as? String, "21")
        XCTAssertEqual(app.staticTexts["statisticsTotal"].value as? String, "97")
        app.buttons["statisticsGlobalTab"].click()
        XCTAssertTrue(app.buttons["globalUsagePauseButton"].exists)
    }

    @MainActor
    func testMainSettingsHasNoAnalysisTab() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-settings", "--ui-preview-language=en"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["generalSettingsTab"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["analysisSettingsTab"].exists)
        XCTAssertEqual(app.secureTextFields.count, 0)
    }

    @MainActor
    func testSampleAndSupportedLanguagesShowGlobalUsageInStatistics() {
        for (language, title) in [("zh-Hans", "操作统计"), ("zh-Hant", "操作統計"),
                                  ("en", "Usage Statistics"), ("ja", "使用状況"), ("ko", "사용 통계")] {
            let app = launchGlobalUsage(language: language, sample: true)
            XCTAssertTrue(app.windows[title].exists)
            XCTAssertTrue(app.buttons["globalUsagePauseButton"].exists)
            XCTAssertNotEqual(app.staticTexts["globalUsageForegroundTime"].value as? String, "—")
            XCTAssertEqual(app.staticTexts["globalUsageOpenedApplicationCount"].value as? String, "2")
            XCTAssertEqual(app.staticTexts["globalUsageOpenedWindowCount"].value as? String, "3")
            XCTAssertEqual(app.staticTexts["globalUsagePeakWindowCount"].value as? String, "3")
            XCTAssertTrue(app.windows[title].frame.contains(app.buttons["globalUsageSettingsButton"].frame))
            saveScreenshot(app, name: "globalUsage-\(language)")
            app.terminate()
        }
    }

    @MainActor
    func testActivityChartIsVisibleAndMetricsKeepDailyCounts() {
        let app = launchGlobalUsage(sample: true)
        defer { app.terminate() }
        let chart = app.descendants(matching: .any)["globalUsageActivityChart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 3))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(chart.frame))
        XCTAssertTrue(app.staticTexts["使用变化"].exists)
        XCTAssertFalse(app.disclosureTriangles["globalUsageHalfHourStatistics"].exists)
        app.buttons["globalUsageChartMetric-duration"].click()
        XCTAssertEqual(app.staticTexts["globalUsageChartUnit"].value as? String, "分钟")
        app.buttons["globalUsageChartMetric-switches"].click()
        XCTAssertEqual(app.staticTexts["globalUsageChartUnit"].value as? String, "次数")
        app.buttons["globalUsageChartMetric-opened"].click()
        XCTAssertEqual(app.staticTexts["globalUsageOpenedWindowCount"].value as? String, "3")
        saveScreenshot(app, name: "globalUsage-activity-chart")
    }

    @MainActor
    func testDayNavigationUpdatesStatisticsAndStopsAtBothEnds() {
        let app = launchGlobalUsage(sample: true)
        defer { app.terminate() }
        let previous = app.buttons["globalUsagePreviousDay"]
        let next = app.buttons["globalUsageNextDay"]
        let selected = app.staticTexts["globalUsageSelectedDate"]
        let today = selected.value as? String
        XCTAssertNotNil(today)
        XCTAssertFalse(next.isEnabled)
        for _ in 0..<6 { previous.click() }
        XCTAssertFalse(previous.isEnabled)
        XCTAssertNotEqual(selected.value as? String, today)
        XCTAssertEqual(app.staticTexts["globalUsageForegroundTime"].value as? String, "—")
        XCTAssertFalse(app.buttons["globalUsagePreviewSuggestion"].exists)
        for _ in 0..<6 { next.click() }
        XCTAssertEqual(selected.value as? String, today)
        XCTAssertFalse(next.isEnabled)
        XCTAssertNotEqual(app.staticTexts["globalUsageForegroundTime"].value as? String, "—")
    }

    @MainActor
    private func launchGlobalUsage(language: String = "zh-Hans", sample: Bool = false, actionSample: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-statistics", "--ui-preview-global-usage", "--ui-preview-language=\(language)"]
        if sample { app.launchArguments.append("--ui-preview-global-usage-sample") }
        if actionSample { app.launchArguments.append("--ui-preview-statistics-sample") }
        app.launch()
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["globalUsageStatisticsPanel"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func saveScreenshot(_ app: XCUIApplication, name: String) {
        app.activate()
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
