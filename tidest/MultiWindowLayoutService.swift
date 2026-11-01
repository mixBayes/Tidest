import AppKit
import ApplicationServices
import OSLog

nonisolated struct LayoutDisplay: Identifiable, Equatable, Sendable {
    let id: UInt32
    let name: String
    let frame: CGRect
    let visibleFrame: CGRect
    let scale: Double
    let primaryTop: Double

    var layoutArea: CGRect {
        CGRect(x: visibleFrame.minX, y: primaryTop - visibleFrame.maxY,
               width: visibleFrame.width, height: visibleFrame.height)
    }

    /// SwiftUI's top-left origin within the full-screen overlay. The grid and
    /// the AX destinations cover exactly the same usable screen rectangle.
    var overlayLayoutFrame: CGRect {
        CGRect(x: visibleFrame.minX - frame.minX, y: frame.maxY - visibleFrame.maxY,
               width: visibleFrame.width, height: visibleFrame.height)
    }

    @MainActor static func current() -> [LayoutDisplay] {
        guard let primary = NSScreen.screens.first else { return [] }
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            return LayoutDisplay(id: number.uint32Value, name: screen.localizedName, frame: screen.frame,
                                 visibleFrame: screen.visibleFrame, scale: screen.backingScaleFactor,
                                 primaryTop: primary.frame.maxY)
        }.sorted { $0.id < $1.id }
    }
}

nonisolated struct LayoutWindowChoice: Identifiable, @unchecked Sendable {
    let window: WindowItem
    let processLaunchDate: Date?
    var minimumSize: CGSize? = nil
    var id: UUID { window.id }
}

nonisolated struct LayoutWindowOutcome: Identifiable, Sendable {
    enum Status: String, Sendable {
        case placed, restored, constrained, unavailable, notAttempted, displayChanged, permissionDenied
        var isSuccess: Bool { self == .placed || self == .restored }
    }
    let choice: LayoutWindowChoice
    let requested: CGRect
    let actual: CGRect?
    let status: Status
    var id: UUID { choice.id }
}

nonisolated struct LayoutWindowRestore: Identifiable, Sendable {
    let choice: LayoutWindowChoice
    let frame: CGRect
    var id: UUID { choice.id }
}

nonisolated struct LayoutBatchResult: Sendable {
    let outcomes: [LayoutWindowOutcome]
    /// Includes failed attempts: a failed AX response may still have changed geometry.
    let originals: [LayoutWindowRestore]
}

@MainActor
final class MultiWindowLayoutService {
    private let catalog = WindowCatalog()
    private var verificationTask: Task<Void, Never>?
    private static let diagnostics = Logger(subsystem: "com.mixbayes.tidest", category: "QuickLayout")

