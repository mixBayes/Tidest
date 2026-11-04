import XCTest

final class UsageStatisticsUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testEmptyStatistics() {
        let app = launchStatistics()
        defer { app.terminate() }
        XCTAssertEqual(app.staticTexts["statisticsToday"].value as? String, "0")
        XCTAssertEqual(app.staticTexts["statisticsTotal"].value as? String, "0")
        XCTAssertTrue(app.staticTexts["最近 7 天"].exists)
        XCTAssertTrue(app.descendants(matching: .any)["statisticsChart"].exists)
        saveScreenshot(app, name: "statistics-empty")
        app.buttons["statisticsExplanation"].click()
        XCTAssertTrue(app.descendants(matching: .any)["statisticsExplanationPanel"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["切换窗口、单窗布局、组合布局、停靠窗口和截图，每按一次快捷键计一次。"].exists)
        XCTAssertTrue(app.staticTexts["无需继续操作；取消或失败也计入，后续操作不重复计数。"].exists)
        saveScreenshot(app, name: "statistics-explanation")
    }

    @MainActor
    func testDarkStatistics() {
        let app = launchStatistics(sample: true, dark: true)
        defer { app.terminate() }
        XCTAssertEqual(app.staticTexts["statisticsToday"].value as? String, "21")
        saveScreenshot(app, name: "statistics-dark")
    }

    @MainActor
    func testSwitchingTabsFitsEachPageAndPreservesTheWindowTopCenter() {
        let app = launchStatistics(sample: true)
        defer { app.terminate() }
        let window = app.windows.firstMatch
        let actionsFrame = window.frame
        XCTAssertEqual(actionsFrame.width, 480, accuracy: 1)
        XCTAssertLessThan(actionsFrame.height, 450)
        app.buttons["statisticsGlobalTab"].click()
        expectation(for: NSPredicate { _, _ in abs(window.frame.width - 720) < 1 }, evaluatedWith: nil)
        waitForExpectations(timeout: 3)
        XCTAssertTrue(app.buttons["globalUsageSettingsButton"].exists)
        XCTAssertEqual(window.frame.midX, actionsFrame.midX, accuracy: 1)
        XCTAssertEqual(window.frame.minY, actionsFrame.minY, accuracy: 1)
        saveScreenshot(app, name: "statistics-global-expanded")

        app.buttons["statisticsActionsTab"].click()
        expectation(for: NSPredicate { _, _ in abs(window.frame.width - 480) < 1 }, evaluatedWith: nil)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(window.frame.height, actionsFrame.height, accuracy: 1)
        XCTAssertEqual(window.frame.midX, actionsFrame.midX, accuracy: 1)
        XCTAssertEqual(window.frame.minY, actionsFrame.minY, accuracy: 1)
        XCTAssertTrue(window.frame.contains(app.buttons["statisticsExplanation"].frame))
        saveScreenshot(app, name: "statistics-actions-compact")
    }

    @MainActor
    func testSampleCountsAndEverySupportedLanguageFitTheWindow() {
        for (language, title) in [("zh-Hans", "操作统计"), ("zh-Hant", "操作統計"),
                                  ("en", "Usage Statistics"), ("ja", "使用状況"), ("ko", "사용 통계")] {
            let app = launchStatistics(language: language, sample: true)
            defer { app.terminate() }
            XCTAssertTrue(app.windows[title].exists)
            XCTAssertEqual(app.staticTexts["statisticsToday"].value as? String, "21")
            XCTAssertEqual(app.staticTexts["statisticsTotal"].value as? String, "97")
            XCTAssertTrue(app.windows[title].frame.contains(app.staticTexts["statisticsSelectedDay"].frame))
            if language == "zh-Hans" {
                let chart = app.descendants(matching: .any)["statisticsChart"]
                chart.coordinate(withNormalizedOffset: CGVector(dx: 0.12, dy: 0.5)).hover()
                let selected = app.staticTexts["statisticsSelectedDay"]
                expectation(for: NSPredicate { _, _ in
                    (selected.value as? String)?.contains("8 次") == true
                }, evaluatedWith: nil)
                waitForExpectations(timeout: 3)
            }
            saveScreenshot(app, name: "statistics-\(language)")
        }
    }

    @MainActor
    private func launchStatistics(language: String = "zh-Hans", sample: Bool = false, dark: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-statistics", "--ui-preview-language=\(language)"]
        if sample { app.launchArguments.append("--ui-preview-statistics-sample") }
        if dark { app.launchArguments.append("--ui-preview-dark") }
        app.launch()
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["usageStatisticsPanel"].waitForExistence(timeout: 5))
        let window = app.windows.firstMatch
        XCTAssertTrue(app.buttons["statisticsActionsTab"].exists)
        let explanation = app.buttons["statisticsExplanation"]
        XCTAssertTrue(explanation.exists)
        XCTAssertTrue(window.frame.contains(explanation.frame))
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
