import AppKit
import ApplicationServices
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisLayoutTests: XCTestCase {
    func testObservedCompleteLayoutsRebuildWithoutChangingTheirGeometry() throws {
        for startingPoint in [LayoutStartingPoint.columns, .grid, .largeLeft] {
            let frames = startingPoint.makeRegion().leaves.map(\.frame)
            let rebuilt = try XCTUnwrap(IntelligentAnalysisLayout.region(for: Array(frames.reversed())))
            XCTAssertTrue(rebuilt.isValid)
            XCTAssertTrue(rebuilt.hasSameLayout(as: startingPoint.makeRegion()))
        }
    }

    func testIncompleteOrOverlappingWindowsDoNotInventASavedLayout() {
        XCTAssertNil(IntelligentAnalysisLayout.region(for: [
            CGRect(x: 0, y: 0, width: 0.6, height: 1), CGRect(x: 0.4, y: 0, width: 0.6, height: 1)
        ]))
        XCTAssertNil(IntelligentAnalysisLayout.region(for: [
            CGRect(x: 0, y: 0, width: 0.4, height: 1), CGRect(x: 0.6, y: 0, width: 0.4, height: 1)
        ]))
        XCTAssertNil(IntelligentAnalysisLayout.region(for: [CGRect(x: 0, y: 0, width: 1, height: 1)]))
        XCTAssertNil(IntelligentAnalysisLayout.region(for: [
            CGRect(x: 0, y: 0, width: 0.05, height: 1), CGRect(x: 0.05, y: 0, width: 0.95, height: 1)
        ]), "The editor cannot represent a 5% cell")
    }

    func testGeometryUsesUsableAreaWithoutInventingFramesForOffscreenWindows() {
        let area = CGRect(x: 100, y: 40, width: 1000, height: 800)
        XCTAssertEqual(IntelligentAnalysisLayout.normalized(CGRect(x: 600, y: 40, width: 500, height: 800), in: area),
                       CGRect(x: 0.5, y: 0, width: 0.5, height: 1))
        XCTAssertNil(IntelligentAnalysisLayout.normalized(CGRect(x: 100, y: 40, width: 1200, height: 800), in: area))
        XCTAssertNil(IntelligentAnalysisLayout.normalized(nil, in: area))
        XCTAssertNil(IntelligentAnalysisLayout.normalized(area, in: .zero))
    }

    func testSingleOutcomeDoesNotTreatConstrainedPlacementAsExactSuccess() {
        let area = CGRect(x: 0, y: 0, width: 1000, height: 800)
        let item = window(bundle: "com.example.editor")
        let result = IntelligentAnalysisLayoutOutcome.single(window: item, result: .constrained,
            actual: CGRect(x: 0, y: 0, width: 600, height: 800), area: area)
        XCTAssertEqual(result.status, .partial)
        XCTAssertEqual(result.successfulWindowCount, 1)
        XCTAssertEqual(result.constrainedWindowCount, 1)
        XCTAssertEqual(result.failedWindowCount, 0)
        XCTAssertEqual(result.windows.first?.bundleIdentifier, "com.example.editor")
        XCTAssertEqual(result.windows.first?.normalizedFrame, CGRect(x: 0, y: 0, width: 0.6, height: 1))
    }

    func testMixedBatchPreservesFailuresAndRestorationIsNotALayoutPreference() {
        let display = LayoutDisplay(id: 77, name: "Private display name", frame: CGRect(x: 0, y: 0, width: 1000, height: 800),
            visibleFrame: CGRect(x: 0, y: 0, width: 1000, height: 800), scale: 1, primaryTop: 800)
        let area = display.layoutArea
        let choices = ["com.example.editor", "com.example.browser", "com.example.notes"].map {
            LayoutWindowChoice(window: window(bundle: $0), processLaunchDate: nil)
        }
        let outcomes = [
            LayoutWindowOutcome(choice: choices[0], requested: area, actual: area, status: .placed),
            LayoutWindowOutcome(choice: choices[1], requested: area, actual: area, status: .constrained),
            LayoutWindowOutcome(choice: choices[2], requested: area, actual: area, status: .unavailable)
        ]
        let result = IntelligentAnalysisLayoutOutcome.combination(outcomes, action: .combination,
            source: .suggestion, displays: [display])
        XCTAssertEqual(result.status, .partial)
        XCTAssertEqual(result.successfulWindowCount, 2)
        XCTAssertEqual(result.failedWindowCount, 1)
        XCTAssertEqual(result.constrainedWindowCount, 1)
        XCTAssertEqual(result.source, .suggestion)
        XCTAssertNil(result.windows.last?.normalizedFrame, "A failed operation's preflight frame is not a preferred layout")
        XCTAssertEqual(result.windows.first?.displayGroup, 0, "Never expose the hardware's display identifier")

        let restoration = IntelligentAnalysisLayoutOutcome.combination([
            LayoutWindowOutcome(choice: choices[0], requested: area, actual: area, status: .restored)
        ], action: .undo, source: .tidest, displays: [display])
        XCTAssertEqual(restoration.action, .undo)
        XCTAssertEqual(restoration.status, .success)
    }

    func testUnknownApplicationIdentityStillCountsOperationWithoutInventingStableIdentity() {
        let result = IntelligentAnalysisLayoutOutcome.single(window: window(bundle: nil), result: .unavailable,
            actual: nil, area: CGRect(x: 0, y: 0, width: 1000, height: 800))
        XCTAssertEqual(result.failedWindowCount, 1)
        XCTAssertEqual(result.status, .failure)
        XCTAssertTrue(result.windows.isEmpty)
    }

    func testUnresolvedSavedMembersMakeAnOtherwiseSuccessfulCombinationPartial() {
        let display = LayoutDisplay(id: 77, name: "Display", frame: CGRect(x: 0, y: 0, width: 1512, height: 900),
            visibleFrame: CGRect(x: 0, y: 0, width: 1512, height: 900), scale: 2, primaryTop: 900)
        let choice = LayoutWindowChoice(window: window(bundle: "com.example.editor"), processLaunchDate: nil)
        let result = IntelligentAnalysisLayoutOutcome.combination([
            LayoutWindowOutcome(choice: choice, requested: display.layoutArea, actual: display.layoutArea, status: .placed)
        ], action: .combination, source: .tidest, displays: [display],
           unavailableApplications: [AnalysisApplication(bundleIdentifier: "com.example.browser", name: "Browser")])
        XCTAssertEqual(result.status, .partial)
        XCTAssertEqual(result.successfulWindowCount, 1)
        XCTAssertEqual(result.failedWindowCount, 1)
        XCTAssertEqual(result.windows.last?.bundleIdentifier, "com.example.browser")
        XCTAssertNil(result.windows.last?.normalizedFrame)
    }

    private func window(bundle: String?) -> WindowItem {
        WindowItem(element: AXUIElementCreateApplication(ProcessInfo.processInfo.processIdentifier),
                   processID: ProcessInfo.processInfo.processIdentifier, applicationName: "Example",
                   icon: nil, title: "SECRET document /private/file https://secret.example", frame: .zero,
                   minimized: false, captureID: nil, stackOrder: 0, applicationBundleIdentifier: bundle)
    }
}
