import Combine
import Foundation

@MainActor
final class AnalysisReportCoordinator: ObservableObject {
    static let shared: AnalysisReportCoordinator = {
        let isolated = AnalysisReportCoordinator.isPreviewOrTest
        return AnalysisReportCoordinator(store: .shared, persistChanges: !isolated, networkAllowed: !isolated)
    }()

    @Published var cloudEnabled: Bool {
        didSet {
            guard oldValue != cloudEnabled else { return }
            cancelGeneration()
            if persistChanges { defaults.set(cloudEnabled, forKey: Self.preferencesPrefix + "cloudEnabled") }
        }
    }
    @Published private(set) var endpoint: String
    @Published private(set) var model: String
    @Published private(set) var hasAPIKey = false
    @Published private(set) var isGenerating = false
    @Published private(set) var messageKey: String?
    @Published private(set) var reports: [AnalysisDailyReport] = []
    var savedLayoutsProvider: (() -> [LayoutRegion])?

    private struct FeedbackRecord: Codable {
        let value: AnalysisSuggestionFeedback
        let date: Date
    }
    private struct Archive: Codable {
        let version: Int
        let reports: [AnalysisDailyReport]
        let feedback: [String: FeedbackRecord]
    }
    private let store: IntelligentAnalysisStore
    private let defaults: UserDefaults
    private let persistChanges: Bool
    private let networkAllowed: Bool
    private let calendar: Calendar
    private let now: () -> Date
    private let storageURL: URL
    private let credentials: AnalysisAPIKeyStorage
    private let client: AnalysisReportClient
    private var feedback: [String: FeedbackRecord] = [:]
    private var observers: Set<AnyCancellable> = []
    private var generation: Task<Void, Never>?
    private var generationID = UUID()
    private var attemptedAutomaticDates: Set<String> = []
    private var previousExcludedBundleIDs: Set<String>
    private var canWriteArchive = true
    private static let preferencesPrefix = "intelligentAnalysis.api."

    static var isPreviewOrTest: Bool {
        ProcessInfo.processInfo.arguments.contains { $0.hasPrefix("--ui-preview-") }
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
            || NSClassFromString("XCTestCase") != nil
    }

