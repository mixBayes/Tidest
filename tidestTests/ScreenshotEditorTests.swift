import AppKit
import XCTest
@testable import tidest

@MainActor
final class ScreenshotEditorTests: XCTestCase {
    func testInitialWindowHighlightClickAndDragUseTheSameBounds() throws {
        let rect = CGRect(x: 100, y: 150, width: 700, height: 400)
        let (clickWindow, clickEditor) = try makeEditor(windowRect: rect)
        let (dragWindow, dragEditor) = try makeEditor(windowRect: rect)
        defer { clickWindow.close(); dragWindow.close() }
        let point = CGPoint(x: 500, y: 300)
        clickEditor.updateWindowHighlight(at: point)
        XCTAssertNil(clickEditor.selectedRect)
        XCTAssertGreaterThan(try pixel(at: point, in: clickEditor).redComponent, 0.95)
        XCTAssertLessThan(try pixel(at: CGPoint(x: 900, y: 300), in: clickEditor).redComponent, 0.7)
        clickEditor.mouseDown(with: try event(.leftMouseDown, at: point, in: clickWindow))
        clickEditor.mouseUp(with: try event(.leftMouseUp, at: point, in: clickWindow))
        let start = CGPoint(x: rect.minX, y: rect.minY)
        let end = CGPoint(x: rect.maxX, y: rect.maxY)
        dragEditor.mouseDown(with: try event(.leftMouseDown, at: start, in: dragWindow))
        dragEditor.mouseDragged(with: try event(.leftMouseDragged, at: end, in: dragWindow))
        dragEditor.mouseUp(with: try event(.leftMouseUp, at: end, in: dragWindow))
        XCTAssertEqual(clickEditor.selectedRect, rect)
        XCTAssertEqual(dragEditor.selectedRect, clickEditor.selectedRect)
    }

