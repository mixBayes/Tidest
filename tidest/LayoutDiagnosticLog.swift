import Foundation
import CoreGraphics
import OSLog

/// One trace per layout application, including successful ones: an early
/// success can still be followed by a size change during activation.
/// Only window identities and geometry belong here, never window titles.
nonisolated struct LayoutDiagnosticLog: Sendable {
    static let version = "20261104.1"
    static let defaultDirectory = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Logs/Tidest/WindowLayouts", isDirectory: true)
    private static let queue = DispatchQueue(label: "com.mixbayes.tidest.layout-diagnostics", qos: .utility)
    private static let logger = Logger(subsystem: "com.mixbayes.tidest", category: "LayoutTiming")

    let id: UUID
    let file: URL
    private let started: TimeInterval

    init(directory: URL = Self.defaultDirectory, now: Date = Date()) {
        id = UUID()
        started = ProcessInfo.processInfo.systemUptime
        file = directory.appendingPathComponent("\(Int(now.timeIntervalSince1970))-\(id.uuidString).log")
        let file = file
        Self.queue.async {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700])
                let existing = try FileManager.default.contentsOfDirectory(at: directory,
                    includingPropertiesForKeys: nil).filter { $0.pathExtension == "log" }
                    .sorted { $0.lastPathComponent > $1.lastPathComponent }
                for (index, entry) in existing.enumerated() {
                    let timestamp = entry.lastPathComponent.split(separator: "-").first.flatMap { Double($0) }
                    if index >= 49 || timestamp.map({ $0 <= now.timeIntervalSince1970 - 7 * 86400 }) == true {
                        try FileManager.default.removeItem(at: entry)
                    }
                }
                guard FileManager.default.createFile(atPath: file.path, contents: nil,
                    attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            } catch { Self.logger.error("Could not create a window layout diagnostic file.") }
        }
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "unknown"
        record("trace.begin", detail: "format=\(Self.version) app=\(appVersion) build=\(build) os=\(ProcessInfo.processInfo.operatingSystemVersionString)")
    }

    func record(_ event: String, choice: LayoutWindowChoice? = nil, requested: CGRect? = nil,
                actual: CGRect? = nil, detail: String = "") {
        let elapsed = (ProcessInfo.processInfo.systemUptime - started) * 1000
        let identity = choice.map {
            " window=\($0.id.uuidString) pid=\($0.window.processID) captureID=\($0.window.captureID ?? 0) app=\($0.window.applicationBundleIdentifier ?? "unknown")"
        } ?? ""
        let message = "trace=\(id.uuidString) elapsed_ms=\(String(format: "%.3f", elapsed)) event=\(event)\(identity)"
            + " requested=\(Self.frame(requested)) actual=\(Self.frame(actual)) \(detail)"
        Self.logger.notice("\(message, privacy: .public)")
        let line = "timestamp=\(Date().timeIntervalSince1970) \(message)\n"
        let file = file
        // Keep file I/O off the window-control path.
        Self.queue.async {
            do {
                let handle = try FileHandle(forWritingTo: file)
                defer { try? handle.close() }
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(line.utf8))
            } catch { Self.logger.error("Could not append a window layout diagnostic event.") }
        }
    }

    func flush() async {
        await withCheckedContinuation { continuation in
            Self.queue.async { continuation.resume() }
        }
    }

    private static func frame(_ frame: CGRect?) -> String {
        guard let frame else { return "unavailable" }
        return "(x:\(frame.minX),y:\(frame.minY),w:\(frame.width),h:\(frame.height))"
    }
}
