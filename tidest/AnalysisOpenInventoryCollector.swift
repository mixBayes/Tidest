import AppKit
import ApplicationServices
import CryptoKit

/// Observes all regular apps, including background, minimized and other-Space
/// windows. Unlike WindowCatalog, this never asks for titles or thumbnails.
@MainActor
final class AnalysisOpenInventoryCollector {
    var onSnapshot: ((AnalysisOpenSnapshot, Date?, Date) -> Void)?
    private var running = false
    private var excluded = Set<String>()
    private var observers: [pid_t: AXObserver] = [:]
    private var observedWindows: [pid_t: [AXUIElement]] = [:]
    private var processDates: [pid_t: Date?] = [:]
    private var task: Task<Void, Never>?
    private var refreshPending = false
    private var previous: (snapshot: AnalysisOpenSnapshot, date: Date, clock: ContinuousClock.Instant)?
    private var generation = UUID()
    private var fallbackWindows: [pid_t: [(AXUIElement, String)]] = [:]

    private nonisolated struct Application: @unchecked Sendable {
        let identity: AnalysisApplication
        let processID: pid_t
        let launchDate: Date?
        let element: AXUIElement
    }
    private nonisolated struct Windows: @unchecked Sendable {
        let app: Application
        let entries: [Window]?
    }
    private nonisolated struct Window: @unchecked Sendable {
        let element: AXUIElement
        let systemID: CGWindowID?
    }

