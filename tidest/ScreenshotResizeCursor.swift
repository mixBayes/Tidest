import AppKit

/// Clockwise from the bottom-left, matching ScreenshotGeometry.handles(for:).
@MainActor
enum ScreenshotResizeCursor {
    static let handles: [NSCursor] = {
        if #available(macOS 15.0, *) {
            return [.frameResize(position: .bottomLeft, directions: .all),
                    .frameResize(position: .bottom, directions: .all),
                    .frameResize(position: .bottomRight, directions: .all),
                    .frameResize(position: .right, directions: .all),
                    .frameResize(position: .topRight, directions: .all),
                    .frameResize(position: .top, directions: .all),
                    .frameResize(position: .topLeft, directions: .all),
                    .frameResize(position: .left, directions: .all)]
        }
        let rising = diagonalCursor(angle: 45)
        let falling = diagonalCursor(angle: -45)
        return [rising, .resizeUpDown, falling, .resizeLeftRight,
                rising, .resizeUpDown, falling, .resizeLeftRight]
    }()

    private static func diagonalCursor(angle: CGFloat) -> NSCursor {
        // macOS 14 has no public diagonal resize cursor. Draw the same
        // double arrow with a white outline so it stays visible on any image.
        let image = NSImage(size: NSSize(width: 24, height: 24), flipped: false) { _ in
            let arrow = NSBezierPath()
            let points: [NSPoint] = [NSPoint(x: -10, y: 0), NSPoint(x: -4, y: 5),
                NSPoint(x: -4, y: 2), NSPoint(x: 4, y: 2), NSPoint(x: 4, y: 5),
                NSPoint(x: 10, y: 0), NSPoint(x: 4, y: -5), NSPoint(x: 4, y: -2),
                NSPoint(x: -4, y: -2), NSPoint(x: -4, y: -5)]
            arrow.move(to: points[0])
            points.dropFirst().forEach { arrow.line(to: $0) }
            arrow.close()
            let transform = AffineTransform(translationByX: 12, byY: 12)
            var rotation = AffineTransform(rotationByDegrees: angle)
            rotation.append(transform)
            arrow.transform(using: rotation)
            NSColor.white.setStroke()
            arrow.lineWidth = 2
            arrow.lineJoinStyle = .round
            arrow.stroke()
            NSColor.black.setFill()
            arrow.fill()
            return true
        }
        return NSCursor(image: image, hotSpot: NSPoint(x: 12, y: 12))
    }

}
