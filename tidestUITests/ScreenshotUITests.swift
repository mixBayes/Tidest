import AppKit
import XCTest

final class ScreenshotUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testScreenshotToolbarHoverShowsAVisibleTooltip() throws {
        let app = launchPreview(fullDisplay: true)
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
        app.buttons["screenshotTool1"].hover()
        let tip = app.descendants(matching: .helpTag)["screenshotTooltip"]
        let exists = tip.waitForExistence(timeout: 5)
        XCTAssertTrue(exists, "Hovering a screenshot tool must show a visible help tag")
        let screenshot = XCUIScreen.main.screenshot()
        let screen = XCTAttachment(screenshot: screenshot)
        screen.name = "Screenshot toolbar hover tooltip on screen"
        screen.lifetime = .keepAlways
        add(screen)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: screenshot.pngRepresentation))
        let display = try XCTUnwrap(NSScreen.main)
        let sx = CGFloat(bitmap.pixelsWide) / display.frame.width
        let sy = CGFloat(bitmap.pixelsHigh) / display.frame.height
        let color = try XCTUnwrap(bitmap.colorAt(x: Int((tip.frame.minX + 4) * sx), y: Int(tip.frame.midY * sy))?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(color.redComponent, 0.3, "The dark tooltip must render above the frozen image, not merely exist behind it")
        app.buttons["screenshotTool1"].click()
        app.buttons["screenshotColor0"].hover()
        XCTAssertTrue(tip.waitForExistence(timeout: 3))
        XCTAssertEqual(tip.label, "Red")
        capture(overlay, name: "Secondary toolbar with visible tooltip")
    }

    @MainActor
    func testScreenshotTooltipWorksWhileAnotherApplicationIsActive() {
        let app = launchPreview(fullDisplay: true)
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
        let target = app.buttons["screenshotTool2"].frame
        let finder = XCUIApplication(bundleIdentifier: "com.apple.finder")
        finder.activate()
        finder.coordinate(withNormalizedOffset: .zero).withOffset(
            .init(dx: target.midX - finder.frame.minX, dy: target.midY - finder.frame.minY)).hover()
        let tip = app.descendants(matching: .helpTag)["screenshotTooltip"]
        XCTAssertTrue(tip.waitForExistence(timeout: 3))
        XCTAssertEqual(tip.label, "Ellipse")
        XCTAssertEqual(finder.state, .runningForeground, "Showing a tooltip must not activate Tidest")
        capture(overlay, name: "Tooltip while another application stays active")
    }

    @MainActor
    func testCopyButtonToastAndCommandCClipboardOutput() {
        let restore = preserveClipboard()
        defer { restore() }
        var buttonOutput: Data?
        for keyboard in [false, true] {
            let app = launchPreview()
            let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
            overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
            let changeCount = NSPasteboard.general.changeCount
            if keyboard { app.typeKey("c", modifierFlags: .command) }
            else { app.buttons["screenshotCopy"].click() }
            if !keyboard {
                let toast = app.staticTexts["screenshotCopyToastMessage"]
                XCTAssertTrue(toast.exists)
                XCTAssertEqual(toast.value as? String, "Copied to Clipboard")
            }
            // XCTest can return several seconds after a key event closes its
            // target. The recording checks the 1.5 s keyboard toast; assert
            // the persistent clipboard result here instead of missing it.
            XCTAssertGreaterThan(NSPasteboard.general.changeCount, changeCount)
            let output = NSPasteboard.general.data(forType: .png)
            XCTAssertNotNil(output)
            if keyboard { XCTAssertEqual(output, buttonOutput) }
            else { buttonOutput = output }
            XCTAssertTrue(overlay.waitForNonExistence(timeout: 2))
            app.terminate()
        }
    }

    @MainActor
    func testFloatingActionsStayInsideWindow() throws {
        let app = launchPreview()
        defer { app.terminate() }
        selectRegion(in: app.descendants(matching: .any)["screenshotOverlay"].firstMatch)
        app.buttons["screenshotPin"].click()
        let floating = app.descendants(matching: .any)["screenshotPinnedImage"].firstMatch
        XCTAssertTrue(floating.waitForExistence(timeout: 3))
        let copy = floating.buttons["screenshotFloatingCopy"]
        let save = floating.buttons["screenshotFloatingSave"]
        XCTAssertTrue(try XCTUnwrap(NSScreen.main).visibleFrame.contains(floating.frame))
        let screen = XCTAttachment(screenshot: floating.screenshot())
        screen.name = "Floating action placement on screen"
        screen.lifetime = .keepAlways
        add(screen)
        let geometry = XCTAttachment(string: "window: \(floating.frame), copy: \(copy.frame), save: \(save.frame)")
        geometry.name = "Floating action screen geometry"
        geometry.lifetime = .keepAlways
        add(geometry)
        XCTAssertTrue(floating.frame.contains(copy.frame), "Copy must stay inside its floating window")
        XCTAssertTrue(floating.frame.contains(save.frame), "Save must stay inside its floating window")
        XCTAssertEqual(copy.frame.midY, save.frame.midY, accuracy: 1)
        let header = floating.descendants(matching: .any)["screenshotFloatingHeader"].firstMatch
        XCTAssertTrue(header.frame.contains(copy.frame))
        XCTAssertTrue(header.frame.contains(save.frame))
        XCTAssertEqual(header.frame.height, 44, accuracy: 1)
        XCTAssertEqual(copy.frame.midY, header.frame.midY, accuracy: 1)
        XCTAssertEqual(floating.buttons["screenshotFloatingClose"].frame.midY, header.frame.midY, accuracy: 1)
        copy.hover()
        let tip = app.descendants(matching: .helpTag)["screenshotTooltip"]
        XCTAssertTrue(tip.waitForExistence(timeout: 3))
        XCTAssertEqual(tip.label, "Copy")
    }

    @MainActor
    func testFullDisplaySelectionKeepsToolbarAtBottomAndHandlesInteractive() throws {
        let restore = preserveClipboard()
        defer { restore() }
        let app = launchPreview(fullDisplay: true)
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        capture(overlay, name: "Initial full display highlight before any click")
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
        let toolbar = app.descendants(matching: .any)["screenshotToolbar"].firstMatch
        XCTAssertTrue(toolbar.waitForExistence(timeout: 3))
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.size == overlay.frame.size })
        let originalFrame = toolbar.frame
        XCTAssertEqual(toolbar.frame.midX, overlay.frame.midX, accuracy: 1)
        XCTAssertEqual(toolbar.frame.maxY, overlay.frame.maxY - screen.safeAreaInsets.bottom - 20, accuracy: 1)
        capture(overlay, name: "Full display selection and bottom centered toolbar")
        let secondary = app.descendants(matching: .any)["screenshotOptionsToolbar"].firstMatch
        for tool in [1, 5, 6] {
            app.buttons["screenshotTool\(tool)"].click()
            XCTAssertTrue(secondary.waitForExistence(timeout: 2))
            XCTAssertEqual(toolbar.frame, originalFrame)
            XCTAssertLessThan(secondary.frame.maxY, toolbar.frame.minY)
        }
        capture(overlay, name: "Full display options above the main toolbar")
        // The corner tip resizes both axes. Farther down the vertical arm, only width changes.
        let corner = overlay.coordinate(withNormalizedOffset: .zero)
            .withOffset(.init(dx: overlay.frame.width - 3, dy: 3))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(.init(dx: -80, dy: 60)))
        XCTAssertEqual(toolbar.frame, originalFrame)
        app.buttons["screenshotCopy"].click()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        let png = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
        let image = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(CGFloat(image.pixelsWide), (screen.frame.width - 80) * screen.backingScaleFactor, accuracy: 4)
        XCTAssertEqual(CGFloat(image.pixelsHigh), (screen.frame.height - 60) * screen.backingScaleFactor, accuracy: 4)
    }

    @MainActor
    func testTextDraftGrowsShrinksAndEscapeKeepsTheScreenshotOpen() {
        let app = launchPreview(fullDisplay: true)
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
        let toolbar = app.descendants(matching: .any)["screenshotToolbar"].firstMatch
        app.buttons["screenshotTool5"].click()
        let insertion = overlay.coordinate(withNormalizedOffset: .init(dx: 0.4, dy: 0.4))
        insertion.click()
        let field = app.textViews["screenshotTextInput"]
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        let initialWidth = field.frame.width
        XCTAssertEqual(initialWidth, 120, accuracy: 1)
        let initialHeight = field.frame.height
        capture(overlay, name: "Rounded light gray 120 px text draft")
        field.typeText("Tidest screenshot notes grow with the text")
        XCTAssertGreaterThan(field.frame.width, initialWidth + 60)
        capture(overlay, name: "Text draft expands to fit its contents")
        field.typeText(String(repeating: " longer text", count: 15))
        XCTAssertLessThanOrEqual(field.frame.maxX, overlay.frame.maxX)
        XCTAssertEqual(field.frame.maxX, overlay.frame.maxX, accuracy: 1)
        XCTAssertGreaterThan(field.frame.height, initialHeight + 15)
        capture(overlay, name: "Long text wraps with every line visible")
        field.typeKey("a", modifierFlags: .command)
        field.typeText("Short")
        XCTAssertEqual(field.frame.width, initialWidth, accuracy: 1)
        field.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 2))
        XCTAssertTrue(overlay.exists)
        XCTAssertTrue(toolbar.exists)
        capture(overlay, name: "Escape discards the draft and keeps the screenshot")

        insertion.click()
        XCTAssertTrue(field.waitForExistence(timeout: 2))
        field.typeText("Cancel after changing the font")
        app.buttons["screenshotFontSize2"].click()
        capture(overlay, name: "Text draft at 32 pt")
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(field.waitForNonExistence(timeout: 2))
        XCTAssertTrue(overlay.exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testWrappedTextPreviewAndCopyKeepTheWholeText() throws {
        let restore = preserveClipboard()
        defer { restore() }
        let app = launchPreview(fullDisplay: true)
        defer { app.terminate() }
        let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)).click()
        app.buttons["screenshotTool5"].click()
        overlay.coordinate(withNormalizedOffset: .init(dx: 0.75, dy: 0.4)).click()
        let input = app.textViews["screenshotTextInput"]
        XCTAssertTrue(input.waitForExistence(timeout: 2))
        let initialHeight = input.frame.height
        let text = "FIRST Tidest keeps all text visible while typing and wraps at the right edge. The final words remain visible through to the LAST."
        input.typeText(text)
        XCTAssertEqual(input.value as? String, text)
        XCTAssertGreaterThan(input.frame.height, initialHeight + 15)
        capture(overlay, name: "All wrapped text visible during editing FIRST to LAST")
        input.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(input.waitForNonExistence(timeout: 2))
        XCTAssertTrue(overlay.exists)
        capture(overlay, name: "Wrapped annotation after committing FIRST to LAST")
        app.buttons["screenshotCopy"].click()
        XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
        let png = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "Copied PNG containing every wrapped line FIRST to LAST"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    func testSelectAnnotateTextAndCopyAtOriginalResolution() throws {
        let restore = preserveClipboard()
        defer { restore() }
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
        let field = app.textViews["screenshotTextInput"]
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
        let pinned = app.descendants(matching: .any)["screenshotPinnedImage"].firstMatch
        XCTAssertTrue(pinned.waitForExistence(timeout: 3))
        XCTAssertEqual(pinned.label, "Tidest · 悬浮")
        pinned.buttons["screenshotFloatingClose"].click()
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
    func testDoubleClickCopiesDetectedWindowAndSelectedRegion() throws {
        let restore = preserveClipboard()
        defer { restore() }
        let screen = try XCTUnwrap(NSScreen.main)
        for useRegion in [false, true] {
            let app = launchPreview()
            defer { app.terminate() }
            let overlay = app.descendants(matching: .any)["screenshotOverlay"].firstMatch
            if useRegion { selectRegion(in: overlay) }
            let changeCount = NSPasteboard.general.changeCount
            overlay.coordinate(withNormalizedOffset: .init(dx: 0.6, dy: 0.4)).doubleClick()
            let toast = app.staticTexts["screenshotCopyToastMessage"]
            XCTAssertTrue(toast.exists)
            XCTAssertEqual(toast.value as? String, "Copied to Clipboard")
            let feedback = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
            feedback.name = "Copy toast after screenshot double click"
            feedback.lifetime = .keepAlways
            add(feedback)
            XCTAssertTrue(overlay.waitForNonExistence(timeout: 3))
            XCTAssertGreaterThan(NSPasteboard.general.changeCount, changeCount)
            let png = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
            let bitmap = try XCTUnwrap(NSBitmapImageRep(data: png))
            XCTAssertEqual(CGFloat(bitmap.pixelsWide), screen.frame.width * screen.backingScaleFactor * (useRegion ? 0.5 : 0.62), accuracy: 4)
            XCTAssertEqual(CGFloat(bitmap.pixelsHigh), screen.frame.height * screen.backingScaleFactor * (useRegion ? 0.4 : 0.6), accuracy: 4)
            app.terminate()
        }
    }

    @MainActor
    func testFloatingWindowCopiesOriginalPixelsAndSavesWithoutClosing() throws {
        let restore = preserveClipboard()
        defer { restore() }
        let filename = "tidest-floating-test-\(UUID().uuidString).png"
        let destination = URL(fileURLWithPath: "/private/tmp").appendingPathComponent(filename)
        defer { try? FileManager.default.removeItem(at: destination) }
        let app = launchPreview()
        defer { app.terminate() }
        selectRegion(in: app.descendants(matching: .any)["screenshotOverlay"].firstMatch)
        app.buttons["screenshotPin"].click()
        let floating = app.descendants(matching: .any)["screenshotPinnedImage"].firstMatch
        XCTAssertTrue(floating.waitForExistence(timeout: 3))
        capture(floating, name: "Branded floating window with Copy and Save")
        XCTAssertTrue(floating.images["screenshotFloatingBrandIcon"].exists)
        XCTAssertEqual(floating.staticTexts["screenshotFloatingTitle"].value as? String, "悬浮")
        let copy = floating.buttons["screenshotFloatingCopy"]
        let save = floating.buttons["screenshotFloatingSave"]
        // AppKit expands toolbar accessibility hit frames by 1pt per edge;
        // native view tests separately check the exact 36×36 button frame.
        XCTAssertEqual(copy.frame.width, 36, accuracy: 2)
        XCTAssertEqual(copy.frame.height, 36, accuracy: 2)
        XCTAssertEqual(save.frame.size, copy.frame.size)
        copy.click()
        XCTAssertTrue(floating.exists)
        let toast = app.staticTexts["screenshotCopyToastMessage"]
        XCTAssertTrue(toast.exists)
        XCTAssertEqual(toast.value as? String, "Copied to Clipboard")
        let feedback = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        feedback.name = "Copy toast and fixed floating header"
        feedback.lifetime = .keepAlways
        add(feedback)
        let original = try XCTUnwrap(NSPasteboard.general.data(forType: .png))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: original))
        let screen = try XCTUnwrap(NSScreen.main)
        XCTAssertEqual(CGFloat(bitmap.pixelsWide), screen.frame.width * screen.backingScaleFactor * 0.5, accuracy: 4)
        XCTAssertEqual(CGFloat(bitmap.pixelsHigh), screen.frame.height * screen.backingScaleFactor * 0.4, accuracy: 4)

        let originalWidth = floating.frame.width
        let corner = floating.coordinate(withNormalizedOffset: .init(dx: 1, dy: 1)).withOffset(.init(dx: -1, dy: -1))
        corner.press(forDuration: 0.1, thenDragTo: corner.withOffset(.init(dx: -140, dy: -90)))
        XCTAssertLessThan(floating.frame.width, originalWidth - 50)
        let changeCount = NSPasteboard.general.changeCount
        floating.typeKey("c", modifierFlags: .command)
        XCTAssertTrue(toast.exists)
        XCTAssertGreaterThan(NSPasteboard.general.changeCount, changeCount)
        XCTAssertEqual(NSPasteboard.general.data(forType: .png), original, "Resizing the floating window must not resize its exported image")
        XCTAssertTrue(toast.waitForNonExistence(timeout: 3))

        save.click()
        let dialog = floating.sheets.firstMatch
        XCTAssertTrue(dialog.waitForExistence(timeout: 3))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 3))
        XCTAssertTrue(floating.exists)
        floating.typeKey("s", modifierFlags: .command)
        XCTAssertTrue(dialog.waitForExistence(timeout: 3))
        dialog.typeKey("g", modifierFlags: [.command, .shift])
        let folder = app.textFields["PathTextField"]
        XCTAssertTrue(folder.waitForExistence(timeout: 3))
        folder.typeKey("a", modifierFlags: .command)
        folder.typeText("/private/tmp")
        folder.typeKey(.return, modifierFlags: [])
        let name = dialog.textFields["saveAsNameTextField"]
        name.click()
        name.typeKey("a", modifierFlags: .command)
        name.typeText(filename)
        dialog.buttons["OKButton"].click()
        XCTAssertTrue(dialog.waitForNonExistence(timeout: 3))
        XCTAssertTrue(floating.exists)
        XCTAssertEqual(try Data(contentsOf: destination), original)
        capture(floating, name: "Floating image after resize and save")
        floating.buttons["screenshotFloatingClose"].click()
        XCTAssertTrue(floating.waitForNonExistence(timeout: 3))
    }

    @MainActor
    private func preserveClipboard() -> () -> Void {
        let clipboard = NSPasteboard.general.pasteboardItems?.map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        } ?? []
        return {
            let restored = clipboard.map { entries in
                let item = NSPasteboardItem()
                entries.forEach { item.setData($0.1, forType: $0.0) }
                return item
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.writeObjects(restored)
        }
    }

    @MainActor
    private func capture(_ overlay: XCUIElement, name: String) {
        let attachment = XCTAttachment(screenshot: overlay.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func launchPreview(fullDisplay: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-screenshot", "--ui-preview-language=zh-Hans"]
        if fullDisplay { app.launchArguments.append("--ui-preview-screenshot-full-display") }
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
