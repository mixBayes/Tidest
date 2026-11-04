import AppKit
import SwiftUI
import XCTest
@testable import tidest

@MainActor
final class StatisticsWindowTests: XCTestCase {
    func testMenuHasOneStatisticsEntryAndNoAnalysisEntry() throws {
        let items = makeDelegate().makeStatusMenu().items
        let statistics = items.filter { $0.action == #selector(AppDelegate.showStatistics) }
        XCTAssertEqual(statistics.count, 1)
        XCTAssertEqual(statistics.first?.accessibilityIdentifier(), "usageStatisticsMenuItem")
        XCTAssertFalse(items.contains { $0.action == NSSelectorFromString("showIntelligentAnalysis") })
    }

    func testStatisticsOpensWithoutPermissionsReusesAndReleasesItsContent() throws {
        let permissions = PermissionStore(preview: true)
        let delegate = makeDelegate(permissions: permissions)
        defer { closeWindows(for: delegate) }

        delegate.showStatistics()
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate === delegate })
        let content = try XCTUnwrap(window.contentView)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(content.frame.width, UsageStatisticsView.windowSize.width, accuracy: 1)
        XCTAssertLessThan(content.frame.height, 450, "The action counts should open in a compact window")
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertFalse(permissions.accessibilityGranted)
        XCTAssertFalse(permissions.requestedScreenCapture)

        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        XCTAssertEqual(NSApp.windows.filter { $0.delegate === delegate }.count, 1)
        delegate.showStatistics()
        XCTAssertTrue(window.contentView === content)

        window.close()
        XCTAssertNil(window.contentView)
        delegate.showStatistics()
        let reopened = try XCTUnwrap(NSApp.windows.first { $0.delegate === delegate && $0.isVisible })
        XCTAssertFalse(reopened === window)
    }

    func testChangingPagesResizesAroundTheTopCenterAndUpdatesMinimumSize() throws {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: UsageStatisticsView.windowSize),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let screen = try XCTUnwrap(window.screen)
        window.setFrameTopLeftPoint(CGPoint(x: screen.visibleFrame.midX - window.frame.width / 2,
                                          y: screen.visibleFrame.maxY - 30))
        let top = window.frame.maxY
        let center = window.frame.midX

        AppDelegate.resizeStatisticsWindow(window, to: UsageStatisticsView.globalWindowSize, showsGlobalUsage: true)
        XCTAssertEqual(window.contentView?.frame.size, UsageStatisticsView.globalWindowSize)
        XCTAssertEqual(window.contentMinSize, CGSize(width: 660, height: 520))
        XCTAssertEqual(window.frame.maxY, top, accuracy: 1)
        XCTAssertEqual(window.frame.midX, center, accuracy: 1)

        // A manual enlargement on the detailed page must not prevent returning
        // to the action page's measured content size.
        window.setContentSize(CGSize(width: 800, height: 760))
        let enlargedTop = window.frame.maxY
        let enlargedCenter = window.frame.midX
        let actionsSize = CGSize(width: 480, height: 389)
        AppDelegate.resizeStatisticsWindow(window, to: actionsSize, showsGlobalUsage: false)
        XCTAssertEqual(window.contentView?.frame.size, actionsSize)
        XCTAssertEqual(window.contentMinSize, actionsSize)
        XCTAssertEqual(window.frame.maxY, enlargedTop, accuracy: 1)
        XCTAssertEqual(window.frame.midX, enlargedCenter, accuracy: 1)
    }

    func testVisibleWindowResizesGraduallyAndCanReverseMidAnimation() async throws {
        try XCTSkipIf(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
                      "Window animation follows the system Reduce Motion setting")
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: UsageStatisticsView.windowSize),
                              styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.center()
        window.orderFront(nil)
        let original = window.frame
        AppDelegate.resizeStatisticsWindow(window, to: UsageStatisticsView.globalWindowSize, showsGlobalUsage: true)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertGreaterThan(window.frame.width, original.width)
        XCTAssertLessThan(window.frame.width, UsageStatisticsView.globalWindowSize.width)
        XCTAssertEqual(window.frame.midX, original.midX, accuracy: 1)
        XCTAssertEqual(window.frame.maxY, original.maxY, accuracy: 1)

        AppDelegate.resizeStatisticsWindow(window, to: UsageStatisticsView.windowSize, showsGlobalUsage: false)
        try await Task.sleep(for: .milliseconds(350))
        XCTAssertEqual(window.frame.width, original.width, accuracy: 1)
        XCTAssertEqual(window.frame.height, original.height, accuracy: 1)
        XCTAssertEqual(window.frame.midX, original.midX, accuracy: 1)
        XCTAssertEqual(window.frame.maxY, original.maxY, accuracy: 1)
    }

    func testHostedActionPageReportsItsMeasuredSize() async throws {
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: UsageStatisticsView.windowSize),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let measured = expectation(description: "The action page reports its natural size")
        measured.assertForOverFulfill = false
        var reportedSize: CGSize?
        let content = NSHostingView(rootView: UsageStatisticsView(settings: .shared, statistics: .shared,
            globalUsage: GlobalUsageStore(persistChanges: false), onPreferredSizeChange: { size, global in
                XCTAssertFalse(global)
                reportedSize = size
                measured.fulfill()
            }))
        content.sizingOptions = []
        window.contentView = content
        window.orderFront(nil)
        await fulfillment(of: [measured], timeout: 2)
        let size = try XCTUnwrap(reportedSize)
        XCTAssertEqual(size.width, 480)
        XCTAssertGreaterThan(size.height, 300)
        XCTAssertLessThan(size.height, 450)
    }

    private func makeDelegate(permissions: PermissionStore? = nil) -> AppDelegate {
        let store = GlobalUsageStore(persistChanges: false)
        return AppDelegate(permissions: permissions ?? PermissionStore(preview: true), globalUsageStore: store)
    }

    private func closeWindows(for delegate: AppDelegate) {
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        for window in NSApp.windows where window.delegate === delegate {
            window.delegate = nil
            window.close()
        }
    }
}
