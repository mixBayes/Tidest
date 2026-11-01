import AppKit
import XCTest

final class ScreenshotUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testSelectAnnotateTextAndCopyAtOriginalResolution() throws {
        let clipboard = NSPasteboard.general.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        defer {
            let restored = clipboard.map { entries in
                let item = NSPasteboardItem()
                entries.forEach { item.setData($0.1, forType: $0.0) }
                return item
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(restored)
        }
        let app = launchPreview()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        selectRegion(in: overlay)
        XCTAssertTrue(app.buttons["screenshotTool3"].waitForExistence(timeout: 3))
        app.buttons["screenshotTool3"].click()
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.4))
            .press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(app.buttons["screenshotUndo"].isEnabled)
        app.buttons["screenshotUndo"].click()
        app.buttons["screenshotRedo"].click()
        app.buttons["screenshotTool5"].click()
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.35)).click()
        let field = app.textFields["screenshotTextInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.typeText("Tidest screenshot")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(overlay.exists, "Finishing a text label must leave the screenshot editor open")
        let attachment = XCTAttachment(screenshot: overlay.screenshot())
        attachment.name = "Screenshot selection and annotations"
        attachment.lifetime = .keepAlways
        add(attachment)
        app.buttons["screenshotCopy"].click()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        let png = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: png))
        let screen = try XCTUnwrap(NSScreen.main)
        XCTAssertEqual(CGFloat(image.pixelsWide), screen.frame.width * screen.backingScaleFactor * 0.5, accuracy: 4)
        XCTAssertEqual(CGFloat(image.pixelsHigh), screen.frame.height * screen.backingScaleFactor * 0.4, accuracy: 4)
    }

    @MainActor
    func testCancelSaveReturnsToEditorAndPinCanBeClosed() {
        let app = launchPreview()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        selectRegion(in: overlay)
        app.buttons["screenshotSave"].click()
        let saveDialog = app.windows["save-panel"]
        XCTAssertTrue(saveDialog.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(saveDialog.waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["screenshotPin"].isHittable)
        XCTAssertEqual(app.buttons["screenshotPin"].label, "悬浮")
        app.buttons["screenshotPin"].click()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        let pinned = app.windows["screenshotPinnedImage"]
        XCTAssertTrue(pinned.waitForExistence(timeout: 3))
        XCTAssertEqual(pinned.label, "悬浮")
        pinned.buttons[XCUIIdentifierCloseWindow].click()
        XCTAssertTrue(pinned.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testSaveWritesPNGToChosenLocation() throws {
        let filename = "tidest-screenshot-test-\(UUID().uuidString).png"
        let destination = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(filename)
        defer { try? FileManager.default.removeItem(at: destination) }
        let app = launchPreview()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        selectRegion(in: overlay)
        app.buttons["screenshotSave"].click()
        let dialog = app.windows["save-panel"]
        XCTAssertTrue(dialog.waitForExistence(timeout: 3))
        dialog.typeKey("g", modifierFlags: [.command, .shift])
        let folder = dialog.sheets["GoToWindow"].textFields["PathTextField"]
        XCTAssertTrue(folder.waitForExistence(timeout: 3))
        folder.typeKey("a", modifierFlags: .command)
        folder.typeText("/private/tmp")
        folder.typeKey(.return, modifierFlags: [])
        let name = dialog.textFields["saveAsNameTextField"]
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText(filename)
        dialog.buttons["OKButton"].click()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        let png = try Data(contentsOf: destination)
        XCTAssertEqual(Array(png.prefix(8)), [137, 80, 78, 71, 13, 10, 26, 10])
        XCTAssertGreaterThan(try XCTUnwrap(NSBitmapImageRep(data: png)).pixelsWide, 100)
    }

    @MainActor
    func testClickWindowThenEscapeCancelsWithoutChangingClipboard() {
        let changeCount = NSPasteboard.general.changeCount
        let app = launchPreview()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        overlay.hover()
        let hover = XCTAttachment(screenshot: overlay.screenshot())
        hover.name = "Automatic window highlight"
        hover.lifetime = .keepAlways
        add(hover)
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.4, dy: 0.4)).click()
        XCTAssertTrue(app.buttons["screenshotCopy"].waitForExistence(timeout: 3))
        let toolbar = XCTAttachment(screenshot: overlay.screenshot())
        toolbar.name = "Selected window and default toolbar"
        toolbar.lifetime = .keepAlways
        add(toolbar)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        XCTAssertEqual(NSPasteboard.general.changeCount, changeCount)
    }

    @MainActor
    func testToolOptionsAppearOnlyForSelectedToolAndMosaicHasOwnStrength() {
        let app = launchPreview()
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        selectRegion(in: overlay)
        let secondary = app.descendants(matching: .any)["screenshotOptionsToolbar"].firstMatch
        XCTAssertFalse(secondary.exists)
        capture(overlay, name: "Square icon-only main toolbar")
        for (tool, prefix) in [(1, "screenshotStrokeWidth"), (2, "screenshotStrokeWidth"), (3, "screenshotStrokeWidth"), (4, "screenshotStrokeWidth"), (5, "screenshotFontSize"), (6, "screenshotMosaicStrength")] {
            app.buttons["screenshotTool\(tool)"].click()
            XCTAssertTrue(secondary.waitForExistence(timeout: 2))
            for index in 0..<3 { XCTAssertTrue(app.buttons["\(prefix)\(index)"].exists) }
            XCTAssertEqual(app.buttons["screenshotColor0"].exists, tool != 6)
            capture(overlay, name: "Tool \(tool) secondary options")
        }
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.46, dy: 0.31))
            .press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.66, dy: 0.48)))
        app.buttons["screenshotTool0"].click()
        XCTAssertTrue(secondary.waitForNonExistence(timeout: 2))
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.56, dy: 0.4)).click()
        XCTAssertTrue(app.buttons["screenshotMosaicStrength2"].waitForExistence(timeout: 2))
        app.buttons["screenshotMosaicStrength2"].click()
        capture(overlay, name: "Strong mosaic on selected annotation")
        app.typeKey(.escape, modifierFlags: [])
    }

    @MainActor
    private func capture(_ overlay: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: overlay.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchPreview() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-screenshot", "--ui-preview-language=zh-Hans"]
        app.launch()
        XCTAssertTrue(app.descendants(matching: .any)["screenshotOverlay"].firstMatch.waitForExistence(timeout: 5))
        return app
    }

    @MainActor
    private func selectRegion(in overlay: XCUIElement) {
        overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25))
            .press(forDuration: 0.1, thenDragTo: overlay.coordinate(withNormalizedOffset: CGVector(dx: 0.7, dy: 0.65)))
    }
}
