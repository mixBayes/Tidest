import AppKit
import Foundation

// These values are the entire statistics boundary. Window titles, saved reopen
// targets and screenshots never enter this model. Opaque window hashes
// are used only for local counting.
nonisolated struct UsageApplication: Codable, Equatable, Hashable, Sendable {
    let bundleIdentifier: String
    let name: String

    var isValid: Bool { !bundleIdentifier.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    @MainActor var displayName: String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return name }
        let fileName = FileManager.default.displayName(atPath: url.path)
        let fullName = fileName.hasSuffix(".app") ? String(fileName.dropLast(4)) : fileName
        // Some apps publish an abbreviated name (Code) while their installed
        // app has the familiar full name (Visual Studio Code). Keep localized
        // names when the filename is a different name rather than an expansion.
        return fullName.count > name.count && fullName.localizedCaseInsensitiveContains(name) ? fullName : name
    }
}

nonisolated enum UsageObservationState: String, Codable, CaseIterable, Sendable {
    case foreground, idle, locked, sleeping, unavailable, excluded
}

nonisolated struct UsageApplicationUsage: Codable, Equatable, Identifiable, Sendable {
    var application: UsageApplication
    var foregroundSeconds: TimeInterval = 0
    var idleSeconds: TimeInterval = 0
    var id: String { application.bundleIdentifier }
}

nonisolated struct UsageTransitionCount: Codable, Equatable, Identifiable, Sendable {
    let from: UsageApplication
    let to: UsageApplication
    var count: Int = 0
    var id: String { Self.identifier(from: from, to: to) }

    static func identifier(from: UsageApplication, to: UsageApplication) -> String {
        "\(from.bundleIdentifier.count):\(from.bundleIdentifier)\(to.bundleIdentifier)"
    }
}

nonisolated struct UsageWindowGeometry: Codable, Equatable, Sendable {
    let application: UsageApplication
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    let displayGroup: Int
    let isFocused: Bool

    var isValid: Bool {
        application.isValid && [x, y, width, height].allSatisfy(\.isFinite)
            && x >= 0 && y >= 0 && width > 0 && height > 0
            && width <= 1 && height <= 1 && x + width <= 1 && y + height <= 1
            && displayGroup >= 0
    }

    // A rounded, title-free signature groups observed proportions rather than
    // pretending that an application window is the same document tomorrow.
    var signature: String {
        [application.bundleIdentifier, String(displayGroup),
         String(Int((x * 100).rounded())), String(Int((y * 100).rounded())),
         String(Int((width * 100).rounded())), String(Int((height * 100).rounded()))].joined(separator: "|")
    }
}

nonisolated struct UsageLayoutMeasurement: Equatable, Sendable {
    let action: String
    let source: String
    let status: String
    let successfulWindowCount: Int
    let failedWindowCount: Int
    var windows: [UsageWindowGeometry] = []
    // A failed or off-screen window still has an application identity even
    // when no usable geometry exists. Keep that safe identity for exclusion.
    var participants: [UsageApplication] = []
    // The user's original split proportions, before physical-pixel rounding.
    // Actual resulting geometry remains in windows.
    var layoutFrames: [CGRect] = []
}

nonisolated struct UsageLayoutCount: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let action: String
    let source: String
    let status: String
    var count: Int
    var successfulWindowCount: Int
    var failedWindowCount: Int
    let windows: [UsageWindowGeometry]
    var participants: [UsageApplication] = []
    var layoutFrames: [CGRect] = []
}

extension UsageLayoutCount {
    private nonisolated enum CodingKeys: String, CodingKey {
        case id, action, source, status, count, successfulWindowCount, failedWindowCount, windows, participants, layoutFrames
    }

