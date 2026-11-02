import AppKit

/// One display's frozen image and its editing controls. All geometry is in
/// screen-local points with AppKit's bottom-left origin; only export uses pixels.
@MainActor
final class ScreenshotEditorView: NSView, NSTextViewDelegate, NSTextFieldDelegate {
    private static let accent = NSColor(srgbRed: 0, green: 0.96, blue: 0.63, alpha: 1)
    var onCopy: ((CGImage) -> Void)?
    var onSave: ((CGImage) -> Void)?
    var onPin: ((CGImage) -> Void)?
    var onCancel: (() -> Void)?
    var onSelectionStarted: (() -> Void)?

    let document: ScreenshotDocument
    private let settings: AppSettings
    private let frozenImage: NSImage
    private let windowRects: [CGRect]
    private let displaySafeAreaInsets: NSEdgeInsets
    private let topOcclusion: CGRect?
    private var hoverRect: CGRect?
    private var tool = ScreenshotTool.select
    private var color = NSColor.systemRed
    private var lineWidth: CGFloat = 3
    private var fontSize: CGFloat = 18
    private var mosaicBlockSize = ScreenshotAnnotation.defaultMosaicBlockSize
    private var selectedAnnotation: UUID?
    private var trackingAreasForCursor: [NSTrackingArea] = []
    private var startPoint = CGPoint.zero
    private var originalSelection: CGRect?
    private var originalAnnotations: [ScreenshotAnnotation] = []
    private var gesture: Gesture?
    private var textInput: NSTextView?
    private var textOrigin = CGPoint.zero
    private let toolbar = NSView()
    private let optionsToolbar = NSView()
    private var toolbarSize = CGSize.zero
    private var optionsSize = CGSize.zero
    private var displayedOptionsTool: ScreenshotTool?
    private var toolButtons: [ScreenshotTool: NSButton] = [:]
    private var colorButtons: [NSButton] = []
    private var optionButtons: [NSButton] = []
    private var undoButton: NSButton!
    private var redoButton: NSButton!
    private var dragHasCheckpoint = false
    private let dimensionsBadge = NSView()
    private let widthInput = NSTextField()
    private let heightInput = NSTextField()
    private let dimensionsError = NSTextField(labelWithString: "")
    private var isEditingDimensions = false

    private enum Gesture {
        case selection, moveSelection, resize(Int, CGPoint), draw, moveAnnotation(Int)
    }

