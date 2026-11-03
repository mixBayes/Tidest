import AppKit
import ApplicationServices
import CoreGraphics

/// Ephemeral metadata. This deliberately does not conform to Codable: a system
/// window has no stable identity across application/process restarts.
nonisolated struct AnalysisObservedWindow: Equatable, Sendable {
    let application: AnalysisApplication
    let sessionWindowID: UUID
    let normalizedFrame: CGRect
    let displayID: UInt32
    let isFocused: Bool
    let geometryChanged: Bool
    let observedAt: Date
}

nonisolated struct AnalysisTimelineInterval: Equatable, Sendable {
    let application: AnalysisApplication?
    let state: AnalysisObservationState
    let start: Date
    let end: Date
}

nonisolated struct AnalysisTimelineTransition: Equatable, Sendable {
    let from: AnalysisApplication
    let to: AnalysisApplication
    let at: Date
}

/// The clock bookkeeping is separate from macOS observation so missed events,
/// wall-clock changes and long scheduling gaps can be tested without monitoring
/// another application. It never infers work or output from activity.
nonisolated struct AnalysisObservationTimeline {
    struct Step {
        var interval: AnalysisTimelineInterval?
        var transition: AnalysisTimelineTransition?
        var continuityLost = false
    }

    private(set) var application: AnalysisApplication?
    private(set) var state: AnalysisObservationState = .unavailable
    private var date: Date?
    private var uptime: TimeInterval?
    let maximumForegroundGap: TimeInterval

    init(maximumForegroundGap: TimeInterval = 45) {
        self.maximumForegroundGap = maximumForegroundGap
    }

    mutating func advance(application nextApplication: AnalysisApplication?, state nextState: AnalysisObservationState,
                          at nextDate: Date, uptime nextUptime: TimeInterval,
                          allowTransition: Bool = true,
                          intervalStateOverride: AnalysisObservationState? = nil) -> Step {
        var result = Step()
        if let date, let uptime {
            let wallElapsed = nextDate.timeIntervalSince(date)
            let elapsed = nextUptime - uptime
            // Wall time is needed to place data in local-day buckets, but cannot
            // establish duration after the user changes the clock.
            let clocksAgree = wallElapsed > 0 && elapsed > 0 && abs(wallElapsed - elapsed) < 2
            let foreground = state == .foreground || state == .idle
            let reliable = clocksAgree && (!foreground || elapsed <= maximumForegroundGap)
            result.continuityLost = !reliable || intervalStateOverride == .unavailable
            if clocksAgree {
                let intervalState = reliable ? (intervalStateOverride ?? state) : .unavailable
                let intervalApplication = intervalState == .foreground || intervalState == .idle ? application : nil
                result.interval = AnalysisTimelineInterval(application: intervalApplication, state: intervalState,
                                                          start: date, end: nextDate)
            }
            if reliable, allowTransition, intervalStateOverride == nil,
               foreground, nextState == .foreground || nextState == .idle,
               let application, let nextApplication,
               application.bundleIdentifier != nextApplication.bundleIdentifier {
                result.transition = AnalysisTimelineTransition(from: application, to: nextApplication, at: nextDate)
            }
        }
        application = nextApplication
        state = nextState
        date = nextDate
        uptime = nextUptime
        return result
    }

    mutating func reset() {
        application = nil
        state = .unavailable
        date = nil
        uptime = nil
    }
}

/// Only consecutive observations of the same focused window can establish a
/// change. A focus switch or an unobservable interval starts a new baseline.
nonisolated struct AnalysisWindowObservationBaseline {
    private var windowID: UUID?
    private var frame: CGRect?
    private var displayID: UInt32?

    mutating func observe(windowID: UUID, frame: CGRect, displayID: UInt32, recordChange: Bool = true) -> Bool {
        let changed = recordChange && self.windowID == windowID && self.frame != nil
            && (self.frame != frame || self.displayID != displayID)
        self.windowID = windowID
        self.frame = frame
        self.displayID = displayID
        return changed
    }

    mutating func reset() {
        windowID = nil
        frame = nil
        displayID = nil
    }
}

