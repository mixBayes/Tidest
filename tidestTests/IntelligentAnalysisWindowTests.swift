import AppKit
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisWindowTests: XCTestCase {
    func testMenuProvidesAnalysisWithoutChangingShortcutStatisticsEntry() throws {
        let delegate = makeDelegate()
        let items = delegate.makeStatusMenu().items
        let statistics = try XCTUnwrap(items.firstIndex { $0.action == #selector(AppDelegate.showStatistics) })
        XCTAssertEqual(items[statistics + 1].action, #selector(AppDelegate.showIntelligentAnalysis))
        XCTAssertEqual(items[statistics + 1].accessibilityIdentifier(), "intelligentAnalysisMenuItem")
    }

    func testAnalysisOpensWithoutPermissionsReusesAndReleasesItsContent() throws {
        let permissions = PermissionStore(preview: true)
        let delegate = makeDelegate(permissions: permissions)
        defer { closeWindows(for: delegate) }

        delegate.showIntelligentAnalysis()
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate === delegate })
        let content = try XCTUnwrap(window.contentView)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(content.frame.width, IntelligentAnalysisView.windowSize.width, accuracy: 1)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertFalse(permissions.accessibilityGranted)
        XCTAssertFalse(permissions.requestedScreenCapture)

        delegate.applicationDidBecomeActive(Notification(name: NSApplication.didBecomeActiveNotification))
        XCTAssertEqual(NSApp.windows.filter { $0.delegate === delegate }.count, 1)
        delegate.showIntelligentAnalysis()
        XCTAssertTrue(window.contentView === content)

        window.close()
        XCTAssertNil(window.contentView)
        delegate.showIntelligentAnalysis()
        let reopened = try XCTUnwrap(NSApp.windows.first { $0.delegate === delegate && $0.isVisible })
        XCTAssertFalse(reopened === window)
    }

    private func makeDelegate(permissions: PermissionStore? = nil) -> AppDelegate {
        let store = IntelligentAnalysisStore(persistChanges: false)
        let reports = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false)
        return AppDelegate(permissions: permissions ?? PermissionStore(preview: true), analysisStore: store, analysisReports: reports)
    }

    private func closeWindows(for delegate: AppDelegate) {
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        for window in NSApp.windows where window.delegate === delegate {
            window.delegate = nil
            window.close()
        }
    }
}
