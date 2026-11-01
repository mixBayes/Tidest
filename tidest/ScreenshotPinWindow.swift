import AppKit

@MainActor
final class ScreenshotPinWindow: NSPanel, NSWindowDelegate {
    var onClose: (() -> Void)?

    init(image: CGImage, settings: AppSettings) {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let available = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 800)
        let ratio = CGFloat(image.width) / CGFloat(image.height)
        let fit = min(1 / (screen?.backingScaleFactor ?? 1),
                      min(available.width * 0.6 / CGFloat(image.width),
                          available.height * 0.6 / CGFloat(image.height)))
        let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
        super.init(contentRect: CGRect(x: available.midX - size.width / 2,
                                      y: available.midY - size.height / 2, width: size.width, height: size.height),
                   styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        title = settings.text("悬浮")
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
        contentAspectRatio = CGSize(width: ratio, height: 1)
        contentMinSize = CGSize(width: min(100, ratio * 80), height: min(80, 100 / ratio))
        setAccessibilityIdentifier("screenshotPinnedImage")
        setAccessibilityLabel(settings.text("悬浮"))
        let view = NSImageView(frame: CGRect(origin: .zero, size: size))
        view.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.setAccessibilityLabel(settings.text("悬浮"))
        contentView = view
        delegate = self
    }

    func windowWillClose(_ notification: Notification) { onClose?() }
    override var canBecomeKey: Bool { true }
}