    func testScreenshotPanelPreservesFrontmostApplicationAndFullScreenFrame() throws {
        let previous = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let controller = ScreenshotController()
        controller.showPreview()
        defer { controller.dismiss() }
        let panel = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "screenshotOverlay" })
        XCTAssertTrue(panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertEqual(panel.animationBehavior, .none)
        XCTAssertEqual(panel.frame, NSScreen.main?.frame)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, previous)
        controller.dismiss()
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, previous)
    }

    func testHoverBrightensDetectedWindowAndKeepsOutsideShaded() throws {
        let rect = CGRect(x: 100, y: 150, width: 700, height: 400)
        let (window, editor) = try makeEditor(windowRect: rect)
        defer { window.close() }
        let point = CGPoint(x: 500, y: 300)
        let outside = CGPoint(x: 900, y: 300)
        XCTAssertLessThan(try pixel(at: point, in: editor).redComponent, 0.7)
        editor.mouseMoved(with: try event(.mouseMoved, at: point, in: window))
        XCTAssertGreaterThan(try pixel(at: point, in: editor).redComponent, 0.95)
        XCTAssertLessThan(try pixel(at: outside, in: editor).redComponent, 0.7)
        XCTAssertNil(editor.selectedRect)

        editor.mouseMoved(with: try event(.mouseMoved, at: outside, in: window))
        XCTAssertLessThan(try pixel(at: point, in: editor).redComponent, 0.7, "Leaving the window must clear its hover highlight")
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        editor.mouseMoved(with: try event(.mouseMoved, at: outside, in: window))
        XCTAssertEqual(editor.selectedRect, rect)
        XCTAssertGreaterThan(try pixel(at: point, in: editor).redComponent, 0.95, "A confirmed selection stays bright when the pointer leaves")
        XCTAssertLessThan(try pixel(at: outside, in: editor).redComponent, 0.7)
    }

    func testSelectionBorderAndSelectedToolUseProductGreen() throws {
        let rect = CGRect(x: 100, y: 150, width: 700, height: 400)
        let (window, editor) = try makeEditor(windowRect: rect)
        defer { window.close() }
        let point = CGPoint(x: 300, y: 300)
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        XCTAssertEqual(editor.selectedRect, rect)
        let bitmap = try snapshot(editor)
        let sx = CGFloat(bitmap.pixelsWide) / editor.bounds.width
        let sy = CGFloat(bitmap.pixelsHigh) / editor.bounds.height
        var foundGreen = false
        for y in Int((editor.bounds.height - rect.minY - 2) * sy)...Int((editor.bounds.height - rect.minY + 2) * sy) {
            let color = try XCTUnwrap(bitmap.colorAt(x: Int(300 * sx), y: y)?.usingColorSpace(.deviceRGB))
            // Edge antialiasing and the display profile soften the source
            // color; test its green hue rather than exact channel values.
            if color.greenComponent > color.redComponent + 0.3 && color.blueComponent > color.redComponent + 0.1 {
                foundGreen = true
            }
        }
        if !foundGreen, let png = bitmap.representation(using: .png, properties: [:]) {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = "Crop outline rendering"
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        XCTAssertTrue(foundGreen, "The crop outline must use the product's green rather than yellow")
        let button = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotTool0" } as? NSButton)
        let tint = try XCTUnwrap(button.contentTintColor?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(tint.greenComponent, tint.redComponent + 0.5)
        XCTAssertGreaterThan(tint.blueComponent, tint.redComponent + 0.4)
    }

    func testSquareIconToolbarAndContextOptionsInEveryLanguage() throws {
        for language in AppLanguage.allCases {
            let (window, editor) = try makeEditor(language: language)
            defer { window.close() }
            let point = CGPoint(x: 500, y: 300)
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
            editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
            editor.layoutSubtreeIfNeeded()
            let toolbar = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotToolbar" })
            let secondary = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotOptionsToolbar" })
            XCTAssertTrue(secondary.isHidden)
            let buttons = descendants(toolbar).compactMap { $0 as? NSButton }
            XCTAssertEqual(buttons.count, 14)
            for button in buttons {
                XCTAssertEqual(button.frame.width, 36)
                XCTAssertEqual(button.frame.height, 36)
                XCTAssertTrue(button.title.isEmpty, "The main toolbar must have no visible text")
                XCTAssertNotNil(button.image, "Every icon needs a real image")
                XCTAssertFalse((button.toolTip ?? "").contains(where: { $0 >= "\u{4e00}" && $0 <= "\u{9fff}" }))
            }
            let float = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier() == "screenshotPin" })
            XCTAssertEqual(float.toolTip, "Float")
            let floatNames: [AppLanguage: String] = [.simplifiedChinese: "悬浮", .traditionalChinese: "懸浮", .english: "Float", .japanese: "フロート表示", .korean: "띄우기"]
            XCTAssertEqual(float.accessibilityLabel(), floatNames[language])
            XCTAssertNotNil(NSImage(systemSymbolName: "pip", accessibilityDescription: nil))
            for tool in ScreenshotTool.allCases {
                let control = try XCTUnwrap(buttons.first { $0.accessibilityIdentifier() == "screenshotTool\(tool.rawValue)" })
                control.performClick(nil)
                editor.layoutSubtreeIfNeeded()
                XCTAssertTrue(editor.bounds.contains(toolbar.frame), language.rawValue)
                if tool == .select {
                    XCTAssertTrue(secondary.isHidden)
                    continue
                }
                XCTAssertFalse(secondary.isHidden)
                XCTAssertTrue(editor.bounds.contains(secondary.frame), language.rawValue)
                XCTAssertFalse(toolbar.frame.intersects(secondary.frame))
                let options = descendants(secondary).compactMap { $0 as? NSButton }
                let colors = options.filter { $0.accessibilityIdentifier().hasPrefix("screenshotColor") }
                XCTAssertEqual(colors.count, tool == .mosaic ? 0 : 6)
                let prefix = tool == .mosaic ? "screenshotMosaicStrength" : (tool == .text ? "screenshotFontSize" : "screenshotStrokeWidth")
                XCTAssertEqual(options.filter { $0.accessibilityIdentifier().hasPrefix(prefix) }.count, 3)
                XCTAssertTrue(options.allSatisfy { $0.title.unicodeScalars.allSatisfy(\.isASCII) })
                for button in options {
                    XCTAssertEqual(button.frame.width, 36)
                    XCTAssertEqual(button.frame.height, 36)
                    XCTAssertTrue(secondary.bounds.contains(button.convert(button.bounds, to: secondary)))
                }
            }
        }
    }

    func testExistingAnnotationOpensItsOwnOptionsAndChangesOnlyItsStyle() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let point = CGPoint(x: 400, y: 300)
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        editor.document.annotations = [ScreenshotAnnotation(tool: .mosaic,
            points: [CGPoint(x: 300, y: 250), CGPoint(x: 600, y: 400)], color: .red, width: 3)]
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        let secondary = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotOptionsToolbar" })
        XCTAssertFalse(secondary.isHidden)
        XCTAssertFalse(descendants(secondary).contains { $0.accessibilityIdentifier().hasPrefix("screenshotColor") })
        let strong = try XCTUnwrap(descendants(secondary).first { $0.accessibilityIdentifier() == "screenshotMosaicStrength2" } as? NSButton)
        strong.performClick(nil)
        XCTAssertEqual(editor.document.annotations[0].mosaicBlockSize, 36)
        XCTAssertEqual(editor.document.annotations[0].width, 3)
        XCTAssertEqual(editor.document.annotations[0].color, .red)
        editor.document.undo()
        XCTAssertEqual(editor.document.annotations[0].mosaicBlockSize, 24)
    }

    private func makeEditor(language: AppLanguage = .simplifiedChinese, windowRect: CGRect? = nil) throws -> (NSWindow, ScreenshotEditorView) {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1000, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(frame)
        let settings = AppSettings(defaults: UserDefaults(suiteName: "ScreenshotEditorTests.\(UUID().uuidString)")!, persistChanges: false)
        settings.language = language
        let editor = ScreenshotEditorView(frame: frame, image: try XCTUnwrap(context.makeImage()), windowRects: [windowRect ?? frame], settings: settings)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (window, editor)
    }

    private func event(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
    }

    private func snapshot(_ view: NSView) throws -> NSBitmapImageRep {
        view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap
    }

    private func pixel(at point: CGPoint, in view: NSView) throws -> NSColor {
        let bitmap = try snapshot(view)
        let x = Int(point.x / view.bounds.width * CGFloat(bitmap.pixelsWide))
        let y = Int((view.bounds.height - point.y) / view.bounds.height * CGFloat(bitmap.pixelsHigh))
        return try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
    }

    private func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants($0) }
    }
}
