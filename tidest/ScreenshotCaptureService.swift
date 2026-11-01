import AppKit
import ScreenCaptureKit

struct ScreenshotDisplayCapture {
    let frame: CGRect
    let image: CGImage
    let windowRects: [CGRect]
    let safeAreaInsets: NSEdgeInsets
    let topOcclusion: CGRect?
}

enum ScreenshotCaptureError: Error {
    case permissionRequired
    case noDisplays
    case displayChanged
}

/// ScreenCaptureKit and the window server measure from the main display's
/// top-left. AppKit windows measure from its bottom-left, including displays
/// placed above or to the left of the main display.
nonisolated enum ScreenshotCaptureGeometry {
    static func localWindowRect(_ rect: CGRect, screenFrame: CGRect, primaryScreenTop: CGFloat) -> CGRect? {
        guard rect.width.isFinite, rect.height.isFinite, rect.minX.isFinite, rect.minY.isFinite,
              rect.width > 0, rect.height > 0 else { return nil }
        let appKitRect = CGRect(x: rect.minX, y: primaryScreenTop - rect.maxY,
                               width: rect.width, height: rect.height)
        let clipped = appKitRect.intersection(screenFrame)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0 else { return nil }
        return clipped.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
    }

    static func pixelSize(pointSize: CGSize, scale: CGFloat) -> CGSize {
        CGSize(width: (pointSize.width * scale).rounded(), height: (pointSize.height * scale).rounded())
    }

    @MainActor static func topOcclusion(screen: NSScreen) -> CGRect? {
        guard let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
              screen.safeAreaInsets.top > 0, !left.isEmpty, !right.isEmpty, right.minX > left.maxX else { return nil }
        return CGRect(x: left.maxX - screen.frame.minX, y: screen.frame.height - screen.safeAreaInsets.top,
                      width: right.minX - left.maxX, height: screen.safeAreaInsets.top)
    }
}

@MainActor
enum ScreenshotCaptureService {
    static func capture() async throws -> [ScreenshotDisplayCapture] {
        guard CGPreflightScreenCaptureAccess() else { throw ScreenshotCaptureError.permissionRequired }
        let screens = NSScreen.screens
        guard let mainScreen = screens.first else { throw ScreenshotCaptureError.noDisplays }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        try Task.checkCancellation()
        var captures: [ScreenshotDisplayCapture] = []
        for screen in screens {
            try Task.checkCancellation()
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
                  let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
                throw ScreenshotCaptureError.displayChanged
            }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let size = ScreenshotCaptureGeometry.pixelSize(pointSize: screen.frame.size,
                                                           scale: CGFloat(filter.pointPixelScale))
            let configuration = SCStreamConfiguration()
            configuration.width = max(1, Int(size.width))
            configuration.height = max(1, Int(size.height))
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.colorSpaceName = CGColorSpace.sRGB
            // Querying shareable content can take long enough for a window to
            // move. Read bounds and z-order immediately before this display's
            // image request, with no intervening suspension or screenshot UI.
            let windows = windowRectsInFrontToBackOrder()
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
            try Task.checkCancellation()
            captures.append(ScreenshotDisplayCapture(frame: screen.frame, image: image,
                windowRects: windows.compactMap {
                    ScreenshotCaptureGeometry.localWindowRect($0, screenFrame: screen.frame,
                                                             primaryScreenTop: mainScreen.frame.maxY)
                }, safeAreaInsets: screen.safeAreaInsets, topOcclusion: ScreenshotCaptureGeometry.topOcclusion(screen: screen)))
        }
        guard !captures.isEmpty else { throw ScreenshotCaptureError.noDisplays }
        return captures
    }

    private static func windowRectsInFrontToBackOrder() -> [CGRect] {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                      kCGNullWindowID) as? [[String: Any]] else { return [] }
        return windows.compactMap { window in
            guard (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  (window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1 > 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any] else { return nil }
            return CGRect(dictionaryRepresentation: bounds as CFDictionary)
        }
    }
}
