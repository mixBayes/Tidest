import AppKit
import UniformTypeIdentifiers

@MainActor
final class ScreenshotController: NSObject {
    private(set) var isPresented = false
    var onPresentationChange: ((Bool) -> Void)?

    private let settings: AppSettings
    private var panels: [ScreenshotOverlayPanel] = []
    private var pinnedImages: [ScreenshotPinWindow] = []
    private var captureTask: Task<Void, Never>?
    private var previousApplication: NSRunningApplication?
    private var generation = UUID()
    private var displayObserver: NSObjectProtocol?
    private var isChoosingFile = false
    private var savePanel: NSSavePanel?

    init(settings: AppSettings? = nil) {
        self.settings = settings ?? .shared
        super.init()
    }

    func present() {
        AppWindowLog.record("screenshot.present", detail: "presented=\(isPresented)")
        guard !isPresented else { return }
        previousApplication = NSWorkspace.shared.frontmostApplication
        beginSession()
        startCapture()
    }

    func dismiss() {
        guard isPresented else { return }
        AppWindowLog.record("screenshot.dismiss", detail: "overlays=\(panels.count) pinned=\(pinnedImages.count) choosingFile=\(isChoosingFile)")
        generation = UUID()
        savePanel?.cancel(nil)
        savePanel = nil
        captureTask?.cancel()
        captureTask = nil
        panels.forEach { $0.close() }
        panels.removeAll()
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        isPresented = false
        isChoosingFile = false
        onPresentationChange?(false)
        let application = previousApplication
        previousApplication = nil
        // A nonactivating editor leaves the original app active. Only restore
        // it if a later system dialog actually activated Tidest.
        if NSApp.isActive, let application, !application.isTerminated,
           application.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            AppWindowLog.record("screenshot.restore-previous-app", detail: "previousPID=\(application.processIdentifier)")
            application.activate(options: [])
        }
        AppWindowLog.record("screenshot.dismissed")
    }

    private func beginSession() {
        generation = UUID()
        isPresented = true
        onPresentationChange?(true)
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                  object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    private func startCapture() {
        let currentGeneration = generation
        captureTask = Task { [weak self] in
            guard let self else { return }
            do {
                // Yield once so menus and transient panels dismissed by the
                // caller finish ordering out before requesting display images.
                await Task.yield()
                let captures = try await ScreenshotCaptureService.capture()
                guard !Task.isCancelled, isPresented, generation == currentGeneration else { return }
                captureTask = nil
                show(captures)
            } catch {
                guard !Task.isCancelled, isPresented, generation == currentGeneration else { return }
                captureTask = nil
                showCaptureFailure()
            }
        }
    }

    private func show(_ captures: [ScreenshotDisplayCapture]) {
        // Every display image is ready before any overlay is visible, so no
        // screenshot can contain another screenshot's selection tools.
        panels = captures.map { capture in
            let panel = ScreenshotOverlayPanel(contentRect: capture.frame, styleMask: [.borderless, .nonactivatingPanel],
                                               backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            // A frozen desktop must appear at its final size immediately.
            // AppKit's inferred panel animation otherwise scales the picture.
            panel.animationBehavior = .none
            panel.level = .screenSaver
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            panel.isOpaque = true
            panel.backgroundColor = .black
            panel.hasShadow = false
            panel.acceptsMouseMovedEvents = true
            panel.hidesOnDeactivate = false
            panel.setAccessibilityIdentifier("screenshotOverlay")
            let editor = ScreenshotEditorView(frame: CGRect(origin: .zero, size: capture.frame.size),
                                              image: capture.image, windowRects: capture.windowRects,
                                              settings: settings, safeAreaInsets: capture.safeAreaInsets, topOcclusion: capture.topOcclusion)
            editor.onCancel = { [weak self] in self?.dismiss() }
            editor.onCopy = { [weak self] image in self?.copy(image) }
            editor.onSave = { [weak self, weak panel] image in self?.save(image, from: panel) }
            editor.onPin = { [weak self] image in self?.pin(image) }
            editor.onSelectionStarted = { [weak self, weak panel, weak editor] in
                guard let self, let panel, let editor else { return }
                // Only one display owns a selection. Other displays keep their
                // frozen picture but stop accepting edits for this session.
                for other in panels where other !== panel { other.selectionLocked = true }
                panel.makeKeyAndOrderFront(nil)
                panel.makeFirstResponder(editor)
            }
            panel.contentView = editor
            return panel
        }
        let pointer = NSEvent.mouseLocation
        for panel in panels {
            (panel.contentView as? ScreenshotEditorView)?.updateWindowHighlight(at: panel.convertPoint(fromScreen: pointer))
        }
        panels.forEach { $0.orderFrontRegardless() }
        let activePanel = panels.first { $0.frame.contains(pointer) } ?? panels.first
        activePanel?.makeKeyAndOrderFront(nil)
        if let editor = activePanel?.contentView { activePanel?.makeFirstResponder(editor) }
    }

    private func copy(_ image: CGImage) {
        guard isPresented, !isChoosingFile else { return }
        guard ScreenshotImageExport.copy(image) else {
            showExportFailure("暂时无法复制截图，请再试一次。")
            return
        }
        let screen = panels.first(where: { !$0.selectionLocked })?.screen
        dismiss()
        ScreenshotToast.shared.showCopied(on: screen)
    }

    private func save(_ image: CGImage, from sourcePanel: ScreenshotOverlayPanel?) {
        guard isPresented, !isChoosingFile else { return }
        guard let data = ScreenshotImageExport.pngData(for: image) else {
            showExportFailure("暂时无法保存截图，请再试一次。")
            return
        }
        let dialog = NSSavePanel()
        dialog.allowedContentTypes = [.png]
        dialog.canCreateDirectories = true
        dialog.nameFieldStringValue = ScreenshotImageExport.defaultFilename()
        dialog.title = settings.text("保存截图")
        dialog.prompt = settings.text("保存")
        let currentGeneration = generation
        isChoosingFile = true
        savePanel = dialog
        panels.forEach { $0.level = .normal; $0.inputSuspended = true }
        // Starting capture must not activate Tidest. An explicit Save action
        // does need activation so the system filename dialog receives typing.
        NSApp.activate()
        dialog.begin { [weak self, weak sourcePanel, weak dialog] result in
            MainActor.assumeIsolated {
                guard let self, self.isPresented, self.generation == currentGeneration else { return }
                let destination = dialog?.url
                self.isChoosingFile = false
                self.savePanel = nil
                for panel in self.panels {
                    panel.level = .screenSaver
                    panel.inputSuspended = false
                }
                sourcePanel?.makeKeyAndOrderFront(nil)
                if let editor = sourcePanel?.contentView { sourcePanel?.makeFirstResponder(editor) }
                if result == .OK, let url = destination {
                    do {
                        try data.write(to: url, options: .atomic)
                        self.dismiss()
                    } catch {
                        self.showExportFailure("无法保存到这个位置，请选择其他位置再试一次。")
                    }
                }
            }
        }
    }

    private func pin(_ image: CGImage) {
        guard isPresented, !isChoosingFile else { return }
        let pin = ScreenshotPinWindow(image: image, settings: settings)
        pin.onClose = { [weak self, weak pin] in
            guard let pin else { return }
            self?.pinnedImages.removeAll { $0 === pin }
        }
        pinnedImages.append(pin)
        dismiss()
        pin.orderFrontRegardless()
        AppWindowLog.record("screenshot.pin-ordered-front", window: pin)
    }

    private func showCaptureFailure() {
        NSApp.activate()
        let alert = NSAlert()
        alert.messageText = settings.text("暂时无法截图")
        alert.informativeText = settings.text("请确认屏幕录制权限已开启，然后重试。")
        alert.addButton(withTitle: settings.text("重试"))
        alert.addButton(withTitle: settings.text("取消"))
        if alert.runModal() == .alertFirstButtonReturn, isPresented { startCapture() }
        else { dismiss() }
    }

    private func showExportFailure(_ key: String) {
        let alert = NSAlert()
        alert.messageText = settings.text(key)
        alert.addButton(withTitle: settings.text("好"))
        let previousLevels = panels.map(\.level)
        panels.forEach { $0.level = .normal }
        alert.runModal()
        for (panel, level) in zip(panels, previousLevels) { panel.level = level }
        let selected = panels.first(where: { !$0.selectionLocked })
        selected?.makeKeyAndOrderFront(nil)
        if let editor = selected?.contentView { selected?.makeFirstResponder(editor) }
    }

    #if DEBUG
    func showPreview(fullDisplay: Bool = false) {
        guard !isPresented, let screen = NSScreen.main else { return }
        previousApplication = NSWorkspace.shared.frontmostApplication
        beginSession()
        let size = screen.frame.size
        let scale = screen.backingScaleFactor
        guard let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { dismiss(); return }
        context.scaleBy(x: scale, y: scale)
        context.setFillColor(NSColor(calibratedRed: 0.12, green: 0.22, blue: 0.3, alpha: 1).cgColor)
        context.fill(CGRect(origin: .zero, size: size))
        let sampleWindow = fullDisplay ? CGRect(origin: .zero, size: size) :
            CGRect(x: size.width * 0.15, y: size.height * 0.22, width: size.width * 0.62, height: size.height * 0.6)
        context.setFillColor(NSColor(calibratedWhite: 0.96, alpha: 1).cgColor)
        context.fill(sampleWindow)
        context.setFillColor(NSColor(calibratedRed: 0.98, green: 0.72, blue: 0.28, alpha: 1).cgColor)
        context.fill(CGRect(x: sampleWindow.minX + 36, y: sampleWindow.minY + 42,
                            width: sampleWindow.width * 0.36, height: sampleWindow.height * 0.58))
        for index in 0..<7 {
            context.setFillColor(NSColor(calibratedWhite: index == 0 ? 0.25 : 0.78, alpha: 1).cgColor)
            context.fill(CGRect(x: sampleWindow.midX, y: sampleWindow.maxY - CGFloat(index * 34 + 55),
                                width: sampleWindow.width * (index == 0 ? 0.35 : 0.4), height: index == 0 ? 16 : 9))
        }
        guard let image = context.makeImage() else { dismiss(); return }
        show([ScreenshotDisplayCapture(frame: screen.frame, image: image, windowRects: [sampleWindow],
            safeAreaInsets: screen.safeAreaInsets, topOcclusion: ScreenshotCaptureGeometry.topOcclusion(screen: screen))])
    }
    #endif
}

private final class ScreenshotOverlayPanel: NSPanel {
    var selectionLocked = false
    var inputSuspended = false
    override var canBecomeKey: Bool { !selectionLocked && !inputSuspended }
    override var canBecomeMain: Bool { false }

    override func sendEvent(_ event: NSEvent) {
        // Keep inactive display overlays intercepting input; ignoring mouse
        // events would send a click through the frozen picture to a live app.
        guard !selectionLocked, !inputSuspended else { return }
        super.sendEvent(event)
    }
}