/// Observes one foreground application and its focused window. No window title,
/// document name, URL, screenshot, key event or pointer coordinate is requested.
@MainActor
final class IntelligentAnalysisCollector {
    var onInterval: ((AnalysisApplication?, AnalysisObservationState, Date, Date) -> Void)?
    var onTransition: ((AnalysisApplication, AnalysisApplication, Date) -> Void)?
    var onWindowObservation: ((AnalysisObservedWindow) -> Void)?
    var onWindowObservationReset: (() -> Void)?
    var onWindowAvailabilityChange: ((Bool) -> Void)?
    var shouldObserveWindowChanges: (() -> Bool)?

    private(set) var isRunning = false
    private let now: () -> Date
    private let uptime: () -> TimeInterval
    private let workspaceCenter = NSWorkspace.shared.notificationCenter
    private var timeline = AnalysisObservationTimeline()
    private var excludedBundleIDs = Set<String>()
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var displayObserver: NSObjectProtocol?
    private var timer: Timer?
    private var isSleeping = false
    private var isLocked = false
    private var isSessionActive = true
    private var windowAvailable: Bool?
    private var axObserver: AXObserver?
    private var axApplication: AXUIElement?
    private var observedProcessID: pid_t?
    private var focusedWindow: AXUIElement?
    private var windowRefreshTask: Task<Void, Never>?
    private var pendingWindowChangeSuppression = false
    private var windowBaseline = AnalysisWindowObservationBaseline()
    private var trackedWindows: [TrackedWindow] = []

    private struct TrackedWindow {
        let processID: pid_t
        let launchDate: Date?
        let element: AXUIElement
        let id: UUID
    }

    init(now: @escaping () -> Date = Date.init,
         uptime: @escaping () -> TimeInterval = { IntelligentAnalysisCollector.continuousSeconds() }) {
        self.now = now
        self.uptime = uptime
    }

