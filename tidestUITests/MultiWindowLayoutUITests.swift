import XCTest

final class MultiWindowLayoutUITests: XCTestCase {
    override func setUpWithError() throws { continueAfterFailure = false }

    @MainActor
    func testDraggingCardsSwapsWindowChoicesWithoutOpeningThePicker() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        let left = app.buttons["multiLayoutRegion-0"]
        let right = app.buttons["multiLayoutRegion-1"]
        let originalFrames = [left.frame, right.frame]
        let card = app.descendants(matching: .any)["multiLayoutCard-0"].firstMatch
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: right.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)))
        XCTAssertTrue(left.label.contains("示例窗口 2"))
        XCTAssertTrue(right.label.contains("示例窗口 1"))
        XCTAssertEqual([left.frame, right.frame], originalFrames)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        keepScreenshot("drag-swap-window-choices", in: app)
    }

    @MainActor
    func testDraggingLargeLeftRegionToRightKeepsWidthAndAllWindowChoices() {
        let app = launch()
        app.buttons["multiLayoutStart-largeLeft"].click()
        for index in 0..<3 { assign(region: index, windowIndex: index, in: app) }
        let originalLarge = app.buttons["multiLayoutRegion-0"].frame
        let area = regions(app).allElementsBoundByIndex.reduce(CGRect.null) { $0.union($1.frame) }
        let card = app.descendants(matching: .any)["multiLayoutCard-0"].firstMatch
        let canvas = app.descendants(matching: .any)["multiLayoutCanvas"].firstMatch
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.99, dy: 0.5)))
        let leftTop = app.buttons["multiLayoutRegion-0"]
        let right = app.buttons["multiLayoutRegion-1"]
        let leftBottom = app.buttons["multiLayoutRegion-2"]
        XCTAssertTrue(leftTop.label.contains("示例窗口 2"))
        XCTAssertTrue(leftBottom.label.contains("示例窗口 3"))
        XCTAssertTrue(right.label.contains("示例窗口 1"))
        XCTAssertEqual(right.frame.width, originalLarge.width, accuracy: 1)
        XCTAssertEqual(right.frame.height, originalLarge.height, accuracy: 1)
        XCTAssertEqual(leftTop.frame.minX, originalLarge.minX, accuracy: 1)
        XCTAssertEqual(leftTop.frame.maxY, leftBottom.frame.minY, accuracy: 1)
        XCTAssertEqual(leftTop.frame.maxX, right.frame.minX, accuracy: 1)
        XCTAssertEqual(leftBottom.frame.maxX, right.frame.minX, accuracy: 1)
        XCTAssertEqual(right.frame.maxX, area.maxX, accuracy: 1)
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
        keepScreenshot("drag-large-region-to-right", in: app)
    }

    @MainActor
    func testDraggingEmptyRegionToBottomThenClickingStillOpensWindowPicker() {
        let app = launch()
        app.buttons["multiLayoutStart-largeLeft"].click()
        let area = regions(app).allElementsBoundByIndex.reduce(CGRect.null) { $0.union($1.frame) }
        let card = app.descendants(matching: .any)["multiLayoutCard-0"].firstMatch
        let canvas = app.descendants(matching: .any)["multiLayoutCanvas"].firstMatch
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.99)))
        let bottom = app.buttons["multiLayoutRegion-2"]
        XCTAssertTrue(bottom.waitForExistence(timeout: 2), "Wait for the card to land before reading the normal editor")
        XCTAssertEqual(regions(app).count, 3)
        let settled = NSPredicate { _, _ in
            abs(bottom.frame.width - area.width) < 1 && abs(bottom.frame.height - area.height / 2) < 1
        }
        expectation(for: settled, evaluatedWith: bottom)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(bottom.frame.width, area.width, accuracy: 1)
        XCTAssertEqual(bottom.frame.height, area.height / 2, accuracy: 1)
        XCTAssertEqual(bottom.frame.maxY, area.maxY, accuracy: 1)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        let movedCard = app.descendants(matching: .any)["multiLayoutCard-2"].firstMatch
        movedCard.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click()
        XCTAssertTrue(app.textFields["multiLayoutWindowSearch"].waitForExistence(timeout: 2))
    }

    @MainActor
    func testDroppingOutsideTheLayoutCancelsAndKeepsBothWindowChoices() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        let before = regions(app).allElementsBoundByIndex.map(\.frame)
        let card = app.descendants(matching: .any)["multiLayoutCard-0"].firstMatch
        // The menu-bar strip is outside the usable area, even on a single screen.
        let outside = card.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: 0, dy: before[0].minY - card.frame.minY - 8))
        card.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.15, thenDragTo: outside)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].waitForExistence(timeout: 2),
                      "The canceled card must finish returning before the normal editor is restored")
        XCTAssertEqual(regions(app).allElementsBoundByIndex.map(\.frame), before)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 1"))
        XCTAssertTrue(app.buttons["multiLayoutRegion-1"].label.contains("示例窗口 2"))
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
    }

    @MainActor
    func testWindowPreviewStaysAlignedWhileHoveringSearchingAndUsingArrowKeys() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-multi-layout", "--ui-preview-language=zh-Hans", "--ui-preview-thumbnails"]
        app.launch()
        app.activate()
        let region = app.buttons["multiLayoutRegion-0"]
        XCTAssertTrue(region.waitForExistence(timeout: 5))
        region.click()
        // The accessibility group's frame includes descendants outside the visible picker.
        // The search field stays inside the picker and provides a stable horizontal reference.
        let search = app.textFields["multiLayoutWindowSearch"]
        let preview = app.descendants(matching: .any)["multiLayoutWindowPreview"].firstMatch
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertTrue(search.exists)
        let searchFrame = search.frame
        let image = app.descendants(matching: .any)["multiLayoutWindowPreviewImage"].firstMatch
        XCTAssertTrue(image.waitForExistence(timeout: 3))
        XCTAssertEqual(image.frame.width / image.frame.height, 4.0 / 3.0, accuracy: 0.02)
        XCTAssertLessThanOrEqual(image.frame.width, 320)
        XCTAssertLessThanOrEqual(image.frame.height, 240)
        XCTAssertGreaterThan(image.frame.minX, searchFrame.maxX)
        let original = preview.frame
        app.buttons["multiLayoutWindow-1"].hover()
        let second = NSPredicate(format: "label CONTAINS %@", "示例窗口 2")
        expectation(for: second, evaluatedWith: preview)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(search.frame, searchFrame)
        XCTAssertEqual(preview.frame.minX, original.minX, accuracy: 1)
        XCTAssertEqual(image.frame.width / image.frame.height, 9.0 / 16.0, accuracy: 0.02)
        keepScreenshot("window-preview-portrait", in: app)
        app.typeKey(.downArrow, modifierFlags: [])
        let third = NSPredicate(format: "label CONTAINS %@", "示例窗口 3")
        expectation(for: third, evaluatedWith: preview)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(search.frame, searchFrame)
        XCTAssertEqual(preview.frame.minX, original.minX, accuracy: 1)
        XCTAssertEqual(image.frame.width / image.frame.height, 4.0 / 3.0, accuracy: 0.02)
        keepScreenshot("window-preview-landscape", in: app)
        app.buttons["multiLayoutRefreshWindows"].click()
        XCTAssertTrue(preview.exists)
        search.click()
        search.typeText("示例窗口 8")
        let eighth = NSPredicate(format: "label CONTAINS %@", "示例窗口 8")
        expectation(for: eighth, evaluatedWith: preview)
        waitForExpectations(timeout: 3)
        XCTAssertEqual(search.frame, searchFrame)
        XCTAssertEqual(preview.frame.minX, original.minX, accuracy: 1)
        XCTAssertEqual(image.frame.width / image.frame.height, 9.0 / 16.0, accuracy: 0.02)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(preview.exists)
        app.buttons["multiLayoutRegion-1"].click()
        XCTAssertTrue(preview.waitForExistence(timeout: 3))
        XCTAssertLessThan(image.frame.maxX, search.frame.minX, "The preview should use the left side near the right screen edge")
        keepScreenshot("window-preview-left-side", in: app)
    }

    @MainActor
    func testInlineStartingLayoutsAndBlankEditor() {
        let app = launch()
        XCTAssertEqual(regions(app).count, 2)
        let starts = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "multiLayoutStart-"))
        XCTAssertEqual(starts.count, 4)
        XCTAssertFalse(app.menuButtons["multiLayoutDisplay"].exists)
        XCTAssertFalse(app.menuButtons["multiLayoutMore"].exists)
        XCTAssertFalse(app.buttons["multiLayoutReset"].isEnabled)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        app.buttons["multiLayoutBlank"].click()
        XCTAssertEqual(regions(app).count, 1)
        revealSplit(region: 0, edge: "left", in: app).click()
        XCTAssertEqual(regions(app).count, 2)
        revealSplit(region: 0, edge: "bottom", in: app).click()
        XCTAssertEqual(regions(app).count, 3)
        app.buttons["multiLayoutReset"].click()
        XCTAssertEqual(regions(app).count, 2)
        XCTAssertFalse(app.buttons["multiLayoutReset"].isEnabled)
    }

    @MainActor
    func testHoverMovesControlsInsteadOfKeepingThemOnTheClickedRegion() {
        let app = launch()
        let left = app.buttons["multiLayoutRegion-0"]
        let right = app.buttons["multiLayoutRegion-1"]
        left.hover()
        XCTAssertTrue(app.buttons["multiLayoutDelete-0"].waitForExistence(timeout: 2))
        XCTAssertEqual(splitButtons(app).count, 0)
        XCTAssertTrue(revealSplit(region: 0, edge: "left", in: app).isHittable)
        left.click()
        XCTAssertTrue(app.textFields["multiLayoutWindowSearch"].waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
        right.hover()
        XCTAssertTrue(app.buttons["multiLayoutDelete-1"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["multiLayoutDelete-0"].exists)
        XCTAssertFalse(app.buttons["multiLayoutSplit-0-left"].exists)
        XCTAssertEqual(splitButtons(app).count, 0)
        keepScreenshot("edge-guides-buttons-hidden", in: app)
    }

    @MainActor
    func testOnlyNearbyEdgeButtonAppearsAndRetractsWhenLeaving() {
        let app = launch()
        for edge in ["left", "top", "right", "bottom"] {
            let button = revealSplit(region: 1, edge: edge, in: app)
            XCTAssertEqual(splitButtons(app).count, 1)
            if edge == "left" {
                keepScreenshot("rounded-button-nearby", in: app)
                button.hover()
                XCTAssertTrue(button.exists)
                keepScreenshot("rounded-button-highlighted", in: app)
            }
            app.buttons["multiLayoutRegion-1"].hover()
            XCTAssertTrue(button.waitForNonExistence(timeout: 2))
            XCTAssertEqual(splitButtons(app).count, 0)

            // Verify the control responds to a click and splits the region.
            revealSplit(region: 1, edge: edge, in: app).click()
            XCTAssertTrue(app.buttons["multiLayoutRegion-2"].waitForExistence(timeout: 2))
            app.buttons["multiLayoutReset"].click()
            XCTAssertTrue(app.buttons["multiLayoutRegion-2"].waitForNonExistence(timeout: 2))
        }
    }

    @MainActor
    func testDeletePreservesOtherWindowAndClearKeepsTheRegion() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        app.buttons["multiLayoutRegion-0"].hover()
        let delete = app.buttons["multiLayoutDelete-0"]
        let card = app.descendants(matching: .any)["multiLayoutCard-0"].firstMatch
        XCTAssertTrue(card.frame.contains(delete.frame), "Delete must stay inside the central card")
        delete.click()
        XCTAssertEqual(regions(app).count, 1)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 2"))
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        app.buttons["multiLayoutRegion-0"].hover()
        XCTAssertFalse(app.buttons["multiLayoutDelete-0"].exists)
        let clear = app.buttons["multiLayoutClear-0"]
        XCTAssertTrue(card.frame.contains(clear.frame), "Clear must stay inside the central card")
        clear.click()
        XCTAssertEqual(regions(app).count, 1)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("选择窗口"))
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        app.buttons["multiLayoutReset"].click()
        XCTAssertEqual(regions(app).count, 2)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("选择窗口"))
        XCTAssertTrue(app.buttons["multiLayoutRegion-1"].label.contains("选择窗口"))
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
    }

    @MainActor
    func testSharedEdgeButtonSplitsOnlyItsHoveredRegion() {
        let app = launch()
        let originalLeft = app.buttons["multiLayoutRegion-0"].frame
        let originalRight = app.buttons["multiLayoutRegion-1"].frame
        revealSplit(region: 1, edge: "left", in: app).click()
        XCTAssertEqual(regions(app).count, 3)
        XCTAssertEqual(app.buttons["multiLayoutRegion-0"].frame, originalLeft)
        let middle = app.buttons["multiLayoutRegion-1"].frame
        let right = app.buttons["multiLayoutRegion-2"].frame
        XCTAssertEqual(middle.minX, originalRight.minX, accuracy: 1)
        XCTAssertEqual(middle.maxX, right.minX, accuracy: 1)
        XCTAssertEqual(right.maxX, originalRight.maxX, accuracy: 1)
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
    }

    @MainActor
    func testClickedEdgeGetsAnEmptyRegionWhileTheOriginalWindowStaysOpposite() {
        let app = launch()
        let originalLeft = app.buttons["multiLayoutRegion-0"].frame
        let originalRight = app.buttons["multiLayoutRegion-1"].frame
        let cases = [("left", 1, 2), ("right", 2, 1), ("top", 1, 2), ("bottom", 2, 1)]
        for (edge, emptyIndex, retainedIndex) in cases {
            assign(region: 0, windowIndex: 0, in: app)
            assign(region: 1, windowIndex: 1, in: app)
            revealSplit(region: 1, edge: edge, in: app).click()
            XCTAssertEqual(regions(app).count, 3)
            XCTAssertEqual(app.alerts.count, 0)
            XCTAssertFalse(app.buttons["清除并继续"].exists)
            let empty = app.buttons["multiLayoutRegion-\(emptyIndex)"]
            let retained = app.buttons["multiLayoutRegion-\(retainedIndex)"]
            XCTAssertTrue(empty.label.contains("选择窗口"), edge)
            XCTAssertTrue(retained.label.contains("示例窗口 2"), edge)
            XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 1"))
            XCTAssertEqual(app.buttons["multiLayoutRegion-0"].frame, originalLeft)
            switch edge {
            case "left": XCTAssertLessThan(empty.frame.midX, retained.frame.midX)
            case "right": XCTAssertGreaterThan(empty.frame.midX, retained.frame.midX)
            case "top": XCTAssertLessThan(empty.frame.midY, retained.frame.midY)
            default: XCTAssertGreaterThan(empty.frame.midY, retained.frame.midY)
            }
            XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
            app.buttons["multiLayoutReset"].click()
            XCTAssertEqual(regions(app).count, 2)
            XCTAssertEqual(app.buttons["multiLayoutRegion-1"].frame, originalRight)
            XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("选择窗口"))
            XCTAssertTrue(app.buttons["multiLayoutRegion-1"].label.contains("选择窗口"))
            XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        }
    }

    @MainActor
    func testDraggingDividerKeepsRegionsTiled() {
        let app = launch()
        let left = app.buttons["multiLayoutRegion-0"]
        let right = app.buttons["multiLayoutRegion-1"]
        let originalLeft = left.frame
        let originalRight = right.frame
        let start = left.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.7))
        let end = start.withOffset(CGVector(dx: -originalLeft.width * 0.3, dy: 0))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertLessThan(left.frame.width, originalLeft.width - 30)
        XCTAssertEqual(left.frame.minX, originalLeft.minX, accuracy: 1)
        XCTAssertEqual(left.frame.maxX, right.frame.minX, accuracy: 1)
        XCTAssertEqual(right.frame.maxX, originalRight.maxX, accuracy: 1)
        XCTAssertEqual(left.frame.height, originalLeft.height, accuracy: 1)
        XCTAssertEqual(right.frame.height, originalRight.height, accuracy: 1)
    }

    @MainActor
    func testSearchEnterOnlyChoosesWindowAndEscapeReturnsBeforeCancelling() {
        let app = launch()
        app.buttons["multiLayoutRegion-0"].click()
        let search = app.textFields["multiLayoutWindowSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 2))
        search.click()
        search.typeText("Finder")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertFalse(search.exists)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].exists)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutResults"].firstMatch.exists)
        app.buttons["multiLayoutRegion-1"].click()
        XCTAssertTrue(app.textFields["multiLayoutWindowSearch"].waitForExistence(timeout: 2))
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].exists)
        XCTAssertTrue(app.buttons["multiLayoutApply"].exists)
        app.typeKey(.escape, modifierFlags: [])
        XCTAssertFalse(app.buttons["multiLayoutApply"].waitForExistence(timeout: 1))
    }

    @MainActor
    func testSearchResultsKeepTheirWindowNamesAndClickTargets() {
        let app = launch()
        app.buttons["multiLayoutRegion-0"].click()
        let search = app.textFields["multiLayoutWindowSearch"]
        XCTAssertTrue(search.waitForExistence(timeout: 2))
        search.click()
        search.typeText("示例窗口 2")
        let result = app.buttons["multiLayoutWindow-0"]
        XCTAssertTrue(result.label.contains("示例窗口 2"), result.label)
        search.typeKey("a", modifierFlags: .command)
        search.typeText("示例窗口 3")
        XCTAssertTrue(result.label.contains("示例窗口 3"), result.label)
        result.click()
        XCTAssertFalse(search.exists)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 3"))
    }

    @MainActor
    func testFinalWindowReturnOnlySelectsAndNextReturnAppliesLayout() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app, keyboard: true)
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutResults"].firstMatch.exists)
        app.typeKey(.return, modifierFlags: [])
        XCTAssertFalse(app.buttons["multiLayoutApply"].waitForExistence(timeout: 1))
    }

    @MainActor
    func testOccupiedWindowIsMarkedAndCannotBeAssignedTwice() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app)
        app.buttons["multiLayoutRegion-1"].click()
        XCTAssertTrue(app.buttons["multiLayoutWindow-0"].waitForExistence(timeout: 2))
        XCTAssertFalse(app.buttons["multiLayoutWindow-0"].isEnabled)
        XCTAssertTrue(app.buttons["multiLayoutWindow-0"].label.contains("已分配到区域 1"))
    }

    @MainActor
    func testTemplateNamingReturnDoesNotApplyAndSavedTemplateContainsNoAssignments() {
        let app = launch()
        revealSplit(region: 0, edge: "bottom", in: app).click()
        assign(region: 0, windowIndex: 0, in: app, at: CGVector(dx: 0.2, dy: 0.2))
        app.buttons["multiLayoutSaveTemplate"].click()
        let name = app.textFields["multiLayoutTemplateName"]
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        XCTAssertEqual(name.value as? String, "模板 1")
        name.click()
        app.typeKey("a", modifierFlags: .command)
        name.typeText("Test layout")
        app.typeKey(.return, modifierFlags: [])
        XCTAssertTrue(app.buttons["multiLayoutApply"].exists)
        XCTAssertFalse(app.buttons["multiLayoutApply"].isEnabled)
        app.buttons["multiLayoutConfirmSaveTemplate"].click()
        XCTAssertFalse(name.waitForExistence(timeout: 1))
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].exists)
    }

    @MainActor
    func testSavingACompleteGroupAddsOnePinnedDockItemAndClickingItClosesTheEditor() {
        let app = launch()
        let save = app.buttons["multiLayoutSaveCombination"]
        XCTAssertTrue(save.exists)
        XCTAssertFalse(save.isEnabled)
        XCTAssertTrue(app.buttons["multiLayoutSaveTemplate"].isEnabled)
        assign(region: 0, windowIndex: 0, in: app)
        XCTAssertFalse(save.isEnabled)
        assign(region: 1, windowIndex: 1, in: app)
        XCTAssertTrue(save.isEnabled)
        save.click()
        let open = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pinnedOpen-")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 5))
        open.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        let ready = NSPredicate { _, _ in open.isEnabled && save.isEnabled }
        expectation(for: ready, evaluatedWith: open)
        waitForExpectations(timeout: 5)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "pinnedOpen-")).count, 1)
        let pin = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "pinnedRetain-")).firstMatch
        XCTAssertTrue(pin.exists)
        XCTAssertTrue(pin.label.contains("取消保留"))
        keepScreenshot("saved-combination-docked", in: app)
        open.click()
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].waitForNonExistence(timeout: 3))
    }

    @MainActor
    func testBuiltInDuplicateHighlightsExistingLayoutAndShowsTemporaryToast() {
        let app = launch()
        assign(region: 0, windowIndex: 0, in: app, at: CGVector(dx: 0.2, dy: 0.2))
        app.buttons["multiLayoutSaveTemplate"].click()
        let toast = app.descendants(matching: .any)["multiLayoutTemplateToast"].firstMatch
        XCTAssertTrue(toast.waitForExistence(timeout: 2))
        XCTAssertTrue(app.staticTexts["该布局已存在：左右两栏"].exists)
        XCTAssertFalse(app.textFields["multiLayoutTemplateName"].exists)
        XCTAssertTrue(app.buttons["multiLayoutStart-columns"].isSelected)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 1"))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "multiLayoutTemplate-")).count, 0)
        keepScreenshot("duplicate-built-in-layout-toast", in: app)
        XCTAssertTrue(toast.waitForNonExistence(timeout: 5))
        app.buttons["multiLayoutBlank"].click()
        app.sheets.buttons["清除并继续"].click()
        app.buttons["multiLayoutSaveTemplate"].click()
        XCTAssertTrue(app.staticTexts["该布局已存在：空白布局"].waitForExistence(timeout: 2))
        XCTAssertTrue(app.buttons["multiLayoutBlank"].isSelected)
    }

    @MainActor
    func testSavedDuplicateKeepsOneTemplateAndDefaultNameAdvancesForAnotherLayout() {
        let app = launch()
        revealSplit(region: 0, edge: "bottom", in: app).click()
        assign(region: 0, windowIndex: 0, in: app, at: CGVector(dx: 0.2, dy: 0.2))
        app.buttons["multiLayoutSaveTemplate"].click()
        let name = app.textFields["multiLayoutTemplateName"]
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        XCTAssertEqual(name.value as? String, "模板 1")
        app.buttons["multiLayoutConfirmSaveTemplate"].click()
        XCTAssertTrue(name.waitForNonExistence(timeout: 2))
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "multiLayoutTemplate-"))
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.firstMatch.isSelected)
        app.buttons["multiLayoutSaveTemplate"].click()
        XCTAssertTrue(app.staticTexts["该布局已存在：模板 1"].waitForExistence(timeout: 2))
        XCTAssertFalse(name.exists)
        XCTAssertEqual(saved.count, 1)
        XCTAssertTrue(saved.firstMatch.isSelected)
        XCTAssertTrue(app.buttons["multiLayoutRegion-0"].label.contains("示例窗口 1"))
        keepScreenshot("duplicate-saved-layout-toast", in: app)
        revealSplit(region: 1, edge: "bottom", in: app).click()
        app.buttons["multiLayoutSaveTemplate"].click()
        // Equal halves in both columns form the built-in grid, even when edited separately.
        XCTAssertTrue(app.staticTexts["该布局已存在：四宫格"].waitForExistence(timeout: 2))
        revealSplit(region: 0, edge: "right", in: app).click()
        app.buttons["multiLayoutSaveTemplate"].click()
        XCTAssertTrue(name.waitForExistence(timeout: 2))
        XCTAssertEqual(name.value as? String, "模板 2")
    }

    @MainActor
    func testSizeLimitedWindowIsSkippedWithoutResultsOrRetry() {
        let app = launch(partial: true)
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        app.buttons["multiLayoutApply"].click()
        XCTAssertTrue(app.buttons["multiLayoutApply"].waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutResults"].firstMatch.exists)
        XCTAssertFalse(app.buttons["multiLayoutRetry"].exists)
    }

    @MainActor
    func testPermissionDeniedFinishesSilentlyWithoutResultsOrRetry() {
        let app = launch(permissionDenied: true)
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        app.buttons["multiLayoutApply"].click()
        XCTAssertTrue(app.buttons["multiLayoutApply"].waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutResults"].firstMatch.exists)
        XCTAssertFalse(app.buttons["multiLayoutRetry"].exists)
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutMessage"].firstMatch.exists)
    }

    @MainActor
    func testKnownSizeLimitDoesNotBlockApplyingOtherWindows() {
        let app = launch(sizeLimited: true)
        assign(region: 0, windowIndex: 0, in: app)
        assign(region: 1, windowIndex: 1, in: app)
        XCTAssertTrue(app.buttons["multiLayoutApply"].isEnabled)
        XCTAssertFalse(app.staticTexts["窗口尺寸受限，请调整区域后重试。"].exists)
        app.buttons["multiLayoutApply"].click()
        XCTAssertTrue(app.buttons["multiLayoutApply"].waitForNonExistence(timeout: 3))
        XCTAssertFalse(app.descendants(matching: .any)["multiLayoutResults"].firstMatch.exists)
    }

    @MainActor
    private func revealSplit(region: Int, edge: String, in app: XCUIApplication) -> XCUIElement {
        let cell = app.buttons["multiLayoutRegion-\(region)"]
        let anchor: CGVector
        let inset: CGVector
        switch edge {
        case "left": anchor = CGVector(dx: 0, dy: 0.5); inset = CGVector(dx: 36, dy: 0)
        case "right": anchor = CGVector(dx: 1, dy: 0.5); inset = CGVector(dx: -36, dy: 0)
        case "top": anchor = CGVector(dx: 0.5, dy: 0); inset = CGVector(dx: 0, dy: 36)
        default: anchor = CGVector(dx: 0.5, dy: 1); inset = CGVector(dx: 0, dy: -36)
        }
        cell.coordinate(withNormalizedOffset: anchor).withOffset(inset).hover()
        let button = app.buttons["multiLayoutSplit-\(region)-\(edge)"]
        XCTAssertTrue(button.waitForExistence(timeout: 2))
        return button
    }

    @MainActor
    private func splitButtons(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "multiLayoutSplit-"))
    }

    @MainActor
    private func keepScreenshot(_ name: String, in app: XCUIApplication) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = name
        screenshot.lifetime = .keepAlways
        add(screenshot)
    }

    @MainActor
    private func launch(partial: Bool = false, permissionDenied: Bool = false, sizeLimited: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-preview-multi-layout", "--ui-preview-language=zh-Hans"]
        if partial { app.launchArguments.append("--ui-preview-multi-layout-partial") }
        if permissionDenied { app.launchArguments.append("--ui-preview-multi-layout-denied") }
        if sizeLimited { app.launchArguments.append("--ui-preview-multi-layout-size-limits") }
        app.launch()
        app.activate()
        let appeared = app.buttons["multiLayoutRegion-0"].waitForExistence(timeout: 5)
        if !appeared {
            print(app.debugDescription)
            let screenshot = XCTAttachment(screenshot: app.screenshot())
            screenshot.lifetime = .keepAlways
            add(screenshot)
        }
        XCTAssertTrue(appeared)
        return app
    }

    @MainActor
    private func assign(region: Int, windowIndex: Int, in app: XCUIApplication, keyboard: Bool = false, at point: CGVector? = nil) {
        let cell = app.buttons["multiLayoutRegion-\(region)"]
        if let point {
            let position = cell.coordinate(withNormalizedOffset: point)
            position.hover()
            // Region controls return when the split animation has finished.
            XCTAssertTrue(app.buttons["multiLayoutDelete-\(region)"].waitForExistence(timeout: 3))
            position.click()
        }
        else { cell.click() }
        let choice = app.buttons["multiLayoutWindow-\(windowIndex)"]
        XCTAssertTrue(choice.waitForExistence(timeout: 2))
        if keyboard {
            for _ in 0..<8 {
                if choice.isSelected { break }
                app.typeKey(.downArrow, modifierFlags: [])
            }
            app.typeKey(.return, modifierFlags: [])
        } else { choice.click() }
        XCTAssertFalse(app.textFields["multiLayoutWindowSearch"].waitForExistence(timeout: 1))
    }

    @MainActor
    private func regions(_ app: XCUIApplication) -> XCUIElementQuery {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "multiLayoutRegion-"))
    }
}
