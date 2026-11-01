import AppKit
import XCTest
@testable import tidest

@MainActor
final class ScreenshotPinWindowTests: XCTestCase {
    func testBrandedTitleAndSquareExportButtonsFitNarrowImagesInAllLanguages() throws {
        for language in AppLanguage.allCases {
            let settings = AppSettings(defaults: UserDefaults(suiteName: "ScreenshotPinWindowTests.\(UUID().uuidString)")!, persistChanges: false)
            settings.language = language
            let window = ScreenshotPinWindow(image: try makeImage(width: 20, height: 800), settings: settings)
            defer { window.close() }
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            let content = try XCTUnwrap(window.contentView)
            let header = try XCTUnwrap(descendants(content).first { $0.accessibilityIdentifier() == "screenshotFloatingHeader" })
            let brand = try XCTUnwrap(descendants(header).first { $0.accessibilityIdentifier() == "screenshotFloatingBrand" })
            let icon = try XCTUnwrap(brand.subviews.first { $0.accessibilityIdentifier() == "screenshotFloatingBrandIcon" } as? NSImageView)
            let title = try XCTUnwrap(brand.subviews.first { $0.accessibilityIdentifier() == "screenshotFloatingTitle" } as? NSTextField)
            XCTAssertNotNil(icon.image)
            XCTAssertEqual(icon.accessibilityLabel(), "Tidest")
            XCTAssertEqual(title.stringValue, settings.text("悬浮"))
            XCTAssertLessThan(icon.frame.maxX, title.frame.minX)
            XCTAssertEqual(window.accessibilityLabel(), "Tidest · \(settings.text("悬浮"))")
            let actions = try XCTUnwrap(descendants(header).first { $0.accessibilityIdentifier() == "screenshotFloatingActions" })
            actions.layoutSubtreeIfNeeded()
            let buttons = actions.subviews.compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 2)
            XCTAssertEqual(buttons.map(\.toolTip), ["Copy", "Save"])
            for button in buttons {
                XCTAssertEqual(button.frame.size, CGSize(width: 36, height: 36))
                XCTAssertTrue(actions.bounds.contains(button.frame))
            }
            XCTAssertGreaterThanOrEqual(window.contentView!.bounds.width, window.minSize.width - 2)
            XCTAssertLessThanOrEqual(window.minSize.width, 350)
            XCTAssertNil(window.toolbar)
            XCTAssertEqual(header.frame.height, 44)
            let close = try XCTUnwrap(descendants(header).first { $0.accessibilityIdentifier() == "screenshotFloatingClose" })
            for width in [content.bounds.width, window.minSize.width] {
                window.setContentSize(CGSize(width: width, height: 160))
                content.layoutSubtreeIfNeeded()
                XCTAssertTrue(header.bounds.contains(actions.convert(actions.bounds, to: header)))
                XCTAssertFalse(brand.convert(brand.bounds, to: header).intersects(actions.convert(actions.bounds, to: header)))
                XCTAssertEqual(actions.frame.midY, header.bounds.midY)
                XCTAssertEqual(close.convert(close.bounds, to: header).midY, header.bounds.midY, accuracy: 1)
            }
        }
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }

    func testPNGCopyKeepsOriginalPixels() throws {
        let image = try makeImage(width: 600, height: 400)
        let pasteboard = NSPasteboard(name: .init("ScreenshotPinWindowTests.\(UUID().uuidString)"))
        defer { pasteboard.releaseGlobally() }
        XCTAssertTrue(ScreenshotImageExport.copy(image, to: pasteboard))
        let data = try XCTUnwrap(pasteboard.data(forType: .png))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: data))
        XCTAssertEqual(bitmap.pixelsWide, 600)
        XCTAssertEqual(bitmap.pixelsHigh, 400)
        let color = try XCTUnwrap(bitmap.colorAt(x: 300, y: 200)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(color.greenComponent, 0.95)
        XCTAssertLessThan(color.redComponent, 0.05)
    }

    func testCopyToastDoesNotTakeFocusAndDismissesAutomatically() async throws {
        let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let toast = ScreenshotToast()
        toast.showCopied(on: NSScreen.main)
        let panel = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "screenshotCopyToast" && $0.isVisible })
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertFalse(panel.canBecomeKey)
        XCTAssertFalse(panel.canBecomeMain)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, previous)
        try await Task.sleep(for: .milliseconds(1700))
        XCTAssertFalse(panel.isVisible)
    }

    private func makeImage(width: Int, height: Int) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.green.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return try XCTUnwrap(context.makeImage())
    }
}
