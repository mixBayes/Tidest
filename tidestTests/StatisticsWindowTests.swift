import AppKit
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
