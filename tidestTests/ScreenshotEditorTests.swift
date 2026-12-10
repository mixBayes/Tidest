import AppKit
import XCTest
@testable import tidest

@MainActor
final class ScreenshotEditorTests: XCTestCase {
    func testDimensionsKeepOneCenteredControlFromHoverThroughDraggingAndEditing() throws {
        let (window, editor) = try makeEditor(windowRect: CGRect(x: 100, y: 150, width: 700, height: 400))
        defer { window.close() }
        editor.updateWindowHighlight(at: CGPoint(x: 400, y: 300))
        let badge = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotDimensions" })
        let width = try XCTUnwrap(descendants(badge).first { $0.accessibilityIdentifier() == "screenshotWidth" } as? NSTextField)
        let height = try XCTUnwrap(descendants(badge).first { $0.accessibilityIdentifier() == "screenshotHeight" } as? NSTextField)
        let badgeSize = badge.frame.size
        XCTAssertFalse(badge.isHidden)
        XCTAssertFalse(width.isEditable)
        XCTAssertEqual(width.stringValue, "700")
        XCTAssertEqual(height.stringValue, "400")
        editor.layoutSubtreeIfNeeded()
        let inputPoint = width.convert(CGPoint(x: 20, y: 10), to: editor)
        XCTAssertTrue(editor.hitTest(inputPoint) === editor, "The preview badge must let selection clicks reach the screenshot")
        let start = CGPoint(x: 150, y: 200), end = CGPoint(x: 650, y: 450)
        editor.mouseDown(with: try event(.leftMouseDown, at: start, in: window))
        editor.mouseDragged(with: try event(.leftMouseDragged, at: end, in: window))
        XCTAssertTrue(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotDimensions" } === badge)
        XCTAssertFalse(badge.isHidden)
        XCTAssertEqual(badge.frame.size, badgeSize)
        XCTAssertEqual(width.stringValue, "500")
        XCTAssertEqual(height.stringValue, "250")
        XCTAssertFalse(width.isEditable)
        editor.mouseUp(with: try event(.leftMouseUp, at: end, in: window))
        XCTAssertFalse(badge.isHidden)
        XCTAssertEqual(badge.frame.size, badgeSize)
        XCTAssertTrue(width.isEditable)
        editor.layoutSubtreeIfNeeded()
        for field in [width, height] {
            XCTAssertEqual(field.alignment, .center)
            XCTAssertEqual(field.convert(field.bounds, to: badge).midY, badge.bounds.midY, accuracy: 0.5)
            let textRect = try XCTUnwrap(field.cell).drawingRect(forBounds: field.bounds)
            XCTAssertEqual(textRect.midY, field.bounds.midY, accuracy: 0.5)
        }
    }

    func testSelectionCursorsAndActualDraggingAgreeAtCornersAndAlongWholeEdges() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        let handles = ScreenshotGeometry.handles(for: selection)
        let cases = handles.enumerated().map { ($0.offset, $0.element) } + [
            (1, CGPoint(x: 300, y: 150)), (3, CGPoint(x: 800, y: 250)),
            (5, CGPoint(x: 650, y: 550)), (7, CGPoint(x: 100, y: 250)),
            (0, CGPoint(x: 106, y: 156)), (2, CGPoint(x: 794, y: 156)),
            (4, CGPoint(x: 794, y: 544)), (6, CGPoint(x: 106, y: 544)),
            (1, CGPoint(x: 110, y: 151)), (7, CGPoint(x: 101, y: 160)),
            (1, CGPoint(x: 790, y: 151)), (3, CGPoint(x: 799, y: 160)),
            (5, CGPoint(x: 790, y: 549)), (3, CGPoint(x: 799, y: 540)),
            (5, CGPoint(x: 110, y: 549)), (7, CGPoint(x: 101, y: 540))
        ]
        let expected = [CGRect(x: 120, y: 165, width: 680, height: 385),
            CGRect(x: 100, y: 165, width: 700, height: 385), CGRect(x: 100, y: 165, width: 720, height: 385),
            CGRect(x: 100, y: 150, width: 720, height: 400), CGRect(x: 100, y: 150, width: 720, height: 415),
            CGRect(x: 100, y: 150, width: 700, height: 415), CGRect(x: 120, y: 150, width: 680, height: 415),
            CGRect(x: 120, y: 150, width: 680, height: 400)]
        for (handle, point) in cases {
            editor.document.selection = selection
            let move = try event(.mouseMoved, at: point, in: window)
            editor.mouseMoved(with: move)
            XCTAssertTrue(NSCursor.current === ScreenshotResizeCursor.handles[handle])
            editor.cursorUpdate(with: move)
            XCTAssertTrue(NSCursor.current === ScreenshotResizeCursor.handles[handle], "A system cursor update must preserve the resize hint")
            let end = CGPoint(x: point.x + 20, y: point.y + 15)
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
            editor.mouseDragged(with: try event(.leftMouseDragged, at: end, in: window))
            editor.mouseUp(with: try event(.leftMouseUp, at: end, in: window))
            XCTAssertEqual(editor.selectedRect, expected[handle])
        }
        editor.mouseMoved(with: try event(.mouseMoved, at: CGPoint(x: 400, y: 350), in: window))
        XCTAssertTrue(NSCursor.current === NSCursor.arrow)
    }

