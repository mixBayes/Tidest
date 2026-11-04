import AppKit
import OSLog

/// Release diagnostics for menu and window ordering. Never record titles,
/// input, document paths, screenshots, or the current key's characters.
@MainActor
enum AppWindowLog {
    static let version = "20261103.1"
    private static let logger = Logger(subsystem: "com.mixbayes.tidest", category: "AppWindows")
    private static let session = String(UUID().uuidString.prefix(8))
    private static var sequence: UInt64 = 0

    static func record(_ event: String, detail: String = "", window: NSWindow? = nil) {
        sequence += 1
        let windows = NSApp.windows.map { describe($0) }.joined(separator: ";")
        let eventType = NSApp.currentEvent.map { String($0.type.rawValue) } ?? "none"
        let message = "session=\(session) seq=\(sequence) event=\(event) \(detail)"
            + " active=\(NSApp.isActive) hidden=\(NSApp.isHidden) inputEventType=\(eventType)"
            + " key=\(number(NSApp.keyWindow)) main=\(number(NSApp.mainWindow)) modal=\(number(NSApp.modalWindow))"
            + " target={\(describe(window))} windows=[\(windows)]"
        // notice is persisted by the system in Release builds as well.
        logger.notice("\(message, privacy: .public)")
    }

    static func describe(_ window: NSWindow?) -> String {
        guard let window else { return "none" }
        return "id=\(ObjectIdentifier(window)) number=\(window.windowNumber) type=\(type(of: window))"
            + " visible=\(window.isVisible) key=\(window.isKeyWindow) main=\(window.isMainWindow)"
            + " minimized=\(window.isMiniaturized) level=\(window.level.rawValue)"
    }

    private static func number(_ window: NSWindow?) -> String {
        window.map { String($0.windowNumber) } ?? "none"
    }
}