    nonisolated init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        action = try values.decode(String.self, forKey: .action)
        source = try values.decode(String.self, forKey: .source)
        status = try values.decode(String.self, forKey: .status)
        count = try values.decode(Int.self, forKey: .count)
        successfulWindowCount = try values.decode(Int.self, forKey: .successfulWindowCount)
        failedWindowCount = try values.decode(Int.self, forKey: .failedWindowCount)
        windows = try values.decode([UsageWindowGeometry].self, forKey: .windows)
        // Earlier local development archives only attributed usable geometry.
        // Retain that known identity without inventing failed participants.
        participants = try values.decodeIfPresent([UsageApplication].self, forKey: .participants)
            ?? windows.map(\.application)
        layoutFrames = try values.decodeIfPresent([CGRect].self, forKey: .layoutFrames) ?? []
    }
}

nonisolated struct UsageLayoutPattern: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let windows: [UsageWindowGeometry]
    var observedSeconds: TimeInterval
    var occurrences: Int
}

nonisolated struct UsageTimeBucket: Codable, Equatable, Identifiable, Sendable {
    let start: Date
    var applicationSeconds: [String: TimeInterval] = [:]
    var applicationIdleSeconds: [String: TimeInterval] = [:]
    var stateSeconds: [String: TimeInterval] = [:]
    var transitionPairCounts: [String: Int] = [:]
    var layoutOutcomeCounts: [String: Int] = [:]
    var observedWindowChangeCounts: [String: Int] = [:]
    var transitionCount: Int { transitionPairCounts.values.reduce(0, +) }
    var layoutCount: Int { layoutOutcomeCounts.values.reduce(0, +) }
    var windowChangeCount: Int { observedWindowChangeCounts.values.reduce(0, +) }
    var id: Date { start }
}

nonisolated struct UsageDaySummary: Codable, Equatable, Identifiable, Sendable {
    let dateKey: String
    let date: Date
    var applications: [UsageApplicationUsage] = []
    var transitions: [UsageTransitionCount] = []
    var layouts: [UsageLayoutCount] = []
    // Kept for reading and redacting existing archives; no new patterns are collected.
    var patterns: [UsageLayoutPattern] = []
    var stateSeconds: [String: TimeInterval] = [:]
    var buckets: [UsageTimeBucket] = []
    // Optional so earlier archives keep “not collected” distinct from zero.
    var openStatistics: UsageOpenStatistics? = nil
    var openPeriods: [UsageOpenPeriod]? = nil
    var id: String { dateKey }
    var foregroundSeconds: TimeInterval { applications.reduce(0) { $0 + $1.foregroundSeconds } }
    var switchCount: Int { transitions.reduce(0) { $0 + $1.count } }
    var layoutCount: Int { layouts.filter { $0.source != "observed" }.reduce(0) { $0 + $1.count } }
    var observedWindowChangeCount: Int { layouts.filter { $0.action == "windowChange" }.reduce(0) { $0 + $1.count } }
    var observedSeconds: TimeInterval {
        stateSeconds[UsageObservationState.foreground.rawValue, default: 0]
            + stateSeconds[UsageObservationState.idle.rawValue, default: 0]
    }
    var isEmpty: Bool { stateSeconds.isEmpty && transitions.isEmpty && layouts.isEmpty && patterns.isEmpty && openStatistics == nil }

    var switchingPairs: [UsageSwitchingPair] {
        var pairs: [String: UsageSwitchingPair] = [:]
        for transition in transitions where transition.count > 0 && transition.from != transition.to {
            let apps = [transition.from, transition.to].sorted { $0.bundleIdentifier < $1.bundleIdentifier }
            let id = UsageTransitionCount.identifier(from: apps[0], to: apps[1])
            var pair = pairs[id] ?? UsageSwitchingPair(id: id, applications: apps, count: 0)
            pair.count += transition.count
            pairs[id] = pair
        }
        return pairs.values.sorted { $0.count == $1.count ? $0.id < $1.id : $0.count > $1.count }
    }
}

nonisolated struct UsageSwitchingPair: Identifiable {
    let id: String
    let applications: [UsageApplication]
    var count: Int
}
