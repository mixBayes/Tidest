import AppKit
import UniformTypeIdentifiers

@MainActor
final class ScreenshotPinWindow: NSPanel, NSWindowDelegate {
    var onClose: (() -> Void)?
    private let sourceImage: CGImage
    private let settings: AppSettings
    private let actions = NSStackView()
    private let header = NSView()
    private var copyButton: NSButton!
    private var saveButton: NSButton!
    private var savePanel: NSSavePanel?
    private var feedbackTask: Task<Void, Never>?

    init(image: CGImage, settings: AppSettings) {
        sourceImage = image
        self.settings = settings
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        let available = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 800)
        let fit = min(1 / (screen?.backingScaleFactor ?? 1),
                      min(available.width * 0.6 / CGFloat(image.width),
                          available.height * 0.6 / CGFloat(image.height)))
        let size = CGSize(width: CGFloat(image.width) * fit, height: CGFloat(image.height) * fit)
        super.init(contentRect: CGRect(x: available.midX - size.width / 2,
                                      y: available.midY - size.height / 2, width: size.width, height: size.height),
                   styleMask: [.titled, .closable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        title = settings.text("悬浮")
        isReleasedWhenClosed = false
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        allowsToolTipsWhenApplicationIsInactive = true
        isMovableByWindowBackground = true
        titlebarAppearsTransparent = true
        titlebarSeparatorStyle = .none
        setAccessibilityIdentifier("screenshotPinnedImage")
        setAccessibilityLabel("Tidest · \(settings.text("悬浮"))")
        let root = ScreenshotPinContentView(frame: CGRect(origin: .zero, size: size))
        contentView = root
        header.frame = CGRect(x: 0, y: root.bounds.height - 44, width: root.bounds.width, height: 44)
        header.autoresizingMask = [.width, .minYMargin]
        header.setAccessibilityElement(true)
        header.setAccessibilityRole(.group)
        header.setAccessibilityIdentifier("screenshotFloatingHeader")
        header.wantsLayer = true
        header.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let view = NSImageView(frame: CGRect(x: 0, y: 0, width: root.bounds.width, height: max(0, root.bounds.height - 44)))
        view.image = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
        view.imageScaling = .scaleProportionallyUpOrDown
        view.autoresizingMask = [.width, .height]
        view.setAccessibilityLabel(settings.text("悬浮"))
        view.setAccessibilityIdentifier("screenshotFloatingImage")
        // Let the picture fit the viewport. Including its original pixel size
        // in the window's constraint graph would enlarge Retina captures 2×.
        root.addSubview(view)
        root.addSubview(header)
        delegate = self
        let minimumWidth = buildTitlebar()
        // Small or narrow captures still need room for the branded title and
        // actions. The image view keeps the picture proportional within it.
        minSize = CGSize(width: minimumWidth, height: 104)
        let windowSize = CGSize(width: max(size.width, minimumWidth), height: max(size.height, 80) + 44)
        setFrame(CGRect(x: available.midX - windowSize.width / 2, y: available.midY - windowSize.height / 2,
                        width: windowSize.width, height: windowSize.height), display: false)
    }

    private func buildTitlebar() -> CGFloat {
        // The frame manages its own controls during ordering and resizing.
        // Use AppKit's standard button factory for the controls in our row.
        let controls = NSStackView()
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8
        controls.setAccessibilityIdentifier("screenshotFloatingWindowControls")
        let windowActions: [(NSWindow.ButtonType, Selector, String, String)] = [
            (.closeButton, #selector(NSWindow.performClose(_:)), "screenshotFloatingClose", "Close"),
            (.miniaturizeButton, #selector(NSWindow.performMiniaturize(_:)), "screenshotFloatingMinimize", "Minimize"),
            (.zoomButton, #selector(NSWindow.performZoom(_:)), "screenshotFloatingZoom", "Zoom")
        ]
        for (kind, action, identifier, label) in windowActions {
            standardWindowButton(kind)?.isHidden = true
            if let button = NSWindow.standardWindowButton(kind, for: styleMask) {
                button.target = self
                button.action = action
                button.setAccessibilityIdentifier(identifier)
                button.setAccessibilityLabel(label)
                button.toolTip = label
                controls.addArrangedSubview(button)
                NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 14), button.heightAnchor.constraint(equalToConstant: 14)])
            }
        }
        controls.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(controls)
        let icon = NSImageView(image: NSApp.applicationIconImage)
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.setAccessibilityIdentifier("screenshotFloatingBrandIcon")
        icon.setAccessibilityLabel("Tidest")
        NSLayoutConstraint.activate([icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20)])
        let label = NSTextField(labelWithString: settings.text("悬浮"))
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.setAccessibilityIdentifier("screenshotFloatingTitle")
        let brand = NSStackView(views: [icon, label])
        brand.orientation = .horizontal
        brand.alignment = .centerY
        brand.spacing = 6
        let minimumWidth = max(300, ceil(brand.fittingSize.width) + 198)
        brand.setAccessibilityIdentifier("screenshotFloatingBrand")
        brand.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(brand)
        titleVisibility = .hidden

        copyButton = actionButton("doc.on.doc", label: settings.text("复制"), tooltip: "Copy", identifier: "screenshotFloatingCopy", action: #selector(copy(_:)))
        saveButton = actionButton("square.and.arrow.down", label: settings.text("保存"), tooltip: "Save", identifier: "screenshotFloatingSave", action: #selector(saveDocument(_:)))
        actions.orientation = .horizontal
        actions.alignment = .centerY
        actions.spacing = 6
        actions.addArrangedSubview(copyButton)
        actions.addArrangedSubview(saveButton)
        actions.setAccessibilityIdentifier("screenshotFloatingActions")
        actions.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(actions)
        let divider = NSBox()
        divider.boxType = .separator
        divider.translatesAutoresizingMaskIntoConstraints = false
        header.addSubview(divider)
        NSLayoutConstraint.activate([
            controls.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 14),
            controls.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            brand.leadingAnchor.constraint(equalTo: controls.trailingAnchor, constant: 14),
            brand.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            actions.widthAnchor.constraint(equalToConstant: 78),
            actions.heightAnchor.constraint(equalToConstant: 36),
            actions.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -10),
            actions.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            brand.trailingAnchor.constraint(lessThanOrEqualTo: actions.leadingAnchor, constant: -24),
            divider.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: header.trailingAnchor),
            divider.bottomAnchor.constraint(equalTo: header.bottomAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1)
        ])
        return minimumWidth
    }

    private func actionButton(_ symbol: String, label: String, tooltip: String, identifier: String, action: Selector) -> NSButton {
        let button = ScreenshotToolbarButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil)!, target: self, action: action)
        button.title = ""
        button.imagePosition = .imageOnly
        button.bezelStyle = .recessed
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.hoverColor = NSColor.labelColor.withAlphaComponent(0.06)
        button.contentTintColor = .labelColor
        button.symbolConfiguration = .init(pointSize: 18, weight: .medium)
        button.toolTip = tooltip
        button.setAccessibilityIdentifier(identifier)
        button.setAccessibilityLabel(label)
        NSLayoutConstraint.activate([button.widthAnchor.constraint(equalToConstant: 36), button.heightAnchor.constraint(equalToConstant: 36)])
        return button
    }

    @objc func copy(_ sender: Any?) {
        guard savePanel == nil else { return }
        let success = ScreenshotImageExport.copy(sourceImage)
        showFeedback(on: copyButton, success: success, message: success ? "Copied" : "Could not copy. Try again.")
        if success { ScreenshotToast.shared.showCopied(on: screen) }
    }

    @objc func saveDocument(_ sender: Any?) {
        guard savePanel == nil else { return }
        guard let data = ScreenshotImageExport.pngData(for: sourceImage) else {
            showFeedback(on: saveButton, success: false, message: "Could not save. Try again.")
            return
        }
        resetFeedback()
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.canCreateDirectories = true
        dialog.title = settings.text("保存截图")
        dialog.prompt = settings.text("保存")
        dialog.nameFieldStringValue = ScreenshotImageExport.defaultFilename()
        savePanel = dialog
        NSApp.activate()
        dialog.beginSheetModal(for: self) { [weak self, weak dialog] result in
            MainActor.assumeIsolated {
                guard let self, let dialog, self.savePanel === dialog else { return }
                self.savePanel = nil
                guard result == .OK, let destination = dialog.url else { return }
                do {
                    try data.write(to: destination, options: .atomic)
                    self.showFeedback(on: self.saveButton, success: true, message: "Saved")
                } catch {
                    self.showFeedback(on: self.saveButton, success: false, message: "Could not save here. Choose another location and try again.")
                }
            }
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if isKeyWindow, savePanel == nil, modifiers == .command {
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": copy(nil); return true
            case "s": saveDocument(nil); return true
            default: break
            }
        }
        return super.performKeyEquivalent(with: event)
    }

    private func resetFeedback() {
        feedbackTask?.cancel()
        feedbackTask = nil
        for (button, symbol, tooltip) in [(copyButton!, "doc.on.doc", "Copy"), (saveButton!, "square.and.arrow.down", "Save")] {
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            button.contentTintColor = .labelColor
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.labelColor]))
            button.toolTip = tooltip
        }
    }

    private func showFeedback(on button: NSButton, success: Bool, message: String) {
        resetFeedback()
        button.image = NSImage(systemSymbolName: success ? "checkmark" : "exclamationmark.circle", accessibilityDescription: nil)
        let tint = success ? NSColor(srgbRed: 0, green: 0.96, blue: 0.63, alpha: 1) : .systemOrange
        button.contentTintColor = tint
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        if !success { button.toolTip = message }
        feedbackTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            self?.resetFeedback()
        }
    }

    func windowWillClose(_ notification: Notification) {
        AppWindowLog.record("screenshot.pin-will-close", detail: "savePanel=\(savePanel != nil)", window: self)
        let dialog = savePanel
        savePanel = nil
        dialog?.cancel(nil)
        feedbackTask?.cancel()
        onClose?()
    }
    override var canBecomeKey: Bool { true }
}

