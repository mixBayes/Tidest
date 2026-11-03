import Foundation

/// A title-free inventory at one observed instant. Nil windows means the
/// inventory could not be read, rather than that every app has zero windows.
/// Missing app keys are unreadable apps, never an invented zero-window sample.
nonisolated struct AnalysisOpenSnapshot: Equatable, Sendable {
    var applications: [AnalysisApplication]
    var windows: [String: Set<String>]?
}

nonisolated struct AnalysisOpenConcurrency: Codable, Equatable, Sendable {
    var applications: Set<String>
    var windows: [String: Int]?

    // Retaining only component-wise maximal samples preserves exact peaks
    // even after the user excludes any subset of applications.
    func dominates(_ other: Self) -> Bool {
        guard applications.isSuperset(of: other.applications) else { return false }
        switch (windows, other.windows) {
        case (_, nil): return true
        case (nil, .some): return false
        case let (.some(lhs), .some(rhs)):
            return Set(lhs.keys).isSuperset(of: rhs.keys) && rhs.allSatisfy { lhs[$0.key, default: 0] >= $0.value }
        }
    }
}

nonisolated struct AnalysisOpenStatistics: Codable, Equatable, Sendable {
    var applications: [AnalysisApplication] = []
    var windows: [String: Set<String>]? = nil
    var concurrency: [AnalysisOpenConcurrency] = []

    var applicationCount: Int { applications.count }
    var windowCount: Int? { windows.map { $0.values.reduce(0) { $0 + $1.count } } }
    var peakApplicationCount: Int { concurrency.map { $0.applications.count }.max() ?? 0 }
    var peakWindowCount: Int? { concurrency.compactMap { $0.windows?.values.reduce(0, +) }.max() }
    var counts: AnalysisOpenCounts {
        AnalysisOpenCounts(applications: applicationCount, windows: windowCount,
            peakApplications: peakApplicationCount, peakWindows: peakWindowCount)
    }

    mutating func record(_ snapshot: AnalysisOpenSnapshot) {
        var byID = Dictionary(uniqueKeysWithValues: applications.map { ($0.bundleIdentifier, $0) })
        for app in snapshot.applications { byID[app.bundleIdentifier] = app }
        applications = byID.values.sorted { $0.bundleIdentifier < $1.bundleIdentifier }
        if let observed = snapshot.windows {
            if windows == nil { windows = [:] }
            for (app, ids) in observed { windows?[app, default: []].formUnion(ids) }
        }
        insertPeak(AnalysisOpenConcurrency(applications: Set(snapshot.applications.map(\.bundleIdentifier)),
            windows: snapshot.windows?.mapValues(\.count)))
    }

    private mutating func insertPeak(_ sample: AnalysisOpenConcurrency) {
        guard !concurrency.contains(where: { $0.dominates(sample) }) else { return }
        concurrency.removeAll { sample.dominates($0) }
        concurrency.append(sample)
        // Stable encoding avoids fingerprint changes for equivalent samples.
        concurrency.sort { $0.applications.sorted().joined(separator: "|") < $1.applications.sorted().joined(separator: "|") }
    }

    mutating func exclude(_ excluded: Set<String>) {
        applications.removeAll { excluded.contains($0.bundleIdentifier) }
        windows = windows.map { $0.filter { !excluded.contains($0.key) } }
        if windows?.isEmpty == true && !applications.isEmpty { windows = nil }
        let samples = concurrency
        concurrency = []
        for var sample in samples {
            sample.applications.subtract(excluded)
            sample.windows = sample.windows.map { $0.filter { !excluded.contains($0.key) } }
            if sample.windows?.isEmpty == true && !sample.applications.isEmpty { sample.windows = nil }
            insertPeak(sample)
        }
    }

    var isValid: Bool {
        let ids = Set(applications.map(\.bundleIdentifier))
        return applications.allSatisfy(\.isValid) && ids.count == applications.count
            && (windows?.allSatisfy { ids.contains($0.key) && $0.value.allSatisfy { !$0.isEmpty && $0.count <= 128 } } ?? true)
            && concurrency.allSatisfy { sample in
                sample.applications.isSubset(of: ids)
                    && (sample.windows?.allSatisfy {
                        sample.applications.contains($0.key) && $0.value >= 0
                            && $0.value <= (windows?[$0.key]?.count ?? 0)
                    } ?? true)
            }
    }
}

/// The only inventory data admitted to a model-service request: counts.
nonisolated struct AnalysisOpenCounts: Codable, Equatable, Sendable {
    let applications: Int
    let windows: Int?
    let peakApplications: Int
    let peakWindows: Int?
    var isValid: Bool {
        applications >= 0 && peakApplications >= 0 && peakApplications <= applications
            && (windows.map { $0 >= 0 } ?? true) && (peakWindows.map { $0 >= 0 && $0 <= (windows ?? 0) } ?? true)
    }
}

nonisolated struct AnalysisOpenPeriod: Codable, Equatable, Identifiable, Sendable {
    let start: Date
    var statistics = AnalysisOpenStatistics()
    var id: Date { start }

    static func start(containing date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .hour, for: date)!.start
            .addingTimeInterval(Double(calendar.component(.minute, from: date) / 30) * 1800)
    }
}

nonisolated struct AnalysisHalfHourSummary: Identifiable, Sendable {
    let start: Date
    var openStatistics: AnalysisOpenStatistics?
    var foregroundSeconds: TimeInterval = 0
    var observedSeconds: TimeInterval = 0
    var switchCount: Int = 0
    var id: Date { start }
}

extension AnalysisDaySummary {
    nonisolated func halfHourSummaries(calendar: Calendar = .current) -> [AnalysisHalfHourSummary] {
        var periods: [Date: AnalysisHalfHourSummary] = [:]
        for period in openPeriods ?? [] {
            periods[period.start] = AnalysisHalfHourSummary(start: period.start, openStatistics: period.statistics)
        }
        for bucket in buckets {
            let start = AnalysisOpenPeriod.start(containing: bucket.start, calendar: calendar)
            var period = periods[start] ?? AnalysisHalfHourSummary(start: start)
            period.foregroundSeconds += bucket.applicationSeconds.values.reduce(0, +)
            period.observedSeconds += bucket.stateSeconds["foreground", default: 0] + bucket.stateSeconds["idle", default: 0]
            period.switchCount += bucket.transitionCount
            periods[start] = period
        }
        return periods.values.sorted { $0.start < $1.start }
    }
}