    init(store: IntelligentAnalysisStore, defaults: UserDefaults = .standard,
         persistChanges: Bool = true, networkAllowed: Bool = true,
         storageURL: URL? = nil, calendar: Calendar = .autoupdatingCurrent,
         credentials: AnalysisAPIKeyStorage? = nil, client: AnalysisReportClient = AnalysisReportClient(),
         now: @escaping () -> Date = Date.init) {
        self.store = store
        self.defaults = defaults
        self.persistChanges = persistChanges
        self.networkAllowed = networkAllowed
        self.calendar = calendar
        self.now = now
        self.storageURL = storageURL ?? IntelligentAnalysisStore.defaultStorageURL.deletingLastPathComponent()
            .appendingPathComponent("reviews-v1.json")
        self.credentials = credentials ?? (persistChanges && networkAllowed ? AnalysisKeychainStorage() : AnalysisMemoryKeyStorage())
        self.client = client
        previousExcludedBundleIDs = store.excludedBundleIDs
        cloudEnabled = persistChanges && defaults.bool(forKey: Self.preferencesPrefix + "cloudEnabled")
        endpoint = persistChanges ? defaults.string(forKey: Self.preferencesPrefix + "endpoint")
            ?? "https://api.openai.com/v1/chat/completions" : "https://api.openai.com/v1/chat/completions"
        model = persistChanges ? defaults.string(forKey: Self.preferencesPrefix + "model") ?? "" : ""
        do {
            hasAPIKey = try self.credentials.read(endpoint: endpoint)?.isEmpty == false
        } catch {
            // A locked/unavailable keychain is not evidence that no key exists.
            // Keep statistics usable and explain the unknown state in the panel.
            messageKey = AnalysisReportError.keychainUnavailable.messageKey
        }
        if persistChanges, FileManager.default.fileExists(atPath: self.storageURL.path) {
            do {
                let archive = try JSONDecoder().decode(Archive.self, from: Data(contentsOf: self.storageURL))
                guard archive.version == 1, Set(archive.reports.map(\.id)).count == archive.reports.count,
                      archive.reports.allSatisfy(Self.validReport) else { throw CocoaError(.coderReadCorrupt) }
                reports = archive.reports.sorted { $0.dateKey > $1.dateKey }
                feedback = archive.feedback
            } catch {
                canWriteArchive = false
                messageKey = "无法读取每日回顾，原数据已保留。"
            }
        }
        prune(at: now())
        removeExcludedReports()
        store.$privacyRevision.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            cancelGeneration()
            if previousExcludedBundleIDs != store.excludedBundleIDs {
                previousExcludedBundleIDs = store.excludedBundleIDs
                // Aggregated facts (for example a daily layout count) do not
                // retain per-app contributions. Invalidate the whole cached
                // review when its input population changes, then let the UI
                // render the store's already redacted local measurements.
                deleteReports()
            }
        }.store(in: &observers)
        store.$historyDeletionRevision.dropFirst().sink { [weak self] _ in self?.deleteReports() }.store(in: &observers)
    }

    var isConfigured: Bool {
        (try? AnalysisAPIConfiguration(endpoint: endpoint, model: model).validate()) != nil && hasAPIKey
    }

    /// A blank key preserves only the key already scoped to this exact address.
    func saveConfiguration(endpoint: String, model: String, apiKey: String) throws {
        let endpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let configuration = AnalysisAPIConfiguration(endpoint: endpoint, model: model)
        try configuration.validate()
        guard !key.contains("\r"), !key.contains("\n") else { throw AnalysisReportError.missingAPIKey }
        if !key.isEmpty { try credentials.write(key, endpoint: endpoint) }
        let availableKey = try credentials.read(endpoint: endpoint)
        cancelGeneration()
        self.endpoint = endpoint
        self.model = model
        hasAPIKey = availableKey?.isEmpty == false
        if persistChanges {
            defaults.set(endpoint, forKey: Self.preferencesPrefix + "endpoint")
            defaults.set(model, forKey: Self.preferencesPrefix + "model")
        }
        messageKey = "模型设置已保存。"
    }

    func removeAPIKey() {
        do {
            try credentials.remove(endpoint: endpoint)
            hasAPIKey = false
            cloudEnabled = false
            cancelGeneration()
            messageKey = "API 密钥已移除。"
        } catch {
            messageKey = AnalysisReportError.keychainUnavailable.messageKey
        }
    }

    func review(for date: Date) -> AnalysisDailyReport? {
        let summary = store.daySummary(for: date)
        guard let report = reports.first(where: { $0.dateKey == summary.dateKey }) else { return nil }
        // An unfinished day's selection must not hide measurements collected
        // later. Completed reviews survive the 30-day time-bucket pruning.
        if !isCompleted(report),
           report.inputFingerprint == nil || report.inputFingerprint != AnalysisReviewBuilder.fingerprint(of: summary) {
            return nil
        }
        return visibleReport(report)
    }

    func localReview(for date: Date) -> AnalysisDailyReport {
        visibleReport(AnalysisReviewBuilder.make(summary: store.daySummary(for: date),
            existingLayouts: savedLayoutsProvider?() ?? [], now: now()))
    }

    func isSuggestionVisible(_ suggestion: AnalysisSuggestion, at date: Date = Date()) -> Bool {
        if suggestion.kind == .saveLayout,
           !AnalysisReviewBuilder.canOfferSaveLayout(suggestion.normalizedFrames, existingLayouts: savedLayoutsProvider?() ?? []) {
            return false
        }
        guard let saved = feedback[suggestion.id],
              let end = calendar.date(byAdding: .day, value: saved.value.suppressionDays, to: saved.date) else { return true }
        return date >= end
    }

    func recordFeedback(_ value: AnalysisSuggestionFeedback, for suggestion: AnalysisSuggestion, at date: Date = Date()) {
        feedback[suggestion.id] = FeedbackRecord(value: value, date: date)
        // Feedback changes the candidate allowlist; discard any older in-flight selection.
        cancelGeneration()
        objectWillChange.send()
        saveArchive()
    }

    /// Called at launch/wake/checkpoints. Process at most the latest recorded,
    /// completed day per session, rather than creating a catch-up request storm.
    func checkForDailyReview(now date: Date = Date()) {
        store.pruneHistory()
        prune(at: date)
        guard cloudEnabled, store.enabled, !store.paused, networkAllowed, isConfigured, !isGenerating,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: date)),
              let summary = store.recentSummaries(endingAt: yesterday, limit: 1).first,
              summary.observedSeconds > 0, !reports.contains(where: { $0.dateKey == summary.dateKey && isCompleted($0) }),
              !attemptedAutomaticDates.contains(summary.dateKey) else { return }
        attemptedAutomaticDates.insert(summary.dateKey)
        beginGeneration(summary: summary)
    }

    func generate(for date: Date) {
        guard !isGenerating else { return }
        beginGeneration(summary: store.daySummary(for: date))
    }

    func cancelGeneration() {
        generationID = UUID()
        generation?.cancel()
        generation = nil
        isGenerating = false
    }

    func deleteReports() {
        cancelGeneration()
        reports = []
        feedback = [:]
        attemptedAutomaticDates = []
        guard persistChanges else { return }
        do {
            if FileManager.default.fileExists(atPath: storageURL.path) { try FileManager.default.removeItem(at: storageURL) }
            canWriteArchive = true
            messageKey = nil
        } catch {
            canWriteArchive = false
            messageKey = "每日回顾未能从磁盘删除，请重试。"
        }
    }

    private func beginGeneration(summary: AnalysisDaySummary) {
        guard networkAllowed else { messageKey = AnalysisReportError.networkDisabled.messageKey; return }
        guard cloudEnabled else { messageKey = "请先开启云端回顾。"; return }
        guard store.enabled, !store.paused else { messageKey = "请先开启并继续使用统计。"; return }
        let snapshot = visibleReport(AnalysisReviewBuilder.make(summary: summary,
            existingLayouts: savedLayoutsProvider?() ?? [], now: now()))
        guard !snapshot.observations.isEmpty, summary.observedSeconds > 0 else {
            messageKey = AnalysisReportError.noData.messageKey
            return
        }
        let configuration = AnalysisAPIConfiguration(endpoint: endpoint, model: model)
        let key: String
        do {
            try configuration.validate()
            guard let saved = try credentials.read(endpoint: endpoint), !saved.isEmpty else { throw AnalysisReportError.missingAPIKey }
            key = saved
        } catch {
            messageKey = (error as? AnalysisReportError ?? .requestFailed).messageKey
            return
        }
        cancelGeneration()
        let identifier = generationID
        let privacyRevision = store.privacyRevision
        isGenerating = true
        messageKey = nil
        let client = client
        generation = Task { [weak self] in
            do {
                let selection = try await client.generate(review: snapshot, configuration: configuration, key: key)
                try Task.checkCancellation()
                guard let self, generationID == identifier, store.privacyRevision == privacyRevision,
                      cloudEnabled, store.enabled, !store.paused else { return }
                let observations = selection.observationIDs.compactMap { id in snapshot.observations.first { $0.id == id } }
                let suggestions = selection.suggestionIDs.compactMap { id in snapshot.suggestions.first { $0.id == id } }
                // Use the input capture time: a pre-midnight request answered
                // after midnight still contains an unfinished day's data.
                let report = AnalysisDailyReport(dateKey: snapshot.dateKey, date: snapshot.date, generatedAt: snapshot.generatedAt,
                    source: .cloud, observations: observations, suggestions: suggestions, inputFingerprint: snapshot.inputFingerprint)
                reports.removeAll { $0.dateKey == report.dateKey }
                reports.append(report)
                reports.sort { $0.dateKey > $1.dateKey }
                isGenerating = false
                generation = nil
                saveArchive()
            } catch {
                guard let self, generationID == identifier else { return }
                isGenerating = false
                generation = nil
                if !(error is CancellationError) {
                    messageKey = (error as? AnalysisReportError ?? .requestFailed).messageKey
                }
            }
        }
    }

    private func visibleReport(_ report: AnalysisDailyReport) -> AnalysisDailyReport {
        var result = report
        result.suggestions.removeAll { !isSuggestionVisible($0, at: now()) }
        return result
    }

    private func isCompleted(_ report: AnalysisDailyReport) -> Bool {
        guard let end = calendar.dateInterval(of: .day, for: report.date)?.end else { return false }
        return report.generatedAt >= end
    }

    private func removeExcludedReports() {
        let excluded = store.excludedBundleIDs
        guard !excluded.isEmpty else { return }
        let previousCount = reports.count
        reports.removeAll { report in
            report.observations.contains { !$0.applications.allSatisfy { !excluded.contains($0.bundleIdentifier) } }
                || report.suggestions.contains { !$0.applications.allSatisfy { !excluded.contains($0.bundleIdentifier) } }
        }
        if previousCount != reports.count { saveArchive() }
    }

    private func prune(at date: Date) {
        guard let cutoff = calendar.date(byAdding: .day, value: -89, to: calendar.startOfDay(for: date)),
              let feedbackCutoff = calendar.date(byAdding: .day, value: -90, to: date) else { return }
        let oldReports = reports.count
        let oldFeedback = feedback.count
        reports.removeAll { $0.date < cutoff }
        feedback = feedback.filter { $0.value.date >= feedbackCutoff }
        if oldReports != reports.count || oldFeedback != feedback.count { saveArchive() }
    }

    private func saveArchive() {
        guard persistChanges, canWriteArchive else { return }
        do {
            let data = try JSONEncoder().encode(Archive(version: 1, reports: reports, feedback: feedback))
            try FileManager.default.createDirectory(at: storageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: storageURL, options: [.atomic])
        } catch {
            messageKey = AnalysisReportError.storageFailed.messageKey
        }
    }

    private static func validReport(_ report: AnalysisDailyReport) -> Bool {
        report.generatedAt.timeIntervalSince1970.isFinite && report.date.timeIntervalSince1970.isFinite
            && !report.dateKey.isEmpty && report.observations.count <= 20 && report.suggestions.count <= 10
            && Set(report.observations.map(\.id)).count == report.observations.count
            && Set(report.suggestions.map(\.id)).count == report.suggestions.count
            && report.observations.allSatisfy { $0.seconds.isFinite && $0.seconds >= 0 && $0.count >= 0 }
            && report.suggestions.allSatisfy { Set($0.evidenceIDs).isSubset(of: Set(report.observations.map(\.id))) }
    }
}
