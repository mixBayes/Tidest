import AppKit
import Foundation

// These values are the entire statistics boundary. Window titles, saved reopen
// targets and screenshots never enter this model. Opaque window hashes used
// for local counting are never included in model-service requests.
nonisolated struct AnalysisApplication: Codable, Equatable, Hashable, Sendable {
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

nonisolated enum AnalysisObservationState: String, Codable, CaseIterable, Sendable {
    case foreground, idle, locked, sleeping, unavailable, excluded
}

nonisolated struct AnalysisApplicationUsage: Codable, Equatable, Identifiable, Sendable {
    var application: AnalysisApplication
    var foregroundSeconds: TimeInterval = 0
    var idleSeconds: TimeInterval = 0
    var id: String { application.bundleIdentifier }
}

nonisolated struct AnalysisTransitionCount: Codable, Equatable, Identifiable, Sendable {
    let from: AnalysisApplication
    let to: AnalysisApplication
    var count: Int = 0
    var id: String { Self.identifier(from: from, to: to) }

    static func identifier(from: AnalysisApplication, to: AnalysisApplication) -> String {
        "\(from.bundleIdentifier.count):\(from.bundleIdentifier)\(to.bundleIdentifier)"
    }
}

nonisolated struct AnalysisWindowGeometry: Codable, Equatable, Sendable {
    let application: AnalysisApplication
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

nonisolated struct AnalysisLayoutOutcome: Equatable, Sendable {
    let action: String
    let source: String
    let status: String
    let successfulWindowCount: Int
    let failedWindowCount: Int
    var windows: [AnalysisWindowGeometry] = []
    // A failed or off-screen window still has an application identity even
    // when no usable geometry exists. Keep that safe identity for exclusion.
    var participants: [AnalysisApplication] = []
    // The user's original split proportions, before physical-pixel rounding.
    // Actual resulting geometry remains in windows.
    var layoutFrames: [CGRect] = []
}

nonisolated struct AnalysisLayoutCount: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let action: String
    let source: String
    let status: String
    var count: Int
    var successfulWindowCount: Int
    var failedWindowCount: Int
    let windows: [AnalysisWindowGeometry]
    var participants: [AnalysisApplication] = []
    var layoutFrames: [CGRect] = []
}

extension AnalysisLayoutCount {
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
        windows = try values.decode([AnalysisWindowGeometry].self, forKey: .windows)
        // Earlier local development archives only attributed usable geometry.
        // Retain that known identity without inventing failed participants.
        participants = try values.decodeIfPresent([AnalysisApplication].self, forKey: .participants)
            ?? windows.map(\.application)
        layoutFrames = try values.decodeIfPresent([CGRect].self, forKey: .layoutFrames) ?? []
    }
}

nonisolated struct AnalysisLayoutPattern: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let windows: [AnalysisWindowGeometry]
    var observedSeconds: TimeInterval
    var occurrences: Int
}

nonisolated struct AnalysisTimeBucket: Codable, Equatable, Identifiable, Sendable {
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

nonisolated struct AnalysisDaySummary: Codable, Equatable, Identifiable, Sendable {
    let dateKey: String
    let date: Date
    var applications: [AnalysisApplicationUsage] = []
    var transitions: [AnalysisTransitionCount] = []
    var layouts: [AnalysisLayoutCount] = []
    var patterns: [AnalysisLayoutPattern] = []
    var stateSeconds: [String: TimeInterval] = [:]
    var buckets: [AnalysisTimeBucket] = []
    // Optional so earlier archives keep “not collected” distinct from zero.
    var openStatistics: AnalysisOpenStatistics? = nil
    var openPeriods: [AnalysisOpenPeriod]? = nil
    var id: String { dateKey }
    var foregroundSeconds: TimeInterval { applications.reduce(0) { $0 + $1.foregroundSeconds } }
    var switchCount: Int { transitions.reduce(0) { $0 + $1.count } }
    var layoutCount: Int { layouts.filter { $0.source != "observed" }.reduce(0) { $0 + $1.count } }
    var observedWindowChangeCount: Int { layouts.filter { $0.action == "windowChange" }.reduce(0) { $0 + $1.count } }
    var observedSeconds: TimeInterval {
        stateSeconds[AnalysisObservationState.foreground.rawValue, default: 0]
            + stateSeconds[AnalysisObservationState.idle.rawValue, default: 0]
    }
    var isEmpty: Bool { stateSeconds.isEmpty && transitions.isEmpty && layouts.isEmpty && patterns.isEmpty && openStatistics == nil }
}