/// Adds cursor hints without intercepting AppKit's window resizing or the header buttons.
private final class ScreenshotPinContentView: NSView {
    private var resizeTrackingAreas: [NSTrackingArea] = []

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
    }

    private var resizeRegions: [(rect: NSRect, cursor: NSCursor)] {
        // Stay in the narrow border where native window resizing works.
        // Corners extend along the edges, not into the image or controls.
        let edge: CGFloat = 4
        let corner: CGFloat = 16
        let x = bounds.minX, y = bounds.minY, w = bounds.width, h = bounds.height
        let cursors = [7, 3, 1, 5, 0, 2, 6, 4].map { ScreenshotResizeCursor.handles[$0] }
        return [
            (NSRect(x: x, y: y + corner, width: edge, height: h - corner * 2), cursors[0]),
            (NSRect(x: x + w - edge, y: y + corner, width: edge, height: h - corner * 2), cursors[1]),
            (NSRect(x: x + corner, y: y, width: w - corner * 2, height: edge), cursors[2]),
            (NSRect(x: x + corner, y: y + h - edge, width: w - corner * 2, height: edge), cursors[3]),
            (NSRect(x: x, y: y, width: corner, height: edge), cursors[4]),
            (NSRect(x: x, y: y + edge, width: edge, height: corner - edge), cursors[4]),
            (NSRect(x: x + w - corner, y: y, width: corner, height: edge), cursors[5]),
            (NSRect(x: x + w - edge, y: y + edge, width: edge, height: corner - edge), cursors[5]),
            (NSRect(x: x, y: y + h - edge, width: corner, height: edge), cursors[6]),
            (NSRect(x: x, y: y + h - corner, width: edge, height: corner - edge), cursors[6]),
            (NSRect(x: x + w - corner, y: y + h - edge, width: corner, height: edge), cursors[7]),
            (NSRect(x: x + w - edge, y: y + h - corner, width: edge, height: corner - edge), cursors[7])
        ]
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for region in resizeRegions { addCursorRect(region.rect, cursor: region.cursor) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        resizeTrackingAreas.forEach { removeTrackingArea($0) }
        // Cursor rectangles alone only update in the active window. Keep
        // hints available while the user compares this image with another app.
        resizeTrackingAreas = resizeRegions.map {
            NSTrackingArea(rect: $0.rect, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
                           owner: self, userInfo: nil)
        }
        resizeTrackingAreas.forEach { addTrackingArea($0) }
    }

    private func updateResizeCursor(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        (resizeRegions.first { $0.rect.contains(point) }?.cursor ?? .arrow).set()
    }

    override func mouseEntered(with event: NSEvent) { updateResizeCursor(with: event) }
    override func mouseMoved(with event: NSEvent) { updateResizeCursor(with: event) }
    override func mouseExited(with event: NSEvent) { updateResizeCursor(with: event) }
}
