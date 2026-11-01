import AppKit

/// One display's frozen image and its editing controls. All geometry is in
/// screen-local points with AppKit's bottom-left origin; only export uses pixels.
@MainActor
final class ScreenshotEditorView: NSView, NSTextFieldDelegate {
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
    private var hoverRect: CGRect?
    private var tool = ScreenshotTool.select
    private var color = NSColor.systemRed
    private var lineWidth: CGFloat = 3
    private var fontSize: CGFloat = 18
    private var mosaicBlockSize: CGFloat = 24
    private var selectedAnnotation: UUID?
    private var tracking: NSTrackingArea?
    private var startPoint = CGPoint.zero
    private var originalSelection: CGRect?
    private var originalAnnotations: [ScreenshotAnnotation] = []
    private var gesture: Gesture?
    private var textField: NSTextField?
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

    private enum Gesture {
        case selection, moveSelection, resize(Int), draw, moveAnnotation(Int)
    }

    init(frame: NSRect, image: CGImage, windowRects: [CGRect], settings: AppSettings) {
        self.settings = settings
        self.windowRects = windowRects
        document = ScreenshotDocument(image: image, canvasSize: frame.size)
        frozenImage = NSImage(cgImage: image, size: frame.size)
        super.init(frame: frame)
        setAccessibilityIdentifier("screenshotEditor")
        setAccessibilityLabel(settings.text("截图"))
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
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.activeAlways, .mouseMoved, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: tool == .select && document.selection != nil ? .arrow : .crosshair)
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
        let outline = NSBezierPath(rect: rect.insetBy(dx: 0.5, dy: 0.5))
        outline.lineWidth = 1
        outline.stroke()
        if document.selection != nil {
            for point in ScreenshotGeometry.handles(for: rect) {
                let handle = NSBezierPath(roundedRect: CGRect(x: point.x - 3, y: point.y - 3, width: 6, height: 6), xRadius: 1, yRadius: 1)
                NSColor.white.setFill()
                handle.fill()
                Self.accent.setStroke()
                handle.stroke()
            }
        }
        if let selectedAnnotation, let annotation = document.annotations.first(where: { $0.id == selectedAnnotation }) {
            NSColor.white.setStroke()
            let box = NSBezierPath(rect: annotation.frame.insetBy(dx: -4, dy: -4))
            box.setLineDash([4, 3], count: 2, phase: 0)
            box.stroke()
        }
        let pixels = ScreenshotGeometry.pixelRect(rect, canvasSize: bounds.size,
                                                  imageSize: CGSize(width: document.image.width, height: document.image.height))
        drawBadge("\(Int(pixels.width)) × \(Int(pixels.height))", near: rect)
    }

    private func drawHint(_ text: String) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let origin = CGPoint(x: max(12, (bounds.width - size.width) / 2), y: max(12, bounds.height - 60))
        (text as NSString).draw(at: origin, withAttributes: attributes)
    }

    private func drawBadge(_ text: String, near rect: CGRect) {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium), .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let x = min(max(6, rect.minX), max(6, bounds.width - size.width - 16))
        let y = rect.maxY + 6 + size.height + 8 < bounds.maxY ? rect.maxY + 6 : max(6, rect.maxY - size.height - 12)
        let box = CGRect(x: x, y: y, width: size.width + 12, height: size.height + 8)
        NSColor.black.withAlphaComponent(0.75).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        (text as NSString).draw(at: CGPoint(x: box.minX + 6, y: box.minY + 4), withAttributes: attributes)
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        updateWindowHighlight(at: point)
        if document.selection != nil && tool == .select { NSCursor.arrow.set() }
        else { NSCursor.crosshair.set() }
    }

    // Also called before the overlay's first paint, so entering screenshot
    // mode starts with the window under the pointer already highlighted.
    func updateWindowHighlight(at point: CGPoint) {
        guard document.selection == nil else { return }
        hoverRect = windowRects.first(where: { $0.contains(point) })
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
            return
        }
        guard let selection = document.selection else { return }
        if let handle = ScreenshotGeometry.handles(for: selection).firstIndex(where: { hypot($0.x - point.x, $0.y - point.y) <= 8 }) {
            gesture = .resize(handle)
            return
        }
        guard selection.contains(point) else {
            selectedAnnotation = nil
            tool = .select
            gesture = .selection
            hoverRect = windowRects.first(where: { $0.contains(point) })
            toolbar.isHidden = true
            return
        }
        if tool == .select {
            if let index = document.annotations.lastIndex(where: { hit($0, at: point) }) {
                selectedAnnotation = document.annotations[index].id
                loadStyle(document.annotations[index])
                gesture = .moveAnnotation(index)
            } else {
                selectedAnnotation = nil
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
        case .resize(let handle):
            guard let originalSelection else { return }
            document.selection = ScreenshotGeometry.resized(originalSelection, handle: handle, to: point, within: bounds)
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
        if event.keyCode == 53 { onCancel?(); return }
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

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    private func beginText(at point: CGPoint) {
        guard let selection = document.selection else { return }
        selectedAnnotation = nil
        textOrigin = CGPoint(x: min(point.x, max(selection.minX, selection.maxX - 80)),
                             y: max(selection.minY, min(point.y - 22, selection.maxY - 30)))
        let field = NSTextField(frame: CGRect(x: textOrigin.x, y: textOrigin.y,
                                             width: max(40, selection.maxX - textOrigin.x), height: max(28, fontSize + 10)))
        field.font = .systemFont(ofSize: fontSize)
        field.textColor = color
        field.backgroundColor = NSColor.black.withAlphaComponent(0.55)
        field.isBordered = true
        field.focusRingType = .none
        field.placeholderString = "Text"
        field.delegate = self
        field.setAccessibilityIdentifier("screenshotTextInput")
        addSubview(field)
        textField = field
        window?.makeFirstResponder(field)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        if commandSelector == #selector(NSResponder.insertNewline(_:)) {
            commitText()
            window?.makeFirstResponder(self)
            return true
        }
        if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
            textField?.removeFromSuperview()
            textField = nil
            window?.makeFirstResponder(self)
            return true
        }
        return false
    }

    private func commitText() {
        guard let field = textField else { return }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        textField = nil
        field.removeFromSuperview()
        if !text.isEmpty {
            document.checkpoint()
            let annotation = ScreenshotAnnotation(tool: .text, points: [textOrigin], color: color, width: lineWidth, text: text, fontSize: fontSize)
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
        let values: [CGFloat] = value == .mosaic ? [12, 24, 36] : (value == .text ? [18, 24, 32] : [1.5, 3, 6])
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
        let hidden = document.selection == nil || gesture != nil
        toolbar.isHidden = hidden
        rebuildOptions(for: optionsTool)
        optionsToolbar.isHidden = hidden || optionsTool == nil
        if let selection = document.selection {
            let hasOptions = !optionsToolbar.isHidden
            let totalHeight = toolbarSize.height + (hasOptions ? optionsSize.height + 6 : 0)
            let below = selection.minY - totalHeight - 10
            let bottom = max(6, below >= 6 ? below : min(bounds.height - totalHeight - 6, selection.maxY + 10))
            let width = min(bounds.width - 12, toolbarSize.width)
            let x = max(6, min(selection.maxX - width, bounds.width - width - 6))
            toolbar.frame = CGRect(x: x, y: bottom + (hasOptions ? optionsSize.height + 6 : 0), width: width, height: toolbarSize.height)
            toolbar.layoutSubtreeIfNeeded()
            if hasOptions {
                let anchor = toolButtons[optionsTool ?? .select]!
                let center = anchor.convert(anchor.bounds, to: self).midX
                let optionsWidth = min(optionsSize.width, bounds.width - 12)
                let optionsX = max(6, min(center - optionsWidth / 2, bounds.width - optionsWidth - 6))
                optionsToolbar.frame = CGRect(x: optionsX, y: bottom, width: optionsWidth, height: optionsSize.height)
            }
            setAccessibilityValue("\(Int(selection.width)) × \(Int(selection.height))")
        }
        for (item, button) in toolButtons { highlight(button, selected: item == tool, imageSymbol: true) }
        let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
        for button in colorButtons { highlight(button, selected: palette[button.tag] == color) }
        let values: [CGFloat] = optionsTool == .mosaic ? [12, 24, 36] : (optionsTool == .text ? [18, 24, 32] : [1.5, 3, 6])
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
        let palette: [NSColor] = [.systemRed, .systemYellow, .systemGreen, .systemBlue, .white, .black]
        guard palette.indices.contains(sender.tag) else { return }
        color = palette[sender.tag]
        textField?.textColor = color
        changeSelectedStyle()
        refresh()
    }

    @objc private func chooseOption(_ sender: NSButton) {
        switch optionsTool {
        case .text:
            fontSize = [CGFloat(18), 24, 32][sender.tag]
            textField?.font = .systemFont(ofSize: fontSize)
            textField?.frame.size.height = max(28, fontSize + 10)
        case .mosaic:
            mosaicBlockSize = [CGFloat(12), 24, 36][sender.tag]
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

private final class ScreenshotToolbarButton: NSButton {
    // AppKit otherwise adds symbol-specific optical insets outside the size
    // constraints. Our square background and hit area use the constrained frame.
    override var alignmentRectInsets: NSEdgeInsets { .init(top: 0, left: 0, bottom: 0, right: 0) }
}
