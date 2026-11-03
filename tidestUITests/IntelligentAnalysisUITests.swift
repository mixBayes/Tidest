import XCTest

final class IntelligentAnalysisUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testStatisticsAreOptInAndCanBePausedWithoutCloudConfiguration() {
        let app = launchAnalysis()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["analysisEnableButton"].exists)
        XCTAssertEqual(app.staticTexts["analysisForegroundTime"].value as? String, "—")

        app.buttons["analysisEnableButton"].click()
        XCTAssertTrue(app.buttons["analysisPauseButton"].waitForExistence(timeout: 2))
        app.buttons["analysisPauseButton"].click()
        XCTAssertTrue(app.staticTexts["统计已暂停"].exists)
        app.buttons["analysisSettingsButton"].click()
        XCTAssertTrue(app.descendants(matching: .any)["analysisSettingsPanel"].waitForExistence(timeout: 2))
        let cloudToggle = app.checkBoxes["analysisCloudToggle"]
        XCTAssertTrue(cloudToggle.exists)
        XCTAssertEqual(cloudToggle.value as? String, "0")
        XCTAssertTrue(app.secureTextFields["analysisAPIKeyField"].exists)
        saveScreenshot(app, name: "analysis-settings-opt-in")
    }

    @MainActor
    func testInvalidModelSettingsShowAnInlineMessage() {
        let app = launchAnalysis()
        defer { app.terminate() }
        app.buttons["analysisSettingsButton"].click()
        let endpoint = app.textFields["analysisEndpointField"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 2))
        endpoint.click()
        endpoint.typeKey("a", modifierFlags: .command)
        endpoint.typeText("http://invalid.example/chat/completions")
        app.buttons["analysisSaveConfiguration"].click()
        XCTAssertTrue(app.staticTexts["analysisConfigurationMessage"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.dialogs.count, 0)
        XCTAssertTrue(app.windows.firstMatch.isEnabled)
    }

    @MainActor
    func testSampleAndSupportedLanguagesShowTheAnalysisWindow() {
        for (language, title) in [("zh-Hans", "智能分析"), ("zh-Hant", "智慧分析"),
                                  ("en", "Intelligent Analysis"), ("ja", "インテリジェント分析"), ("ko", "스마트 분석")] {
            let app = launchAnalysis(language: language, sample: true)
            XCTAssertTrue(app.windows[title].exists)
            XCTAssertTrue(app.buttons["analysisPauseButton"].exists)
            XCTAssertNotEqual(app.staticTexts["analysisForegroundTime"].value as? String, "—")
            XCTAssertTrue(app.windows[title].frame.contains(app.buttons["analysisSettingsButton"].frame))
            saveScreenshot(app, name: "analysis-\(language)")
            app.terminate()
        }
    }

    @MainActor
    func testSuggestionOpensAnUnassignedDraftBeforeAnyWindowCanBeMoved() {
        let app = launchAnalysis(sample: true)
        defer { app.terminate() }
        let button = app.buttons["analysisPreviewSuggestion"].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 2))
        let viewport = app.scrollViews.firstMatch
        for _ in 0..<6 where !button.isHittable { viewport.scroll(byDeltaX: 0, deltaY: -250) }
        XCTAssertTrue(button.isHittable)
        button.click()
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["multiLayoutRegion-1"].exists)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled, "A suggestion must wait for the user to choose windows")
        XCTAssertTrue(app.buttons["multiLayoutSaveTemplate"].exists)
        saveScreenshot(app, name: "analysis-suggestion-unassigned-draft")
        app.buttons["multiLayoutCancel"].click()
    }

    @MainActor
    func testAnalysisSettingsAreAccessibleFromTheMainSettingsWindow() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-settings", "--ui-preview-language=en"]
        app.launch()
        app.activate()
        defer { app.terminate() }
        let tab = app.buttons["analysisSettingsTab"]
        XCTAssertTrue(tab.waitForExistence(timeout: 5))
        XCTAssertTrue(tab.isHittable)
        tab.click()
        XCTAssertTrue(app.descendants(matching: .any)["analysisSettingsPanel"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.textFields["analysisEndpointField"].exists)
        XCTAssertEqual(app.checkBoxes["analysisCloudToggle"].value as? String, "0")
        XCTAssertTrue(app.windows.firstMatch.frame.contains(tab.frame))
        saveScreenshot(app, name: "analysis-main-settings-en")
    }

    @MainActor
    private func launchAnalysis(language: String = "zh-Hans", sample: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-analysis", "--ui-preview-language=\(language)"]
        if sample { app.launchArguments.append("--ui-preview-analysis-sample") }
        app.launch()
        app.activate()
        XCTAssertTrue(app.descendants(matching: .any)["intelligentAnalysisPanel"].waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func saveScreenshot(_ app: XCUIApplication, name: String) {
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