    func testTypedDimensionsApplyWithEnterWithoutCopyingAndExportAtThatSize() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let point = CGPoint(x: 500, y: 350)
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        let width = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotWidth" } as? NSTextField)
        let height = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotHeight" } as? NSTextField)
        var output: CGImage?
        editor.onCopy = { output = $0 }
        width.selectText(nil)
        let input = try XCTUnwrap(width.currentEditor() as? NSTextView)
        input.selectAll(nil)
        input.insertText("321", replacementRange: input.selectedRange())
        height.stringValue = "123"
        input.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        XCTAssertNil(output, "Enter in a size input must apply the size instead of completing the screenshot")
        XCTAssertEqual(editor.selectedRect?.size, CGSize(width: 321, height: 123))
        XCTAssertEqual(window.firstResponder as? ScreenshotEditorView, editor)
        let copy = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotCopy" } as? NSButton)
        copy.performClick(nil)
        XCTAssertEqual(output?.width, 321)
        XCTAssertEqual(output?.height, 123)
    }

    func testDimensionDraftSurvivesSwitchingFieldsAndEscapeDiscardsIt() async throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let point = CGPoint(x: 500, y: 350)
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        let original = editor.selectedRect
        let width = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotWidth" } as? NSTextField)
        let height = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotHeight" } as? NSTextField)
        width.selectText(nil)
        let widthEditor = try XCTUnwrap(width.currentEditor() as? NSTextView)
        widthEditor.selectAll(nil)
        widthEditor.insertText("321", replacementRange: widthEditor.selectedRange())
        widthEditor.doCommand(by: #selector(NSResponder.insertTab(_:)))
        await Task.yield()
        XCTAssertEqual(width.stringValue, "321")
        XCTAssertEqual(editor.selectedRect, original, "Switching fields must keep both values as one uncommitted edit")
        let heightEditor = try XCTUnwrap(height.currentEditor() as? NSTextView)
        heightEditor.selectAll(nil)
        heightEditor.insertText("123", replacementRange: heightEditor.selectedRange())
        heightEditor.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
        XCTAssertEqual(editor.selectedRect, original)
        XCTAssertEqual(width.stringValue, "1000")
        XCTAssertEqual(height.stringValue, "700")
        XCTAssertNotNil(editor.window, "Escape in a size input must keep the screenshot open")
    }

    func testInvalidDimensionsShowInlineFeedbackAndLeaveScreenshotUsable() throws {
        for language in AppLanguage.allCases {
            let (window, editor) = try makeEditor(language: language)
            defer { window.close() }
            let point = CGPoint(x: 500, y: 350)
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
            editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
            let original = editor.selectedRect
            let width = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotWidth" } as? NSTextField)
            let error = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotDimensionsError" } as? NSTextField)
            for invalid in ["0", "-3", "12.5", "9999999999999999999999999999", "1001"] {
                width.selectText(nil)
                let input = try XCTUnwrap(width.currentEditor() as? NSTextView)
                input.selectAll(nil)
                input.insertText(invalid, replacementRange: input.selectedRange())
                _ = editor.control(width, textView: input, doCommandBy: #selector(NSResponder.insertNewline(_:)))
                XCTAssertEqual(editor.selectedRect, original)
                XCTAssertFalse(error.isHidden)
                XCTAssertTrue(editor.bounds.contains(error.frame), "Inline errors must remain readable in every language")
                _ = editor.control(width, textView: input, doCommandBy: #selector(NSResponder.cancelOperation(_:)))
                XCTAssertTrue(error.isHidden)
            }
        }
    }

    func testFullDisplayControlsStayVisibleWithoutCroppingTheImage() throws {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let insets = NSEdgeInsets(top: 32, left: 0, bottom: 0, right: 0)
        let (window, editor) = try makeEditor(windowRect: bounds, safeAreaInsets: insets,
            topOcclusion: CGRect(x: 450, y: 668, width: 100, height: 32), backgroundColor: .black)
        defer { window.close() }
        let point = CGPoint(x: 500, y: 350)
        let handles = [CGPoint(x: 9, y: 3), CGPoint(x: 500, y: 3), CGPoint(x: 991, y: 3), CGPoint(x: 997, y: 350),
                       CGPoint(x: 991, y: 697), CGPoint(x: 500, y: 665), CGPoint(x: 9, y: 697), CGPoint(x: 3, y: 350)]
        editor.updateWindowHighlight(at: point)
        XCTAssertNil(editor.selectedRect)
        for confirmed in [false, true] {
            if confirmed {
                editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
                editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
                XCTAssertEqual(editor.selectedRect, bounds)
            }
            for handle in handles {
                let color = try pixel(at: handle, in: editor)
                XCTAssertGreaterThan(color.greenComponent, color.redComponent + 0.3, "Solid green handle at \(handle), confirmed: \(confirmed)")
                XCTAssertGreaterThan(color.blueComponent, color.redComponent + 0.2)
            }
        }
        for point in [CGPoint(x: 100, y: 0.5), CGPoint(x: 100, y: 699.5), CGPoint(x: 0.5, y: 100), CGPoint(x: 999.5, y: 100)] {
            let color = try pixel(at: point, in: editor)
            XCTAssertGreaterThan(color.greenComponent, color.redComponent + 0.3)
        }
        let image = try XCTUnwrap(editor.document.render())
        XCTAssertEqual(image.width, 1000)
        XCTAssertEqual(image.height, 700)
        let output = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 4, y: 4)?.usingColorSpace(.deviceRGB))
        XCTAssertLessThan(output.greenComponent, 0.05, "Selection controls must not appear in the exported image")
    }

    func testSolidHandlesStayInsidePartialSelectionAndTurnAtEveryCorner() throws {
        let rect = CGRect(x: 100, y: 150, width: 700, height: 400)
        let (window, editor) = try makeEditor(windowRect: rect, backgroundColor: .black)
        defer { window.close() }
        editor.updateWindowHighlight(at: CGPoint(x: 450, y: 350))
        let arms = [CGPoint(x: 112, y: 153), CGPoint(x: 103, y: 162),
                    CGPoint(x: 788, y: 153), CGPoint(x: 797, y: 162),
                    CGPoint(x: 788, y: 547), CGPoint(x: 797, y: 538),
                    CGPoint(x: 112, y: 547), CGPoint(x: 103, y: 538),
                    CGPoint(x: 450, y: 153), CGPoint(x: 450, y: 547),
                    CGPoint(x: 103, y: 350), CGPoint(x: 797, y: 350)]
        for point in arms {
            let color = try pixel(at: point, in: editor)
            XCTAssertGreaterThan(color.greenComponent, color.redComponent + 0.3, "Filled handle arm at \(point)")
        }
        let empty = [CGPoint(x: 112, y: 162), CGPoint(x: 788, y: 162),
                     CGPoint(x: 788, y: 538), CGPoint(x: 112, y: 538),
                     CGPoint(x: 450, y: 149), CGPoint(x: 450, y: 551),
                     CGPoint(x: 99, y: 350), CGPoint(x: 801, y: 350)]
        for point in empty {
            XCTAssertLessThan(try pixel(at: point, in: editor).greenComponent, 0.05,
                "The corner interior and area outside the capture boundary stay clear at \(point)")
        }
    }

    func testLongHandleEndsResizeWithoutJumpingAndNotchMidpointStaysCentered() throws {
        let (window, editor) = try makeEditor(topOcclusion: CGRect(x: 450, y: 668, width: 100, height: 32), backgroundColor: .black)
        defer { window.close() }
        let cases: [(CGPoint, CGPoint, CGRect)] = [
            (CGPoint(x: 507, y: 665), CGPoint(x: 507, y: 615), CGRect(x: 0, y: 0, width: 1000, height: 650)),
            // Only the corner resizes diagonally. The two longer arms resize one edge.
            (CGPoint(x: 997, y: 697), CGPoint(x: 917, y: 647), CGRect(x: 0, y: 0, width: 920, height: 650)),
            (CGPoint(x: 984, y: 697), CGPoint(x: 904, y: 647), CGRect(x: 0, y: 0, width: 1000, height: 650)),
            (CGPoint(x: 997, y: 685), CGPoint(x: 917, y: 635), CGRect(x: 0, y: 0, width: 920, height: 700)),
            (CGPoint(x: 997, y: 357), CGPoint(x: 917, y: 377), CGRect(x: 0, y: 0, width: 920, height: 700))
        ]
        for (start, end, expected) in cases {
            editor.document.selection = editor.bounds
            editor.mouseDown(with: try event(.leftMouseDown, at: start, in: window))
            editor.mouseDragged(with: try event(.leftMouseDragged, at: end, in: window))
            editor.mouseUp(with: try event(.leftMouseUp, at: end, in: window))
            XCTAssertEqual(editor.selectedRect, expected)
        }
    }

    func testInitialBorderFollowsWindowEdgesInsteadOfTheScreenSafeArea() throws {
        let rect = CGRect(x: 1, y: 1, width: 998, height: 698)
        let (window, editor) = try makeEditor(windowRect: rect, safeAreaInsets: .init(top: 32, left: 0, bottom: 0, right: 0), backgroundColor: .black)
        defer { window.close() }
        editor.updateWindowHighlight(at: CGPoint(x: 500, y: 350))
        for point in [CGPoint(x: 100, y: 1.5), CGPoint(x: 100, y: 698.5), CGPoint(x: 1.5, y: 100), CGPoint(x: 998.5, y: 100)] {
            let color = try pixel(at: point, in: editor)
            XCTAssertGreaterThan(color.greenComponent, color.redComponent + 0.3, "Outline must touch the actual window at \(point)")
        }
        for point in [CGPoint(x: 220, y: 4), CGPoint(x: 220, y: 664), CGPoint(x: 4, y: 100), CGPoint(x: 996, y: 100)] {
            XCTAssertLessThan(try pixel(at: point, in: editor).greenComponent, 0.05, "The former inset outline must be absent")
        }
    }

    func testVisibleFullDisplayHandleResizesByThePointerDelta() throws {
        let (window, editor) = try makeEditor(safeAreaInsets: .init(top: 32, left: 0, bottom: 0, right: 0))
        defer { window.close() }
        editor.document.selection = editor.bounds
        let start = CGPoint(x: 997, y: 697)
        let end = CGPoint(x: 917, y: 647)
        editor.mouseDown(with: try event(.leftMouseDown, at: start, in: window))
        editor.mouseDragged(with: try event(.leftMouseDragged, at: end, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: end, in: window))
        XCTAssertEqual(editor.selectedRect, CGRect(x: 0, y: 0, width: 920, height: 650))
    }

    func testTextInputStartsCompactGrowsAndShrinksWithItsContents() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        editor.document.selection = selection
        let field = try beginText(at: CGPoint(x: 200, y: 400), in: window, editor: editor)
        XCTAssertEqual(field.frame.width, 120)
        XCTAssertFalse(field.drawsBackground)
        let initialHeight = field.frame.height
        for text in ["Tidest", "Tidest screenshot notes — 文字测试 👋", String(repeating: "Long text ", count: 30), "Short"] {
            field.string = text
            editor.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
            let box = field.frame
            XCTAssertTrue(selection.contains(box))
            if text.count < 10 {
                XCTAssertEqual(box.width, 120, "Short labels keep the default width")
            } else if text.count < 100 {
                XCTAssertGreaterThan(box.width, 120)
                let measured = (text as NSString).size(withAttributes: [.font: try XCTUnwrap(field.font)])
                XCTAssertGreaterThan(field.frame.width, measured.width, "The whole label and caret must fit")
            } else {
                XCTAssertEqual(box.maxX, selection.maxX, "Long labels stop growing at the selection edge")
                XCTAssertGreaterThan(box.height, initialHeight * 2, "Long labels wrap and expand vertically")
                let container = try XCTUnwrap(field.textContainer)
                let layout = try XCTUnwrap(field.layoutManager)
                layout.ensureLayout(for: container)
                XCTAssertEqual(layout.glyphRange(for: container).length, layout.numberOfGlyphs)
                XCTAssertLessThanOrEqual(layout.usedRect(for: container).maxY, field.frame.height - 8)
                XCTAssertEqual(field.bounds.origin, .zero, "The text view must not scroll any text out of view")
                XCTAssertNil(field.enclosingScrollView)
            }
        }
        XCTAssertEqual(field.frame.width, 120, "Deleting text restores the compact width")
        XCTAssertEqual(field.frame.height, initialHeight)
        let color = try pixel(at: CGPoint(x: field.frame.maxX - 10, y: field.frame.midY), in: editor)
        XCTAssertGreaterThan(color.redComponent, 0.88)
        XCTAssertLessThan(color.redComponent, 0.98, "Empty input space has a light gray editing background")
        XCTAssertTrue(editor.document.annotations.isEmpty, "Typing must remain an uncommitted draft")
    }

    func testTextInputNearSelectionCornerFitsAfterFontChanges() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        editor.document.selection = selection
        let field = try beginText(at: CGPoint(x: 785, y: 165), in: window, editor: editor)
        field.string = "A longer text label"
        for (index, size) in [(0, 18), (2, 32), (1, 24)] {
            let button = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotFontSize\(index)" } as? NSButton)
            button.performClick(nil)
            XCTAssertEqual(field.font?.pointSize, CGFloat(size))
            XCTAssertTrue(selection.contains(field.frame))
        }
    }

    func testEscapeDiscardsOnlyTextAcrossEveryEscapeEntryPoint() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        let selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        editor.document.selection = selection
        let annotation = ScreenshotAnnotation(tool: .rectangle, points: [CGPoint(x: 150, y: 200), CGPoint(x: 200, y: 250)], color: .red, width: 3)
        editor.document.annotations = [annotation]
        var cancellations = 0
        editor.onCancel = { cancellations += 1 }
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 1,
            windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        for route in 0..<3 {
            let field = try beginText(at: CGPoint(x: 400, y: 400), in: window, editor: editor)
            field.string = "Discard this draft"
            switch route {
            case 0: editor.keyDown(with: escape)
            case 1: editor.cancelOperation(nil)
            default:
                XCTAssertTrue(editor.textView(field, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
            }
            XCTAssertNil(field.superview)
            XCTAssertEqual(cancellations, 0)
            XCTAssertEqual(editor.selectedRect, selection)
            XCTAssertEqual(editor.document.annotations.map(\.id), [annotation.id])
            XCTAssertFalse(editor.document.canUndo, "Discarding a draft must not add undo history")
        }
        editor.keyDown(with: escape)
        XCTAssertEqual(cancellations, 1, "Escape without a draft exits the screenshot")
    }

    func testReturnCommitsTextWithoutFinishingTheScreenshot() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        editor.document.selection = editor.bounds
        let field = try beginText(at: CGPoint(x: 200, y: 400), in: window, editor: editor)
        field.string = "Tidest notes"
        editor.textDidChange(Notification(name: NSText.didChangeNotification, object: field))
        let expectedOrigin = CGPoint(x: field.frame.minX + 6, y: field.frame.minY + 4)
        var copies = 0
        editor.onCopy = { _ in copies += 1 }
        XCTAssertTrue(editor.textView(field, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertNil(field.superview)
        XCTAssertEqual(editor.document.annotations.first?.text, "Tidest notes")
        XCTAssertEqual(editor.document.annotations.first?.points, [expectedOrigin])
        XCTAssertEqual(copies, 0)
        XCTAssertTrue(editor.document.canUndo)
    }

    func testToolbarStaysBottomCenteredAndOptionsOpenAboveIt() throws {
        let (window, editor) = try makeEditor(safeAreaInsets: .init(top: 32, left: 0, bottom: 0, right: 0))
        defer { window.close() }
        let toolbar = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotToolbar" })
        let secondary = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotOptionsToolbar" })
        var previous: CGRect?
        for rect in [editor.bounds, CGRect(x: 100, y: 150, width: 400, height: 250)] {
            editor.document.selection = rect
            for tool in [0, 1, 5, 6, 0] {
                let button = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotTool\(tool)" } as? NSButton)
                button.performClick(nil)
                editor.layoutSubtreeIfNeeded()
                XCTAssertEqual(toolbar.frame.midX, 500)
                XCTAssertEqual(toolbar.frame.minY, 20)
                if let previous { XCTAssertEqual(toolbar.frame, previous) }
                previous = toolbar.frame
                if tool != 0 {
                    XCTAssertEqual(secondary.frame.minY, toolbar.frame.maxY + 6)
                    XCTAssertTrue(editor.bounds.contains(secondary.frame))
                }
            }
        }
    }

    func testDoubleClickDetectedWindowCopiesItsSelectionOnce() throws {
        let rect = CGRect(x: 100, y: 150, width: 700, height: 400)
        let (window, editor) = try makeEditor(windowRect: rect)
        defer { window.close() }
        var copies: [CGImage] = []
        editor.onCopy = { copies.append($0) }
        let point = CGPoint(x: 600, y: 400)
        for count in [1, 2] {
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window, clickCount: count))
            editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window, clickCount: count))
        }
        XCTAssertEqual(copies.count, 1)
        XCTAssertEqual(copies.first?.width, 700)
        XCTAssertEqual(copies.first?.height, 400)
    }

    func testDoubleClickSelectionIncludesAnnotations() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        editor.document.selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        editor.document.annotations = [ScreenshotAnnotation(tool: .rectangle, points: [CGPoint(x: 200, y: 250), CGPoint(x: 400, y: 350)], color: .red, width: 6)]
        var copied: CGImage?
        editor.onCopy = { copied = $0 }
        editor.mouseDown(with: try event(.leftMouseDown, at: CGPoint(x: 700, y: 450), in: window, clickCount: 2))
        let image = try XCTUnwrap(copied)
        let red = try XCTUnwrap(NSBitmapImageRep(cgImage: image).colorAt(x: 200, y: 200)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(red.redComponent, 0.95)
        XCTAssertLessThan(red.greenComponent, 0.1)
        XCTAssertEqual(editor.document.annotations.count, 1)
    }

    func testDoubleClickDoesNotFinishAnnotationResizeOrDrawing() throws {
        let (window, editor) = try makeEditor()
        defer { window.close() }
        editor.document.selection = CGRect(x: 100, y: 150, width: 700, height: 400)
        editor.document.annotations = [ScreenshotAnnotation(tool: .rectangle, points: [CGPoint(x: 300, y: 250), CGPoint(x: 500, y: 350)], color: .red, width: 3)]
        var copies = 0
        editor.onCopy = { _ in copies += 1 }
        for point in [CGPoint(x: 350, y: 300), CGPoint(x: 100, y: 150), CGPoint(x: 900, y: 650)] {
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window, clickCount: 2))
            editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window, clickCount: 2))
        }
        for tool in [1, 5] {
            let button = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotTool\(tool)" } as? NSButton)
            button.performClick(nil)
            let point = CGPoint(x: 700, y: 450)
            editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window, clickCount: 2))
            editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window, clickCount: 2))
        }
        XCTAssertEqual(copies, 0)
    }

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
        XCTAssertEqual(editor.document.annotations[0].mosaicBlockSize, 12)
        XCTAssertEqual(editor.document.annotations[0].width, 3)
        XCTAssertEqual(editor.document.annotations[0].color, .red)
        editor.document.undo()
        XCTAssertEqual(editor.document.annotations[0].mosaicBlockSize, 8)
    }

    private func beginText(at point: CGPoint, in window: NSWindow, editor: ScreenshotEditorView) throws -> NSTextView {
        let button = try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotTool5" } as? NSButton)
        button.performClick(nil)
        editor.mouseDown(with: try event(.leftMouseDown, at: point, in: window))
        editor.mouseUp(with: try event(.leftMouseUp, at: point, in: window))
        return try XCTUnwrap(descendants(editor).first { $0.accessibilityIdentifier() == "screenshotTextInput" } as? NSTextView)
    }

    private func makeEditor(language: AppLanguage = .simplifiedChinese, windowRect: CGRect? = nil,
                            safeAreaInsets: NSEdgeInsets = NSEdgeInsets(), topOcclusion: CGRect? = nil,
                            backgroundColor: NSColor = .white) throws -> (NSWindow, ScreenshotEditorView) {
        let frame = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let context = try XCTUnwrap(CGContext(data: nil, width: 1000, height: 700, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(backgroundColor.cgColor)
        context.fill(frame)
        let settings = AppSettings(defaults: UserDefaults(suiteName: "ScreenshotEditorTests.\(UUID().uuidString)")!, persistChanges: false)
        settings.language = language
        let editor = ScreenshotEditorView(frame: frame, image: try XCTUnwrap(context.makeImage()), windowRects: [windowRect ?? frame],
            settings: settings, safeAreaInsets: safeAreaInsets, topOcclusion: topOcclusion)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = editor
        return (window, editor)
    }

    private func event(_ type: NSEvent.EventType, at point: CGPoint, in window: NSWindow, clickCount: Int = 1) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                                        windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clickCount, pressure: 1))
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
