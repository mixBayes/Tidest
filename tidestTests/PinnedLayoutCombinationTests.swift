import AppKit
import XCTest
@testable import tidest

@MainActor
final class PinnedLayoutCombinationTests: XCTestCase {
    func testRealCombinationAttemptsAndRestorationsReportResultsBeforeReleasingObservationSuppression() async throws {
        let dock = PinnedWindowsController(settings: AppSettings(persistChanges: false))
        defer { dock.stop() }
        let original = originChoice(captureID: 11, processID: 0)
        var window = original.window
        window.applicationBundleIdentifier = "com.example.app"
        let choice = LayoutWindowChoice(window: window, processLaunchDate: original.processLaunchDate)
        let display = originDisplay()
        let frames = LayoutStartingPoint.columns.makeRegion().leaves.map(\.frame)
        var events: [IntelligentAnalysisLayoutOutcome] = []
        dock.onAnalysisLayoutOutcome = {
            XCTAssertTrue(dock.isApplyingLayout, "AX notifications must still be suppressed while the final baseline is recorded")
            events.append($0)
        }
        // PID 0 is not an application: the real service rejects it before any
        // window write. This exercises the production reporting path safely.
        for restoring in [false, true] {
            _ = await dock.applyCombinationLayout([(choice, display.layoutArea)], topology: [display],
                                                 restoring: restoring, layoutFrames: restoring ? [] : frames)
            XCTAssertFalse(dock.isApplyingLayout)
        }
        XCTAssertEqual(events.map(\.action), [.combination, .undo])
        XCTAssertEqual(events.map(\.status), [.failure, .failure])
        XCTAssertEqual(events.map(\.failedWindowCount), [1, 1])
        XCTAssertEqual(events.first?.windows.first?.bundleIdentifier, "com.example.app")
        XCTAssertEqual(events.first?.layoutFrames, frames)
    }

    func testPreviewAndEmptyCombinationOperationsNeverEnterAnalysis() async {
        let dock = PinnedWindowsController(settings: AppSettings(persistChanges: false))
        defer { dock.stop() }
        var count = 0
        dock.onAnalysisLayoutOutcome = { _ in count += 1 }
        _ = await dock.applyCombinationLayout([], topology: [originDisplay()])
        dock.showPreview(count: 0)
        _ = await dock.applyCombinationLayout([(originChoice(captureID: 11), originDisplay().layoutArea)], topology: [originDisplay()])
        XCTAssertEqual(count, 0)
        XCTAssertFalse(dock.isApplyingLayout)
    }

    func testCombinationWithNoRecoverableWindowsStillReportsItsFailedParticipants() async {
        let dock = PinnedWindowsController(settings: AppSettings(persistChanges: false))
        defer { dock.stop() }
        let app = AnalysisApplication(bundleIdentifier: "com.example.app", name: "Example")
        var event: IntelligentAnalysisLayoutOutcome?
        dock.onAnalysisLayoutOutcome = { event = $0 }
        _ = await dock.applyCombinationLayout([], topology: [originDisplay()], unavailableApplications: [app])
        XCTAssertEqual(event?.status, .failure)
        XCTAssertEqual(event?.failedWindowCount, 1)
        XCTAssertEqual(event?.windows.first?.bundleIdentifier, app.bundleIdentifier)
        XCTAssertFalse(dock.isApplyingLayout)
    }

    func testOriginalPositionsSurviveRestartAndReopenedMemberUpdates() throws {
        let suite = "com.mixbayes.tidest.tests.combination-origins.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        var combination = makeCombination()
        let leaf = combination.root.leafIDs[0]
        let choice = originChoice(captureID: 11)
        let frame = CGRect(x: 120, y: 90, width: 800, height: 600)
        let original = try XCTUnwrap(SavedCombinationWindowOrigin(choice: choice, frame: frame, displays: [originDisplay()]))
        combination.originalWindows = [leaf: original]
        // Activation replaces saved member identities when it reopens windows.
        combination.windows[leaf] = savedWindow()
        try settings.savePinnedWindows([PinnedWindowEntry(combination: combination)])
        guard case .combination(let restored) = try XCTUnwrap(AppSettings(defaults: defaults).loadSavedPinnedItems().first)
        else { return XCTFail("Expected the saved combination") }
        XCTAssertEqual(restored.originalWindows, [leaf: original])
        // A fresh catalog assigns a different UUID to the same system window after restart.
        let rediscovered = originChoice(captureID: 11)
        XCTAssertNotEqual(rediscovered.id, choice.id)
        let requests = restored.restorationRequests(using: [rediscovered], on: [originDisplay()])
        XCTAssertEqual(requests.map { $0.0.id }, [rediscovered.id])
        XCTAssertEqual(requests.map { $0.1 }, [frame])
    }