    deinit {
        task?.cancel()
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    func configure(active: Bool, excluded: Set<String>) {
        if !active || self.excluded != excluded { stop() }
        self.excluded = excluded
        running = active
        if active { refresh() }
    }

    func stop() {
        running = false
        generation = UUID()
        task?.cancel()
        task = nil
        refreshPending = false
        previous = nil
        for observer in observers.values {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observers = [:]
        observedWindows = [:]
        processDates = [:]
        // Keep fallback identities across pause/resume; discard only confirmed
        // closed windows during scans. System IDs survive a Tidest restart.
    }

    func refresh() {
        guard running else { return }
        guard task == nil else { refreshPending = true; return }
        let apps = NSWorkspace.shared.runningApplications.compactMap { app -> Application? in
            guard app.activationPolicy == .regular, !app.isTerminated,
                  let bundleID = app.bundleIdentifier, !bundleID.isEmpty, bundleID != "com.apple.loginwindow",
                  !excluded.contains(bundleID) else { return nil }
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.1)
            return Application(identity: AnalysisApplication(bundleIdentifier: bundleID, name: app.localizedName ?? bundleID),
                processID: app.processIdentifier, launchDate: WindowCatalog.processLaunchDate(app), element: element)
        }
        // Install creation observers before scanning, so changes during a scan
        // trigger another scan instead of waiting for the 15-second checkpoint.
        reconcileObservers(apps)
        let epoch = generation
        task = Task { [weak self] in
            let worker = Task.detached(priority: .utility) {
                apps.map { app -> Windows in
                    guard !Task.isCancelled, AXIsProcessTrusted() else { return Windows(app: app, entries: nil) }
                    var value: CFTypeRef?
                    let result = AXUIElementCopyAttributeValue(app.element, kAXWindowsAttribute as CFString, &value)
                    if result == .noValue { return Windows(app: app, entries: []) }
                    guard result == .success, let elements = value as? [AXUIElement] else {
                        return Windows(app: app, entries: nil)
                    }
                    var windows: [Window] = []
                    for element in elements {
                        guard !Task.isCancelled else { return Windows(app: app, entries: nil) }
                        AXUIElementSetMessagingTimeout(element, 0.1)
                        guard let role = AXAccess.value(element, kAXRoleAttribute) as? String,
                              let subrole = AXAccess.value(element, kAXSubroleAttribute) as? String else {
                            return Windows(app: app, entries: nil)
                        }
                        if role == kAXWindowRole && subrole == kAXStandardWindowSubrole {
                            windows.append(Window(element: element, systemID: AXAccess.windowID(element)))
                        }
                    }
                    return Windows(app: app, entries: windows)
                }
            }
            let result = await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
            guard let self, !Task.isCancelled, running, generation == epoch else { return }
            consume(result)
            task = nil
            if refreshPending { refreshPending = false; refresh() }
        }
    }

    private func reconcileObservers(_ apps: [Application]) {
        let ids = Set(apps.map(\.processID))
        for id in Array(observers.keys) where !ids.contains(id) || apps.first(where: { $0.processID == id })?.launchDate != processDates[id] {
            if let observer = observers.removeValue(forKey: id) {
                CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
            }
            observedWindows[id] = nil
            processDates[id] = nil
            fallbackWindows[id] = nil
        }
        guard AXIsProcessTrusted() else { return }
        for app in apps where observers[app.processID] == nil {
            var observer: AXObserver?
            let result = AXObserverCreate(app.processID, { _, _, _, context in
                guard let context else { return }
                MainActor.assumeIsolated {
                    Unmanaged<AnalysisOpenInventoryCollector>.fromOpaque(context).takeUnretainedValue().refresh()
                }
            }, &observer)
            guard result == .success, let observer else { continue }
            observers[app.processID] = observer
            processDates[app.processID] = app.launchDate
            AXObserverAddNotification(observer, app.element, kAXWindowCreatedNotification as CFString,
                Unmanaged.passUnretained(self).toOpaque())
            CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
    }

    private func consume(_ results: [Windows]) {
        var windows: [String: Set<String>] = [:]
        var readAnyWindows = results.isEmpty && AXIsProcessTrusted()
        for result in results {
            let app = result.app
            guard let entries = result.entries else { continue }
            let elements = entries.map(\.element)
            readAnyWindows = true
            if let observer = observers[app.processID] {
                let oldWindows = observedWindows[app.processID] ?? []
                for old in oldWindows where !elements.contains(where: { CFEqual(old, $0) }) {
                    AXObserverRemoveNotification(observer, old, kAXUIElementDestroyedNotification as CFString)
                }
                for element in elements where !oldWindows.contains(where: { CFEqual(element, $0) }) {
                    AXObserverAddNotification(observer, element, kAXUIElementDestroyedNotification as CFString,
                        Unmanaged.passUnretained(self).toOpaque())
                }
                observedWindows[app.processID] = elements
            }
            var ids = Set<String>()
            for entry in entries {
                let element = entry.element
                let raw: String
                if let windowID = entry.systemID, let launchDate = app.launchDate {
                    raw = "\(app.processID)|\(launchDate.timeIntervalSince1970)|\(windowID)"
                } else {
                    // Some apps do not expose a system window number. AX
                    // identity still deduplicates their windows in this run.
                    if let prior = fallbackWindows[app.processID]?.first(where: { CFEqual($0.0, element) }) {
                        raw = prior.1
                    } else {
                        raw = UUID().uuidString
                        fallbackWindows[app.processID, default: []].append((element, raw))
                    }
                }
                ids.insert(SHA256.hash(data: Data(raw.utf8)).map { String(format: "%02x", $0) }.joined())
            }
            fallbackWindows[app.processID]?.removeAll { old in !elements.contains { CFEqual(old.0, $0) } }
            windows[app.identity.bundleIdentifier, default: []].formUnion(ids)
        }
        // Multiple processes of the same app still count as one application.
        let apps = Dictionary(results.map { ($0.app.identity.bundleIdentifier, $0.app.identity) }, uniquingKeysWith: { _, new in new })
        let snapshot = AnalysisOpenSnapshot(applications: apps.values.sorted { $0.bundleIdentifier < $1.bundleIdentifier },
            windows: readAnyWindows ? windows : nil)
        let date = Date()
        let clock = ContinuousClock.now
        if let previous {
            let elapsed = previous.clock.duration(to: clock).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            if seconds > 0, seconds <= 45, abs(date.timeIntervalSince(previous.date) - seconds) < 2 {
                onSnapshot?(previous.snapshot, previous.date, date)
            }
        }
        onSnapshot?(snapshot, nil, date)
        previous = (snapshot, date, clock)
    }
}
