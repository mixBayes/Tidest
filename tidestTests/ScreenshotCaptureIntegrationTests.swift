import AppKit
import XCTest
@testable import tidest

@MainActor
final class ScreenshotCaptureIntegrationTests: XCTestCase {
    @MainActor
    func testDetectedWindowBoundsMatchItsPixelsInCapturedDisplay() async throws {
        try await checkWindowBounds(moveDuringLookup: false)
    }

    @MainActor
    func testWindowMovedDuringDisplayLookupUsesItsUpdatedBounds() async throws {
        try await checkWindowBounds(moveDuringLookup: true)
    }

    @MainActor
    private func checkWindowBounds(moveDuringLookup: Bool) async throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("The development test app has no Screen Recording permission; no authorization request is made.")
        }
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let requested = CGRect(x: screen.frame.minX + 180, y: screen.frame.minY + 220, width: 460, height: 320)
        let window = NSWindow(contentRect: requested, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.hasShadow = false
        window.backgroundColor = NSColor(srgbRed: 0.91, green: 0.07, blue: 0.69, alpha: 1)
        window.orderFrontRegardless()
        window.displayIfNeeded()
        defer { window.close() }
        let visible = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            return windows.contains { ($0[kCGWindowNumber as String] as? NSNumber)?.intValue == window.windowNumber }
        }, object: nil)
        await fulfillment(of: [visible], timeout: 3)

        let captures: [ScreenshotDisplayCapture]
        if moveDuringLookup {
            var captureTask: Task<[ScreenshotDisplayCapture], Error>!
            await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
                captureTask = Task {
                    // The caller resumes on the main actor as soon as capture
                    // suspends for its first system lookup.
                    started.resume()
                    return try await ScreenshotCaptureService.capture()
                }
            }
            window.setFrame(window.frame.offsetBy(dx: 90, dy: 70), display: true)
            window.display()
            captures = try await captureTask.value
        } else {
            captures = try await ScreenshotCaptureService.capture()
        }
        let capture = try XCTUnwrap(captures.first { $0.frame == screen.frame })
        let expected = window.frame.offsetBy(dx: -screen.frame.minX, dy: -screen.frame.minY)
        XCTAssertTrue(capture.windowRects.contains(expected), "Automatic selection must use the actual visible window frame")
        let bitmap = NSBitmapImageRep(cgImage: capture.image)
        let scaleX = CGFloat(bitmap.pixelsWide) / capture.frame.width
        let scaleY = CGFloat(bitmap.pixelsHigh) / capture.frame.height
        let pixelRect = CGRect(x: expected.minX * scaleX, y: (capture.frame.height - expected.maxY) * scaleY,
                               width: expected.width * scaleX, height: expected.height * scaleY)
        if let crop = capture.image.cropping(to: pixelRect.insetBy(dx: -30, dy: -30)),
           let png = NSBitmapImageRep(cgImage: crop).representation(using: .png, properties: [:]) {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "Real window geometry probe"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        // Compare to the captured center: the display's color profile can
        // change the marker's channel values without changing its geometry.
        let marker = try XCTUnwrap(bitmap.colorAt(x: Int(pixelRect.midX), y: Int(pixelRect.midY))?.usingColorSpace(.sRGB))
        XCTAssertGreaterThan(marker.redComponent - marker.greenComponent, 0.4)
        XCTAssertGreaterThan(marker.blueComponent - marker.greenComponent, 0.3)
        func matchesMarker(_ x: Int, _ y: Int) -> Bool {
            guard let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return abs(color.redComponent - marker.redComponent) < 0.02 && abs(color.greenComponent - marker.greenComponent) < 0.02 && abs(color.blueComponent - marker.blueComponent) < 0.02
        }
        let horizontal = (max(0, Int(pixelRect.minX) - 30)..<min(bitmap.pixelsWide, Int(pixelRect.maxX) + 30))
            .filter { matchesMarker($0, Int(pixelRect.midY)) }
        let vertical = (max(0, Int(pixelRect.minY) - 30)..<min(bitmap.pixelsHigh, Int(pixelRect.maxY) + 30))
            .filter { matchesMarker(Int(pixelRect.midX), $0) }
        XCTAssertEqual(CGFloat(try XCTUnwrap(horizontal.first)), pixelRect.minX, accuracy: 1)
        XCTAssertEqual(CGFloat(try XCTUnwrap(horizontal.last)) + 1, pixelRect.maxX, accuracy: 1)
        XCTAssertEqual(CGFloat(try XCTUnwrap(vertical.first)), pixelRect.minY, accuracy: 1)
        XCTAssertEqual(CGFloat(try XCTUnwrap(vertical.last)) + 1, pixelRect.maxY, accuracy: 1)
    }

    func testAuthorizedDisplayCaptureMatchesNativePixelDimensions() async throws {
        guard CGPreflightScreenCaptureAccess() else {
            throw XCTSkip("The development test app has no Screen Recording permission; no authorization request is made.")
        }
        let captures = try await ScreenshotCaptureService.capture()
        XCTAssertEqual(captures.count, NSScreen.screens.count)
        for capture in captures {
            let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame == capture.frame })
            XCTAssertEqual(CGFloat(capture.image.width), capture.frame.width * screen.backingScaleFactor, accuracy: 1)
            XCTAssertEqual(CGFloat(capture.image.height), capture.frame.height * screen.backingScaleFactor, accuracy: 1)
            let bounds = CGRect(origin: .zero, size: capture.frame.size)
            XCTAssertTrue(capture.windowRects.allSatisfy { bounds.contains($0) })
        }
    }
}
