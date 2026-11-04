import ApplicationServices
import Foundation
import XCTest
@testable import tidest

final class LayoutDiagnosticLogTests: XCTestCase {
    func testTracePersistsWindowIdentityGeometryAndActivationWithoutRecordingTitle() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LayoutDiagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let log = LayoutDiagnosticLog(directory: root)
        let target = CGRect(x: 432, y: 33, width: 432, height: 1084)
        let window = WindowItem(element: AXUIElementCreateApplication(42), processID: 42,
            applicationName: "Finder", icon: nil, title: "private-document-name", frame: target,
            minimized: false, captureID: 8861, stackOrder: 0, applicationBundleIdentifier: "com.apple.finder")
        let choice = LayoutWindowChoice(window: window, processLaunchDate: nil)
        log.record("placement.result", choice: choice, requested: target, actual: target)
        let changed = CGRect(x: 432, y: 33, width: 442, height: 1084)
        log.record("activation.after", choice: choice, requested: target, actual: changed)
        await log.flush()

        let text = try String(contentsOf: log.file, encoding: .utf8)
        XCTAssertTrue(text.contains("format=\(LayoutDiagnosticLog.version)"))
        XCTAssertTrue(text.contains("trace=\(log.id.uuidString)"))
        XCTAssertTrue(text.contains("elapsed_ms="))
        XCTAssertTrue(text.contains("captureID=8861 app=com.apple.finder"))
        XCTAssertTrue(text.contains("event=placement.result"))
        XCTAssertTrue(text.contains("event=activation.after"))
        XCTAssertTrue(text.contains("w:432.0"))
        XCTAssertTrue(text.contains("w:442.0"))
        XCTAssertFalse(text.contains("private-document-name"))
        let permissions = try FileManager.default.attributesOfItem(atPath: log.file.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o600)
    }

    func testRetentionKeepsRecentTracesAndLoggingFailureDoesNotThrow() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("LayoutDiagnostics-\(UUID())")
        defer { try? FileManager.default.removeItem(at: root) }
        let now = Date()
        let expired = LayoutDiagnosticLog(directory: root, now: now.addingTimeInterval(-7 * 86400 - 1))
        await expired.flush()
        let recent = LayoutDiagnosticLog(directory: root, now: now)
        await recent.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: expired.file.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recent.file.path))

        let blocked = root.appendingPathComponent("file-instead-of-directory")
        try Data().write(to: blocked)
        let unavailable = LayoutDiagnosticLog(directory: blocked)
        unavailable.record("write.size.returned", detail: "ax=0")
        await unavailable.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: unavailable.file.path))
    }
}
