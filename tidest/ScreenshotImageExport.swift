import AppKit

@MainActor
enum ScreenshotImageExport {
    static func pngData(for image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }

    static func copy(_ image: CGImage, to pasteboard: NSPasteboard = .general) -> Bool {
        guard let data = pngData(for: image) else { return false }
        let item = NSPasteboardItem()
        item.setData(data, forType: .png)
        // Prepare the complete image before replacing the previous clipboard.
        pasteboard.clearContents()
        return pasteboard.writeObjects([item])
    }

    static func defaultFilename() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Tidest \(formatter.string(from: Date())).png"
    }
}
