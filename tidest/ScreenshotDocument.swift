import AppKit

enum ScreenshotTool: Int, CaseIterable {
    case select, rectangle, ellipse, arrow, pen, text, mosaic

    var titleKey: String {
        switch self {
        case .select: "选择"
        case .rectangle: "矩形"
        case .ellipse: "椭圆"
        case .arrow: "箭头"
        case .pen: "画笔"
        case .text: "文字"
        case .mosaic: "马赛克"
        }
    }

    var symbol: String {
        switch self {
        case .select: "cursorarrow"
        case .rectangle: "rectangle"
        case .ellipse: "oval"
        case .arrow: "arrow.up.right"
        case .pen: "pencil.tip"
        case .text: "a.square"
        case .mosaic: "checkerboard.rectangle"
        }
    }
}

struct ScreenshotAnnotation {
    static let mosaicBlockSizes: [CGFloat] = [4, 8, 12]
    static let defaultMosaicBlockSize: CGFloat = 8

    let id: UUID
    var tool: ScreenshotTool
    var points: [CGPoint]
    var color: NSColor
    var width: CGFloat
    var text = ""
    var fontSize: CGFloat
    var textWidth: CGFloat?
    var mosaicBlockSize: CGFloat

    init(tool: ScreenshotTool, points: [CGPoint], color: NSColor, width: CGFloat, text: String = "",
         fontSize: CGFloat = 18, textWidth: CGFloat? = nil,
         mosaicBlockSize: CGFloat = ScreenshotAnnotation.defaultMosaicBlockSize) {
        id = UUID()
        self.tool = tool
        self.points = points
        self.color = color
        self.width = width
        self.text = text
        self.fontSize = fontSize
        self.textWidth = textWidth
        self.mosaicBlockSize = mosaicBlockSize
    }

    var frame: CGRect {
        guard let first = points.first else { return .zero }
        if tool == .text {
            if let textWidth {
                return CGRect(origin: first, size: CGSize(width: textWidth,
                    height: Self.textSize(text, fontSize: fontSize, width: textWidth).height))
            }
            let size = (text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: fontSize)])
            return CGRect(origin: first, size: CGSize(width: max(20, size.width), height: max(24, size.height)))
        }
        return points.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }.standardized
    }

    mutating func translate(by delta: CGPoint) {
        points = points.map { CGPoint(x: $0.x + delta.x, y: $0.y + delta.y) }
    }

    static func textAttributes(fontSize: CGFloat, color: NSColor) -> [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: color, .paragraphStyle: paragraph]
    }

    static func textSize(_ text: String, fontSize: CGFloat, width: CGFloat) -> CGSize {
        let storage = NSTextStorage(string: text.isEmpty ? " " : text,
                                    attributes: textAttributes(fontSize: fontSize, color: .black))
        let layout = NSLayoutManager()
        let container = NSTextContainer(containerSize: CGSize(width: width, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        let size = layout.usedRect(for: container).size
        return CGSize(width: ceil(size.width), height: ceil(size.height))
    }
}

enum ScreenshotGeometry {
    static func rectangle(from start: CGPoint, to end: CGPoint, within bounds: CGRect) -> CGRect {
        CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
               width: abs(end.x - start.x), height: abs(end.y - start.y)).intersection(bounds)
    }

    static func moved(_ rect: CGRect, by delta: CGPoint, within bounds: CGRect) -> CGRect {
        let size = CGSize(width: min(rect.width, bounds.width), height: min(rect.height, bounds.height))
        return CGRect(x: min(max(bounds.minX, rect.minX + delta.x), bounds.maxX - size.width),
                      y: min(max(bounds.minY, rect.minY + delta.y), bounds.maxY - size.height),
                      width: size.width, height: size.height)
    }

    // Clockwise from the bottom-left, using AppKit's bottom-left origin.
    static func handles(for rect: CGRect) -> [CGPoint] {
        [CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.midX, y: rect.minY),
         CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.midY),
         CGPoint(x: rect.maxX, y: rect.maxY), CGPoint(x: rect.midX, y: rect.maxY),
         CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.minX, y: rect.midY)]
    }

    static func resized(_ rect: CGRect, handle: Int, to point: CGPoint, within bounds: CGRect) -> CGRect {
        let point = CGPoint(x: min(max(point.x, bounds.minX), bounds.maxX), y: min(max(point.y, bounds.minY), bounds.maxY))
        var minX = rect.minX, maxX = rect.maxX, minY = rect.minY, maxY = rect.maxY
        if [0, 6, 7].contains(handle) { minX = point.x }
        if [2, 3, 4].contains(handle) { maxX = point.x }
        if [0, 1, 2].contains(handle) { minY = point.y }
        if [4, 5, 6].contains(handle) { maxY = point.y }
        return rectangle(from: CGPoint(x: minX, y: minY), to: CGPoint(x: maxX, y: maxY), within: bounds)
    }

    static func pixelRect(_ rect: CGRect, canvasSize: CGSize, imageSize: CGSize) -> CGRect {
        guard canvasSize.width > 0, canvasSize.height > 0 else { return .zero }
        let sx = imageSize.width / canvasSize.width, sy = imageSize.height / canvasSize.height
        // Pixel-aligned input can acquire a fraction of an ULP when converted
        // to points and back. Do not turn that rounding error into an extra pixel.
        func aligned(_ value: CGFloat) -> CGFloat {
            let integer = value.rounded()
            return abs(value - integer) <= max(1, abs(value)) * CGFloat.ulpOfOne * 8 ? integer : value
        }
        let minX = aligned(rect.minX * sx), minY = aligned(rect.minY * sy)
        let maxX = aligned(rect.maxX * sx), maxY = aligned(rect.maxY * sy)
        let result = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).integral
        return result.intersection(CGRect(origin: .zero, size: imageSize))
    }
}

