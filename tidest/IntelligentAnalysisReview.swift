import CryptoKit
import CoreGraphics
import Foundation

nonisolated enum AnalysisReviewSource: String, Codable, Sendable {
    case local, cloud
}

/// Measurements remain local facts; model-written interpretation cites them.
nonisolated struct AnalysisReviewObservation: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case applicationForeground, applicationSwitching, switchingPeriod, layoutOperations, stableLayout, repeatedLayout, unavailable
        case dayOverview, dominantApplication, distributedUse, recurringCombination
        case openInventory
    }

    let id: String
    let kind: Kind
    var applications: [AnalysisApplication] = []
    var seconds: Double = 0
    var count: Int = 0
    var periodStart: Date? = nil
    var periodSeconds: Double? = nil
    var openCounts: AnalysisOpenCounts? = nil
}

nonisolated struct AnalysisReviewParagraph: Codable, Equatable, Sendable {
    let text: String
    let evidenceIDs: [String]
}

nonisolated struct AnalysisSuggestion: Identifiable, Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case sideBySide, saveLayout }

    let id: String
    let kind: Kind
    let applications: [AnalysisApplication]
    let evidenceIDs: [String]
    var normalizedFrames: [CGRect] = []

    var titleKey: String { kind == .sideBySide ? "试试并排摆放" : "保存这个布局" }
    var reasonKey: String {
        kind == .sideBySide
            ? "你经常在这两个应用之间切换，可以试试把窗口并排摆放。"
            : "这套窗口排列多次出现，可以保存，方便下次使用。"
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
    var observations: [AnalysisReviewObservation]
    var suggestions: [AnalysisSuggestion]
    var inputFingerprint: String? = nil
    var usageAnalysis: [AnalysisReviewParagraph]? = nil
    var languageCode: String? = nil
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
        let names = AnalysisDisplayFormatting.list(applications.map(\.displayName), locale: settings.locale)
        switch kind {
        case .applicationForeground:
            return settings.text("在 %@ 停留了 %@。", names,
                AnalysisDisplayFormatting.duration(seconds, locale: settings.locale))
        case .applicationSwitching:
            return settings.text("反复在 %@ 之间切换，共 %@ 次。", names, String(count))
        case .switchingPeriod:
            guard let periodStart else { return "" }
            let formatter = DateFormatter()
            formatter.locale = settings.locale
            formatter.timeStyle = .short
            formatter.dateStyle = .none
            return settings.text("切换最集中的一段是 %@–%@，共 %@ 次。", formatter.string(from: periodStart),
                formatter.string(from: periodStart.addingTimeInterval(periodSeconds ?? 300)), String(count))
        case .layoutOperations:
            return settings.text("Tidest 完成了 %@ 次窗口调整。", String(count))
        case .stableLayout:
            return settings.text("%@ 曾按同一种方式排列 %@ 次，累计约 %@ 分钟。", names, String(count),
                                 String(max(1, Int((seconds / 60).rounded()))))
        case .repeatedLayout:
            return settings.text("你通过 Tidest 为 %@ 使用了同一套窗口排列，共 %@ 次。", names, String(count))
        case .unavailable:
            return ""
        case .dayOverview:
            return settings.text("已记录 %@，共切换应用 %@ 次。",
                AnalysisDisplayFormatting.duration(seconds, locale: settings.locale), String(count))
        case .dominantApplication:
            return settings.text("停留时间主要集中在 %@，约占已记录时间的 %@%%。", names, String(count))
        case .distributedUse:
            return settings.text("停留时间分散在多个应用之间。")
        case .recurringCombination:
            return settings.text("最近 7 天有 %@ 天反复搭配使用 %@。", String(count), names)
        case .openInventory:
            guard let openCounts else { return "" }
            if let windows = openCounts.windows {
                return settings.text("打开过 %@ 个应用、%@ 个窗口。", String(openCounts.applications), String(windows))
            }
            return settings.text("打开过 %@ 个应用。", String(openCounts.applications))
        }
    }
}

extension AnalysisDailyReport {
    @MainActor func overviewText(using settings: AppSettings) -> String {
        var parts: [String] = []
        if let total = observations.first(where: { $0.kind == .dayOverview }) { parts.append(total.text(using: settings)) }
        if let inventory = observations.first(where: { $0.kind == .openInventory && $0.periodStart == nil }) {
            parts.append(inventory.text(using: settings))
        }
        let apps = observations.filter { $0.kind == .applicationForeground && $0.seconds >= 10 }.prefix(3)
        if !apps.isEmpty {
            let names = apps.compactMap { fact -> String? in
                guard let app = fact.applications.first else { return nil }
                return settings.text("%@（%@）", app.displayName,
                    AnalysisDisplayFormatting.duration(fact.seconds, locale: settings.locale))
            }
            parts.append(settings.text("主要停留在 %@。", AnalysisDisplayFormatting.list(names, locale: settings.locale)))
        }
        if let recurring = observations.first(where: { $0.kind == .recurringCombination }) {
            parts.append(recurring.text(using: settings))
        } else if let pair = observations.first(where: { $0.kind == .applicationSwitching && $0.count >= 8 }) {
            parts.append(pair.text(using: settings))
        }
        if parts.isEmpty, let layouts = observations.first(where: { $0.kind == .layoutOperations }) {
            parts.append(layouts.text(using: settings))
        }
        return parts.joined(separator: " ")
    }