    func choices() async -> [LayoutWindowChoice] {
        guard AXIsProcessTrusted() else { return [] }
        let windows = await catalog.load()
        guard !Task.isCancelled else { return [] }
        let dates = Dictionary(uniqueKeysWithValues: Set(windows.map(\.processID)).compactMap { process -> (pid_t, Date?)? in
            guard let app = NSRunningApplication(processIdentifier: process) else { return nil }
            return (process, WindowCatalog.processLaunchDate(app))
        })
        let task = Task.detached(priority: .userInitiated) {
            let onScreen = Self.onScreenWindows()
            return windows.compactMap { window -> LayoutWindowChoice? in
                guard !Task.isCancelled, let number = window.captureID,
                      onScreen[number] == window.processID, Self.isOperable(window) else { return nil }
                return LayoutWindowChoice(window: window, processLaunchDate: dates[window.processID] ?? nil,
                                          minimumSize: Self.minimumSize(window.element))
            }
        }
        return await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    func stop() {
        verificationTask?.cancel()
        verificationTask = nil
        catalog.stop()
    }

    /// Observe once after the caller has finished its UI animations. Never
    /// activate, raise or reposition a window while checking the final result.
    func verifyAfterCompletion(_ outcomes: [LayoutWindowOutcome], topology: [LayoutDisplay]) {
        verificationTask?.cancel()
        guard !outcomes.isEmpty else { return }
        verificationTask = Task { [weak self] in
            // The dock's closing animation takes 0.18 seconds. Let the window
            // server finish that and the preceding application switches first.
            do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            guard LayoutDisplay.current() == topology else {
                Self.diagnostics.warning("Layout verification unavailable reason=displayChanged")
                return
            }
            guard AXIsProcessTrusted() else {
                Self.diagnostics.warning("Layout verification unavailable reason=permissionDenied")
                return
            }
            let validIDs = Set(outcomes.filter { self.identityMatches($0.choice) }.map(\.id))
            let ownProcessID = ProcessInfo.processInfo.processIdentifier
            let task = Task.detached(priority: .utility) {
                let stack = Self.verificationWindowStack()
                return outcomes.map { outcome in
                    let window = outcome.choice.window
                    AXUIElementSetMessagingTimeout(window.element, 0.15)
                    let identityValid = validIDs.contains(outcome.id) &&
                        window.captureID != nil && AXAccess.windowID(window.element) == window.captureID
                    let frame: CGRect?
                    if identityValid, !Task.isCancelled {
                        frame = AXAccess.frame(window.element)
                    } else { frame = nil }
                    return (outcome, frame, Self.verificationFindings(for: outcome, actual: frame,
                        stack: stack, ownProcessID: ownProcessID))
                }
            }
            let results = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            for (outcome, frame, findings) in results where !findings.reasons.isEmpty {
                let blockers = findings.occluders.map { "\($0.id):\($0.processID)" }.joined(separator: ",")
                Self.diagnostics.warning("Layout verification mismatch window=\(outcome.id.uuidString, privacy: .public) pid=\(outcome.choice.window.processID) captureID=\(outcome.choice.window.captureID ?? 0) status=\(outcome.status.rawValue, privacy: .public) reasons=\(findings.reasons.joined(separator: ","), privacy: .public) requested=\(String(describing: outcome.requested), privacy: .public) actual=\(String(describing: frame), privacy: .public) occluders(window:pid)=\(blockers, privacy: .public)")
            }
        }
    }

    func logUnresolvedWindow(_ saved: SavedPinnedWindow, requested: CGRect) {
        Self.diagnostics.warning("Layout verification mismatch window=\(saved.id.uuidString, privacy: .public) pid=\(saved.processID ?? 0) captureID=\(saved.captureID ?? 0) reasons=unresolvedWindow requested=\(String(describing: requested), privacy: .public)")
    }

    // Pure comparison keeps rounding, missing observations and stacking order
    // testable without moving any real windows or requesting permissions.
    nonisolated static func verificationFindings(for outcome: LayoutWindowOutcome, actual: CGRect?,
        stack: [WindowLayoutService.ScreenWindow]?, ownProcessID: pid_t)
        -> (reasons: [String], occluders: [WindowLayoutService.ScreenWindow]) {
        var reasons: [String] = outcome.status.isSuccess ? [] : ["placementFailed"]
        if let actual {
            if !sameFrame(actual, outcome.requested) { reasons.append("frameMismatch") }
        } else { reasons.append("frameUnavailable") }
        guard let stack else { return (reasons + ["windowListUnavailable"], []) }
        guard let number = outcome.choice.window.captureID else { return (reasons + ["windowIdentityUnavailable"], []) }
        guard let target = stack.first(where: { $0.id == number && $0.processID == outcome.choice.window.processID })
        else { return (reasons + ["notOnScreen"], []) }
        // Ignore shadows and the two-point frame tolerance along shared edges.
        let content = (actual ?? target.frame).insetBy(dx: 2, dy: 2)
        let occluders = stack.filter {
            let overlap = content.intersection($0.frame.insetBy(dx: 2, dy: 2))
            return $0.order < target.order && $0.layer == 0 && $0.processID != ownProcessID &&
                !overlap.isNull && overlap.width > 2 && overlap.height > 2
        }
        if !occluders.isEmpty { reasons.append("windowAheadOverlaps") }
        return (reasons, occluders)
    }

    private nonisolated static func verificationWindowStack() -> [WindowLayoutService.ScreenWindow]? {
        guard let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID) as? [[String: Any]] else { return nil }
        return entries.enumerated().compactMap { order, info in
            guard let id = info[kCGWindowNumber as String] as? UInt32,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let layer = info[kCGWindowLayer as String] as? Int,
                  layer == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let bounds = info[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  !frame.isEmpty else { return nil }
            return WindowLayoutService.ScreenWindow(id: id, processID: pid, frame: frame, layer: layer, order: order)
        }
    }

    func reveal(_ outcomes: [LayoutWindowOutcome], topology: [LayoutDisplay]) async {
        let choices = outcomes.filter { $0.status.isSuccess }.map(\.choice)
        var activated: Set<pid_t> = []
        // Activate each app once and let its activation finish. Interleaving
        // app activation with window raising can cover earlier layout windows.
        for choice in choices {
            guard !Task.isCancelled, AXIsProcessTrusted(), LayoutDisplay.current() == topology else { return }
            guard isAvailableForReveal(choice), activated.insert(choice.window.processID).inserted,
                  let app = NSRunningApplication(processIdentifier: choice.window.processID) else { continue }
            let activatedWindow = WindowCatalog.activateWindow(choice.window)
            if activatedWindow {
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .seconds(1))
                while !app.isActive, !app.isTerminated, clock.now < deadline {
                    do { try await Task.sleep(for: .milliseconds(20)) }
                    catch { return }
                }
            }
            #if DEBUG
            if !activatedWindow || !app.isActive {
                Self.diagnostics.warning("Layout activation pid=\(choice.window.processID) selectedWindow=\(activatedWindow) active=\(app.isActive)")
            }
            #endif
        }
        // No more application switches after this point. Raise every selected
        // window, including multiple windows belonging to the same application.
        for choice in choices {
            guard !Task.isCancelled, AXIsProcessTrusted(), LayoutDisplay.current() == topology else { return }
            guard isAvailableForReveal(choice) else { continue }
            let raised = AXUIElementPerformAction(choice.window.element, kAXRaiseAction as CFString)
            if raised != .success {
                #if DEBUG
                Self.diagnostics.warning("Layout raise pid=\(choice.window.processID) ax=\(raised.rawValue)")
                #endif
            }
        }
    }

