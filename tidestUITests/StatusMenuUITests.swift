import XCTest

final class StatusMenuUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testFirstSelectionWorksWithLeftAndRightClickAndClosingDoesNotRevealSettings() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-settings", "--ui-preview-language=zh-Hans",
            "--ui-preview-granted-accessibility", "--ui-preview-granted-screen", "--ui-preview-update=up-to-date"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.windows["设置"].waitForExistence(timeout: 5))
        openPanel("showUsageGuide", in: app)
        XCTAssertTrue(app.windows["使用说明"].waitForExistence(timeout: 3))
        app.windows["设置"].buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(app.windows["设置"].waitForNonExistence(timeout: 2))

        var previousTitle = "使用说明"
        for rightClick in [false, true] {
            for (action, title) in [("showStatistics", "使用统计"), ("intelligentAnalysisMenuItem", "智能分析"),
                                    ("showAbout", "关于 Tidest"), ("showUsageGuide", "使用说明")] {
                openPanel(action, in: app, rightClick: rightClick)
                XCTAssertTrue(app.windows[title].waitForExistence(timeout: 3),
                              "A single selection must open \(title)")
                app.windows[previousTitle].buttons[XCUIIdentifierCloseWindow].click()
                // XCTest activation sends a reopen event, as can macOS when
                // bringing a menu panel forward. It must retain that panel.
                app.activate()
                XCTAssertTrue(app.windows[title].exists)
                XCTAssertFalse(app.windows["设置"].exists)
                previousTitle = title
            }
        }
        app.windows[previousTitle].buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(app.windows[previousTitle].waitForNonExistence(timeout: 2))
        XCTAssertFalse(app.windows["设置"].waitForExistence(timeout: 1))
    }

    @MainActor
    func testClosingAFloatingScreenshotDoesNotRevealSettingsOrPermissionGuide() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-screenshot", "--ui-preview-language=zh-Hans"]
        app.launch()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        XCTAssertTrue(overlay.waitForExistence(timeout: 5))
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.2, dy: 0.25))
            .press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: .init(dx: 0.7, dy: 0.65)))
        app.buttons["screenshotPin"].click()
        let floating = app.descendants(matching: .any)["screenshotPinnedImage"].firstMatch
        XCTAssertTrue(floating.waitForExistence(timeout: 3))
        app.activate()
        XCTAssertFalse(app.windows["设置"].exists)
        XCTAssertFalse(app.buttons["grantAccessibility"].exists)
        floating.buttons["screenshotFloatingClose"].click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.windows["设置"].waitForExistence(timeout: 1))
        XCTAssertFalse(app.buttons["grantAccessibility"].exists)
    }

    @MainActor
    private func openPanel(_ action: String, in app: XCUIApplication, rightClick: Bool = false) {
        let icon = app.descendants(matching: .any)["tidestMenuBarIcon"]
        XCTAssertTrue(icon.waitForExistence(timeout: 3))
        if rightClick { icon.rightClick() }
        else { icon.click() }
        let item = app.menuItems[action]
        XCTAssertTrue(item.waitForExistence(timeout: 3), "The status menu must contain \(action)")
        item.click()
    }
}