    @MainActor func analysisTexts(using settings: AppSettings) -> [String] {
        if let usageAnalysis, languageCode == settings.language.rawValue { return usageAnalysis.map(\.text) }
        let kinds: [AnalysisReviewObservation.Kind] = [.dominantApplication, .distributedUse, .switchingPeriod]
        let state = kinds.compactMap { kind in observations.first { $0.kind == kind }?.text(using: settings) }
        if !state.isEmpty { return state }
        return observations.first { $0.kind == .repeatedLayout || $0.kind == .stableLayout }.map { [$0.text(using: settings)] } ?? []
    }
}

@MainActor
enum AnalysisReviewBuilder {
    static func fingerprint(of summary: AnalysisDaySummary, recentSummaries: [AnalysisDaySummary] = []) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode([summary] + recentSummaries.filter { $0.date < summary.date }.sorted { $0.date < $1.date }) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func make(summary: AnalysisDaySummary, existingLayouts: [LayoutRegion] = [],
                     recentSummaries: [AnalysisDaySummary] = [], now: Date = Date(), calendar: Calendar = .current) -> AnalysisDailyReport {
        var observations: [AnalysisReviewObservation] = []
        var suggestions: [AnalysisSuggestion] = []
        if let statistics = summary.openStatistics {
            observations.append(AnalysisReviewObservation(id: "open-inventory", kind: .openInventory, openCounts: statistics.counts))
        }
        let halfHours = summary.halfHourSummaries(calendar: calendar)
        for period in halfHours {
            guard let statistics = period.openStatistics else { continue }
            observations.append(AnalysisReviewObservation(id: "open-period:\(Int(period.start.timeIntervalSince1970))", kind: .openInventory,
                seconds: period.foregroundSeconds, count: period.switchCount,
                periodStart: period.start, periodSeconds: 1800, openCounts: statistics.counts))
        }
        let usages = summary.applications.filter { $0.foregroundSeconds >= 10 }
            .sorted { $0.foregroundSeconds > $1.foregroundSeconds }
        for usage in usages.prefix(3) {
            observations.append(AnalysisReviewObservation(id: "foreground:\(usage.id)", kind: .applicationForeground,
                applications: [usage.application], seconds: usage.foregroundSeconds))
        }

        if summary.foregroundSeconds >= 10 {
            observations.append(AnalysisReviewObservation(id: "day-overview", kind: .dayOverview,
                seconds: summary.foregroundSeconds, count: summary.switchCount))
            if let main = usages.first, main.foregroundSeconds / summary.foregroundSeconds >= 0.6 {
                observations.append(AnalysisReviewObservation(id: "dominant-application", kind: .dominantApplication,
                    applications: [main.application], seconds: main.foregroundSeconds,
                    count: Int((100 * main.foregroundSeconds / summary.foregroundSeconds).rounded())))
            } else if usages.count > 1 {
                observations.append(AnalysisReviewObservation(id: "distributed-use", kind: .distributedUse))
            }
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
            var evidenceIDs = [evidenceID]
            if pair.count >= 8, pair.directions.count == 2, sufficientUse {
                let cutoff = calendar.date(byAdding: .day, value: -6, to: summary.date) ?? summary.date
                let previousDays = recentSummaries.filter { $0.date >= cutoff && $0.date < summary.date }
                let recurringDays = Set(previousDays.filter { day in
                    let ids = Set(pair.apps.map(\.bundleIdentifier))
                    let transitions = day.transitions.filter {
                        $0.from != $0.to && ids.contains($0.from.bundleIdentifier) && ids.contains($0.to.bundleIdentifier)
                    }
                    return transitions.reduce(0) { $0 + $1.count } >= 8
                        && Set(transitions.filter { $0.count > 0 }.map { $0.from.bundleIdentifier }).count == 2
                        && pair.apps.allSatisfy { app in day.applications.contains { $0.id == app.bundleIdentifier && $0.foregroundSeconds >= 300 } }
                }.map(\.dateKey)).count + 1
                if recurringDays >= 3 {
                    let recurringID = "recurring:\(evidenceID)"
                    observations.append(AnalysisReviewObservation(id: recurringID, kind: .recurringCombination,
                        applications: pair.apps, count: recurringDays))
                    evidenceIDs.append(recurringID)
                }
                suggestions.append(AnalysisSuggestion(id: AnalysisSuggestion.identifier(kind: .sideBySide, signature: key),
                    kind: .sideBySide, applications: pair.apps, evidenceIDs: evidenceIDs))
            }
        }

        if let busiest = halfHours.max(by: { $0.switchCount < $1.switchCount }), busiest.switchCount >= 4 {
            observations.append(AnalysisReviewObservation(id: "switching-period", kind: .switchingPeriod,
                count: busiest.switchCount, periodStart: busiest.start, periodSeconds: 1800))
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
        observations = observations.map { fact in
            var resolved = fact
            resolved.applications = fact.applications.map { AnalysisApplication(bundleIdentifier: $0.bundleIdentifier, name: $0.displayName) }
            return resolved
        }
        return AnalysisDailyReport(dateKey: summary.dateKey, date: summary.date, generatedAt: now, source: .local,
                                   observations: observations, suggestions: suggestions,
                                   inputFingerprint: fingerprint(of: summary, recentSummaries: recentSummaries))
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