    func testOriginsUseTheLiveFrameAndKeepEachWindowOnItsOriginalDisplay() throws {
        let primary = originDisplay()
        let secondary = originDisplay(id: 8, frame: CGRect(x: -1440, y: 200, width: 1440, height: 900))
        let choice = originChoice(captureID: 11)
        let liveFrame = CGRect(x: -1300, y: 120, width: 900, height: 650)
        XCTAssertNotEqual(choice.window.frame, liveFrame)
        let original = try XCTUnwrap(SavedCombinationWindowOrigin(choice: choice, frame: liveFrame,
            displays: [primary, secondary]))
        XCTAssertEqual(original.displayID, secondary.id)
        XCTAssertEqual(original.frame(on: secondary), liveFrame)
        let rearranged = originDisplay(id: 8, frame: CGRect(x: 1440, y: -300, width: 1440, height: 900), primaryTop: 1200)
        XCTAssertEqual(original.frame(on: rearranged), liveFrame.offsetBy(dx: 2880, dy: 800))
    }

    func testUnpinSkipsClosedReopenedAndUncertainWindowsButRestoresOtherMembers() throws {
        var combination = makeCombination()
        let leaves = combination.root.leafIDs
        let first = originChoice(captureID: 11)
        let second = originChoice(captureID: 12)
        let frame = CGRect(x: 120, y: 90, width: 800, height: 600)
        combination.originalWindows = [
            leaves[0]: try XCTUnwrap(SavedCombinationWindowOrigin(choice: first, frame: frame, displays: [originDisplay()])),
            leaves[1]: try XCTUnwrap(SavedCombinationWindowOrigin(choice: second, frame: frame.offsetBy(dx: 30, dy: 40),
                displays: [originDisplay()]))
        ]
        let wrongProcess = originChoice(captureID: 11, processID: 99)
        let reopened = originChoice(captureID: 21)
        let restartedProcess = originChoice(captureID: 11, launchDate: Date(timeIntervalSince1970: 200))
        let uncertain = LayoutWindowChoice(window: first.window, processLaunchDate: nil)
        for missing in [[], [wrongProcess], [reopened], [restartedProcess], [uncertain]] {
            let requests = combination.restorationRequests(using: missing + [second], on: [originDisplay()])
            XCTAssertEqual(requests.map { $0.0.id }, [second.id])
            XCTAssertEqual(requests.map { $0.1 }, [frame.offsetBy(dx: 30, dy: 40)])
        }
    }

    func testUnpinSkipsDisconnectedDisplaysWithoutMovingOtherWindowsIntoTheirPlace() throws {
        var combination = makeCombination()
        let leaves = combination.root.leafIDs
        let primary = originDisplay()
        let secondary = originDisplay(id: 8, frame: CGRect(x: -1440, y: 0, width: 1440, height: 900))
        let first = originChoice(captureID: 11)
        let second = originChoice(captureID: 12)
        let frame = CGRect(x: 120, y: 90, width: 800, height: 600)
        combination.originalWindows = [
            leaves[0]: try XCTUnwrap(SavedCombinationWindowOrigin(choice: first, frame: frame, displays: [primary, secondary])),
            leaves[1]: try XCTUnwrap(SavedCombinationWindowOrigin(choice: second, frame: frame.offsetBy(dx: -1440, dy: 0),
                displays: [primary, secondary]))
        ]
        let requests = combination.restorationRequests(using: [first, second], on: [primary])
        XCTAssertEqual(requests.map { $0.0.id }, [first.id])
        XCTAssertEqual(requests.map { $0.1 }, [frame])
        XCTAssertTrue(combination.restorationRequests(using: [first, second], on: []).isEmpty)
    }

    func testLegacyCombinationHasNoOriginsAndDoesNotAttemptRestoration() throws {
        let combination = makeCombination()
        let encoded = try JSONEncoder().encode(combination)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        XCTAssertNil(json["originalWindows"])
        let decoded = try JSONDecoder().decode(SavedPinnedCombination.self, from: encoded)
        XCTAssertTrue(decoded.isValid)
        XCTAssertNil(decoded.originalWindows)
        XCTAssertTrue(decoded.restorationRequests(using: [originChoice(captureID: 11)], on: [originDisplay()]).isEmpty)
    }