    private func isAvailableForReveal(_ choice: LayoutWindowChoice) -> Bool {
        guard identityMatches(choice), let number = choice.window.captureID,
              Self.onScreenWindows()[number] == choice.window.processID,
              Self.isOperable(choice.window), AXAccess.windowID(choice.window.element) == number else { return false }
        return true
    }

    /// Preflight the entire batch before the first write; revalidate topology and identity for each subsequent write.
    func apply(_ requests: [(LayoutWindowChoice, CGRect)], topology: [LayoutDisplay], restoring: Bool = false) async -> LayoutBatchResult {
        verificationTask?.cancel()
        guard !requests.isEmpty else { return LayoutBatchResult(outcomes: [], originals: []) }
        let initialStatus: LayoutWindowOutcome.Status?
        if LayoutDisplay.current() != topology { initialStatus = .displayChanged }
        else if !AXIsProcessTrusted() { initialStatus = .permissionDenied }
        else { initialStatus = nil }
        if let initialStatus {
            return LayoutBatchResult(outcomes: requests.map { LayoutWindowOutcome(choice: $0.0, requested: $0.1, actual: nil, status: initialStatus) }, originals: [])
        }
        var preflight: [UUID: CGRect] = [:]
        var failures: [UUID: LayoutWindowOutcome.Status] = [:]
        for (choice, requested) in requests {
            guard !Task.isCancelled else { failures[choice.id] = .notAttempted; continue }
            if !identityMatches(choice) { failures[choice.id] = .unavailable; continue }
            let task = Task.detached(priority: .userInitiated) { Self.inspect(choice, requested: requested) }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            if let frame = result.frame { preflight[choice.id] = frame }
            if let status = result.failure { failures[choice.id] = status }
        }
        var outcomes: [LayoutWindowOutcome] = []
        var originals: [LayoutWindowRestore] = []
        for (choice, requested) in requests {
            let status: LayoutWindowOutcome.Status
            var actual = preflight[choice.id]
            if let failure = failures[choice.id] { status = failure }
            else if Task.isCancelled { status = .notAttempted }
            else if LayoutDisplay.current() != topology { status = .displayChanged }
            else if !AXIsProcessTrusted() { status = .permissionDenied }
            else if !identityMatches(choice) { status = .unavailable }
            else {
                let task = Task.detached(priority: .userInitiated) { () -> (LayoutWindowOutcome.Status, CGRect?, CGRect?) in
                    // Check membership in the current desktop again after every suspension.
                    let inspection = Self.inspect(choice, requested: requested)
                    if let failure = inspection.failure { return (failure, inspection.frame, nil) }
                    guard let original = inspection.frame else { return (.unavailable, nil, nil) }
                    let result = await Self.performPlacement(in: requested,
                        readFrame: { AXAccess.frame(choice.window.element) },
                        isSettable: { Self.isSettable(choice.window.element, $0) },
                        setSize: {
                            guard !Task.isCancelled, AXIsProcessTrusted(), Self.physicalTopologyMatches(topology) else { return .cannotComplete }
                            return Self.setSize($0, of: choice.window.element)
                        },
                        setPosition: {
                            guard !Task.isCancelled, AXIsProcessTrusted(), Self.physicalTopologyMatches(topology) else { return .cannotComplete }
                            return Self.setPosition($0, of: choice.window.element)
                        },
                        pause: {
                            do { try await Task.sleep(for: .milliseconds(50)); return !Task.isCancelled }
                            catch { return false }
                        })
                    let actual = AXAccess.frame(choice.window.element)
                    let status: LayoutWindowOutcome.Status
                    if !Self.physicalTopologyMatches(topology) { status = .displayChanged }
                    else if !AXIsProcessTrusted() { status = .permissionDenied }
                    else {
                        switch result {
                        case .exact, .constrained: status = restoring ? .restored : .placed
                        case .unavailable: status = .unavailable
                        }
                    }
                    return (status, actual, original)
                }
                let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                status = result.0
                actual = result.1
                if result.2 != nil, let original = preflight[choice.id],
                   result.1 == nil || !Self.sameFrame(result.1!, original) {
                    originals.append(LayoutWindowRestore(choice: choice, frame: original))
                }
            }
            #if DEBUG
            Self.diagnostics.notice("placement status=\(status.rawValue, privacy: .public) restoring=\(restoring) original=\(String(describing: preflight[choice.id]), privacy: .public) requested=\(String(describing: requested), privacy: .public) actual=\(String(describing: actual), privacy: .public)")
            #endif
            outcomes.append(LayoutWindowOutcome(choice: choice, requested: requested, actual: actual, status: status))
        }
        return LayoutBatchResult(outcomes: outcomes, originals: originals)
    }

