import AppKit
import XCTest
@testable import tidest

@MainActor
final class ScreenshotDocumentTests: XCTestCase {
    func testReverseDragAndResizeStayInsideDisplay() {
        let bounds = CGRect(x: 0, y: 0, width: 800, height: 600)
        XCTAssertEqual(ScreenshotGeometry.rectangle(from: CGPoint(x: 300, y: 250), to: CGPoint(x: -20, y: 90), within: bounds),
                       CGRect(x: 0, y: 90, width: 300, height: 160))
        let rect = CGRect(x: 100, y: 100, width: 200, height: 150)
        XCTAssertEqual(ScreenshotGeometry.moved(rect, by: CGPoint(x: 900, y: -500), within: bounds),
                       CGRect(x: 600, y: 0, width: 200, height: 150))
        XCTAssertEqual(ScreenshotGeometry.resized(rect, handle: 4, to: CGPoint(x: 900, y: 700), within: bounds),
                       CGRect(x: 100, y: 100, width: 700, height: 500))
        XCTAssertEqual(ScreenshotGeometry.resized(rect, handle: 7, to: CGPoint(x: 400, y: 150), within: bounds),
                       CGRect(x: 300, y: 100, width: 100, height: 150))
    }

    func testRetinaExportKeepsPixelResolutionAndBottomLeftCrop() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 10, y: 5, width: 30, height: 20)
        let exported = try XCTUnwrap(document.render())
        XCTAssertEqual(exported.width, 60)
        XCTAssertEqual(exported.height, 40)
        let bitmap = NSBitmapImageRep(cgImage: exported)
        let color = try XCTUnwrap(bitmap.colorAt(x: 30, y: 20)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(color.redComponent, 0.95)
        XCTAssertLessThan(color.blueComponent, 0.05)
        document.selection = CGRect(x: 10, y: 50, width: 30, height: 20)
        let upper = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        let upperColor = try XCTUnwrap(upper.colorAt(x: 30, y: 20)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(upperColor.blueComponent, 0.95)
        XCTAssertLessThan(upperColor.redComponent, 0.05)
    }

    func testFractionalCropRoundsOutwardAtNativeScale() {
        let rect = ScreenshotGeometry.pixelRect(CGRect(x: 1.1, y: 2.2, width: 10.2, height: 5.1),
                                                canvasSize: CGSize(width: 100, height: 100), imageSize: CGSize(width: 200, height: 200))
        XCTAssertEqual(rect, CGRect(x: 2, y: 4, width: 21, height: 11))
    }

    func testTypedPixelSizeKeepsTopLeftAndCanUndoWithoutChangingAnnotations() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        let original = CGRect(x: 10.25, y: 20.25, width: 20.5, height: 15.5)
        document.selection = original
        let annotation = ScreenshotAnnotation(tool: .arrow, points: [CGPoint(x: 12, y: 25), CGPoint(x: 20, y: 30)], color: .red, width: 3)
        document.annotations = [annotation]
        XCTAssertTrue(document.resizeSelection(toPixelSize: CGSize(width: 31, height: 25)))
        let pixels = ScreenshotGeometry.pixelRect(try XCTUnwrap(document.selection), canvasSize: document.canvasSize,
            imageSize: CGSize(width: document.image.width, height: document.image.height))
        XCTAssertEqual(pixels, CGRect(x: 20, y: 47, width: 31, height: 25))
        let output = try XCTUnwrap(document.render())
        XCTAssertEqual(output.width, 31)
        XCTAssertEqual(output.height, 25)
        XCTAssertEqual(document.annotations.first?.points, annotation.points)
        document.undo()
        XCTAssertEqual(document.selection, original)
        XCTAssertEqual(document.annotations.first?.id, annotation.id)
        document.redo()
        XCTAssertEqual(document.render()?.width, 31)
        XCTAssertEqual(document.render()?.height, 25)
    }

    func testTypedPixelSizeMovesOnlyAsNeededToFitAndSupportsOnePixel() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 90, y: 5, width: 10, height: 10)
        XCTAssertTrue(document.resizeSelection(toPixelSize: CGSize(width: 151, height: 121)))
        XCTAssertEqual(document.selection, CGRect(x: 24.5, y: 0, width: 75.5, height: 60.5))
        XCTAssertTrue(document.resizeSelection(toPixelSize: CGSize(width: 1, height: 1)))
        XCTAssertEqual(document.render()?.width, 1)
        XCTAssertEqual(document.render()?.height, 1)
    }

    func testTypedPixelSizeStaysExactAfterFractionalScaleConversion() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 137, height: 91))
        document.selection = CGRect(x: 12.3, y: 5.2, width: 70, height: 60)
        for size in [CGSize(width: 101, height: 59), CGSize(width: 199, height: 159), CGSize(width: 1, height: 1)] {
            XCTAssertTrue(document.resizeSelection(toPixelSize: size))
            let output = try XCTUnwrap(document.render())
            XCTAssertEqual(output.width, Int(size.width))
            XCTAssertEqual(output.height, Int(size.height))
        }
    }

    func testInvalidTypedPixelSizesLeaveSelectionAndUndoHistoryAlone() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        let original = CGRect(x: 10, y: 20, width: 30, height: 40)
        document.selection = original
        for size in [CGSize(width: 0, height: 20), CGSize(width: 20, height: -1), CGSize(width: 201, height: 20),
                     CGSize(width: 20, height: 161), CGSize(width: 20.5, height: 20), CGSize(width: CGFloat.nan, height: 20)] {
            XCTAssertFalse(document.resizeSelection(toPixelSize: size))
            XCTAssertEqual(document.selection, original)
            XCTAssertFalse(document.canUndo)
        }
        XCTAssertTrue(document.resizeSelection(toPixelSize: CGSize(width: 60, height: 80)))
        XCTAssertFalse(document.canUndo, "Re-entering the current size must not create an undo step")
    }

    func testUndoRedoRestoresSelectionAndAnnotationsAsOneEdit() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.checkpoint()
        document.selection = CGRect(x: 5, y: 5, width: 60, height: 60)
        document.checkpoint()
        document.annotations.append(ScreenshotAnnotation(tool: .arrow, points: [CGPoint(x: 10, y: 10), CGPoint(x: 30, y: 30)], color: .white, width: 3))
        document.undo()
        XCTAssertTrue(document.annotations.isEmpty)
        XCTAssertNotNil(document.selection)
        document.undo()
        XCTAssertNil(document.selection)
        document.redo()
        document.redo()
        XCTAssertEqual(document.annotations.count, 1)
        document.undo()
        document.checkpoint()
        XCTAssertFalse(document.canRedo, "A new edit must discard the abandoned redo branch")
    }

    func testExportCompositesAnnotationAtOriginalScale() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 10, y: 0, width: 50, height: 40)
        document.annotations = [ScreenshotAnnotation(tool: .pen, points: [CGPoint(x: 20, y: 15), CGPoint(x: 45, y: 15)], color: .green, width: 4)]
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        // Bitmap rows run from the top; the stroke is 15pt above the bottom.
        let color = try XCTUnwrap(bitmap.colorAt(x: 40, y: 50)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(color.greenComponent, 0.9)
        XCTAssertLessThan(color.redComponent, 0.1)
    }

    func testMosaicUsesSameSourceRegionWithoutVerticalMirroring() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 0, y: 0, width: 100, height: 80)
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 30)], color: .red, width: 3)]
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        let color = try XCTUnwrap(bitmap.colorAt(x: 40, y: 120)?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(color.redComponent, 0.95)
        XCTAssertLessThan(color.blueComponent, 0.05)
    }

    func testMosaicActuallyCombinesSourcePixelsAndLeavesOutsideUntouched() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in stride(from: 0, to: 200, by: 2) {
            context.setFillColor((x / 2).isMultiple(of: 2) ? NSColor.black.cgColor : NSColor.white.cgColor)
            context.fill(CGRect(x: x, y: 0, width: 2, height: 160))
        }
        let source = try XCTUnwrap(context.makeImage())
        let document = ScreenshotDocument(image: source, canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 0, y: 0, width: 100, height: 80)
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 10, y: 10), CGPoint(x: 40, y: 30)], color: .red, width: 3)]
        let rendered = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        let left = try XCTUnwrap(rendered.colorAt(x: 22, y: 120)?.usingColorSpace(.deviceRGB))
        let right = try XCTUnwrap(rendered.colorAt(x: 24, y: 120)?.usingColorSpace(.deviceRGB))
        XCTAssertEqual(left.redComponent, right.redComponent, accuracy: 0.01, "Adjacent original stripes should become one mosaic block")
        let original = NSBitmapImageRep(cgImage: source)
        XCTAssertEqual(rendered.colorAt(x: 2, y: 120), original.colorAt(x: 2, y: 120))
        XCTAssertEqual(rendered.colorAt(x: 4, y: 120), original.colorAt(x: 4, y: 120))
    }

    func testCanceledTinySelectionCannotReappearThroughRedo() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 10, y: 10, width: 40, height: 40)
        document.checkpoint()
        document.selection = CGRect(x: 10, y: 10, width: 0, height: 0)
        document.cancelEdit()
        XCTAssertEqual(document.selection, CGRect(x: 10, y: 10, width: 40, height: 40))
        XCTAssertFalse(document.canRedo)
        XCTAssertFalse(document.canUndo)
    }

    func testAnnotationDefaultsKeepFontAndMosaicIndependentFromLineWidth() {
        let text = ScreenshotAnnotation(tool: .text, points: [.zero], color: .red, width: 9, text: "Screenshot")
        let mosaic = ScreenshotAnnotation(tool: .mosaic, points: [.zero, CGPoint(x: 100, y: 100)], color: .blue, width: 1)
        XCTAssertEqual(text.fontSize, 18)
        XCTAssertEqual(mosaic.mosaicBlockSize, 8)
        var thinText = text
        thinText.width = 1
        XCTAssertEqual(thinText.frame, text.frame, "Changing drawing line width must not resize text")
        thinText.fontSize = 36
        XCTAssertGreaterThan(thinText.frame.width, text.frame.width)
        XCTAssertGreaterThan(thinText.frame.height, text.frame.height)
    }

    func testTextExportUsesIndependentFontSizeRatherThanLineWidth() throws {
        let document = ScreenshotDocument(image: try makeImage(), canvasSize: CGSize(width: 100, height: 80))
        document.selection = CGRect(x: 0, y: 0, width: 100, height: 80)
        var text = ScreenshotAnnotation(tool: .text, points: [CGPoint(x: 5, y: 10)], color: .white, width: 1, text: "Aa", fontSize: 24)
        document.annotations = [text]
        let thin = try pixelData(document.render())
        text.width = 12
        document.annotations = [text]
        XCTAssertEqual(try pixelData(document.render()), thin)
        text.fontSize = 36
        document.annotations = [text]
        XCTAssertNotEqual(try pixelData(document.render()), thin)
    }

    func testWrappedTextExportKeepsEveryLineAndItsWidthThroughUndo() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 300, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 300, height: 300))
        let document = ScreenshotDocument(image: try XCTUnwrap(context.makeImage()), canvasSize: CGSize(width: 300, height: 300))
        document.selection = CGRect(x: 0, y: 0, width: 300, height: 300)
        let annotation = ScreenshotAnnotation(tool: .text, points: [CGPoint(x: 20, y: 30)], color: .black, width: 3,
            text: "FIRST Tidest wraps every word without hiding the beginning or the LAST", fontSize: 18, textWidth: 110)
        document.checkpoint()
        document.annotations = [annotation]
        XCTAssertEqual(annotation.frame.width, 110)
        XCTAssertGreaterThan(annotation.frame.height, 80)
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        var rowBands = 0, previousHadInk = false
        for y in 0..<300 {
            var rowHasInk = false
            for x in 0..<300 {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                if color.redComponent < 0.4 {
                    rowHasInk = true
                    XCTAssertGreaterThanOrEqual(x, 20)
                    XCTAssertLessThan(x, 130, "Wrapped text must not extend beyond its recorded width")
                }
            }
            if rowHasInk && !previousHadInk { rowBands += 1 }
            previousHadInk = rowHasInk
        }
        XCTAssertGreaterThanOrEqual(rowBands, 5, "Export must include the wrapped lines, not just the first line")
        let before = try pixelData(document.render())
        document.undo()
        document.redo()
        XCTAssertEqual(document.annotations.first?.textWidth, 110)
        XCTAssertEqual(try pixelData(document.render()), before)
    }

    func testStrongerMosaicRemovesMoreSpatialDetailWithoutChangingExterior() throws {
        let source = try makeGradientImage()
        let document = ScreenshotDocument(image: source, canvasSize: CGSize(width: 240, height: 120))
        document.selection = CGRect(x: 0, y: 0, width: 240, height: 120)
        let points = [CGPoint(x: 24, y: 12), CGPoint(x: 216, y: 108)]
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: points, color: .red, width: 3, mosaicBlockSize: 4)]
        let weak = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        document.annotations[0].mosaicBlockSize = 12
        let strong = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        let weakDetail = try horizontalTransitions(in: weak, x: 48..<432, y: 120)
        let strongDetail = try horizontalTransitions(in: strong, x: 48..<432, y: 120)
        XCTAssertGreaterThan(weakDetail, strongDetail + 8, "Larger mosaic blocks must remove more detail")
        XCTAssertLessThanOrEqual(strongDetail, 15)
        let original = NSBitmapImageRep(cgImage: source)
        for point in [CGPoint(x: 20, y: 120), CGPoint(x: 450, y: 120), CGPoint(x: 200, y: 10), CGPoint(x: 200, y: 230)] {
            XCTAssertEqual(weak.colorAt(x: Int(point.x), y: Int(point.y)), original.colorAt(x: Int(point.x), y: Int(point.y)))
            XCTAssertEqual(strong.colorAt(x: Int(point.x), y: Int(point.y)), original.colorAt(x: Int(point.x), y: Int(point.y)))
        }
    }

    func testMosaicIgnoresAnnotationColorAndLineWidth() throws {
        let document = ScreenshotDocument(image: try makeGradientImage(), canvasSize: CGSize(width: 240, height: 120))
        document.selection = CGRect(x: 0, y: 0, width: 240, height: 120)
        var mosaic = ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 24, y: 12), CGPoint(x: 216, y: 108)], color: .red, width: 1)
        document.annotations = [mosaic]
        let before = try pixelData(document.render())
        mosaic.color = .blue
        mosaic.width = 12
        mosaic.fontSize = 72
        document.annotations = [mosaic]
        XCTAssertEqual(try pixelData(document.render()), before)
    }

    func testMosaicAveragesAllCoveredPixelsAndPreservesMixedColor() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        context.setFillColor(NSColor.blue.cgColor)
        for x in stride(from: 0, to: 48, by: 16) {
            context.fill(CGRect(x: x, y: 0, width: 8, height: 32))
        }
        let document = ScreenshotDocument(image: try XCTUnwrap(context.makeImage()), canvasSize: CGSize(width: 24, height: 16))
        document.selection = CGRect(x: 0, y: 0, width: 24, height: 16)
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [.zero, CGPoint(x: 24, y: 16)], color: .red, width: 3)]
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        for y in 0..<32 {
            for x in 0..<48 {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(color.redComponent, 0.5, accuracy: 0.01)
                XCTAssertEqual(color.greenComponent, 0.5, accuracy: 0.01)
                XCTAssertEqual(color.blueComponent, 1, accuracy: 0.01)
            }
        }
    }

    func testMosaicPreservesWhiteBackgroundInsideAndOutsideItsBounds() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 48, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.white.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 48, height: 32))
        let document = ScreenshotDocument(image: try XCTUnwrap(context.makeImage()), canvasSize: CGSize(width: 24, height: 16))
        document.selection = CGRect(x: 0, y: 0, width: 24, height: 16)
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 4, y: 4), CGPoint(x: 20, y: 12)], color: .red, width: 3)]
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        for y in 0..<32 {
            for x in 0..<48 {
                let color = try XCTUnwrap(bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(color.redComponent, 1, accuracy: 0.01)
                XCTAssertEqual(color.greenComponent, color.redComponent, accuracy: 0.01)
                XCTAssertEqual(color.blueComponent, color.redComponent, accuracy: 0.01)
            }
        }
    }

    func testMosaicPreservesDifferencesBetweenBrightBlocks() throws {
        let shades: [CGFloat] = [0.84, 0.9, 0.96, 1]
        let context = try XCTUnwrap(CGContext(data: nil, width: 64, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for (index, shade) in shades.enumerated() {
            context.setFillColor(NSColor(deviceRed: shade, green: shade, blue: shade, alpha: 1).cgColor)
            context.fill(CGRect(x: index * 16, y: 0, width: 16, height: 16))
        }
        let document = ScreenshotDocument(image: try XCTUnwrap(context.makeImage()), canvasSize: CGSize(width: 32, height: 8))
        document.selection = CGRect(x: 0, y: 0, width: 32, height: 8)
        document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [.zero, CGPoint(x: 32, y: 8)], color: .red, width: 3)]
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
        for (index, shade) in shades.enumerated() {
            let color = try XCTUnwrap(bitmap.colorAt(x: index * 16 + 8, y: 8)?.usingColorSpace(.deviceRGB))
            XCTAssertEqual(color.redComponent, shade, accuracy: 0.01)
            XCTAssertEqual(color.greenComponent, shade, accuracy: 0.01)
            XCTAssertEqual(color.blueComponent, shade, accuracy: 0.01)
        }
    }

    func testMosaicKeepsSquareBlocksAndClipsPartialEdgesAtBothDisplayScales() throws {
        for scale in [1, 2] {
            let side = 40 * scale
            let context = try XCTUnwrap(CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            // Separate horizontal/vertical gradients reveal both block boundaries.
            for y in 0..<side {
                for x in 0..<side {
                    context.setFillColor(NSColor(deviceRed: CGFloat(x) / CGFloat(side) * 0.6,
                                                 green: CGFloat(side - 1 - y) / CGFloat(side) * 0.6,
                                                 blue: 0.2, alpha: 1).cgColor)
                    context.fill(CGRect(x: x, y: y, width: 1, height: 1))
                }
            }
            let document = ScreenshotDocument(image: try XCTUnwrap(context.makeImage()), canvasSize: CGSize(width: 40, height: 40))
            document.selection = CGRect(x: 0, y: 0, width: 40, height: 40)
            document.annotations = [ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 4, y: 5), CGPoint(x: 27, y: 24)], color: .red, width: 3)]
            let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(document.render()))
            for offset in 0..<(23 * scale) {
                let start = offset / (8 * scale) * (8 * scale)
                let end = min(start + 8 * scale, 23 * scale)
                let expectedRed = CGFloat(4 * scale) + CGFloat(start + end - 1) / 2
                let color = try XCTUnwrap(bitmap.colorAt(x: 4 * scale + offset, y: 17 * scale)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(color.redComponent, expectedRed / CGFloat(side) * 0.6, accuracy: 0.01)
            }
            for offset in 0..<(19 * scale) {
                let start = offset / (8 * scale) * (8 * scale)
                let end = min(start + 8 * scale, 19 * scale)
                let expectedGreen = CGFloat(16 * scale) + CGFloat(start + end - 1) / 2
                let color = try XCTUnwrap(bitmap.colorAt(x: 5 * scale, y: 16 * scale + offset)?.usingColorSpace(.deviceRGB))
                XCTAssertEqual(color.greenComponent, expectedGreen / CGFloat(side) * 0.6, accuracy: 0.01)
            }
        }
    }

    func testUndoRedoRestoresIndependentFontAndMosaicStrength() throws {
        let document = ScreenshotDocument(image: try makeGradientImage(), canvasSize: CGSize(width: 240, height: 120))
        document.selection = CGRect(x: 0, y: 0, width: 240, height: 120)
        document.annotations = [
            ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 24, y: 12), CGPoint(x: 216, y: 108)], color: .red, width: 1, mosaicBlockSize: 4),
            ScreenshotAnnotation(tool: .text, points: [CGPoint(x: 30, y: 30)], color: .white, width: 3, text: "A", fontSize: 18)
        ]
        let before = try pixelData(document.render())
        document.checkpoint()
        document.annotations[0].mosaicBlockSize = 12
        document.annotations[1].fontSize = 36
        let after = try pixelData(document.render())
        XCTAssertNotEqual(before, after)
        document.undo()
        XCTAssertEqual(document.annotations[0].mosaicBlockSize, 4)
        XCTAssertEqual(document.annotations[1].fontSize, 18)
        XCTAssertEqual(try pixelData(document.render()), before)
        document.redo()
        XCTAssertEqual(document.annotations[0].mosaicBlockSize, 12)
        XCTAssertEqual(document.annotations[1].fontSize, 36)
        XCTAssertEqual(try pixelData(document.render()), after)
    }

    func testMosaicPreviewAndExportDrawIdenticalBlocksAtNativeScale() throws {
        let image = try makeGradientImage()
        let document = ScreenshotDocument(image: image, canvasSize: CGSize(width: 240, height: 120))
        document.selection = CGRect(x: 0, y: 0, width: 240, height: 120)
        let mosaic = ScreenshotAnnotation(tool: .mosaic, points: [CGPoint(x: 24, y: 13), CGPoint(x: 215, y: 108)], color: .red, width: 3, mosaicBlockSize: 8)
        document.annotations = [mosaic]
        let preview = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: try XCTUnwrap(image.colorSpace), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        preview.scaleBy(x: 2, y: 2)
        preview.draw(image, in: CGRect(x: 0, y: 0, width: 240, height: 120))
        document.draw(mosaic, in: preview)
        XCTAssertEqual(try pixelData(preview.makeImage()), try pixelData(document.render()))
    }

    private func pixelData(_ image: CGImage?) throws -> Data {
        let image = try XCTUnwrap(image)
        return try XCTUnwrap(image.dataProvider?.data) as Data
    }

    private func horizontalTransitions(in image: NSBitmapImageRep, x: Range<Int>, y: Int) throws -> Int {
        var previous: CGFloat?
        var transitions = 0
        for column in x {
            let red = try XCTUnwrap(image.colorAt(x: column, y: y)?.usingColorSpace(.deviceRGB)).redComponent
            if let previous, abs(red - previous) > 0.01 { transitions += 1 }
            previous = red
        }
        return transitions
    }

    private func makeGradientImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 480, height: 240, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for x in 0..<480 {
            context.setFillColor(NSColor(deviceRed: CGFloat(x) / 479, green: 0.25, blue: 0.5, alpha: 1).cgColor)
            context.fill(CGRect(x: x, y: 0, width: 1, height: 240))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func makeImage() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 160, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 80))
        context.setFillColor(NSColor.blue.cgColor)
        context.fill(CGRect(x: 0, y: 80, width: 200, height: 80))
        return try XCTUnwrap(context.makeImage())
    }
}
