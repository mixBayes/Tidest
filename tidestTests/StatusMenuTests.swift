import AppKit
import XCTest
@testable import tidest

@MainActor
final class StatusMenuTests: XCTestCase {
    func testReopenDoesNotPutSettingsBehindAnOpenMenuPanel() throws {
        for action in [#selector(AppDelegate.showUsageGuide), #selector(AppDelegate.showStatistics),
                       #selector(AppDelegate.showIntelligentAnalysis), #selector(AppDelegate.showAbout)] {
            let delegate = makeDelegate()
            defer { closeWindows(for: delegate) }
            let menu = delegate.makeStatusMenu()
            let index = try XCTUnwrap(menu.items.firstIndex { $0.action == action })
            menu.performActionForItem(at: index)
            let panel = try XCTUnwrap(ownedWindows(delegate).first { $0.isVisible })

            _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)

            XCTAssertEqual(ownedWindows(delegate).filter(\.isVisible).count, 1,
                           "Reopening while \(action) is visible must not create another panel")
            panel.close()
            XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible },
                           "Closing \(action) must not reveal an unwanted Settings window")
        }
    }

    func testReopenDoesNotPutSettingsBehindAFloatingScreenshot() throws {
        let delegate = makeDelegate()
        defer { closeWindows(for: delegate) }
        let context = try XCTUnwrap(CGContext(data: nil, width: 100, height: 100, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let floating = ScreenshotPinWindow(image: try XCTUnwrap(context.makeImage()), settings: AppSettings(persistChanges: false))
        defer { floating.close() }
        floating.orderFrontRegardless()

        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: true)

        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible })
        floating.close()
        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible },
                       "Closing a floating screenshot must not reveal Settings")
    }

    private func makeDelegate() -> AppDelegate {
        let store = IntelligentAnalysisStore(persistChanges: false)
        return AppDelegate(permissions: PermissionStore(preview: true, accessibility: true, screenCapture: true),
            updateChecker: .preview(outcome: "up-to-date"), analysisStore: store,
            analysisReports: AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false))
    }

    private func ownedWindows(_ delegate: AppDelegate) -> [NSWindow] {
        NSApp.windows.filter { $0.delegate === delegate }
    }

    private func closeWindows(for delegate: AppDelegate) {
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        for window in ownedWindows(delegate) {
            window.delegate = nil
            window.close()
        }
    }
}