@MainActor
final class ScreenshotDocument {
    let image: CGImage
    let canvasSize: CGSize
    var selection: CGRect?
    var annotations: [ScreenshotAnnotation] = []
    private var undoStates: [(CGRect?, [ScreenshotAnnotation])] = []
    private var redoStates: [(CGRect?, [ScreenshotAnnotation])] = []

    init(image: CGImage, canvasSize: CGSize) {
        self.image = image
        self.canvasSize = canvasSize
    }

    var canUndo: Bool { !undoStates.isEmpty }
    var canRedo: Bool { !redoStates.isEmpty }

    func checkpoint() {
        undoStates.append((selection, annotations))
        redoStates.removeAll()
    }

    func cancelEdit() {
        guard let state = undoStates.popLast() else { return }
        (selection, annotations) = state
    }

    func undo() {
        guard let state = undoStates.popLast() else { return }
        redoStates.append((selection, annotations))
        (selection, annotations) = state
    }

    func redo() {
        guard let state = redoStates.popLast() else { return }
        undoStates.append((selection, annotations))
        (selection, annotations) = state
    }

    @discardableResult
    func resizeSelection(toPixelSize size: CGSize) -> Bool {
        guard let selection, canvasSize.width > 0, canvasSize.height > 0,
              size.width.isFinite, size.height.isFinite,
              size.width >= 1, size.height >= 1,
              size.width.rounded() == size.width, size.height.rounded() == size.height,
              size.width <= CGFloat(image.width), size.height <= CGFloat(image.height) else { return false }
        let imageSize = CGSize(width: image.width, height: image.height)
        let pixels = ScreenshotGeometry.pixelRect(selection, canvasSize: canvasSize, imageSize: imageSize)
        if pixels.size == size { return true }
        // Keep the top-left corner; move only as far as necessary to fit on screen.
        let x = min(pixels.minX, imageSize.width - size.width)
        let y = max(0, pixels.maxY - size.height)
        let sx = imageSize.width / canvasSize.width, sy = imageSize.height / canvasSize.height
        let resized = CGRect(x: x / sx, y: y / sy, width: size.width / sx, height: size.height / sy)
        checkpoint()
        self.selection = resized
        return true
    }