    // Skip windows that cannot resize. Resizable windows keep the closest
    // placement their application allows, even when it has size limits.
    nonisolated static func performPlacement(in requested: CGRect,
        readFrame: () -> CGRect?, isSettable: (String) -> Bool?,
        setSize: (CGSize) -> AXError, setPosition: (CGPoint) -> AXError,
        pause: () async -> Bool) async -> WindowLayoutResult {
        guard let resizable = isSettable(kAXSizeAttribute) else { return .unavailable }
        guard resizable else { return .unavailable }
        return await WindowLayoutService.performLayout(.full, in: requested, readFrame: readFrame,
            isSettable: isSettable, setSize: setSize, setPosition: setPosition, pause: pause)
    }

    private func identityMatches(_ choice: LayoutWindowChoice) -> Bool {
        guard let application = NSRunningApplication(processIdentifier: choice.window.processID), !application.isTerminated,
              application.bundleIdentifier == choice.window.applicationBundleIdentifier else { return false }
        if let expected = choice.processLaunchDate {
            guard WindowCatalog.processLaunchDate(application) == expected else { return false }
        }
        return true
    }

    private nonisolated static func inspect(_ choice: LayoutWindowChoice, requested: CGRect) -> (frame: CGRect?, failure: LayoutWindowOutcome.Status?) {
        guard !Task.isCancelled, requested.minX.isFinite, requested.minY.isFinite,
              requested.width.isFinite, requested.height.isFinite, requested.width > 1, requested.height > 1,
              let number = choice.window.captureID, onScreenWindows()[number] == choice.window.processID,
              isOperable(choice.window), AXAccess.windowID(choice.window.element) == number,
              let frame = AXAccess.frame(choice.window.element) else { return (nil, .unavailable) }
        return (frame, nil)
    }