    deinit {
        timer?.invalidate()
        windowRefreshTask?.cancel()
        for observer in workspaceObservers { workspaceCenter.removeObserver(observer) }
        for observer in distributedObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        if let axObserver { CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .commonModes) }
    }

    func configure(enabled: Bool, paused: Bool, excludedBundleIDs: Set<String>) {
        // Finish the prior observation before changing its collection policy.
        if isRunning { checkpoint() }
        let exclusionsChanged = self.excludedBundleIDs != excludedBundleIDs
        self.excludedBundleIDs = excludedBundleIDs
        guard enabled && !paused else { stop(); return }
        if isRunning {
            if exclusionsChanged {
                timeline.reset()
                clearWindowObserver()
                trackedWindows.removeAll()
                onWindowObservationReset?()
                sample(allowTransition: false)
            }
            return
        }
        isRunning = true
        isSleeping = false
        isLocked = false
        isSessionActive = Self.sessionIsOnConsole()
        installNotifications()
        sample(allowTransition: false)
        timer = Timer(timeInterval: 15, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkpoint() }
        }
        if let timer { RunLoop.main.add(timer, forMode: .common) }
    }

    /// Also called before shutdown or history deletion, so a later timer does
    /// not recreate a segment which the user has just deleted.
    func resetObservationBaseline() {
        timeline.reset()
        trackedWindows.removeAll()
        clearWindowObserver()
        onWindowObservationReset?()
        if isRunning { sample(allowTransition: false) }
    }

    func checkpoint() {
        guard isRunning else { return }
        // A different app discovered by polling means the activation event was
        // missed. Its exact switch time is unknown; do not attribute that span.
        sample(allowTransition: false, detectMissedActivation: true)
    }

    /// Called after a Tidest layout result. The actual resulting frame becomes
    /// the baseline, so delayed AX notifications do not count the same move a
    /// second time as an unexplained external change.
    func refreshWindowBaseline() {
        guard isRunning, !isSleeping, !isLocked, isSessionActive,
              let application = NSWorkspace.shared.frontmostApplication,
              let identity = Self.applicationIdentity(application),
              !excludedBundleIDs.contains(identity.bundleIdentifier) else { return }
        windowBaseline.reset()
        if application.processIdentifier == observedProcessID {
            refreshFocusedWindow(application: application, identity: identity, recordChange: false)
        }
    }

    func stop() {
        // Callers that need a final interval use checkpoint before stop.
        isRunning = false
        timer?.invalidate()
        timer = nil
        for observer in workspaceObservers { workspaceCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        let distributedCenter = DistributedNotificationCenter.default()
        for observer in distributedObservers { distributedCenter.removeObserver(observer) }
        distributedObservers.removeAll()
        if let displayObserver { NotificationCenter.default.removeObserver(displayObserver) }
        displayObserver = nil
        clearWindowObserver()
        trackedWindows.removeAll()
        timeline.reset()
        onWindowObservationReset?()
        updateWindowAvailability(false)
    }

    private func installNotifications() {
        observeWorkspace(NSWorkspace.didActivateApplicationNotification) { [weak self] notification in
            let application = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            // The notification carries the affected app. Reading only the
            // workspace property here can still return the departing app.
            self?.sample(allowTransition: true, applicationOverride: application)
        }
        observeWorkspace(NSWorkspace.didTerminateApplicationNotification) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            trackedWindows.removeAll { $0.processID == app.processIdentifier }
            if observedProcessID == app.processIdentifier || timeline.application?.bundleIdentifier == app.bundleIdentifier {
                clearWindowObserver()
                sample(allowTransition: false, detectMissedActivation: true)
            }
        }
        observeWorkspace(NSWorkspace.willSleepNotification) { [weak self] _ in self?.setSleeping(true) }
        observeWorkspace(NSWorkspace.didWakeNotification) { [weak self] _ in self?.setSleeping(false) }
        observeWorkspace(NSWorkspace.sessionDidResignActiveNotification) { [weak self] _ in self?.setSessionActive(false) }
        observeWorkspace(NSWorkspace.sessionDidBecomeActiveNotification) { [weak self] _ in self?.setSessionActive(true) }
        // These system hints are not a public API guarantee. Session changes,
        // an invalid foreground app and long sampling gaps independently stop
        // foreground attribution; absence of a hint is never called "locked".
        let center = DistributedNotificationCenter.default()
        for (name, locked) in [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)] {
            distributedObservers.append(center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.setLocked(locked) }
            })
        }
        displayObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.trackedWindows.removeAll()
                self?.onWindowObservationReset?()
                self?.scheduleWindowRefresh()
            }
        }
    }

    private func observeWorkspace(_ name: Notification.Name, handler: @escaping (Notification) -> Void) {
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { notification in
            MainActor.assumeIsolated { handler(notification) }
        })
    }

    private func setSleeping(_ sleeping: Bool) {
        guard isRunning else { return }
        // Commit the old state at the boundary before replacing it.
        sample(allowTransition: false)
        isSleeping = sleeping
        sample(allowTransition: false)
        if sleeping { clearWindowObserver(); onWindowObservationReset?() }
    }

    private func setLocked(_ locked: Bool) {
        guard isRunning else { return }
        sample(allowTransition: false)
        isLocked = locked
        sample(allowTransition: false)
        if locked { clearWindowObserver(); onWindowObservationReset?() }
    }

    private func setSessionActive(_ active: Bool) {
        guard isRunning else { return }
        sample(allowTransition: false)
        isSessionActive = active
        sample(allowTransition: false)
        if !active { clearWindowObserver(); onWindowObservationReset?() }
    }

    private func sample(allowTransition: Bool, detectMissedActivation: Bool = false,
                        applicationOverride: NSRunningApplication? = nil) {
        guard isRunning else { return }
        let date = now()
        let clock = uptime()
        let runningApplication = applicationOverride ?? NSWorkspace.shared.frontmostApplication
        let app = runningApplication.flatMap(Self.applicationIdentity)
        let state: AnalysisObservationState
        if isSleeping { state = .sleeping }
        else if isLocked { state = .locked }
        else if !isSessionActive || !Self.sessionIsOnConsole() { state = .unavailable }
        else if let app, excludedBundleIDs.contains(app.bundleIdentifier) { state = .excluded }
        else if app == nil { state = .unavailable }
        else {
            // Only the accumulated seconds are requested. No input event tap,
            // keycode, character, event timestamp, or pointer path is read.
            let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState,
                                                              eventType: CGEventType(rawValue: UInt32.max)!)
            state = idle.isFinite && idle >= 300 ? .idle : .foreground
        }
        let observedApplication = state == .foreground || state == .idle ? app : nil
        let missedActivation = detectMissedActivation && timeline.application?.bundleIdentifier != observedApplication?.bundleIdentifier
            && (timeline.state == .foreground || timeline.state == .idle)
        let step = timeline.advance(application: observedApplication, state: state, at: date, uptime: clock,
                                    allowTransition: allowTransition,
                                    intervalStateOverride: missedActivation ? .unavailable : nil)
        if let interval = step.interval { onInterval?(interval.application, interval.state, interval.start, interval.end) }
        if let transition = step.transition { onTransition?(transition.from, transition.to, transition.at) }
        if step.continuityLost {
            clearWindowObserver()
            onWindowObservationReset?()
        }
        if let observedApplication, let runningApplication {
            updateWindowObserver(application: runningApplication, identity: observedApplication)
        } else {
            clearWindowObserver()
            onWindowObservationReset?()
            updateWindowAvailability(false)
        }
    }

    private static func applicationIdentity(_ app: NSRunningApplication) -> AnalysisApplication? {
        guard !app.isTerminated, app.activationPolicy == .regular,
              let bundleID = app.bundleIdentifier, !bundleID.isEmpty,
              bundleID != "com.apple.loginwindow" else { return nil }
        return AnalysisApplication(bundleIdentifier: bundleID, name: app.localizedName ?? bundleID)
    }

    private nonisolated static let clockOrigin = ContinuousClock.now

    private nonisolated static func continuousSeconds() -> TimeInterval {
        // ContinuousClock advances through system sleep. Uptime clocks which
        // stop during sleep would incorrectly turn a known sleep into a gap.
        let components = clockOrigin.duration(to: .now).components
        return Double(components.seconds) + Double(components.attoseconds) / 1_000_000_000_000_000_000
    }

    private static func sessionIsOnConsole() -> Bool {
        guard let session = CGSessionCopyCurrentDictionary() as? [String: Any],
              let onConsole = session[kCGSessionOnConsoleKey as String] as? Bool else { return false }
        return onConsole
    }

    private func updateWindowAvailability(_ available: Bool) {
        guard windowAvailable != available else { return }
        windowAvailable = available
        onWindowAvailabilityChange?(available)
    }

    private func updateWindowObserver(application: NSRunningApplication, identity: AnalysisApplication) {
        guard AXIsProcessTrusted() else {
            clearWindowObserver()
            onWindowObservationReset?()
            updateWindowAvailability(false)
            return
        }
        if observedProcessID != application.processIdentifier {
            clearWindowObserver()
            let element = AXUIElementCreateApplication(application.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.1)
            var created: AXObserver?
            let result = AXObserverCreate(application.processIdentifier, { _, _, _, context in
                guard let context else { return }
                MainActor.assumeIsolated {
                    Unmanaged<IntelligentAnalysisCollector>.fromOpaque(context).takeUnretainedValue().scheduleWindowRefresh()
                }
            }, &created)
            if result == .success, let observer = created {
                axObserver = observer
                let context = Unmanaged.passUnretained(self).toOpaque()
                for name in [kAXFocusedWindowChangedNotification, kAXMainWindowChangedNotification] {
                    AXObserverAddNotification(observer, element, name as CFString, context)
                }
                CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            axApplication = element
            observedProcessID = application.processIdentifier
        }
        refreshFocusedWindow(application: application, identity: identity)
    }

    private func scheduleWindowRefresh() {
        // Evaluate at receipt, before the 300ms coalescing delay: a layout may
        // have completed by the time its queued notifications are inspected.
        pendingWindowChangeSuppression = pendingWindowChangeSuppression || shouldObserveWindowChanges?() == false
        windowRefreshTask?.cancel()
        windowRefreshTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, isRunning,
                  let running = NSWorkspace.shared.frontmostApplication,
                  running.processIdentifier == observedProcessID,
                  let identity = Self.applicationIdentity(running),
                  !excludedBundleIDs.contains(identity.bundleIdentifier),
                  !isSleeping, !isLocked, isSessionActive else { return }
            let recordChange = !pendingWindowChangeSuppression
            pendingWindowChangeSuppression = false
            refreshFocusedWindow(application: running, identity: identity, recordChange: recordChange)
        }
    }

    private func refreshFocusedWindow(application: NSRunningApplication, identity: AnalysisApplication, recordChange: Bool = true) {
        guard AXIsProcessTrusted(), let axApplication,
              let value = AXAccess.value(axApplication, kAXFocusedWindowAttribute),
              CFGetTypeID(value) == AXUIElementGetTypeID() else {
            windowBaseline.reset()
            onWindowObservationReset?()
            updateWindowAvailability(false)
            return
        }
        let element = value as! AXUIElement
        AXUIElementSetMessagingTimeout(element, 0.1)
        guard AXAccess.value(element, kAXRoleAttribute) as? String == kAXWindowRole,
              AXAccess.value(element, kAXMinimizedAttribute) as? Bool != true,
              let frame = AXAccess.frame(element),
              let geometry = Self.normalizedGeometry(frame: frame) else {
            windowBaseline.reset()
            onWindowObservationReset?()
            updateWindowAvailability(false)
            return
        }
        if focusedWindow.map({ !CFEqual($0, element) }) ?? true {
            windowBaseline.reset()
            if let focusedWindow, let axObserver {
                for name in Self.windowNotifications { AXObserverRemoveNotification(axObserver, focusedWindow, name as CFString) }
            }
            focusedWindow = element
            if let axObserver {
                let context = Unmanaged.passUnretained(self).toOpaque()
                for name in Self.windowNotifications { AXObserverAddNotification(axObserver, element, name as CFString, context) }
            }
        }
        let launchDate = WindowCatalog.processLaunchDate(application)
        let index: Int
        if let existing = trackedWindows.firstIndex(where: {
            $0.processID == application.processIdentifier && $0.launchDate == launchDate && CFEqual($0.element, element)
        }) { index = existing }
        else {
            if trackedWindows.count >= 64 { trackedWindows.removeFirst() }
            trackedWindows.append(TrackedWindow(processID: application.processIdentifier, launchDate: launchDate,
                                                element: element, id: UUID()))
            index = trackedWindows.count - 1
        }
        let previous = trackedWindows[index]
        let changed = windowBaseline.observe(windowID: previous.id, frame: geometry.frame, displayID: geometry.displayID,
                                             recordChange: recordChange && !pendingWindowChangeSuppression
                                                && shouldObserveWindowChanges?() != false)
        updateWindowAvailability(true)
        if changed {
            // A first focus establishes the baseline. Repeated timer samples
            // do not pretend to be repeated moves or a preferred layout.
            onWindowObservation?(AnalysisObservedWindow(application: identity, sessionWindowID: previous.id,
                                                        normalizedFrame: geometry.frame, displayID: geometry.displayID,
                                                        isFocused: true, geometryChanged: true, observedAt: now()))
        }
    }

    private static let windowNotifications = [kAXMovedNotification, kAXResizedNotification, kAXUIElementDestroyedNotification]

    private func clearWindowObserver() {
        windowRefreshTask?.cancel()
        windowRefreshTask = nil
        if let axObserver {
            // Removal of the source stops callbacks before the unretained
            // context can outlive the collector's observer ownership.
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(axObserver), .commonModes)
        }
        axObserver = nil
        axApplication = nil
        observedProcessID = nil
        focusedWindow = nil
        windowBaseline.reset()
        pendingWindowChangeSuppression = false
    }

    /// AX uses global top-left coordinates while NSScreen uses bottom-left.
    /// Ignore windows extending outside the usable screen, rather than turning
    /// a clipped observation into an invented preferred layout.
    private static func normalizedGeometry(frame: CGRect) -> (frame: CGRect, displayID: UInt32)? {
        guard frame.minX.isFinite, frame.minY.isFinite, frame.width.isFinite, frame.height.isFinite,
              frame.width > 1, frame.height > 1,
              let primary = NSScreen.screens.first else { return nil }
        let screens = NSScreen.screens.compactMap { screen -> (CGRect, UInt32)? in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
            let visible = screen.visibleFrame
            return (CGRect(x: visible.minX, y: primary.frame.maxY - visible.maxY,
                           width: visible.width, height: visible.height), number.uint32Value)
        }
        guard let screen = screens.max(by: { frame.intersection($0.0).area < frame.intersection($1.0).area }),
              screen.0.insetBy(dx: -2, dy: -2).contains(frame), screen.0.width > 0, screen.0.height > 0 else { return nil }
        let clipped = frame.intersection(screen.0)
        guard !clipped.isNull, clipped.width > 1, clipped.height > 1 else { return nil }
        return (CGRect(x: (clipped.minX - screen.0.minX) / screen.0.width,
                       y: (clipped.minY - screen.0.minY) / screen.0.height,
                       width: clipped.width / screen.0.width, height: clipped.height / screen.0.height), screen.1)
    }
}

private extension CGRect {
    var area: CGFloat { isNull ? 0 : width * height }
}