    init(frame: NSRect, image: CGImage, windowRects: [CGRect], settings: AppSettings,
         safeAreaInsets: NSEdgeInsets = NSEdgeInsets(), topOcclusion: CGRect? = nil) {
        self.settings = settings
        self.windowRects = windowRects
        displaySafeAreaInsets = safeAreaInsets
        self.topOcclusion = topOcclusion
        document = ScreenshotDocument(image: image, canvasSize: frame.size)
        frozenImage = NSImage(cgImage: image, size: frame.size)
        super.init(frame: frame)
        setAccessibilityIdentifier("screenshotEditor")
        setAccessibilityLabel(settings.text("截图"))
        buildDimensionsBadge()
        buildToolbar()
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    var selectedRect: CGRect? { document.selection }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.acceptsMouseMovedEvents = true
        window?.makeFirstResponder(self)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreasForCursor.forEach { removeTrackingArea($0) }
        trackingAreasForCursor = [
            NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self),
            NSTrackingArea(rect: bounds, options: [.activeInKeyWindow, .cursorUpdate, .inVisibleRect], owner: self)
        ]
        trackingAreasForCursor.forEach { addTrackingArea($0) }
    }

    override func cursorUpdate(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }
    override func mouseEntered(with event: NSEvent) { updateCursor(at: convert(event.locationInWindow, from: nil)) }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if !widthInput.isEditable, hit === dimensionsBadge || hit.isDescendant(of: dimensionsBadge) { return self }
        return hit
    }

    override func draw(_ dirtyRect: NSRect) {
        frozenImage.draw(in: bounds, from: .zero, operation: .copy, fraction: 1)
        let rect = document.selection ?? hoverRect
        let shade = NSBezierPath(rect: bounds)
        // A detected window is the prospective capture region, so brighten
        // its contents while keeping the surrounding picture shaded.
        if let rect { shade.appendRect(rect) }
        shade.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.42).setFill()
        shade.fill()
        guard let rect else {
            drawHint(settings.text("拖动选择范围，单击选择窗口，按 Esc 取消"))
            return
        }
        if let selection = document.selection, let context = NSGraphicsContext.current?.cgContext {
            context.saveGState()
            context.clip(to: selection)
            for annotation in document.annotations { document.draw(annotation, in: context) }
            context.restoreGState()
        }
        Self.accent.setStroke()
        // Keep the outside of the stroke on the real capture boundary.
        // Only the small handles may move to avoid the display edge or notch.
        let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1
        outline.stroke()
        let handles = NSBezierPath()
        for segments in selectionHandleSegments(for: rect) {
            for segment in segments { handles.appendRect(segment) }
        }
        Self.accent.setFill()
        handles.fill()
        if let input = textInput {
            let strokeWidth = 1 / (window?.backingScaleFactor ?? 1)
            let box = NSBezierPath(roundedRect: input.frame.insetBy(dx: strokeWidth / 2, dy: strokeWidth / 2), xRadius: 4, yRadius: 4)
            NSColor(srgbRed: 0.94, green: 0.95, blue: 0.96, alpha: 0.96).setFill()
            box.fill()
            Self.accent.setStroke()
            box.lineWidth = strokeWidth
            box.stroke()
        }
        if let selectedAnnotation, let annotation = document.annotations.first(where: { $0.id == selectedAnnotation }) {
            NSColor.white.setStroke()
            let box = NSBezierPath(rect: annotation.frame.insetBy(dx: -4, dy: -4))
            box.setLineDash([4, 3], count: 2, phase: 0)
            box.stroke()
        }
    }

    private var visibleControlsBounds: CGRect {
        CGRect(x: bounds.minX + displaySafeAreaInsets.left,
               y: bounds.minY + displaySafeAreaInsets.bottom,
               width: bounds.width - displaySafeAreaInsets.left - displaySafeAreaInsets.right,
               height: bounds.height - displaySafeAreaInsets.top - displaySafeAreaInsets.bottom)
    }

    private func selectionHandleSegments(for selection: CGRect) -> [[CGRect]] {
        // The outline occupies the outermost point. Handles touch its inner
        // edge, including on a window that does not reach the display edge.
        let inner = selection.insetBy(dx: 1, dy: 1)
        guard inner.width > 0, inner.height > 0 else { return Array(repeating: [], count: 8) }
        let horizontal = CGSize(width: min(16, inner.width), height: min(4, inner.height))
        let vertical = CGSize(width: min(4, inner.width), height: min(16, inner.height))
        func h(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: horizontal) }
        func v(_ x: CGFloat, _ y: CGFloat) -> CGRect { CGRect(origin: CGPoint(x: x, y: y), size: vertical) }
        let rightH = inner.maxX - horizontal.width, rightV = inner.maxX - vertical.width
        let topH = inner.maxY - horizontal.height, topV = inner.maxY - vertical.height
        let handles = [
            [h(inner.minX, inner.minY), v(inner.minX, inner.minY)],
            [h(inner.midX - horizontal.width / 2, inner.minY)],
            [h(rightH, inner.minY), v(rightV, inner.minY)],
            [v(rightV, inner.midY - vertical.height / 2)],
            [h(rightH, topH), v(rightV, topV)],
            [h(inner.midX - horizontal.width / 2, topH)],
            [h(inner.minX, topH), v(inner.minX, topV)],
            [v(inner.minX, inner.midY - vertical.height / 2)]
        ]
        return handles.map { segments in
            if let occlusion = topOcclusion?.insetBy(dx: -1, dy: -1),
               segments.contains(where: { $0.intersects(occlusion) }) {
                let top = segments.map(\.maxY).max()!
                return segments.map { $0.offsetBy(dx: 0, dy: occlusion.minY - top) }
            }
            return segments
        }
    }

    private func resizeHandle(at point: CGPoint) -> Int? {
        guard let selection = document.selection else { return nil }
        let visibleHandles = selectionHandleSegments(for: selection)
        // Only the tip of each corner resizes diagonally. The longer painted
        // arms belong to their respective horizontal or vertical edges.
        let cornerReach = min(8, selection.width / 2, selection.height / 2)
        for handle in [0, 2, 4, 6] {
            let area = visibleHandles[handle].reduce(CGRect.null) { $0.union($1) }
            guard !area.isNull else { continue }
            let x = [0, 6].contains(handle) ? area.minX - 1 : area.maxX + 1
            let y = [0, 2].contains(handle) ? area.minY - 1 : area.maxY + 1
            if CGRect(x: x - cornerReach, y: y - cornerReach,
                      width: cornerReach * 2, height: cornerReach * 2).contains(point) { return handle }
        }
        for handle in [1, 3, 5, 7] {
            if visibleHandles[handle].contains(where: { $0.insetBy(dx: -4, dy: -4).contains(point) }) { return handle }
        }
        let edges: [(Int, CGRect)] = [
            (1, CGRect(x: selection.minX, y: selection.minY - 4, width: selection.width, height: 8)),
            (3, CGRect(x: selection.maxX - 4, y: selection.minY, width: 8, height: selection.height)),
            (5, CGRect(x: selection.minX, y: selection.maxY - 4, width: selection.width, height: 8)),
            (7, CGRect(x: selection.minX - 4, y: selection.minY, width: 8, height: selection.height))
        ]
        return edges.first { $0.1.contains(point) }?.0
    }

    private func drawHint(_ text: String) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let origin = CGPoint(x: max(12, (bounds.width - size.width) / 2), y: max(12, bounds.height - 60))
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }

    private func badgeFrame(size: CGSize, near rect: CGRect) -> CGRect {
        let visible = visibleControlsBounds
        let x = min(max(visible.minX + 6, rect.minX), max(visible.minX + 6, visible.maxX - size.width - 4))
        // Keep a label placed inside the crop below the top handle's filled arm.
        let y = rect.maxY + 6 + size.height < visible.maxY ? rect.maxY + 6 : max(visible.minY + 6, rect.maxY - size.height - 8)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }

    private func buildDimensionsBadge() {
        dimensionsBadge.wantsLayer = true
        dimensionsBadge.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.8).cgColor
        dimensionsBadge.layer?.cornerRadius = 4
        dimensionsBadge.layer?.borderWidth = 1
        dimensionsBadge.appearance = NSAppearance(named: .darkAqua)
        dimensionsBadge.setAccessibilityIdentifier("screenshotDimensions")
        dimensionsBadge.isHidden = true
        for (field, key, identifier) in [(widthInput, "宽度（像素）", "screenshotWidth"),
                                       (heightInput, "高度（像素）", "screenshotHeight")] {
            field.cell = ScreenshotDimensionCell(textCell: "")
            field.isBezeled = false
            field.drawsBackground = true
            field.backgroundColor = NSColor.white.withAlphaComponent(0.08)
            field.textColor = .white
            field.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            field.alignment = .center
            field.focusRingType = .none
            field.cell?.usesSingleLineMode = true
            field.isEditable = false
            field.isSelectable = false
            field.delegate = self
            field.setAccessibilityIdentifier(identifier)
            field.setAccessibilityLabel(settings.text(key))
            field.toolTip = settings.text("输入尺寸，按 Enter 应用")
            field.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([field.widthAnchor.constraint(equalToConstant: 52),
                                         field.heightAnchor.constraint(equalToConstant: 20)])
        }
        let labels = ["×", "px"].map { text in
            let label = NSTextField(labelWithString: text)
            label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            label.textColor = .white
            label.alignment = .center
            return label
        }
        let row = NSStackView(views: [widthInput, labels[0], heightInput, labels[1]])
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 4
        dimensionsBadge.frame.size = CGSize(width: ceil(row.fittingSize.width) + 12, height: 28)
        row.translatesAutoresizingMaskIntoConstraints = false
        dimensionsBadge.addSubview(row)
        NSLayoutConstraint.activate([row.centerXAnchor.constraint(equalTo: dimensionsBadge.centerXAnchor),
                                     row.centerYAnchor.constraint(equalTo: dimensionsBadge.centerYAnchor)])
        widthInput.nextKeyView = heightInput
        heightInput.nextKeyView = widthInput
        addSubview(dimensionsBadge)
        dimensionsError.font = .systemFont(ofSize: 11)
        dimensionsError.textColor = .systemOrange
        dimensionsError.drawsBackground = true
        dimensionsError.backgroundColor = NSColor.black.withAlphaComponent(0.9)
        dimensionsError.setAccessibilityIdentifier("screenshotDimensionsError")
        dimensionsError.isHidden = true
        addSubview(dimensionsError)
    }

    private func updateDimensionsBadge() {
        let rect = document.selection ?? hoverRect
        dimensionsBadge.isHidden = rect == nil
        let editable = document.selection != nil && gesture == nil
        for field in [widthInput, heightInput] {
            field.isEditable = editable
            field.isSelectable = editable
        }
        guard let rect else {
            dimensionsError.isHidden = true
            return
        }
        if !isEditingDimensions {
            let pixels = ScreenshotGeometry.pixelRect(rect, canvasSize: bounds.size,
                imageSize: CGSize(width: document.image.width, height: document.image.height))
            widthInput.stringValue = String(Int(pixels.width))
            heightInput.stringValue = String(Int(pixels.height))
        }
        dimensionsBadge.frame = badgeFrame(size: dimensionsBadge.frame.size, near: rect)
        dimensionsBadge.layer?.borderColor = (isEditingDimensions ? Self.accent : NSColor.white.withAlphaComponent(0.15)).cgColor
        if !dimensionsError.isHidden {
            dimensionsError.sizeToFit()
            let visible = visibleControlsBounds.insetBy(dx: 6, dy: 6)
            let size = dimensionsError.frame.size
            dimensionsError.frame.origin = CGPoint(x: min(dimensionsBadge.frame.minX, visible.maxX - size.width),
                y: max(visible.minY, dimensionsBadge.frame.minY - size.height - 4))
        }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field === widthInput || field === heightInput else { return }
        isEditingDimensions = true
        dimensionsError.isHidden = true
        finishText(commit: true)
        updateDimensionsBadge()
    }

    func controlTextDidChange(_ notification: Notification) {
        dimensionsError.isHidden = true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        // Let AppKit finish moving focus before deciding whether the user
        // switched between width and height or left the size inputs entirely.
        Task { @MainActor [weak self] in
            guard let self, isEditingDimensions,
                  widthInput.currentEditor() == nil, heightInput.currentEditor() == nil else { return }
            finishDimensions(commit: true)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            finishDimensions(commit: true, keepEditingOnError: true)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            finishDimensions(commit: false)
            return true
        }
        return false
    }

    private func finishDimensions(commit: Bool, keepEditingOnError: Bool = false) {
        guard isEditingDimensions else { return }
        var message: String?
        if commit {
            let width = Int(widthInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            let height = Int(heightInput.stringValue.trimmingCharacters(in: .whitespacesAndNewlines))
            if let width, let height, width > 0, height > 0 {
                if !document.resizeSelection(toPixelSize: CGSize(width: width, height: height)) {
                    message = settings.text("最大尺寸为 %@ × %@ 像素", String(document.image.width), String(document.image.height))
                }
            } else {
                message = settings.text("请输入大于 0 的整数")
            }
        }
        dimensionsError.stringValue = message ?? ""
        dimensionsError.isHidden = message == nil
        if message == nil || !keepEditingOnError {
            isEditingDimensions = false
            if widthInput.currentEditor() != nil || heightInput.currentEditor() != nil { window?.makeFirstResponder(self) }
        }
        refresh()
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateWindowHighlight(at: point)
        updateCursor(at: point)
    }

    private func updateCursor(at point: CGPoint) {
        if let input = textInput, input.frame.contains(point) { NSCursor.iBeam.set() }
        else if !dimensionsBadge.isHidden, widthInput.isEditable,
                [widthInput, heightInput].contains(where: { $0.convert($0.bounds, to: self).contains(point) }) { NSCursor.iBeam.set() }
        else if [toolbar, optionsToolbar].contains(where: { !$0.isHidden && $0.frame.contains(point) }) { NSCursor.arrow.set() }
        else if case .resize(let handle, _) = gesture { ScreenshotResizeCursor.handles[handle].set() }
        else if gesture == nil, let handle = resizeHandle(at: point) { ScreenshotResizeCursor.handles[handle].set() }
        else if case .selection = gesture { NSCursor.crosshair.set() }
        else { (document.selection != nil && tool == .select ? NSCursor.arrow : .crosshair).set() }
    }

    // Also called before the overlay's first paint, so entering screenshot
    // mode starts with the window under the pointer already highlighted.
    func updateWindowHighlight(at point: CGPoint) {
        guard document.selection == nil else { return }
        hoverRect = windowRects.first(where: { $0.contains(point) })
        updateDimensionsBadge()
        needsDisplay = true
    }

    override func mouseDown(with event: NSEvent) {
        commitText()
        window?.makeFirstResponder(self)
        let point = clamped(convert(event.locationInWindow, from: nil))
        startPoint = point
        originalSelection = document.selection
        originalAnnotations = document.annotations
        dragHasCheckpoint = false
        if document.selection == nil {
            onSelectionStarted?()
            gesture = .selection
            hoverRect = windowRects.first(where: { $0.contains(point) })
            updateDimensionsBadge()
            return
        }
        guard let selection = document.selection else { return }
        if let handle = resizeHandle(at: point) {
            let originalHandle = ScreenshotGeometry.handles(for: selection)[handle]
            let offset = CGPoint(x: originalHandle.x - point.x, y: originalHandle.y - point.y)
            gesture = .resize(handle, offset)
            updateDimensionsBadge()
            updateCursor(at: point)
            return
        }
        guard selection.contains(point) else {
            selectedAnnotation = nil
            tool = .select
            gesture = .selection
            hoverRect = windowRects.first(where: { $0.contains(point) })
            toolbar.isHidden = true
            updateDimensionsBadge()
            return
        }
        if tool == .select {
            if let index = document.annotations.lastIndex(where: { hit($0, at: point) }) {
                selectedAnnotation = document.annotations[index].id
                loadStyle(document.annotations[index])
                gesture = .moveAnnotation(index)
            } else {
                selectedAnnotation = nil
                if event.clickCount == 2 {
                    gesture = nil
                    copyImage()
                    return
                }
                gesture = .moveSelection
            }
        } else if tool == .text {
            beginText(at: point)
            gesture = nil
        } else {
            checkpointForDrag()
            selectedAnnotation = nil
            document.annotations.append(ScreenshotAnnotation(tool: tool, points: [point, point], color: color, width: lineWidth,
                                                             fontSize: fontSize, mosaicBlockSize: mosaicBlockSize))
            gesture = .draw
        }
        refresh()
        updateCursor(at: point)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let gesture else { return }
        let point = clamped(convert(event.locationInWindow, from: nil))
        let delta = CGPoint(x: point.x - startPoint.x, y: point.y - startPoint.y)
        guard abs(delta.x) + abs(delta.y) > 1 else { return }
        checkpointForDrag()
        switch gesture {
        case .selection:
            document.selection = ScreenshotGeometry.rectangle(from: startPoint, to: point, within: bounds)
            // A fresh crop starts a fresh annotation canvas.
            document.annotations = []
        case .moveSelection:
            guard let originalSelection else { return }
            let moved = ScreenshotGeometry.moved(originalSelection, by: delta, within: bounds)
            document.selection = moved
            let actual = CGPoint(x: moved.minX - originalSelection.minX, y: moved.minY - originalSelection.minY)
            document.annotations = originalAnnotations.map { annotation in
                var annotation = annotation
                annotation.translate(by: actual)
                return annotation
            }
        case .resize(let handle, let offset):
            guard let originalSelection else { return }
            let target = CGPoint(x: point.x + offset.x, y: point.y + offset.y)
            document.selection = ScreenshotGeometry.resized(originalSelection, handle: handle, to: target, within: bounds)
        case .draw:
            guard let index = document.annotations.indices.last, let selection = document.selection else { return }
            let end = CGPoint(x: min(max(point.x, selection.minX), selection.maxX), y: min(max(point.y, selection.minY), selection.maxY))
            if tool == .pen { document.annotations[index].points.append(end) }
            else { document.annotations[index].points = [startPoint, end] }
        case .moveAnnotation(let index):
            guard originalAnnotations.indices.contains(index), let selection = document.selection else { return }
            var annotation = originalAnnotations[index]
            let moved = ScreenshotGeometry.moved(annotation.frame, by: delta, within: selection)
            annotation.translate(by: CGPoint(x: moved.minX - annotation.frame.minX, y: moved.minY - annotation.frame.minY))
            document.annotations[index] = annotation
        }
        refresh()
        updateCursor(at: point)
    }

    override func mouseUp(with event: NSEvent) {
        if case .selection = gesture, !dragHasCheckpoint, let hoverRect {
            document.checkpoint()
            document.selection = hoverRect
            document.annotations = []
        }
        if let selection = document.selection, selection.width < 2 || selection.height < 2 {
            if dragHasCheckpoint { document.cancelEdit() }
            else { document.selection = originalSelection }
        }
        if case .draw = gesture, let annotation = document.annotations.last,
           annotation.tool != .pen, annotation.frame.width < 1, annotation.frame.height < 1 {
            document.cancelEdit()
        }
        gesture = nil
        refresh()
    }

    private func checkpointForDrag() {
        guard !dragHasCheckpoint else { return }
        document.checkpoint()
        dragHasCheckpoint = true
    }

    private func hit(_ annotation: ScreenshotAnnotation, at point: CGPoint) -> Bool {
        if annotation.tool == .arrow || annotation.tool == .pen {
            for pair in zip(annotation.points, annotation.points.dropFirst()) {
                let dx = pair.1.x - pair.0.x, dy = pair.1.y - pair.0.y
                let length = dx * dx + dy * dy
                let t = length > 0 ? min(1, max(0, ((point.x - pair.0.x) * dx + (point.y - pair.0.y) * dy) / length)) : 0
                if hypot(point.x - pair.0.x - t * dx, point.y - pair.0.y - t * dy) <= max(7, annotation.width) { return true }
            }
            return false
        }
        return annotation.frame.insetBy(dx: -5, dy: -5).contains(point)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x, 0), bounds.width), y: min(max(point.y, 0), bounds.height))
    }

    override func keyDown(with event: NSEvent) {
        let command = event.modifierFlags.contains(.command)
        if event.keyCode == 53 { cancelOperation(nil); return }
        if command && event.charactersIgnoringModifiers?.lowercased() == "z" {
            if event.modifierFlags.contains(.shift) { redo() } else { undo() }
            return
        }
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelected(); return }
        if event.keyCode == 36 || event.keyCode == 76 { copyImage(); return }
        if command && event.charactersIgnoringModifiers?.lowercased() == "c" { copyImage(); return }
        if command && event.charactersIgnoringModifiers?.lowercased() == "s" { saveImage(); return }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        if isEditingDimensions { finishDimensions(commit: false) }
        else if textInput != nil { finishText(commit: false) }
        else { onCancel?() }
    }

    private var textInputPadding: CGSize {
        CGSize(width: min(6, (document.selection?.width ?? 0) / 4),
               height: min(4, (document.selection?.height ?? 0) / 4))
    }

    private func beginText(at point: CGPoint) {
        guard let selection = document.selection else { return }
        selectedAnnotation = nil
        let width = min(120, selection.width)
        let origin = CGPoint(x: min(max(point.x, selection.minX), selection.maxX - width),
                             y: min(max(point.y, selection.minY), selection.maxY))
        let input = NSTextView(frame: CGRect(origin: origin, size: CGSize(width: width, height: 0)))
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = true
        input.drawsBackground = false
        input.isHorizontallyResizable = false
        input.isVerticallyResizable = false
        input.textContainerInset = textInputPadding
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = true
        input.textContainer?.heightTracksTextView = false
        input.typingAttributes = ScreenshotAnnotation.textAttributes(fontSize: fontSize, color: color)
        input.font = .systemFont(ofSize: fontSize)
        input.textColor = color
        input.insertionPointColor = Self.accent
        input.selectedTextAttributes = [.backgroundColor: Self.accent.withAlphaComponent(0.2)]
        input.delegate = self
        input.setAccessibilityIdentifier("screenshotTextInput")
        input.setAccessibilityLabel(settings.text("文字"))
        addSubview(input)
        textInput = input
        layoutTextInput()
        window?.makeFirstResponder(input)
    }

    func textDidChange(_ notification: Notification) {
        layoutTextInput()
    }

    private func layoutTextInput() {
        guard let input = textInput, let selection = document.selection else { return }
        let padding = textInputPadding
        let natural = ScreenshotAnnotation.textSize(input.string, fontSize: fontSize, width: .greatestFiniteMagnitude)
        let x = input.frame.minX
        let width = min(max(120, natural.width + 2 * padding.width + 2), selection.maxX - x)
        let content = ScreenshotAnnotation.textSize(input.string, fontSize: fontSize, width: width - 2 * padding.width)
        let height = content.height + 2 * padding.height
        let y = min(max(input.frame.maxY - height, selection.minY), selection.maxY - height)
        input.frame = CGRect(x: x, y: y, width: width, height: height)
        input.textContainer?.containerSize = CGSize(width: width - 2 * padding.width, height: .greatestFiniteMagnitude)
        textOrigin = CGPoint(x: x + padding.width, y: y + padding.height)
        needsDisplay = true
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            cancelOperation(textView)
            return true
        }
        return false
    }

    private func commitText() {
        finishDimensions(commit: true)
        finishText(commit: true)
    }

    private func finishText(commit: Bool) {
        guard let input = textInput else { return }
        let text = input.string.trimmingCharacters(in: .whitespacesAndNewlines)
        textInput = nil
        if window?.firstResponder === input { window?.makeFirstResponder(self) }
        input.removeFromSuperview()
        if commit && !text.isEmpty {
            document.checkpoint()
            let annotation = ScreenshotAnnotation(tool: .text, points: [textOrigin], color: color, width: lineWidth,
                text: text, fontSize: fontSize, textWidth: input.frame.width - 2 * textInputPadding.width)
            document.annotations.append(annotation)
            selectedAnnotation = annotation.id
        }
        refresh()
    }

    private func buildToolbar() {
        stylePanel(toolbar, identifier: "screenshotToolbar")
        stylePanel(optionsToolbar, identifier: "screenshotOptionsToolbar")
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
        for tool in ScreenshotTool.allCases {
            let button = iconButton(tool.symbol, key: tool.titleKey, identifier: "screenshotTool\(tool.rawValue)", action: #selector(chooseTool(_:)))
            button.tag = tool.rawValue
            toolButtons[tool] = button
            row.addArrangedSubview(button)
        }
        row.addArrangedSubview(separator())
        undoButton = iconButton("arrow.uturn.backward", key: "撤销", identifier: "screenshotUndo", action: #selector(undo))
        redoButton = iconButton("arrow.uturn.forward", key: "重做", identifier: "screenshotRedo", action: #selector(redo))
        row.addArrangedSubview(undoButton)
        row.addArrangedSubview(redoButton)
        row.addArrangedSubview(iconButton("trash", key: "删除标注", identifier: "screenshotDelete", action: #selector(deleteSelected)))
        row.addArrangedSubview(separator())
        row.addArrangedSubview(iconButton("pip", key: "悬浮", identifier: "screenshotPin", action: #selector(pinImage)))
        row.addArrangedSubview(iconButton("square.and.arrow.down", key: "保存", identifier: "screenshotSave", action: #selector(saveImage)))
        row.addArrangedSubview(iconButton("xmark", key: "取消", identifier: "screenshotCancel", action: #selector(cancel)))
        let done = iconButton("checkmark", key: "完成", identifier: "screenshotCopy", action: #selector(copyImage))
        let ink = NSColor(srgbRed: 0.03, green: 0.12, blue: 0.09, alpha: 1)
        done.layer?.backgroundColor = Self.accent.cgColor
        done.contentTintColor = ink
        done.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
            .applying(NSImage.SymbolConfiguration(paletteColors: [ink]))
        row.addArrangedSubview(done)
        toolbarSize = CGSize(width: ceil(row.fittingSize.width) + 20, height: ceil(row.fittingSize.height) + 16)
        install(row, in: toolbar)
        toolbar.frame.size = toolbarSize
        toolbar.isHidden = true
        optionsToolbar.isHidden = true
    }

    private func stylePanel(_ panel: NSView, identifier: String) {
        panel.wantsLayer = true
        panel.layer?.cornerRadius = 10
        panel.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.095, alpha: 0.98).cgColor
        panel.layer?.borderColor = NSColor.white.withAlphaComponent(0.12).cgColor
        panel.layer?.borderWidth = 1
        panel.layer?.shadowColor = NSColor.black.cgColor
        panel.layer?.shadowOpacity = 0.28
        panel.layer?.shadowRadius = 14
        panel.layer?.shadowOffset = CGSize(width: 0, height: -5)
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.setAccessibilityElement(true)
        panel.setAccessibilityRole(.group)
        panel.setAccessibilityIdentifier(identifier)
        addSubview(panel)
    }

    private func install(_ row: NSStackView, in panel: NSView) {
        // Size the floating panel before constraining its fixed-size controls;
        // a new panel otherwise still advertises a zero-width autoresizing mask.
        panel.frame.size = CGSize(width: ceil(row.fittingSize.width) + 20, height: ceil(row.fittingSize.height) + 16)
        row.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 10),
            row.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -10),
            row.topAnchor.constraint(equalTo: panel.topAnchor, constant: 8),
            row.bottomAnchor.constraint(equalTo: panel.bottomAnchor, constant: -8)
        ])
    }

    private var optionsTool: ScreenshotTool? {
        if let annotation = document.annotations.first(where: { $0.id == selectedAnnotation }) { return annotation.tool }
        return tool == .select ? nil : tool
    }

    private func rebuildOptions(for value: ScreenshotTool?) {
        guard value != displayedOptionsTool else { return }
        displayedOptionsTool = value
        optionsToolbar.subviews.forEach { $0.removeFromSuperview() }
        colorButtons.removeAll()
        optionButtons.removeAll()
        guard let value else { optionsSize = .zero; return }
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 6
        if value != .mosaic {
            let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
            for (index, tint) in palette.enumerated() {
                let button = ScreenshotToolbarButton(image: colorSwatch(tint), target: self, action: #selector(chooseColor(_:)))
                styleButton(button)
                button.tag = index
                button.toolTip = ["Red", "Yellow", "Green", "Blue", "White", "Black"][index]
                button.setAccessibilityLabel(settings.text(["红色", "黄色", "绿色", "蓝色", "白色", "黑色"][index]))
                button.setAccessibilityIdentifier("screenshotColor\(index)")
                colorButtons.append(button)
                row.addArrangedSubview(button)
            }
            row.addArrangedSubview(separator())
        }
        let values: [CGFloat] = value == .mosaic ? ScreenshotAnnotation.mosaicBlockSizes : (value == .text ? [18, 24, 32] : [1.5, 3, 6])
        for (index, number) in values.enumerated() {
            let button: NSButton
            if value == .text {
                button = ScreenshotToolbarButton(title: String(Int(number)), target: self, action: #selector(chooseOption(_:)))
                styleButton(button)
                button.font = .monospacedDigitSystemFont(ofSize: 13, weight: .medium)
            } else {
                button = ScreenshotToolbarButton(image: optionGlyph(mosaic: value == .mosaic, index: index), target: self, action: #selector(chooseOption(_:)))
                styleButton(button)
            }
            button.tag = index
            let kind = value == .mosaic ? "screenshotMosaicStrength" : (value == .text ? "screenshotFontSize" : "screenshotStrokeWidth")
            button.setAccessibilityIdentifier("\(kind)\(index)")
            button.setAccessibilityLabel(value == .mosaic ? "Mosaic \(Int(number))" : (value == .text ? "Font size \(Int(number))" : "Stroke width \(number)"))
            button.toolTip = value == .mosaic ? ["Light", "Medium", "Strong"][index] : (value == .text ? "\(Int(number)) pt" : "\(number) pt")
            optionButtons.append(button)
            row.addArrangedSubview(button)
        }
        optionsSize = CGSize(width: ceil(row.fittingSize.width) + 20, height: ceil(row.fittingSize.height) + 16)
        install(row, in: optionsToolbar)
    }

    private func colorSwatch(_ tint: NSColor) -> NSImage {
        NSImage(size: CGSize(width: 18, height: 18), flipped: false) { rect in
            tint.setFill()
            let path = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
            path.fill()
            NSColor.white.withAlphaComponent(0.3).setStroke()
            path.lineWidth = 0.75
            path.stroke()
            return true
        }
    }

    private func optionGlyph(mosaic: Bool, index: Int) -> NSImage {
        let image = NSImage(size: CGSize(width: 24, height: 18), flipped: false) { rect in
            if mosaic {
                let columns = [6, 4, 2][index]
                let side = 16 / CGFloat(columns)
                for y in 0..<columns {
                    for x in 0..<columns where (x + y).isMultiple(of: 2) {
                        NSColor.white.setFill()
                        NSBezierPath(rect: CGRect(x: 4 + CGFloat(x) * side, y: 1 + CGFloat(y) * side, width: side, height: side)).fill()
                    }
                }
            } else {
                let width: CGFloat = [1.5, 3, 6][index]
                NSColor.white.setFill()
                NSBezierPath(roundedRect: CGRect(x: 2, y: rect.midY - width / 2, width: 20, height: width), xRadius: width / 2, yRadius: width / 2).fill()
            }
            return true
        }
        image.isTemplate = true
        return image
    }

    private func iconButton(_ symbol: String, key: String, identifier: String, action: Selector) -> NSButton {
        let button = ScreenshotToolbarButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage(), target: self, action: action)
        styleButton(button)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
        button.imagePosition = .imageOnly
        let english = Bundle(for: AppSettings.self).path(forResource: "en", ofType: "lproj").flatMap(Bundle.init(path:))
        button.toolTip = english?.localizedString(forKey: key, value: nil, table: nil)
        if identifier == "screenshotCopy" { button.toolTip = "Copy to Clipboard" }
        button.setAccessibilityLabel(settings.text(key))
        button.setAccessibilityIdentifier(identifier)
        return button
    }

    private func styleButton(_ button: NSButton) {
        if button.image != nil {
            button.title = ""
            button.imagePosition = .imageOnly
        }
        button.bezelStyle = .recessed
        button.isBordered = false
        button.alignment = .center
        button.contentTintColor = .white
        button.wantsLayer = true
        button.layer?.cornerRadius = 6
        button.layer?.backgroundColor = NSColor.clear.cgColor
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: 36),
            button.heightAnchor.constraint(equalToConstant: 36)
        ])
    }

    private func separator() -> NSView {
        let view = NSBox()
        view.boxType = .separator
        view.widthAnchor.constraint(equalToConstant: 1).isActive = true
        view.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return view
    }

    private func highlight(_ button: NSButton, selected: Bool, imageSymbol: Bool = false) {
        let tint = selected ? Self.accent : NSColor.white
        button.state = selected ? .on : .off
        button.contentTintColor = tint
        if !button.title.isEmpty {
            button.attributedTitle = NSAttributedString(string: button.title, attributes: [.font: button.font ?? NSFont.systemFont(ofSize: 13), .foregroundColor: tint])
        }
        if imageSymbol {
            button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 18, weight: .medium)
                .applying(NSImage.SymbolConfiguration(paletteColors: [tint]))
        }
        button.layer?.backgroundColor = (selected ? Self.accent.withAlphaComponent(0.16) : NSColor.clear).cgColor
        button.layer?.borderColor = Self.accent.withAlphaComponent(0.5).cgColor
        button.layer?.borderWidth = selected ? 1 : 0
    }

    private func refresh() {
        updateDimensionsBadge()
        let hidden = document.selection == nil || gesture != nil
        toolbar.isHidden = hidden
        rebuildOptions(for: optionsTool)
        optionsToolbar.isHidden = hidden || optionsTool == nil
        if let selection = document.selection {
            let visible = visibleControlsBounds
            let width = min(visible.width - 24, toolbarSize.width)
            toolbar.frame = CGRect(x: visible.midX - width / 2, y: visible.minY + 20, width: width, height: toolbarSize.height)
            toolbar.layoutSubtreeIfNeeded()
            if !optionsToolbar.isHidden {
                let anchor = toolButtons[optionsTool ?? .select]!
                let center = anchor.convert(anchor.bounds, to: self).midX
                let optionsWidth = min(optionsSize.width, visible.width - 24)
                let optionsX = max(visible.minX + 12, min(center - optionsWidth / 2, visible.maxX - optionsWidth - 12))
                optionsToolbar.frame = CGRect(x: optionsX, y: toolbar.frame.maxY + 6, width: optionsWidth, height: optionsSize.height)
            }
            let pixels = ScreenshotGeometry.pixelRect(selection, canvasSize: bounds.size,
                imageSize: CGSize(width: document.image.width, height: document.image.height))
            setAccessibilityValue("\(Int(pixels.width)) × \(Int(pixels.height))")
        }
        for (item, button) in toolButtons { highlight(button, selected: item == tool, imageSymbol: true) }
        let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
        for button in colorButtons { highlight(button, selected: palette[button.tag] == color) }
        let values: [CGFloat] = optionsTool == .mosaic ? ScreenshotAnnotation.mosaicBlockSizes : (optionsTool == .text ? [18, 24, 32] : [1.5, 3, 6])
        let current = optionsTool == .mosaic ? mosaicBlockSize : (optionsTool == .text ? fontSize : lineWidth)
        for button in optionButtons { highlight(button, selected: values[button.tag] == current) }
        undoButton?.isEnabled = document.canUndo
        redoButton?.isEnabled = document.canRedo
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
    }

    private func loadStyle(_ annotation: ScreenshotAnnotation) {
        switch annotation.tool {
        case .mosaic: mosaicBlockSize = annotation.mosaicBlockSize
        case .text:
            color = annotation.color
            fontSize = annotation.fontSize
        default:
            color = annotation.color
            lineWidth = annotation.width
        }
    }

    @objc private func chooseTool(_ sender: NSButton) {
        commitText()
        tool = ScreenshotTool(rawValue: sender.tag) ?? .select
        selectedAnnotation = nil
        window?.makeFirstResponder(self)
        refresh()
    }

    @objc private func chooseColor(_ sender: NSButton) {
        finishDimensions(commit: true)
        let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
        guard palette.indices.contains(sender.tag) else { return }
        color = palette[sender.tag]
        textInput?.textColor = color
        changeSelectedStyle()
        refresh()
    }

    @objc private func chooseOption(_ sender: NSButton) {
        finishDimensions(commit: true)
        switch optionsTool {
        case .text:
            fontSize = [CGFloat(18), 24, 32][sender.tag]
            textInput?.font = .systemFont(ofSize: fontSize)
            layoutTextInput()
        case .mosaic:
            mosaicBlockSize = ScreenshotAnnotation.mosaicBlockSizes[sender.tag]
        default:
            lineWidth = [CGFloat(1.5), 3, 6][sender.tag]
        }
        changeSelectedStyle()
        refresh()
    }

    private func changeSelectedStyle() {
        guard let index = document.annotations.firstIndex(where: { $0.id == selectedAnnotation }) else { return }
        document.checkpoint()
        switch document.annotations[index].tool {
        case .mosaic: document.annotations[index].mosaicBlockSize = mosaicBlockSize
        case .text:
            document.annotations[index].color = color
            document.annotations[index].fontSize = fontSize
        default:
            document.annotations[index].color = color
            document.annotations[index].width = lineWidth
        }
        refresh()
    }

    @objc private func undo() {
        commitText()
        document.undo()
        selectedAnnotation = nil
        refresh()
    }

    @objc private func redo() {
        commitText()
        document.redo()
        selectedAnnotation = nil
        refresh()
    }

    @objc private func deleteSelected() {
        guard let selectedAnnotation, let index = document.annotations.firstIndex(where: { $0.id == selectedAnnotation }) else { return }
        document.checkpoint()
        document.annotations.remove(at: index)
        self.selectedAnnotation = nil
        refresh()
    }

    @objc private func copyImage() {
        commitText()
        if let image = document.render() { onCopy?(image) }
    }

    @objc private func saveImage() {
        commitText()
        if let image = document.render() { onSave?(image) }
    }

    @objc private func pinImage() {
        commitText()
        if let image = document.render() { onPin?(image) }
    }

    @objc private func cancel() { onCancel?() }
}

/// Keep the resting text and AppKit's shared field editor on the same center line.
private final class ScreenshotDimensionCell: NSTextFieldCell {
    override func drawingRect(forBounds rect: NSRect) -> NSRect {
        var result = super.drawingRect(forBounds: rect)
        let height = min(result.height, cellSize(forBounds: rect).height)
        result.origin.y += (result.height - height) / 2
        result.size.height = height
        return result
    }

    override func select(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText,
                         delegate: Any?, start selStart: Int, length selLength: Int) {
        super.select(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj,
                     delegate: delegate, start: selStart, length: selLength)
    }

    override func edit(withFrame rect: NSRect, in controlView: NSView, editor textObj: NSText,
                       delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: drawingRect(forBounds: rect), in: controlView, editor: textObj,
                   delegate: delegate, event: event)
    }
}

final class ScreenshotToolbarButton: NSButton {
    var hoverColor: NSColor?
    // AppKit otherwise adds symbol-specific optical insets outside the size
    // constraints. Our square background and hit area use the constrained frame.
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }

    private var tooltipText: String?
    private var tooltipTracking: NSTrackingArea?
    private var tooltipTask: Task<Void, Never>?
    private var tooltipPanel: NSPanel?

    // Native help windows sit behind the screen-saver-level capture panel.
    // Keep the familiar property, but show our hint above its owning window.
    override var toolTip: String? {
        get { tooltipText }
        set {
            tooltipText = newValue
            setAccessibilityHelp(newValue)
            hideTooltip()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tooltipTracking { removeTrackingArea(tooltipTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tooltipTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        if let hoverColor { layer?.backgroundColor = hoverColor.cgColor }
        hideTooltip()
        tooltipTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(400)) } catch { return }
            self?.showTooltip()
        }
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        if hoverColor != nil { layer?.backgroundColor = NSColor.clear.cgColor }
        hideTooltip()
    }

    override func mouseDown(with event: NSEvent) {
        hideTooltip()
        super.mouseDown(with: event)
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        hideTooltip()
        super.viewWillMove(toWindow: newWindow)
    }

    private func showTooltip() {
        guard let text = tooltipText, !text.isEmpty, !isHiddenOrHasHiddenAncestor,
              let owner = window, owner.isVisible else { return }
        let label = NSTextField(labelWithString: text)
        label.font = .systemFont(ofSize: 12)
        label.textColor = .white
        let size = CGSize(width: ceil(label.fittingSize.width) + 16, height: ceil(label.fittingSize.height) + 12)
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        view.layer?.cornerRadius = 5
        view.layer?.backgroundColor = NSColor(srgbRed: 0.055, green: 0.075, blue: 0.095, alpha: 0.98).cgColor
        view.layer?.borderColor = NSColor.white.withAlphaComponent(0.15).cgColor
        view.layer?.borderWidth = 1
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.helpTag)
        view.setAccessibilityLabel(text)
        view.setAccessibilityIdentifier("screenshotTooltip")
        label.frame = view.bounds.insetBy(dx: 8, dy: 6)
        view.addSubview(label)
        let anchor = owner.convertToScreen(convert(bounds, to: nil))
        let visible = owner.screen?.visibleFrame ?? owner.frame
        let x = min(max(anchor.midX - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
        let y = anchor.maxY + size.height + 8 <= visible.maxY ? anchor.maxY + 8 : anchor.minY - size.height - 8
        let panel = NSPanel(contentRect: CGRect(x: x, y: max(visible.minY + 8, y), width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.level = NSWindow.Level(rawValue: owner.level.rawValue + 1)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.contentView = view
        tooltipPanel = panel
        owner.addChildWindow(panel, ordered: .above)
        panel.orderFrontRegardless()
    }

    private func hideTooltip() {
        tooltipTask?.cancel()
        tooltipTask = nil
        if let panel = tooltipPanel {
            panel.parent?.removeChildWindow(panel)
            panel.close()
        }
        tooltipPanel = nil
    }
}