    private nonisolated static func minimumSize(_ element: AXUIElement) -> CGSize? {
        guard let value = AXAccess.value(element, "AXMinSize"), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var size = CGSize.zero
        guard AXValueGetValue(value as! AXValue, .cgSize, &size), size.width.isFinite, size.height.isFinite,
              size.width >= 0, size.height >= 0 else { return nil }
        return size
    }

    /// Available off the main actor, immediately before every AX write.
    private nonisolated static func physicalTopologyMatches(_ expected: [LayoutDisplay]) -> Bool {
        for display in expected {
            guard CGDisplayIsActive(display.id) != 0,
                  CGDisplayBounds(display.id) == CGRect(x: display.frame.minX, y: display.primaryTop - display.frame.maxY,
                                                        width: display.frame.width, height: display.frame.height) else { return false }
        }
        return true
    }

    private nonisolated static func sameFrame(_ left: CGRect, _ right: CGRect) -> Bool {
        abs(left.minX - right.minX) <= 2 && abs(left.minY - right.minY) <= 2 &&
        abs(left.width - right.width) <= 2 && abs(left.height - right.height) <= 2
    }

    private nonisolated static func isOperable(_ window: WindowItem) -> Bool {
        AXUIElementSetMessagingTimeout(window.element, 0.15)
        var process: pid_t = 0
        guard AXUIElementGetPid(window.element, &process) == .success, process == window.processID,
              AXAccess.value(window.element, kAXRoleAttribute) as? String == kAXWindowRole,
              AXAccess.value(window.element, kAXSubroleAttribute) as? String == kAXStandardWindowSubrole,
              AXAccess.value(window.element, kAXMinimizedAttribute) as? Bool != true,
              AXAccess.value(window.element, "AXFullScreen") as? Bool != true,
              isSettable(window.element, kAXPositionAttribute) == true,
              isSettable(window.element, kAXSizeAttribute) == true else { return false }
        return true
    }

    private nonisolated static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool? {
        var settable = DarwinBoolean(false)
        let error = AXUIElementIsAttributeSettable(element, attribute as CFString, &settable)
        return error == .success ? settable.boolValue : nil
    }

    private nonisolated static func onScreenWindows() -> [CGWindowID: pid_t] {
        let entries = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        var result: [CGWindowID: pid_t] = [:]
        for info in entries {
            guard let id = info[kCGWindowNumber as String] as? UInt32,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  info[kCGWindowLayer as String] as? Int == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0 else { continue }
            result[id] = pid
        }
        return result
    }

    private nonisolated static func setSize(_ size: CGSize, of element: AXUIElement) -> AXError {
        var size = size
        guard let value = AXValueCreate(.cgSize, &size) else { return .illegalArgument }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, value)
    }

    private nonisolated static func setPosition(_ point: CGPoint, of element: AXUIElement) -> AXError {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return .illegalArgument }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }
}
