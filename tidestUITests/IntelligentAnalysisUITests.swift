import XCTest

final class IntelligentAnalysisUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testStatisticsAreOptInAndCanBePausedWithoutModelConfiguration() {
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
        let modelToggle = app.checkBoxes["analysisModelToggle"]
        XCTAssertTrue(modelToggle.exists)
        XCTAssertEqual(modelToggle.value.map { String(describing: $0) }, "0")
        XCTAssertTrue(app.secureTextFields["analysisAPIKeyField"].exists)
        saveScreenshot(app, name: "analysis-settings-opt-in")
    }

    @MainActor
    func testSavedModelIsRequiredBeforeAnalysisCanBeEnabled() {
        let app = launchAnalysis()
        defer { app.terminate() }
        app.buttons["analysisSettingsButton"].click()
        let toggle = app.checkBoxes["analysisModelToggle"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 2))
        XCTAssertFalse(toggle.isEnabled)
        replaceText(app.textFields["analysisModelField"], with: "configured-model")
        let key = app.secureTextFields["analysisAPIKeyField"]
        key.click()
        key.typeText("test-only-preview-key")
        XCTAssertFalse(toggle.isEnabled, "Unsaved form values must not enable analysis")
        app.buttons["analysisSaveConfiguration"].click()
        XCTAssertTrue(toggle.isEnabled)
        XCTAssertEqual(toggle.value as? String, "0", "Saving the model is separate from allowing analysis")
        XCTAssertTrue(app.staticTexts["analysisActiveModel"].exists)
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
        endpoint.typeText("http://invalid.example")
        app.buttons["analysisSaveConfiguration"].click()
        XCTAssertTrue(app.staticTexts["analysisConfigurationMessage"].waitForExistence(timeout: 2))
        XCTAssertEqual(app.dialogs.count, 0)
        XCTAssertTrue(app.windows.firstMatch.isEnabled)
    }

    @MainActor
    func testProviderSelectionUsesOfficialAddressesAndSeparateSavedSettings() {
        let app = launchAnalysis()
        defer { app.terminate() }
        app.buttons["analysisSettingsButton"].click()
        let endpoint = app.textFields["analysisEndpointField"]
        let model = app.textFields["analysisModelField"]
        let key = app.secureTextFields["analysisAPIKeyField"]
        XCTAssertTrue(endpoint.waitForExistence(timeout: 2))
        XCTAssertEqual(endpoint.value as? String, "https://api.openai.com/v1")
        XCTAssertEqual(app.checkBoxes["analysisModelToggle"].value as? String, "0")

        replaceText(model, with: "configured-openai-model")
        key.click()
        key.typeText("test-only-openai-key")
        app.buttons["analysisSaveConfiguration"].click()
        XCTAssertTrue(app.staticTexts["已保存"].waitForExistence(timeout: 2))

        // This unsubmitted key must not travel to the next provider's form.
        key.click()
        key.typeText("unsaved-key-do-not-carry")
        selectProvider("DeepSeek", in: app)
        XCTAssertEqual(endpoint.value as? String, "https://api.deepseek.com")
        XCTAssertFalse(app.staticTexts["已保存"].exists)
        let emptyKeyValue = key.value as? String
        XCTAssertTrue(emptyKeyValue == nil || emptyKeyValue == "" || emptyKeyValue == key.placeholderValue)
        XCTAssertEqual(key.placeholderValue, "粘贴 API 密钥")

        replaceText(model, with: "configured-deepseek-model")
        key.click()
        key.typeText("test-only-deepseek-key")
        app.buttons["analysisSaveConfiguration"].click()
        selectProvider("OpenAI", in: app)
        XCTAssertEqual(endpoint.value as? String, "https://api.openai.com/v1")
        XCTAssertEqual(model.value as? String, "configured-openai-model")
        XCTAssertTrue(app.staticTexts["已保存"].exists)
        selectProvider("DeepSeek", in: app)
        XCTAssertEqual(model.value as? String, "configured-deepseek-model")
        saveScreenshot(app, name: "analysis-deepseek-settings")
    }

    @MainActor
    func testConnectionPreviewShowsInlineResultWithoutEnablingAnalysis() {
        let app = launchAnalysis()
        defer { app.terminate() }
        app.buttons["analysisSettingsButton"].click()
        selectProvider("DeepSeek", in: app)
        replaceText(app.textFields["analysisModelField"], with: "configured-deepseek-model")
        let key = app.secureTextFields["analysisAPIKeyField"]
        key.click()
        key.typeText("test-only-key")
        app.buttons["analysisTestConnection"].click()
        let result = app.staticTexts["analysisConnectionMessage"]
        XCTAssertTrue(result.waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["预览和测试不会连接模型服务。"].exists)
        XCTAssertEqual(app.checkBoxes["analysisModelToggle"].value as? String, "0")
        XCTAssertEqual(app.dialogs.count, 0)
        replaceText(app.textFields["analysisModelField"], with: "another-configured-model")
        XCTAssertFalse(result.exists, "Editing a draft must clear the old connection result")
    }

    @MainActor
    func testSampleAndSupportedLanguagesShowTheAnalysisWindow() {
        for (language, title) in [("zh-Hans", "智能分析"), ("zh-Hant", "智慧分析"),
                                  ("en", "Intelligent Analysis"), ("ja", "インテリジェント分析"), ("ko", "스마트 분석")] {
            let app = launchAnalysis(language: language, sample: true)
            XCTAssertTrue(app.windows[title].exists)
            XCTAssertTrue(app.buttons["analysisPauseButton"].exists)
            XCTAssertNotEqual(app.staticTexts["analysisForegroundTime"].value as? String, "—")
            XCTAssertEqual(app.staticTexts["analysisOpenedApplicationCount"].value as? String, "2")
            XCTAssertEqual(app.staticTexts["analysisOpenedWindowCount"].value as? String, "3")
            XCTAssertEqual(app.staticTexts["analysisPeakWindowCount"].value as? String, "3")
            XCTAssertTrue(app.windows[title].frame.contains(app.buttons["analysisSettingsButton"].frame))
            saveScreenshot(app, name: "analysis-\(language)")
            app.terminate()
        }
    }

    @MainActor
    func testActivityChartIsVisibleAndMetricsKeepDailyCounts() {
        let app = launchAnalysis(sample: true)
        defer { app.terminate() }
        let chart = app.descendants(matching: .any)["analysisActivityChart"].firstMatch
        XCTAssertTrue(chart.waitForExistence(timeout: 3))
        XCTAssertTrue(app.windows.firstMatch.frame.contains(chart.frame))
        XCTAssertTrue(app.staticTexts["使用变化"].exists)
        XCTAssertFalse(app.disclosureTriangles["analysisHalfHourStatistics"].exists)
        app.buttons["analysisChartMetric-duration"].click()
        XCTAssertEqual(app.staticTexts["analysisChartUnit"].value as? String, "分钟")
        app.buttons["analysisChartMetric-switches"].click()
        XCTAssertEqual(app.staticTexts["analysisChartUnit"].value as? String, "次数")
        app.buttons["analysisChartMetric-opened"].click()
        XCTAssertEqual(app.staticTexts["analysisOpenedWindowCount"].value as? String, "3")
        saveScreenshot(app, name: "analysis-activity-chart")
    }

    @MainActor
    func testDayNavigationUpdatesStatisticsAndStopsAtBothEnds() {
        let app = launchAnalysis(sample: true)
        defer { app.terminate() }
        let previous = app.buttons["analysisPreviousDay"]
        let next = app.buttons["analysisNextDay"]
        let selected = app.staticTexts["analysisSelectedDate"]
        let today = selected.value as? String
        XCTAssertNotNil(today)
        XCTAssertFalse(next.isEnabled)
        for _ in 0..<6 { previous.click() }
        XCTAssertFalse(previous.isEnabled)
        XCTAssertNotEqual(selected.value as? String, today)
        XCTAssertEqual(app.staticTexts["analysisForegroundTime"].value as? String, "—")
        XCTAssertFalse(app.buttons["analysisPreviewSuggestion"].exists)
        for _ in 0..<6 { next.click() }
        XCTAssertEqual(selected.value as? String, today)
        XCTAssertFalse(next.isEnabled)
        XCTAssertNotEqual(app.staticTexts["analysisForegroundTime"].value as? String, "—")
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
        saveScreenshot(app, name: "analysis-layout-suggestions")
        button.click()
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["multiLayoutRegion-1"].exists)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled, "A suggestion must wait for the user to choose windows")
        XCTAssertTrue(app.buttons["multiLayoutSaveTemplate"].exists)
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
        XCTAssertEqual(app.checkBoxes["analysisModelToggle"].value as? String, "0")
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
        app.activate()
        let attachment = XCTAttachment(screenshot: app.windows.firstMatch.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func selectProvider(_ title: String, in app: XCUIApplication) {
        let picker = app.popUpButtons["analysisProviderPicker"]
        XCTAssertTrue(picker.waitForExistence(timeout: 2))
        picker.click()
        XCTAssertFalse(app.menuItems["Claude"].exists)
        app.menuItems[title].click()
    }

    @MainActor
    private func replaceText(_ field: XCUIElement, with value: String) {
        XCTAssertTrue(field.exists)
        field.click()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(value)
    }
}
