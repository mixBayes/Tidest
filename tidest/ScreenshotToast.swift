import AppKit

@MainActor
final class ScreenshotToast {
    static let shared = ScreenshotToast()
    private var panel: NSPanel?
    private var dismissTask: Task<Void, Never>?

    func showCopied(on screen: NSScreen?) {
        dismissTask?.cancel()
        if panel == nil {
            let label = NSTextField(labelWithString: "Copied to Clipboard")
            label.font = .systemFont(ofSize: 13, weight: .medium)
            label.textColor = .white
            label.setAccessibilityIdentifier("screenshotCopyToastMessage")
            let icon = NSImageView(image: NSImage(systemSymbolName: "checkmark.circle.fill", accessibilityDescription: nil)!)
            icon.contentTintColor = NSColor(srgbRed: 0, green: 0.96, blue: 0.63, alpha: 1)
            let row = NSStackView(views: [icon, label])
            row.orientation = .horizontal
            row.alignment = .centerY
            row.spacing = 8
            NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 18), icon.heightAnchor.constraint(equalToConstant: 18)])
            let size = CGSize(width: ceil(row.fittingSize.width) + 28, height: 42)
            let view = NSView(frame: CGRect(origin: .zero, size: size))
            view.wantsLayer = true
            view.layer?.cornerRadius = 10
            view.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.095, alpha: 0.96).cgColor
            view.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
            view.layer?.borderWidth = 1
            row.frame = CGRect(x: 14, y: (size.height - row.fittingSize.height) / 2, width: size.width - 28, height: row.fittingSize.height)
            view.addSubview(row)
            let panel = NSPanel(contentRect: view.bounds, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.animationBehavior = .none
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.ignoresMouseEvents = true
            panel.hidesOnDeactivate = false
            panel.setAccessibilityIdentifier("screenshotCopyToast")
            panel.contentView = view
            self.panel = panel
        }
        guard let panel, let visible = (screen ?? NSScreen.main)?.visibleFrame else { return }
        panel.setFrameOrigin(CGPoint(x: visible.midX - panel.frame.width / 2, y: visible.minY + 32))
        panel.orderFrontRegardless()
        dismissTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(1500)) } catch { return }
            self?.panel?.orderOut(nil)
            self?.dismissTask = nil
        }
    }
}
