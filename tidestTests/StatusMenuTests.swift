import AppKit
import XCTest
@testable import tidest

@MainActor
final class StatusMenuTests: XCTestCase {
    func testWindowlessReopenThenStatisticsNeverCreatesSettings() throws {
        let delegate = makeDelegate()
        defer { closeWindows(for: delegate) }
        XCTAssertTrue(ownedWindows(delegate).isEmpty)

        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertTrue(ownedWindows(delegate).isEmpty,
                      "Reopening a menu-bar app must not create Settings without a Settings command")

        let menu = delegate.makeStatusMenu()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.action == #selector(AppDelegate.showStatistics) })
        let previousWindows = Set(ownedWindows(delegate).map(ObjectIdentifier.init))
        menu.performActionForItem(at: index)
        let statistics = try XCTUnwrap(ownedWindows(delegate).first { !previousWindows.contains(ObjectIdentifier($0)) })
        XCTAssertTrue(statistics.isVisible)
        XCTAssertEqual(ownedWindows(delegate).filter(\.isVisible).count, 1)

        statistics.close()
        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible },
                       "Closing Statistics must not reveal a Settings window created by reopen")
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible })
    }

    func testExplicitSettingsCommandStillOpensAfterWindowlessReopen() throws {
        let delegate = makeDelegate()
        defer { closeWindows(for: delegate) }
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)
        XCTAssertTrue(ownedWindows(delegate).isEmpty)

        let menu = delegate.makeStatusMenu()
        let index = try XCTUnwrap(menu.items.firstIndex { $0.action == #selector(AppDelegate.showSettings) })
        menu.performActionForItem(at: index)
        let settings = try XCTUnwrap(ownedWindows(delegate).first { $0.isVisible })
        XCTAssertEqual(settings.title, AppSettings.shared.text("设置"))
        XCTAssertEqual(ownedWindows(delegate).filter(\.isVisible).count, 1)
    }

    func testWindowlessReopenStillShowsTheRequiredPermissionGuide() throws {
        let delegate = makeDelegate(permissions: PermissionStore(preview: true))
        defer { closeWindows(for: delegate) }
        XCTAssertFalse(delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false))
        let guide = try XCTUnwrap(ownedWindows(delegate).first { $0.isVisible })
        XCTAssertEqual(guide.title, "Tidest")
        XCTAssertEqual(ownedWindows(delegate).filter(\.isVisible).count, 1)
    }

    func testReopenDoesNotPutSettingsBehindAnOpenMenuPanel() throws {
        for action in [#selector(AppDelegate.showUsageGuide), #selector(AppDelegate.showStatistics),
                       #selector(AppDelegate.showAbout)] {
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

        // AppKit's visible-window flag can be false for an NSPanel.
        _ = delegate.applicationShouldHandleReopen(NSApp, hasVisibleWindows: false)

        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible })
        floating.close()
        XCTAssertFalse(ownedWindows(delegate).contains { $0.isVisible },
                       "Closing a floating screenshot must not reveal Settings")
    }

    private func makeDelegate(permissions: PermissionStore? = nil) -> AppDelegate {
        let store = GlobalUsageStore(persistChanges: false)
        return AppDelegate(permissions: permissions ?? PermissionStore(preview: true, accessibility: true, screenCapture: true),
            updateChecker: .preview(outcome: "up-to-date"), globalUsageStore: store)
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
