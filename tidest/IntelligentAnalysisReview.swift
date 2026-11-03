import CryptoKit
import CoreGraphics
import Foundation

nonisolated enum AnalysisReviewSource: String, Codable, Sendable {
    case local, cloud
}

/// A review contains only facts computed locally. A model may select and order
/// their identifiers, but cannot replace the measurements or write new facts.
nonisolated struct AnalysisReviewObservation: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case applicationForeground, applicationSwitching, switchingPeriod, layoutOperations, stableLayout, repeatedLayout, unavailable
    }

    let id: String
    let kind: Kind
    var applications: [AnalysisApplication] = []
    var seconds: Double = 0
    var count: Int = 0
    var periodStart: Date? = nil
}

nonisolated struct AnalysisSuggestion: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case sideBySide, saveLayout }

    let id: String
    let kind: Kind
    let applications: [AnalysisApplication]
    let evidenceIDs: [String]
    var normalizedFrames: [CGRect] = []

    var titleKey: String { kind == .sideBySide ? "试试并排布局" : "保存常用布局" }
    var reasonKey: String {
        kind == .sideBySide
            ? "这些应用之间经常切换，可以试着并排放置。"
            : "这个布局多次出现，可以保存下来，方便下次使用。"
    }

    static func identifier(kind: Kind, signature: String) -> String {
        let digest = SHA256.hash(data: Data(signature.utf8)).map { String(format: "%02x", $0) }.joined()
        return "\(kind.rawValue):\(digest.prefix(24))"
    }
}

nonisolated struct AnalysisDailyReport: Identifiable, Codable, Equatable, Sendable {
    let dateKey: String
    let date: Date
    let generatedAt: Date
    let source: AnalysisReviewSource
    let observations: [AnalysisReviewObservation]
    var suggestions: [AnalysisSuggestion]
    var inputFingerprint: String? = nil
    var id: String { dateKey }
}

nonisolated enum AnalysisSuggestionFeedback: String, Codable, Sendable {
    case accepted, ignored, notApplicable

    var suppressionDays: Int {
        switch self {
        case .accepted: 14
        case .ignored: 7
        case .notApplicable: 90
        }
    }
}

extension AnalysisReviewObservation {
    @MainActor func text(using settings: AppSettings) -> String {
        let names = applications.map(\.name).joined(separator: ", ")
        switch kind {
        case .applicationForeground:
            if seconds < 60 { return settings.text("%@ 在前台不足 1 分钟。", names) }
            return settings.text("%@ 在前台约 %@ 分钟。", names, String(Int((seconds / 60).rounded())))
        case .applicationSwitching:
            return settings.text("%@ 之间切换了 %@ 次。", names, String(count))
        case .switchingPeriod:
            guard let periodStart else { return "" }
            let formatter = DateFormatter()
            formatter.locale = settings.locale
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return settings.text("%@ 起的 5 分钟内切换了 %@ 次应用。", formatter.string(from: periodStart), String(count))
        case .layoutOperations:
            return settings.text("Tidest 完成了 %@ 次窗口布局操作。", String(count))
        case .stableLayout:
            return settings.text("%@ 的这个布局出现了 %@ 次，累计约 %@ 分钟。", names, String(count),
                                 String(max(1, Int((seconds / 60).rounded()))))
        case .repeatedLayout:
            return settings.text("通过 Tidest 使用 %@ 的这个布局 %@ 次。", names, String(count))
        case .unavailable:
            return settings.text("约 %@ 分钟的统计不可用，回顾仅依据已记录的数据。", String(max(1, Int((seconds / 60).rounded()))))
        }
    }
}