    func testOriginCaptureRequiresReliableIdentityAndAReadablePositionOnAnExistingDisplay() {
        let choice = originChoice(captureID: 11)
        let frame = CGRect(x: 120, y: 90, width: 800, height: 600)
        XCTAssertNil(SavedCombinationWindowOrigin(choice: LayoutWindowChoice(window: choice.window, processLaunchDate: nil),
            frame: frame, displays: [originDisplay()]))
        var unnumbered = choice.window
        unnumbered.captureID = nil
        XCTAssertNil(SavedCombinationWindowOrigin(choice: LayoutWindowChoice(window: unnumbered, processLaunchDate: choice.processLaunchDate),
            frame: frame, displays: [originDisplay()]))
        for invalid in [CGRect.zero, CGRect(x: 9000, y: 9000, width: 800, height: 600),
                        CGRect(x: CGFloat.infinity, y: 90, width: 800, height: 600)] {
            XCTAssertNil(SavedCombinationWindowOrigin(choice: choice, frame: invalid, displays: [originDisplay()]))
        }
        XCTAssertNil(SavedCombinationWindowOrigin(choice: choice, frame: frame, displays: []))
    }

    func testCombinationRemovalExplainsThatWindowPositionsWillBeRestored() throws {
        var combination = makeCombination()
        combination.originalWindows = [combination.root.leafIDs[0]: try XCTUnwrap(SavedCombinationWindowOrigin(
            choice: originChoice(captureID: 11), frame: CGRect(x: 120, y: 90, width: 800, height: 600),
            displays: [originDisplay()]))]
        let settings = AppSettings(persistChanges: false)
        let card = PinnedWindowCardView(frame: CGRect(x: 0, y: 0, width: 220, height: 180))
        card.update(window: PinnedWindowEntry(combination: combination), thumbnail: nil,
            settings: settings, highlighted: false, dragging: false)
        let pin = try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "pinnedRetain-\(combination.id.uuidString)"
        })
        let open = try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "pinnedOpen-\(combination.id.uuidString)"
        })
        let expected = settings.text("移除组合，并尝试恢复窗口原来的位置和大小")
        XCTAssertEqual(pin.toolTip, expected)
        XCTAssertEqual(open.menu?.items.last?.toolTip, expected)
    }

    func testRenamingPersistsWithoutChangingTheSavedWindowsOrLayout() throws {
        let suite = "com.mixbayes.tidest.tests.combinations.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let original = makeCombination()
        try settings.savePinnedWindows([PinnedWindowEntry(combination: original)])
        let dock = PinnedWindowsController(settings: settings)
        XCTAssertFalse(dock.renameCombination(original.id, to: " \n "))
        XCTAssertEqual(try settings.loadSavedPinnedItems(), [.combination(original)])
        XCTAssertTrue(dock.renameCombination(original.id, to: "  工作窗口 \n"))
        var renamed = original
        renamed.name = "工作窗口"
        XCTAssertEqual(try AppSettings(defaults: defaults).loadSavedPinnedItems(), [.combination(renamed)])
    }

    func testRenameButtonAppearsAfterTheNameAndReceivesItsOwnClick() throws {
        let entry = PinnedWindowEntry(combination: makeCombination())
        let card = PinnedWindowCardView(frame: CGRect(x: 0, y: 0, width: 220, height: 180))
        let container = NSView(frame: card.frame)
        container.addSubview(card)
        card.update(window: entry, thumbnail: NSImage(size: CGSize(width: 1200, height: 800)),
            settings: AppSettings(persistChanges: false), highlighted: false, dragging: false)
        card.layoutSubtreeIfNeeded()
        let edit = try XCTUnwrap(card.subviews.compactMap { $0 as? NSButton }.first {
            $0.accessibilityIdentifier() == "pinnedRename-\(entry.id.uuidString)"
        })
        XCTAssertTrue(edit.isHidden)
        let event = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0,
            trackingNumber: 0, userData: nil))
        card.mouseEntered(with: event)
        card.layoutSubtreeIfNeeded()
        XCTAssertFalse(edit.isHidden)
        let title = try XCTUnwrap(card.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == entry.title })
        XCTAssertEqual(edit.frame.minX, title.frame.maxX + 2, accuracy: 0.01)
        XCTAssertTrue(card.hitTest(edit.convert(CGPoint(x: edit.bounds.midX, y: edit.bounds.midY), to: container)) === edit)
        var renamed = false
        var opened = false
        card.onRename = { renamed = true }
        card.onActivate = { opened = true }
        edit.performClick(nil)
        XCTAssertTrue(renamed)
        XCTAssertFalse(opened)
        card.mouseExited(with: event)
        card.layoutSubtreeIfNeeded()
        XCTAssertTrue(edit.isHidden)
    }

    func testCombinationPreviewKeepsScreenshotsInTheirSavedCells() throws {
        let combination = makeCombination()
        let leaves = combination.root.leafIDs
        func image(_ color: NSColor, size: CGSize) -> NSImage {
            NSImage(size: size, flipped: false) { rect in color.setFill(); rect.fill(); return true }
        }
        let result = try XCTUnwrap(LayoutSavePreview.image(root: combination.root,
            thumbnails: [leaves[0]: image(.red, size: CGSize(width: 120, height: 100)),
                         leaves[1]: image(.blue, size: CGSize(width: 80, height: 100))],
            size: CGSize(width: 200, height: 100)))
        let cgImage = try XCTUnwrap(result.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let bitmap = NSBitmapImageRep(cgImage: cgImage)
        let left = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 4, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        let right = try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide * 4 / 5, y: bitmap.pixelsHigh / 2)?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(left.redComponent, 0.9)
        XCTAssertLessThan(left.blueComponent, 0.1)
        XCTAssertGreaterThan(right.blueComponent, 0.9)
        XCTAssertLessThan(right.redComponent, 0.1)
    }

    func testApplyingTheDraftNotifiesTheSavedCombinationAfterPlacement() async throws {
        let layout = MultiWindowLayoutController(settings: AppSettings(persistChanges: false))
        defer { layout.dismiss() }
        layout.present(preview: true)
        let root = try XCTUnwrap(layout.draft?.root)
        for (leaf, choice) in zip(root.leafIDs, layout.windows) {
            layout.selectRegion(leaf)
            layout.chooseWindow(choice.id)
        }
        let expected = try XCTUnwrap(layout.draft?.assignments)
        var applied: LayoutCombinationSnapshot?
        layout.onApplyLayout = { applied = $0 }
        layout.apply()
        for _ in 0..<200 where layout.isApplying { try await Task.sleep(for: .milliseconds(20)) }
        let snapshot = try XCTUnwrap(applied)
        XCTAssertEqual(snapshot.root, root)
        XCTAssertEqual(snapshot.windows.mapValues(\.id), expected)
        XCTAssertFalse(layout.isApplying)
    }

    func testLegacyWindowsMigrateAndMixedShelfOrderSurvivesRestart() throws {
        let suite = "com.mixbayes.tidest.tests.combinations.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = savedWindow()
        let second = savedWindow()
        defaults.set(try JSONEncoder().encode([first, second]), forKey: "savedPinnedWindows")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(try settings.loadSavedPinnedItems(), [.window(first), .window(second)])
        let combination = makeCombination()
        try settings.savePinnedWindows([PinnedWindowEntry(saved: second),
            PinnedWindowEntry(combination: combination), PinnedWindowEntry(saved: first)])
        XCTAssertEqual(try AppSettings(defaults: defaults).loadSavedPinnedItems(),
                       [.window(second), .combination(combination), .window(first)])
        let restored = PinnedWindowEntry(savedItem: .combination(combination))
        XCTAssertTrue(restored.isRetained)
        XCTAssertFalse(restored.isClosed)
        XCTAssertNil(restored.window)
        XCTAssertEqual(restored.combination?.windows, combination.windows)
        XCTAssertEqual(restored.frame.size, CGSize(width: 1200, height: 800))
        try settings.savePinnedWindows([PinnedWindowEntry(saved: first)])
        XCTAssertEqual(try AppSettings(defaults: defaults).loadSavedPinnedItems(), [.window(first)])
    }

    func testIncompleteCombinationIsRejectedWithoutReplacingSavedItems() throws {
        let suite = "com.mixbayes.tidest.tests.combinations.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let original = makeCombination()
        try settings.savePinnedWindows([PinnedWindowEntry(combination: original)])
        var incomplete = original
        incomplete.windows.removeValue(forKey: original.root.leafIDs[0])
        XCTAssertFalse(incomplete.isValid)
        XCTAssertThrowsError(try settings.savePinnedWindows([PinnedWindowEntry(combination: incomplete)]))
        XCTAssertEqual(try settings.loadSavedPinnedItems(), [.combination(original)])
        defaults.set(Data("broken".utf8), forKey: "savedPinnedItems.v1")
        XCTAssertThrowsError(try settings.savePinnedWindows([]))
        XCTAssertEqual(defaults.data(forKey: "savedPinnedItems.v1"), Data("broken".utf8))
    }

    func testRestorationKeepsCellAssignmentsAndUsesTheTargetDisplaysUsableArea() {
        let combination = makeCombination()
        let leaves = combination.root.leafIDs
        let left = window(id: combination.windows[leaves[0]]!.id)
        let right = window(id: combination.windows[leaves[1]]!.id)
        let display = LayoutDisplay(id: 7, name: "Offset", frame: CGRect(x: -1440, y: 200, width: 1440, height: 900),
            visibleFrame: CGRect(x: -1440, y: 220, width: 1440, height: 850), scale: 2, primaryTop: 1117)
        let choices = [leaves[0]: LayoutWindowChoice(window: right, processLaunchDate: nil),
                       leaves[1]: LayoutWindowChoice(window: left, processLaunchDate: nil)]
        let requests = combination.requests(using: choices, on: display)
        XCTAssertEqual(requests.map { $0.0.id }, [right.id, left.id])
        XCTAssertEqual(requests[0].1.minX, display.layoutArea.minX)
        XCTAssertEqual(requests[0].1.minY, display.layoutArea.minY)
        XCTAssertEqual(requests[0].1.width, display.layoutArea.width * 0.6)
        XCTAssertEqual(requests[1].1.minX, requests[0].1.maxX)
        XCTAssertEqual(requests[1].1.maxX, display.layoutArea.maxX)
        let partial = combination.requests(using: [leaves[1]: choices[leaves[1]]!], on: display)
        XCTAssertEqual(partial.count, 1)
        XCTAssertEqual(partial[0].1, requests[1].1, "A missing member must not shift another window into its cell")
    }

    func testSaveRequiresEveryCellAndProducesOnePinnedShelfItemWithoutApplying() async throws {
        let settings = AppSettings(persistChanges: false)
        let layout = MultiWindowLayoutController(settings: settings)
        let dock = PinnedWindowsController(settings: settings)
        layout.onSaveCombination = { try await dock.saveCombination($0, preview: $1) }
        defer { layout.dismiss(); dock.stop() }
        layout.present(preview: true)
        let leaves = try XCTUnwrap(layout.draft?.root.leafIDs)
        XCTAssertFalse(layout.canSaveCombination)
        layout.saveCombination()
        XCTAssertFalse(layout.isSavingCombination)
        layout.selectRegion(leaves[0])
        layout.chooseWindow(layout.windows[0].id)
        XCTAssertFalse(layout.canSaveCombination)
        layout.selectRegion(leaves[1])
        layout.chooseWindow(layout.windows[1].id)
        XCTAssertTrue(layout.canSaveCombination)
        layout.saveCombination()
        XCTAssertTrue(layout.isSavingCombination)
        XCTAssertFalse(layout.canApply)
        XCTAssertFalse(layout.canSaveCombination)
        for _ in 0..<120 where layout.isSavingCombination { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertFalse(layout.isSavingCombination)
        XCTAssertNil(layout.messageKey)
        XCTAssertTrue(layout.isPresented)
        XCTAssertTrue(layout.outcomes.isEmpty)
        let shelf = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.contentView is PinnedWindowsView }?.contentView)
        let controls = allSubviews(of: shelf)
        XCTAssertEqual(controls.filter { $0.accessibilityIdentifier().hasPrefix("pinnedOpen-") }.count, 1)
        let pin = try XCTUnwrap(controls.first { $0.accessibilityIdentifier().hasPrefix("pinnedRetain-") } as? NSButton)
        XCTAssertEqual(pin.state, .on)
        let open = try XCTUnwrap(controls.first { $0.accessibilityIdentifier().hasPrefix("pinnedOpen-") } as? NSButton)
        let edit = try XCTUnwrap(controls.first { $0.accessibilityIdentifier().hasPrefix("pinnedRename-") } as? NSButton)
        edit.performClick(nil)
        let sheet = try XCTUnwrap(shelf.window?.attachedSheet)
        let sheetContent = try XCTUnwrap(sheet.contentView)
        let name = try XCTUnwrap(allSubviews(of: sheetContent).first {
            $0.accessibilityIdentifier() == "pinnedCombinationName"
        } as? NSTextField)
        XCTAssertEqual(name.stringValue, settings.text("组合 %@", "1"))
        name.stringValue = "My windows"
        let save = try XCTUnwrap(allSubviews(of: sheetContent).compactMap { $0 as? NSButton }
            .first { $0.title == settings.text("保存") })
        save.performClick(nil)
        for _ in 0..<60 where shelf.window?.attachedSheet != nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertNil(shelf.window?.attachedSheet)
        XCTAssertTrue(allSubviews(of: shelf).compactMap { $0 as? NSTextField }.contains { $0.stringValue == "My windows" })
        dock.onActivateCombination = { layout.dismiss() }
        open.performClick(nil)
        XCTAssertFalse(layout.isPresented, "Restoring a group must reveal its windows instead of leaving the editor over them")
        try await Task.sleep(for: .milliseconds(100))
        pin.performClick(nil)
        XCTAssertEqual(allSubviews(of: shelf).filter { $0.accessibilityIdentifier().hasPrefix("pinnedOpen-") }.count, 0)
    }

    func testSaveFailureKeepsTheDraftEditableAndAllowsRetry() async throws {
        let layout = MultiWindowLayoutController(settings: AppSettings(persistChanges: false))
        defer { layout.dismiss() }
        layout.present(preview: true)
        for (leaf, choice) in zip(layout.draft!.root.leafIDs, layout.windows) {
            layout.selectRegion(leaf)
            layout.chooseWindow(choice.id)
        }
        let original = layout.draft
        layout.onSaveCombination = { _, _ in throw PinnedWindowLaunchError.automationDenied }
        layout.saveCombination()
        for _ in 0..<20 where layout.isSavingCombination { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(layout.draft, original)
        XCTAssertEqual(layout.messageKey, PinnedWindowLaunchError.automationDenied.localizedDescription)
        XCTAssertTrue(layout.canSaveCombination)
        XCTAssertTrue(layout.canApply)
    }

    private func allSubviews(of view: NSView) -> [NSView] {
        [view] + view.subviews.flatMap { allSubviews(of: $0) }
    }

    private func makeCombination() -> SavedPinnedCombination {
        let root = LayoutRegion.split(UUID(), .columns, 0.6, .leaf(UUID()), .leaf(UUID()))
        return SavedPinnedCombination(name: "Work", root: root,
            windows: [root.leafIDs[0]: savedWindow(), root.leafIDs[1]: savedWindow()],
            displayID: 7, width: 1200, height: 800)
    }

    private func originDisplay(id: UInt32 = 7, frame: CGRect = CGRect(x: 0, y: 0, width: 1440, height: 900),
                               primaryTop: Double = 900) -> LayoutDisplay {
        LayoutDisplay(id: id, name: "Display", frame: frame, visibleFrame: frame.insetBy(dx: 0, dy: 24),
                      scale: 2, primaryTop: primaryTop)
    }

    private func originChoice(captureID: UInt32, processID: Int32 = 42,
                              launchDate: Date = Date(timeIntervalSince1970: 100)) -> LayoutWindowChoice {
        let window = WindowItem(element: AXUIElementCreateApplication(processID), processID: processID,
            applicationName: "Example", icon: nil, title: "Document",
            frame: CGRect(x: 0, y: 0, width: 800, height: 600), minimized: false, captureID: captureID, stackOrder: 0)
        return LayoutWindowChoice(window: window, processLaunchDate: launchDate)
    }

    private func savedWindow() -> SavedPinnedWindow {
        SavedPinnedWindow(id: UUID(), applicationBundleIdentifier: "com.example.app",
            applicationURL: "file:///Applications/Example.app/", applicationName: "Example", title: "Document",
            width: 800, height: 600, target: .application)
    }

    private func window(id: UUID) -> WindowItem {
        var window = WindowItem(element: AXUIElementCreateApplication(0), processID: 0, applicationName: "Example",
            icon: nil, title: "Document", frame: CGRect(x: 0, y: 0, width: 800, height: 600),
            minimized: false, captureID: nil, stackOrder: 0)
        window.id = id
        return window
    }
}