    func render() -> CGImage? {
        guard let selection, selection.width > 0, selection.height > 0 else { return nil }
        let imageSize = CGSize(width: image.width, height: image.height)
        let pixels = ScreenshotGeometry.pixelRect(selection, canvasSize: canvasSize, imageSize: imageSize)
        guard !pixels.isNull, pixels.width > 0, pixels.height > 0,
              let context = CGContext(data: nil, width: Int(pixels.width), height: Int(pixels.height),
                                      bitsPerComponent: 8, bytesPerRow: 0,
                                      space: image.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let sx = imageSize.width / canvasSize.width, sy = imageSize.height / canvasSize.height
        context.translateBy(x: -pixels.minX, y: -pixels.minY)
        context.scaleBy(x: sx, y: sy)
        context.draw(image, in: CGRect(origin: .zero, size: canvasSize))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        for annotation in annotations { draw(annotation, in: context) }
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()
    }

    func draw(_ annotation: ScreenshotAnnotation, in context: CGContext) {
        guard let start = annotation.points.first else { return }
        context.saveGState()
        defer { context.restoreGState() }
        context.setStrokeColor(annotation.color.cgColor)
        context.setFillColor(annotation.color.cgColor)
        context.setLineWidth(annotation.width)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        switch annotation.tool {
        case .select: break
        case .rectangle: context.stroke(annotation.frame)
        case .ellipse: context.strokeEllipse(in: annotation.frame)
        case .arrow:
            guard let end = annotation.points.last else { return }
            context.move(to: start)
            context.addLine(to: end)
            context.strokePath()
            let angle = atan2(end.y - start.y, end.x - start.x)
            let length = max(12, annotation.width * 4)
            context.move(to: CGPoint(x: end.x - cos(angle - .pi / 6) * length, y: end.y - sin(angle - .pi / 6) * length))
            context.addLine(to: end)
            context.addLine(to: CGPoint(x: end.x - cos(angle + .pi / 6) * length, y: end.y - sin(angle + .pi / 6) * length))
            context.strokePath()
        case .pen:
            context.move(to: start)
            for point in annotation.points.dropFirst() { context.addLine(to: point) }
            if annotation.points.count == 1 { context.addLine(to: CGPoint(x: start.x + 0.1, y: start.y)) }
            context.strokePath()
        case .text:
            let attributes = ScreenshotAnnotation.textAttributes(fontSize: annotation.fontSize, color: annotation.color)
            if annotation.textWidth != nil {
                NSAttributedString(string: annotation.text, attributes: attributes).draw(with: annotation.frame,
                    options: [.usesLineFragmentOrigin, .usesFontLeading])
            } else {
                (annotation.text as NSString).draw(at: start, withAttributes: attributes)
            }
        case .mosaic:
            drawMosaic(in: annotation.frame, blockSize: annotation.mosaicBlockSize, context: context)
        }
    }

    private func drawMosaic(in rect: CGRect, blockSize: CGFloat, context: CGContext) {
        let rect = rect.intersection(CGRect(origin: .zero, size: canvasSize))
        guard rect.width > 0, rect.height > 0 else { return }
        let sx = CGFloat(image.width) / canvasSize.width, sy = CGFloat(image.height) / canvasSize.height
        let crop = CGRect(x: rect.minX * sx, y: (canvasSize.height - rect.maxY) * sy,
                          width: rect.width * sx, height: rect.height * sy).integral
        let columns = Int(ceil(rect.width / blockSize)), rows = Int(ceil(rect.height / blockSize))
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        guard let source = image.cropping(to: crop),
              let pixels = CGContext(data: nil, width: source.width, height: source.height,
                                     bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: bitmapInfo),
              let small = CGContext(data: nil, width: columns, height: rows,
                                    bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: bitmapInfo),
              let sourceData = pixels.data?.assumingMemoryBound(to: UInt8.self),
              let blockData = small.data?.assumingMemoryBound(to: UInt8.self) else { return }
        pixels.draw(source, in: CGRect(x: 0, y: 0, width: source.width, height: source.height))
        let offsetX = rect.minX * sx - crop.minX
        let offsetY = (canvasSize.height - rect.maxY) * sy - crop.minY
        for row in 0..<rows {
            let minY = Int(floor(offsetY + CGFloat(row) * blockSize * sy))
            let maxY = min(source.height, Int(ceil(offsetY + min(rect.height, CGFloat(row + 1) * blockSize) * sy)))
            for column in 0..<columns {
                let minX = Int(floor(offsetX + CGFloat(column) * blockSize * sx))
                let maxX = min(source.width, Int(ceil(offsetX + min(rect.width, CGFloat(column + 1) * blockSize) * sx)))
                var red = 0, green = 0, blue = 0, alpha = 0
                // Average every covered source pixel, including thin strokes that
                // a single resampling point could miss on a white background.
                for y in minY..<maxY {
                    for x in minX..<maxX {
                        let index = y * pixels.bytesPerRow + x * 4
                        red += Int(sourceData[index])
                        green += Int(sourceData[index + 1])
                        blue += Int(sourceData[index + 2])
                        alpha += Int(sourceData[index + 3])
                    }
                }
                let count = Double((maxX - minX) * (maxY - minY))
                let r = Double(red) / count, g = Double(green) / count, b = Double(blue) / count
                let a = Double(alpha) / count
                let index = row * small.bytesPerRow + column * 4
                blockData[index] = UInt8(r.rounded())
                blockData[index + 1] = UInt8(g.rounded())
                blockData[index + 2] = UInt8(b.rounded())
                blockData[index + 3] = UInt8(a.rounded())
            }
        }
        guard let pixelated = small.makeImage() else { return }
        context.clip(to: rect)
        context.interpolationQuality = .none
        // Keep full blocks square; clip only the final row and column.
        context.draw(pixelated, in: CGRect(x: rect.minX, y: rect.maxY - CGFloat(rows) * blockSize,
                                          width: CGFloat(columns) * blockSize, height: CGFloat(rows) * blockSize))
    }
}
