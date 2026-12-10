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
        /// A frame mismatch still represents an applied layout, so it remains
        /// visible and undoable without being reported as an exact success.
        var wasApplied: Bool { isSuccess || self == .constrained }
    }
    let choice: LayoutWindowChoice
    let requested: CGRect
    let actual: CGRect?
    let status: Status
    var diagnostic: LayoutDiagnosticLog? = nil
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
                outcomes.first?.diagnostic?.record("verification.skipped", detail: "reason=displayChanged")
                Self.diagnostics.warning("Layout verification unavailable reason=displayChanged")
                return
            }
            guard AXIsProcessTrusted() else {
                outcomes.first?.diagnostic?.record("verification.skipped", detail: "reason=permissionDenied")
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
                        frame = Self.readFrame(outcome.choice, diagnostic: outcome.diagnostic)
                    } else { frame = nil }
                    let findings = Self.verificationFindings(for: outcome, actual: frame,
                        stack: stack, ownProcessID: ownProcessID)
                    let blockers = findings.occluders.map { "\($0.id):\($0.processID)" }.joined(separator: ",")
                    outcome.diagnostic?.record("verification.final", choice: outcome.choice, requested: outcome.requested,
                        actual: frame, detail: "status=\(outcome.status.rawValue) placementActual=\(String(describing: outcome.actual)) reasons=\(findings.reasons.joined(separator: ",")) occluders(window:pid)=\(blockers)")
                    return (outcome, frame, findings)
                }
            }
            let results = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            guard !Task.isCancelled else { return }
            for (outcome, frame, findings) in results where !findings.reasons.isEmpty {
                let blockers = findings.occluders.map { "\($0.id):\($0.processID)" }.joined(separator: ",")
                Self.diagnostics.warning("Layout verification mismatch window=\(outcome.id.uuidString, privacy: .public) pid=\(outcome.choice.window.processID) captureID=\(outcome.choice.window.captureID ?? 0) status=\(outcome.status.rawValue, privacy: .public) reasons=\(findings.reasons.joined(separator: ","), privacy: .public) requested=\(String(describing: outcome.requested), privacy: .public) actual=\(String(describing: frame), privacy: .public) occluders(window:pid)=\(blockers, privacy: .public)")
            }
            await outcomes.first?.diagnostic?.flush()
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
        let choices = outcomes.filter { $0.status.wasApplied }.map(\.choice)
        // Raise each selected window once, in layout order. Only the last
        // successfully raised window receives focus; there is no app carousel.
        await Self.performReveal(choices, isAvailable: { choice in
            AXIsProcessTrusted() && LayoutDisplay.current() == topology && self.isAvailableForReveal(choice)
        }, raise: { choice in
            let diagnostic = outcomes.first(where: { $0.id == choice.id })?.diagnostic
            diagnostic?.record("raise.request", choice: choice)
            let error = AXUIElementPerformAction(choice.window.element, kAXRaiseAction as CFString)
            diagnostic?.record("raise.returned", choice: choice, detail: "ax=\(error.rawValue)")
            return error == .success
        }, activate: { choice in
            guard let app = NSRunningApplication(processIdentifier: choice.window.processID) else { return }
            let diagnostic = outcomes.first(where: { $0.id == choice.id })?.diagnostic
            await Self.logRevealFrame(choice, diagnostic: diagnostic, event: "activation.before", detail: "active=\(app.isActive)")
            guard !Task.isCancelled, AXIsProcessTrusted(), LayoutDisplay.current() == topology,
                  self.isAvailableForReveal(choice) else { return }
            diagnostic?.record("activation.request", choice: choice)
            let activatedWindow = WindowCatalog.activateWindow(choice.window, raiseWindow: false)
            diagnostic?.record("activation.returned", choice: choice, detail: "accepted=\(activatedWindow) active=\(app.isActive)")
            if activatedWindow {
                let clock = ContinuousClock()
                let deadline = clock.now.advanced(by: .seconds(1))
                while !app.isActive, !app.isTerminated, clock.now < deadline {
                    do { try await Task.sleep(for: .milliseconds(20)) }
                    catch { return }
                }
            }
            await Self.logRevealFrame(choice, diagnostic: diagnostic, event: "activation.after",
                detail: "accepted=\(activatedWindow) active=\(app.isActive)")
            #if DEBUG
            if !activatedWindow || !app.isActive {
                Self.diagnostics.warning("Layout activation pid=\(choice.window.processID) selectedWindow=\(activatedWindow) active=\(app.isActive)")
            }
            #endif
        })
        for choice in choices {
            guard !Task.isCancelled else { return }
            await Self.logRevealFrame(choice, diagnostic: outcomes.first(where: { $0.id == choice.id })?.diagnostic,
                event: "reveal.after")
        }
    }

    /// Shared by the real AX path and tests, including skipped/closed windows
    /// and failed raises. One failure must not prevent other windows appearing.
    static func performReveal(_ choices: [LayoutWindowChoice], isAvailable: (LayoutWindowChoice) -> Bool,
                              raise: (LayoutWindowChoice) -> Bool,
                              activate: (LayoutWindowChoice) async -> Void) async {
        var focused: LayoutWindowChoice?
        for choice in choices {
            guard !Task.isCancelled else { return }
            guard isAvailable(choice) else { continue }
            if raise(choice) { focused = choice }
        }
        guard !Task.isCancelled, let focused, isAvailable(focused) else { return }
        await activate(focused)
    }

    private nonisolated static func logRevealFrame(_ choice: LayoutWindowChoice, diagnostic: LayoutDiagnosticLog?,
                                                   event: String, detail: String = "") async {
        guard let diagnostic else { return }
        let task = Task.detached(priority: .userInitiated) {
            guard !Task.isCancelled else { return }
            diagnostic.record(event, choice: choice, actual: readFrame(choice, diagnostic: diagnostic), detail: detail)
        }
        await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
    }

    private nonisolated static func readFrame(_ choice: LayoutWindowChoice, diagnostic: LayoutDiagnosticLog?) -> CGRect? {
        AXAccess.frame(choice.window.element, onError: { attribute, error in
            diagnostic?.record("read.error", choice: choice, detail: "attribute=\(attribute) ax=\(error.rawValue)")
        })
    }

    private func isAvailableForReveal(_ choice: LayoutWindowChoice) -> Bool {
        guard identityMatches(choice), let number = choice.window.captureID,
              Self.onScreenWindows()[number] == choice.window.processID,
              Self.isOperable(choice.window), AXAccess.windowID(choice.window.element) == number else { return false }
        return true
    }

    /// Preflight the entire batch before the first write; revalidate topology and identity for each subsequent write.
    func apply(_ requests: [(LayoutWindowChoice, CGRect)], topology: [LayoutDisplay], restoring: Bool = false,
               requireAll: Bool = false, diagnostic: LayoutDiagnosticLog? = nil) async -> LayoutBatchResult {
        verificationTask?.cancel()
        guard !requests.isEmpty else { return LayoutBatchResult(outcomes: [], originals: []) }
        let diagnostic = diagnostic ?? LayoutDiagnosticLog()
        diagnostic.record("batch.begin", detail: "windows=\(requests.count) restoring=\(restoring) displays=\(topology.map { String($0.id) }.joined(separator: ","))")
        let initialStatus: LayoutWindowOutcome.Status?
        if LayoutDisplay.current() != topology { initialStatus = .displayChanged }
        else if !AXIsProcessTrusted() { initialStatus = .permissionDenied }
        else { initialStatus = nil }
        if let initialStatus {
            diagnostic.record("batch.skipped", detail: "reason=\(initialStatus.rawValue)")
            return LayoutBatchResult(outcomes: requests.map { LayoutWindowOutcome(choice: $0.0, requested: $0.1,
                actual: nil, status: initialStatus, diagnostic: diagnostic) }, originals: [])
        }
        var preflight: [UUID: CGRect] = [:]
        var failures: [UUID: LayoutWindowOutcome.Status] = [:]
        for (choice, requested) in requests {
            guard !Task.isCancelled else { failures[choice.id] = .notAttempted; continue }
            if !identityMatches(choice) { failures[choice.id] = .unavailable; continue }
            let task = Task.detached(priority: .userInitiated) { Self.inspect(choice, requested: requested) }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            diagnostic.record("preflight.result", choice: choice, requested: requested, actual: result.frame,
                detail: "failure=\(String(describing: result.failure)) cachedMinimum=\(String(describing: choice.minimumSize))")
            if let frame = result.frame { preflight[choice.id] = frame }
            if let status = result.failure { failures[choice.id] = status }
        }
        // A switcher split is a pair. An already ineligible partner must not leave the other half resized.
        if requireAll && !failures.isEmpty {
            return LayoutBatchResult(outcomes: requests.map { choice, frame in
                LayoutWindowOutcome(choice: choice, requested: frame, actual: preflight[choice.id],
                                    status: failures[choice.id] ?? .notAttempted, diagnostic: diagnostic)
            }, originals: [])
        }
        var statuses = failures
        var attempted: Set<UUID> = []
        for (choice, requested) in requests {
            let status: LayoutWindowOutcome.Status
            if let failure = failures[choice.id] { status = failure }
            else if Task.isCancelled { status = .notAttempted }
            else if LayoutDisplay.current() != topology { status = .displayChanged }
            else if !AXIsProcessTrusted() { status = .permissionDenied }
            else if !identityMatches(choice) { status = .unavailable }
            else {
                let task = Task.detached(priority: .userInitiated) { () -> (LayoutWindowOutcome.Status, Bool) in
                    // Check membership in the current desktop again after every suspension.
                    let inspection = Self.inspect(choice, requested: requested)
                    diagnostic.record("placement.begin", choice: choice, requested: requested, actual: inspection.frame,
                        detail: "failure=\(String(describing: inspection.failure))")
                    if let failure = inspection.failure { return (failure, false) }
                    guard inspection.frame != nil else { return (.unavailable, false) }
                    let written = Self.writePlacement(in: requested,
                        isSettable: {
                            let result = Self.isSettable(choice.window.element, $0)
                            diagnostic.record("attribute.settable", choice: choice, detail: "attribute=\($0) result=\(String(describing: result))")
                            return result
                        },
                        setSize: {
                            diagnostic.record("write.size.request", choice: choice, detail: "width=\($0.width) height=\($0.height)")
                            guard !Task.isCancelled, AXIsProcessTrusted(), Self.physicalTopologyMatches(topology) else {
                                diagnostic.record("write.size.skipped", choice: choice, detail: "cancelled=\(Task.isCancelled)")
                                return .cannotComplete
                            }
                            let error = Self.setSize($0, of: choice.window.element)
                            diagnostic.record("write.size.returned", choice: choice, detail: "ax=\(error.rawValue)")
                            return error
                        },
                        setPosition: {
                            diagnostic.record("write.position.request", choice: choice, detail: "x=\($0.x) y=\($0.y)")
                            guard !Task.isCancelled, AXIsProcessTrusted(), Self.physicalTopologyMatches(topology) else {
                                diagnostic.record("write.position.skipped", choice: choice, detail: "cancelled=\(Task.isCancelled)")
                                return .cannotComplete
                            }
                            let error = Self.setPosition($0, of: choice.window.element)
                            diagnostic.record("write.position.returned", choice: choice, detail: "ax=\(error.rawValue)")
                            return error
                        })
                    let status: LayoutWindowOutcome.Status
                    if !Self.physicalTopologyMatches(topology) { status = .displayChanged }
                    else if !AXIsProcessTrusted() { status = .permissionDenied }
                    else {
                        status = written ? (restoring ? .restored : .placed) : .unavailable
                    }
                    diagnostic.record("placement.written", choice: choice, requested: requested,
                        detail: "completed=\(written)")
                    return (status, true)
                }
                let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
                status = result.0
                if result.1 { attempted.insert(choice.id) }
            }
            statuses[choice.id] = status
        }
        diagnostic.record("batch.writes-end", detail: "attempted=\(attempted.count) cancelled=\(Task.isCancelled)")

        // Observe all attempted windows only after the last window has been
        // written. No intermediate polling, repeated resize or correction move.
        let readable = Set(requests.compactMap { choice, _ -> UUID? in
            attempted.contains(choice.id) && identityMatches(choice) ? choice.id : nil
        })
        let check = Task.detached(priority: .userInitiated) {
            diagnostic.record("batch.check-begin")
            var frames: [UUID: CGRect] = [:]
            for (choice, requested) in requests where readable.contains(choice.id) {
                guard !Task.isCancelled else { break }
                let frame: CGRect?
                if let number = choice.window.captureID, AXAccess.windowID(choice.window.element) == number {
                    frame = Self.readFrame(choice, diagnostic: diagnostic)
                } else { frame = nil }
                if let frame { frames[choice.id] = frame }
                diagnostic.record("placement.result", choice: choice, requested: requested, actual: frame,
                    detail: "result=\(Self.placementResult(in: requested, actual: frame)) phase=batch.check")
            }
            diagnostic.record("batch.check-end", detail: "cancelled=\(Task.isCancelled)")
            return frames
        }
        let frames = await withTaskCancellationHandler { await check.value } onCancel: { check.cancel() }
        var outcomes: [LayoutWindowOutcome] = []
        var originals: [LayoutWindowRestore] = []
        for (choice, requested) in requests {
            let actual = attempted.contains(choice.id) ? frames[choice.id] : preflight[choice.id]
            var status = statuses[choice.id] ?? .notAttempted
            if status.isSuccess {
                if LayoutDisplay.current() != topology { status = .displayChanged }
                else if !AXIsProcessTrusted() { status = .permissionDenied }
                else {
                    switch Self.placementResult(in: requested, actual: actual) {
                    case .exact: status = restoring ? .restored : .placed
                    case .constrained: status = .constrained
                    case .unavailable: status = .unavailable
                    }
                }
            }
            if attempted.contains(choice.id), let original = preflight[choice.id],
               actual == nil || !Self.sameFrame(actual!, original) {
                originals.append(LayoutWindowRestore(choice: choice, frame: original))
            }
            #if DEBUG
            Self.diagnostics.notice("placement status=\(status.rawValue, privacy: .public) restoring=\(restoring) original=\(String(describing: preflight[choice.id]), privacy: .public) requested=\(String(describing: requested), privacy: .public) actual=\(String(describing: actual), privacy: .public)")
            #endif
            diagnostic.record("window.result", choice: choice, requested: requested, actual: actual, detail: "status=\(status.rawValue)")
            outcomes.append(LayoutWindowOutcome(choice: choice, requested: requested, actual: actual, status: status,
                diagnostic: diagnostic))
        }
        diagnostic.record("batch.end", detail: "cancelled=\(Task.isCancelled)")
        return LayoutBatchResult(outcomes: outcomes, originals: originals)
    }

    /// The return value describes the writes, not whether the window reached
    /// the target. Geometry is checked once, after every window is written.
    nonisolated static func writePlacement(in requested: CGRect,
        isSettable: (String) -> Bool?,
        setSize: (CGSize) -> AXError, setPosition: (CGPoint) -> AXError) -> Bool {
        guard !Task.isCancelled, validFrame(requested),
              isSettable(kAXPositionAttribute) == true, isSettable(kAXSizeAttribute) == true,
              setPosition(requested.origin) == .success, !Task.isCancelled else { return false }
        return setSize(requested.size) == .success
    }

    nonisolated static func placementResult(in requested: CGRect, actual: CGRect?) -> WindowLayoutResult {
        guard validFrame(requested), let actual, validFrame(actual) else { return .unavailable }
        return sameFrame(actual, requested) ? .exact : .constrained
    }

    private nonisolated static func validFrame(_ frame: CGRect) -> Bool {
        frame.minX.isFinite && frame.minY.isFinite && frame.width.isFinite && frame.height.isFinite &&
        frame.width > 1 && frame.height > 1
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