@MainActor
enum AnalysisReviewBuilder {
    static func fingerprint(of summary: AnalysisDaySummary) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(summary) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func make(summary: AnalysisDaySummary, existingLayouts: [LayoutRegion] = [], now: Date = Date()) -> AnalysisDailyReport {
        var observations: [AnalysisReviewObservation] = []
        var suggestions: [AnalysisSuggestion] = []
        let usages = summary.applications.filter { $0.foregroundSeconds > 0 }
            .sorted { $0.foregroundSeconds > $1.foregroundSeconds }
        for usage in usages.prefix(3) {
            observations.append(AnalysisReviewObservation(id: "foreground:\(usage.id)", kind: .applicationForeground,
                applications: [usage.application], seconds: usage.foregroundSeconds))
        }

        var pairs: [String: (apps: [AnalysisApplication], count: Int, directions: Set<String>)] = [:]
        for transition in summary.transitions where transition.count > 0 && transition.from != transition.to {
            let apps = [transition.from, transition.to].sorted { $0.bundleIdentifier < $1.bundleIdentifier }
            let key = apps.map(\.bundleIdentifier).joined(separator: "\u{0}")
            var pair = pairs[key] ?? (apps, 0, [])
            pair.count += transition.count
            pair.directions.insert(transition.from.bundleIdentifier)
            pairs[key] = pair
        }
        for (key, pair) in pairs.sorted(by: { $0.value.count > $1.value.count }).prefix(2) {
            let evidenceID = "switching:\(AnalysisSuggestion.identifier(kind: .sideBySide, signature: key))"
            observations.append(AnalysisReviewObservation(id: evidenceID, kind: .applicationSwitching,
                applications: pair.apps, count: pair.count))
            // One launch or a few short visits do not establish a useful habit.
            let sufficientUse = pair.apps.allSatisfy { app in
                usages.first { $0.id == app.bundleIdentifier }.map { $0.foregroundSeconds >= 300 } ?? false
            }
            if pair.count >= 8, pair.directions.count == 2, sufficientUse {
                suggestions.append(AnalysisSuggestion(id: AnalysisSuggestion.identifier(kind: .sideBySide, signature: key),
                    kind: .sideBySide, applications: pair.apps, evidenceIDs: [evidenceID]))
            }
        }

        if let busiest = summary.buckets.max(by: { $0.transitionCount < $1.transitionCount }), busiest.transitionCount >= 4 {
            observations.append(AnalysisReviewObservation(id: "switching-period", kind: .switchingPeriod,
                count: busiest.transitionCount, periodStart: busiest.start))
        }
        let successfulLayouts = summary.layouts.filter {
            $0.source != "observed" && $0.status == "success" && $0.action != "undo" && $0.action != "restore"
        }.reduce(0) { $0 + $1.count }
        if successfulLayouts > 0 {
            observations.append(AnalysisReviewObservation(id: "layout-operations", kind: .layoutOperations,
                count: successfulLayouts))
        }

        // Actual repeated applications establish a layout preference without
        // claiming that these windows stayed visible together between actions.
        for layout in summary.layouts.sorted(by: { $0.count > $1.count }) {
            guard layout.action == "combination", layout.source == "tidest", layout.status == "success",
                  layout.count >= 3, (2...4).contains(layout.windows.count),
                  Set(layout.windows.map(\.displayGroup)).count == 1 else { continue }
            let frames = layout.layoutFrames.isEmpty
                ? layout.windows.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
                : layout.layoutFrames
            guard canOfferSaveLayout(frames, existingLayouts: existingLayouts) else { continue }
            var seen = Set<String>()
            let apps = layout.windows.map(\.application).filter { seen.insert($0.bundleIdentifier).inserted }
            let signature = layout.windows.map(\.signature).sorted().joined(separator: ";")
                + (layout.layoutFrames.isEmpty ? "" : ":" + IntelligentAnalysisLayout.signature(for: layout.layoutFrames))
            let candidateID = AnalysisSuggestion.identifier(kind: .saveLayout, signature: signature)
            let evidenceID = "repeated:\(candidateID)"
            observations.append(AnalysisReviewObservation(id: evidenceID, kind: .repeatedLayout,
                applications: apps, count: layout.count))
            suggestions.append(AnalysisSuggestion(id: candidateID, kind: .saveLayout, applications: apps,
                evidenceIDs: [evidenceID], normalizedFrames: frames))
            if suggestions.filter({ $0.kind == .saveLayout }).count >= 2 { break }
        }

        for pattern in summary.patterns.sorted(by: { $0.observedSeconds > $1.observedSeconds }).prefix(2) {
            guard pattern.occurrences >= 2, pattern.observedSeconds >= 600,
                  (2...4).contains(pattern.windows.count),
                  Set(pattern.windows.map(\.displayGroup)).count == 1 else { continue }
            let frames = pattern.windows.map { CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height) }
            // Only recommend layouts the existing editor can faithfully represent.
            guard canOfferSaveLayout(frames, existingLayouts: existingLayouts) else { continue }
            var seen = Set<String>()
            let apps = pattern.windows.map(\.application).filter { seen.insert($0.bundleIdentifier).inserted }
            let evidenceID = "layout:\(AnalysisSuggestion.identifier(kind: .saveLayout, signature: pattern.id))"
            observations.append(AnalysisReviewObservation(id: evidenceID, kind: .stableLayout,
                applications: apps, seconds: pattern.observedSeconds, count: pattern.occurrences))
            suggestions.append(AnalysisSuggestion(id: AnalysisSuggestion.identifier(kind: .saveLayout, signature: pattern.id),
                kind: .saveLayout, applications: apps, evidenceIDs: [evidenceID], normalizedFrames: frames))
        }
        let unavailable = summary.stateSeconds[AnalysisObservationState.unavailable.rawValue, default: 0]
        if unavailable >= 60 {
            observations.append(AnalysisReviewObservation(id: "unavailable", kind: .unavailable, seconds: unavailable))
        }
        return AnalysisDailyReport(dateKey: summary.dateKey, date: summary.date, generatedAt: now, source: .local,
                                   observations: observations, suggestions: suggestions, inputFingerprint: fingerprint(of: summary))
    }

    /// Saving rejects built-in and already saved geometry, so offering that
    /// action for either would leave the user with nothing useful to do.
    static func canOfferSaveLayout(_ frames: [CGRect], existingLayouts: [LayoutRegion]) -> Bool {
        guard let region = IntelligentAnalysisLayout.region(for: frames),
              !LayoutStartingPoint.allCases.contains(where: { $0.makeRegion().hasSameLayout(as: region) }),
              !existingLayouts.contains(where: { $0.hasSameLayout(as: region) }) else { return false }
        return true
    }
}
