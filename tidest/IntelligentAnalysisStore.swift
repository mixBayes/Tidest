import Combine
import Foundation

@MainActor
final class IntelligentAnalysisStore: ObservableObject {
    static let shared: IntelligentAnalysisStore = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(where: { $0.hasPrefix("--ui-preview-") })
            || NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil {
            return IntelligentAnalysisStore(persistChanges: false)
        }
        #endif
        return IntelligentAnalysisStore()
    }()

    @Published var enabled: Bool {
        didSet { if enabled != oldValue { settingsChanged() } }
    }
    @Published var paused: Bool {
        didSet { if paused != oldValue { settingsChanged() } }
    }
    @Published var excludedBundleIDs: Set<String> {
        didSet {
            guard excludedBundleIDs != oldValue else { return }
            removeExcludedApplications()
            settingsChanged()
            historyChanged()
        }
    }
    @Published private(set) var revision: UInt64 = 0
    @Published private(set) var privacyRevision: UInt64 = 0
    @Published private(set) var historyDeletionRevision: UInt64 = 0
    @Published private(set) var storageError: String?
    // Availability is live UI state, not a claim that a missing observation was
    // a day with no window changes. Application statistics remain independent.
    @Published var windowStatisticsAvailable = false
    var isCollecting: Bool { enabled && !paused }

    private let defaults: UserDefaults
    private let persistChanges: Bool
    private let storageURL: URL
    private let calendar: Calendar
    private let now: () -> Date
    private var days: [String: AnalysisDaySummary] = [:]
    private var canWriteHistory = true
    private var saveTask: Task<Void, Never>?
    private var observedLayout: (signature: String, windows: [AnalysisWindowGeometry], start: Date, last: Date, committed: Bool)?
    private static let preferencesKey = "intelligentAnalysis.preferences.v1"

    private struct Archive: Codable {
        let version: Int
        let days: [AnalysisDaySummary]
    }

    init(defaults: UserDefaults = .standard, persistChanges: Bool = true,
         storageURL: URL? = nil, calendar: Calendar = .autoupdatingCurrent,
         now: @escaping () -> Date = Date.init) {
        self.defaults = defaults
        self.persistChanges = persistChanges
        self.calendar = calendar
        self.now = now
        self.storageURL = storageURL ?? Self.defaultStorageURL
        let preferences = persistChanges ? defaults.dictionary(forKey: Self.preferencesKey) : nil
        enabled = preferences?["enabled"] as? Bool ?? false
        paused = preferences?["paused"] as? Bool ?? false
        excludedBundleIDs = Set(preferences?["excludedBundleIDs"] as? [String] ?? [])
        if persistChanges, FileManager.default.fileExists(atPath: self.storageURL.path) {
            do {
                let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: self.storageURL))
                guard archive.version == 1, Set(archive.days.map(\.dateKey)).count == archive.days.count,
                      archive.days.allSatisfy(Self.validSummary) else { throw CocoaError(.coderReadCorrupt) }
                days = Dictionary(uniqueKeysWithValues: archive.days.map { ($0.dateKey, $0) })
            } catch {
                // Preserve unreadable data rather than replacing it with an empty
                // archive. New statistics can still be shown in memory.
                canWriteHistory = false
                storageError = "暂时无法打开统计历史，请稍后重试。"
            }
        }
        let loadedDays = days
        prune(at: now())
        removeExcludedApplications()
        if days != loadedDays { saveHistory() }
    }

    static var defaultStorageURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("com.mixbayes.tidest/IntelligentAnalysis/history-v1.json")
    }

    func daySummary(for date: Date) -> AnalysisDaySummary {
        days[dayKey(date)] ?? AnalysisDaySummary(dateKey: dayKey(date), date: calendar.startOfDay(for: date))
    }

    func recentSummaries(endingAt date: Date = Date(), limit: Int = 7) -> [AnalysisDaySummary] {
        guard limit > 0 else { return [] }
        let end = dayKey(date)
        return days.values.filter { $0.dateKey <= end }.sorted { $0.dateKey > $1.dateKey }.prefix(limit).map { $0 }
    }

    func recordOpenSnapshot(_ snapshot: AnalysisOpenSnapshot, from start: Date? = nil, at date: Date = Date()) {
        guard isCollecting, date.timeIntervalSince1970.isFinite,
              snapshot.applications.allSatisfy(\.isValid),
              Set(snapshot.applications.map(\.bundleIdentifier)).count == snapshot.applications.count,
              snapshot.windows?.keys.allSatisfy({ id in snapshot.applications.contains { $0.bundleIdentifier == id } }) ?? true,
              snapshot.windows?.values.allSatisfy({ $0.allSatisfy { !$0.isEmpty && $0.count <= 128 } }) ?? true else { return }
        var included = AnalysisOpenSnapshot(applications: snapshot.applications.filter(isIncluded),
            windows: snapshot.windows.map { $0.filter { !excludedBundleIDs.contains($0.key) } })
        if included.windows?.isEmpty == true && !included.applications.isEmpty { included.windows = nil }
        func record(_ summary: inout AnalysisDaySummary, at instant: Date) {
            var total = summary.openStatistics ?? AnalysisOpenStatistics()
            total.record(included)
            summary.openStatistics = total
            let periodStart = AnalysisOpenPeriod.start(containing: instant, calendar: calendar)
            var periods = summary.openPeriods ?? []
            let index = periods.firstIndex { $0.start == periodStart } ?? periods.endIndex
            if index == periods.endIndex { periods.append(AnalysisOpenPeriod(start: periodStart)) }
            periods[index].statistics.record(included)
            summary.openPeriods = periods.sorted { $0.start < $1.start }
        }
        // A continuous observation can cross midnight or a half-hour boundary.
        // Never extend it across a pause, sleep or an unexplained sampling gap.
        if let start, start.timeIntervalSince1970.isFinite, date > start, date.timeIntervalSince(start) <= 45 {
            forEachSegment(from: start, to: date) { summary, bucket, _ in record(&summary, at: bucket.start) }
        } else {
            mutate(at: date) { summary, _ in record(&summary, at: date) }
        }
        historyChanged()
    }

    func recordForegroundInterval(application: AnalysisApplication?, state: AnalysisObservationState = .foreground,
                                  from start: Date, to end: Date) {
        guard isCollecting, start.timeIntervalSince1970.isFinite, end.timeIntervalSince1970.isFinite,
              end > start else { return }
        let includedApplication = application.flatMap { isIncluded($0) ? $0 : nil }
        let effectiveState: AnalysisObservationState
        if application.map({ excludedBundleIDs.contains($0.bundleIdentifier) }) == true {
            effectiveState = .excluded
        } else if (state == .foreground || state == .idle) && includedApplication == nil {
            effectiveState = .unavailable
        } else {
            effectiveState = state
        }
        forEachSegment(from: start, to: end) { summary, bucket, duration in
            summary.stateSeconds[effectiveState.rawValue, default: 0] += duration
            bucket.stateSeconds[effectiveState.rawValue, default: 0] += duration
            if let app = includedApplication, effectiveState == .foreground || effectiveState == .idle {
                let index = summary.applications.firstIndex { $0.id == app.bundleIdentifier }
                    ?? summary.applications.endIndex
                if index == summary.applications.endIndex { summary.applications.append(AnalysisApplicationUsage(application: app)) }
                summary.applications[index].application = app
                summary.applications[index].foregroundSeconds += duration
                if effectiveState == .idle {
                    summary.applications[index].idleSeconds += duration
                    bucket.applicationIdleSeconds[app.bundleIdentifier, default: 0] += duration
                }
                bucket.applicationSeconds[app.bundleIdentifier, default: 0] += duration
            }
        }
        historyChanged()
    }

    func recordTransition(from: AnalysisApplication, to: AnalysisApplication, at date: Date = Date()) {
        guard isCollecting, isIncluded(from), isIncluded(to), from.bundleIdentifier != to.bundleIdentifier,
              date.timeIntervalSince1970.isFinite else { return }
        mutate(at: date) { summary, bucket in
            let id = AnalysisTransitionCount.identifier(from: from, to: to)
            if let index = summary.transitions.firstIndex(where: { $0.id == id }) {
                summary.transitions[index].count += 1
            } else {
                summary.transitions.append(AnalysisTransitionCount(from: from, to: to, count: 1))
            }
            bucket.transitionPairCounts[id, default: 0] += 1
        }
        historyChanged()
    }

    func recordLayoutOutcome(_ outcome: AnalysisLayoutOutcome, at date: Date = Date()) {
        guard isCollecting, date.timeIntervalSince1970.isFinite,
              outcome.successfulWindowCount >= 0, outcome.failedWindowCount >= 0,
              !outcome.action.isEmpty, !outcome.status.isEmpty,
              outcome.participants.allSatisfy(isIncluded),
              outcome.layoutFrames.allSatisfy(IntelligentAnalysisLayout.valid),
              outcome.windows.allSatisfy({ isIncluded($0.application) && $0.isValid }) else { return }
        let windows = canonicalWindows(outcome.windows)
        var applicationsByID: [String: AnalysisApplication] = [:]
        for app in outcome.participants + windows.map(\.application) { applicationsByID[app.bundleIdentifier] = app }
        let participants = applicationsByID.values.sorted { $0.bundleIdentifier < $1.bundleIdentifier }
        let participantSignature = participants.map { "\($0.bundleIdentifier.utf8.count):\($0.bundleIdentifier)" }.joined(separator: ";")
        var signatureParts = [outcome.action, outcome.source, outcome.status, participantSignature,
                              windows.map(\.signature).joined(separator: ";")]
        if !outcome.layoutFrames.isEmpty { signatureParts.append(IntelligentAnalysisLayout.signature(for: outcome.layoutFrames)) }
        let id = signatureParts.joined(separator: ":")
        mutate(at: date) { summary, bucket in
            if let index = summary.layouts.firstIndex(where: { $0.id == id }) {
                summary.layouts[index].count += 1
                summary.layouts[index].successfulWindowCount += outcome.successfulWindowCount
                summary.layouts[index].failedWindowCount += outcome.failedWindowCount
            } else {
                summary.layouts.append(AnalysisLayoutCount(id: id, action: outcome.action, source: outcome.source,
                    status: outcome.status, count: 1, successfulWindowCount: outcome.successfulWindowCount,
                    failedWindowCount: outcome.failedWindowCount, windows: windows, participants: participants,
                    layoutFrames: outcome.layoutFrames))
            }
            if outcome.action == "windowChange" { bucket.observedWindowChangeCounts[id, default: 0] += 1 }
            else { bucket.layoutOutcomeCounts[id, default: 0] += 1 }
        }
        historyChanged()
    }

    func recordObservedWindowChange(for application: AnalysisApplication, at date: Date = Date()) {
        // Counting a change needs an application identity, not a layout that
        // fits one screen. Raw AX coordinates remain in the collector only.
        recordLayoutOutcome(AnalysisLayoutOutcome(action: "windowChange", source: "observed", status: "observed",
            successfulWindowCount: 0, failedWindowCount: 0, participants: [application]), at: date)
    }

    // Only a repeated, unchanged snapshot is evidence of a stable layout.
    // A gap exceeding 30 seconds starts a new observation; it does not fill in
    // sleep, pause or missing-data time using the last known window positions.
    func recordWindowObservation(windows: [AnalysisWindowGeometry], at date: Date = Date()) {
        guard isCollecting, date.timeIntervalSince1970.isFinite, windows.count >= 2,
              windows.allSatisfy({ $0.isValid && isIncluded($0.application) }) else {
            resetWindowObservation()
            return
        }
        let windows = canonicalWindows(windows)
        let signature = windows.map(\.signature).joined(separator: ";")
        guard let previous = observedLayout, previous.signature == signature,
              date > previous.last, date.timeIntervalSince(previous.last) <= 30 else {
            observedLayout = (signature, windows, date, date, false)
            return
        }
        let stableDuration = date.timeIntervalSince(previous.start)
        guard stableDuration >= 30 else {
            observedLayout = (signature, windows, previous.start, date, false)
            return
        }
        let from = previous.committed ? previous.last : previous.start
        var countedDayKeys = Set<String>()
        forEachSegment(from: from, to: date) { summary, _, duration in
            if let index = summary.patterns.firstIndex(where: { $0.id == signature }) {
                summary.patterns[index].observedSeconds += duration
                if !previous.committed && countedDayKeys.insert(summary.dateKey).inserted {
                    summary.patterns[index].occurrences += 1
                }
            } else {
                summary.patterns.append(AnalysisLayoutPattern(id: signature, windows: windows,
                    observedSeconds: duration, occurrences: 1))
                countedDayKeys.insert(summary.dateKey)
            }
        }
        observedLayout = (signature, windows, previous.start, date, true)
        historyChanged()
    }

    func resetWindowObservation() { observedLayout = nil }

    func pruneHistory() {
        let previous = days
        prune(at: now())
        if days != previous {
            revision &+= 1
            saveHistory()
        }
    }

    @discardableResult
    func deleteHistory() -> Bool {
        saveTask?.cancel()
        saveTask = nil
        days = [:]
        resetWindowObservation()
        privacyRevision &+= 1
        historyDeletionRevision &+= 1
        revision &+= 1
        guard persistChanges else { storageError = nil; return true }
        do {
            if FileManager.default.fileExists(atPath: storageURL.path) { try FileManager.default.removeItem(at: storageURL) }
            canWriteHistory = true
            storageError = nil
            return true
        } catch {
            canWriteHistory = false
            storageError = "分析历史未能删除，请重试。"
            return false
        }
    }

    func flush() {
        saveTask?.cancel()
        saveTask = nil
        saveHistory()
    }

    private func settingsChanged() {
        resetWindowObservation()
        privacyRevision &+= 1
        if persistChanges {
            defaults.set(["enabled": enabled, "paused": paused,
                          "excludedBundleIDs": excludedBundleIDs.sorted()], forKey: Self.preferencesKey)
        }
    }

    private func isIncluded(_ app: AnalysisApplication) -> Bool { app.isValid && !excludedBundleIDs.contains(app.bundleIdentifier) }

    private func canonicalWindows(_ windows: [AnalysisWindowGeometry]) -> [AnalysisWindowGeometry] {
        windows.sorted { $0.signature < $1.signature }
    }

    private func dayKey(_ date: Date) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
    }

    private func bucketStart(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / 300) * 300)
    }

    private func mutate(at date: Date, _ body: (inout AnalysisDaySummary, inout AnalysisTimeBucket) -> Void) {
        let key = dayKey(date)
        var summary = days[key] ?? AnalysisDaySummary(dateKey: key, date: calendar.startOfDay(for: date))
        let start = bucketStart(date)
        let index = summary.buckets.firstIndex { $0.start == start } ?? summary.buckets.endIndex
        var bucket = index < summary.buckets.count ? summary.buckets[index] : AnalysisTimeBucket(start: start)
        body(&summary, &bucket)
        if index == summary.buckets.count { summary.buckets.append(bucket) } else { summary.buckets[index] = bucket }
        days[key] = summary
    }

    private func forEachSegment(from start: Date, to end: Date,
                                _ body: (inout AnalysisDaySummary, inout AnalysisTimeBucket, TimeInterval) -> Void) {
        // Older inputs cannot recreate statistics beyond the retention window.
        let earliest = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: now())) ?? start
        var cursor = max(start, earliest)
        while cursor < end {
            let midnight = calendar.dateInterval(of: .day, for: cursor)!.end
            let nextBucket = bucketStart(cursor).addingTimeInterval(300)
            let boundary = min(end, midnight, nextBucket)
            let duration = boundary.timeIntervalSince(cursor)
            guard duration > 0 else { break }
            mutate(at: cursor) { summary, bucket in body(&summary, &bucket, duration) }
            cursor = boundary
        }
    }

    private func historyChanged() {
        prune(at: now())
        revision &+= 1
        guard persistChanges, canWriteHistory else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            self.saveTask = nil
            self.saveHistory()
        }
    }

    private func prune(at date: Date) {
        let dayCutoff = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: date))!
        let bucketCutoff = calendar.date(byAdding: .day, value: -29, to: calendar.startOfDay(for: date))!
        let key = dayKey(dayCutoff)
        days = days.filter { $0.key >= key }
        for id in Array(days.keys) {
            days[id]?.buckets.removeAll { $0.start < bucketCutoff }
            days[id]?.openPeriods?.removeAll { $0.start < bucketCutoff }
        }
    }

    private func removeExcludedApplications() {
        guard !excludedBundleIDs.isEmpty else { return }
        for key in Array(days.keys) {
            guard var summary = days[key] else { continue }
            let removedSeconds = summary.applications.filter { excludedBundleIDs.contains($0.id) }.reduce(0) { $0 + $1.foregroundSeconds }
            let removedIdle = summary.applications.filter { excludedBundleIDs.contains($0.id) }.reduce(0) { $0 + $1.idleSeconds }
            let removedTransitionIDs = Set(summary.transitions.filter { excludedBundleIDs.contains($0.from.bundleIdentifier) || excludedBundleIDs.contains($0.to.bundleIdentifier) }.map(\.id))
            let removedLayoutIDs = Set(summary.layouts.filter { layout in
                layout.participants.contains { excludedBundleIDs.contains($0.bundleIdentifier) }
                    || layout.windows.contains { excludedBundleIDs.contains($0.application.bundleIdentifier) }
            }.map(\.id))
            summary.applications.removeAll { excludedBundleIDs.contains($0.id) }
            summary.transitions.removeAll { excludedBundleIDs.contains($0.from.bundleIdentifier) || excludedBundleIDs.contains($0.to.bundleIdentifier) }
            summary.layouts.removeAll { removedLayoutIDs.contains($0.id) }
            summary.patterns.removeAll { $0.windows.contains { excludedBundleIDs.contains($0.application.bundleIdentifier) } }
            summary.openStatistics?.exclude(excludedBundleIDs)
            if let periods = summary.openPeriods {
                summary.openPeriods = periods.map { period in
                    var period = period
                    period.statistics.exclude(excludedBundleIDs)
                    return period
                }
            }
            summary.stateSeconds[AnalysisObservationState.foreground.rawValue] = max(0, summary.stateSeconds[AnalysisObservationState.foreground.rawValue, default: 0] - removedSeconds + removedIdle)
            summary.stateSeconds[AnalysisObservationState.idle.rawValue] = max(0, summary.stateSeconds[AnalysisObservationState.idle.rawValue, default: 0] - removedIdle)
            summary.stateSeconds[AnalysisObservationState.excluded.rawValue, default: 0] += removedSeconds
            // Keep per-application bucket totals so exclusion can remove exactly
            // that application's contribution without discarding other apps or
            // leaving its activity hidden inside an unattributed counter.
            for index in summary.buckets.indices {
                var bucket = summary.buckets[index]
                let seconds = bucket.applicationSeconds.filter { excludedBundleIDs.contains($0.key) }.values.reduce(0, +)
                let idle = bucket.applicationIdleSeconds.filter { excludedBundleIDs.contains($0.key) }.values.reduce(0, +)
                bucket.applicationSeconds = bucket.applicationSeconds.filter { !excludedBundleIDs.contains($0.key) }
                bucket.applicationIdleSeconds = bucket.applicationIdleSeconds.filter { !excludedBundleIDs.contains($0.key) }
                bucket.stateSeconds[AnalysisObservationState.foreground.rawValue] = max(0, bucket.stateSeconds[AnalysisObservationState.foreground.rawValue, default: 0] - seconds + idle)
                bucket.stateSeconds[AnalysisObservationState.idle.rawValue] = max(0, bucket.stateSeconds[AnalysisObservationState.idle.rawValue, default: 0] - idle)
                bucket.stateSeconds[AnalysisObservationState.excluded.rawValue, default: 0] += seconds
                bucket.transitionPairCounts = bucket.transitionPairCounts.filter { !removedTransitionIDs.contains($0.key) }
                bucket.layoutOutcomeCounts = bucket.layoutOutcomeCounts.filter { !removedLayoutIDs.contains($0.key) }
                bucket.observedWindowChangeCounts = bucket.observedWindowChangeCounts.filter { !removedLayoutIDs.contains($0.key) }
                summary.buckets[index] = bucket
            }
            days[key] = summary
        }
    }

    private func saveHistory() {
        guard persistChanges, canWriteHistory else { return }
        do {
            let data = try JSONEncoder().encode(Archive(version: 1, days: days.values.sorted { $0.dateKey < $1.dateKey }))
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: storageURL, options: .atomic)
            storageError = nil
        } catch {
            storageError = "本次统计暂未保存，当前仍可查看。"
        }
    }

    private static func validSummary(_ summary: AnalysisDaySummary) -> Bool {
        summary.date.timeIntervalSince1970.isFinite && summary.dateKey.count == 10
            && summary.applications.allSatisfy { $0.application.isValid && $0.foregroundSeconds.isFinite && $0.foregroundSeconds >= 0 && $0.idleSeconds.isFinite && $0.idleSeconds >= 0 && $0.idleSeconds <= $0.foregroundSeconds }
            && summary.stateSeconds.values.allSatisfy { $0.isFinite && $0 >= 0 }
            && summary.transitions.allSatisfy { $0.from.isValid && $0.to.isValid && $0.count >= 0 }
            && summary.layouts.allSatisfy { $0.count >= 0 && $0.successfulWindowCount >= 0 && $0.failedWindowCount >= 0
                && $0.windows.allSatisfy(\.isValid) && $0.participants.allSatisfy(\.isValid)
                && $0.layoutFrames.allSatisfy(IntelligentAnalysisLayout.valid) }
            && summary.patterns.allSatisfy { $0.observedSeconds.isFinite && $0.observedSeconds >= 0 && $0.occurrences >= 0 && $0.windows.allSatisfy(\.isValid) }
            && (summary.openStatistics?.isValid ?? true)
            && (summary.openPeriods?.allSatisfy { $0.start.timeIntervalSince1970.isFinite && $0.statistics.isValid } ?? true)
            && summary.buckets.allSatisfy { bucket in
                bucket.start.timeIntervalSince1970.isFinite
                    && bucket.applicationSeconds.values.allSatisfy { $0.isFinite && $0 >= 0 }
                    && bucket.applicationIdleSeconds.values.allSatisfy { $0.isFinite && $0 >= 0 }
                    && bucket.stateSeconds.values.allSatisfy { $0.isFinite && $0 >= 0 }
                    && bucket.transitionPairCounts.values.allSatisfy { $0 >= 0 }
                    && bucket.layoutOutcomeCounts.values.allSatisfy { $0 >= 0 }
                    && bucket.observedWindowChangeCounts.values.allSatisfy { $0 >= 0 }
            }
    }
}
