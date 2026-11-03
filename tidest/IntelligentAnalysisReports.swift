import Combine
import Foundation

@MainActor
final class AnalysisReportCoordinator: ObservableObject {
    static let shared: AnalysisReportCoordinator = {
        let isolated = AnalysisReportCoordinator.isPreviewOrTest
        return AnalysisReportCoordinator(store: .shared, persistChanges: !isolated, networkAllowed: !isolated)
    }()

    // Keep the stored preference name for existing installations. Only the
    // validated action below can enable analysis with the saved model.
    @Published private(set) var cloudEnabled: Bool {
        didSet {
            guard oldValue != cloudEnabled else { return }
            cancelGeneration()
            attemptedAutomaticDates.removeAll()
            if persistChanges { defaults.set(cloudEnabled, forKey: Self.preferencesPrefix + "cloudEnabled") }
        }
    }
    @Published private(set) var provider: AnalysisAPIProvider
    @Published private(set) var baseURL: String
    @Published private(set) var endpoint: String
    @Published private(set) var model: String
    @Published private(set) var isTestingConnection = false
    @Published private(set) var connectionMessageKey: String?
    @Published private(set) var hasAPIKey = false
    @Published private(set) var isGenerating = false
    @Published private(set) var messageKey: String?
    @Published private(set) var reports: [AnalysisDailyReport] = []
    var savedLayoutsProvider: (() -> [LayoutRegion])?

    private struct ProviderProfile: Codable {
        let baseURL: String
        let model: String
    }
    private var profiles: [String: ProviderProfile] = [:]
    private var legacyCredentialSource: String?
    private var connectionTest: Task<Void, Never>?
    private var connectionTestID = UUID()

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
        let oldEndpoint = persistChanges ? defaults.string(forKey: Self.preferencesPrefix + "endpoint") : nil
        let savedProvider = persistChanges ? defaults.string(forKey: Self.preferencesPrefix + "provider").flatMap(AnalysisAPIProvider.init(rawValue:)) : nil
        let selectedProvider = savedProvider ?? oldEndpoint.map(AnalysisAPIProvider.inferred(fromLegacyEndpoint:)) ?? .openAI
        var loadedProfiles: [String: ProviderProfile] = [:]
        if persistChanges, let data = defaults.data(forKey: Self.preferencesPrefix + "profiles.v1"),
           let decoded = try? JSONDecoder().decode([String: ProviderProfile].self, from: data) {
            loadedProfiles = decoded
        }
        if loadedProfiles[selectedProvider.rawValue] == nil, let oldEndpoint {
            let oldConfiguration = AnalysisAPIConfiguration(endpoint: oldEndpoint,
                model: defaults.string(forKey: Self.preferencesPrefix + "model") ?? "")
            if oldConfiguration.provider == selectedProvider {
                loadedProfiles[selectedProvider.rawValue] = ProviderProfile(baseURL: (try? oldConfiguration.canonicalBaseURL) ?? oldEndpoint,
                    model: oldConfiguration.model)
            }
        }
        let selected = loadedProfiles[selectedProvider.rawValue] ?? ProviderProfile(baseURL: selectedProvider.defaultBaseURL, model: "")
        let selectedConfiguration = AnalysisAPIConfiguration(provider: selectedProvider, baseURL: selected.baseURL, model: selected.model)
        provider = selectedProvider
        baseURL = selected.baseURL
        model = selected.model
        endpoint = selectedConfiguration.endpoint
        profiles = loadedProfiles
        if persistChanges, !defaults.bool(forKey: Self.preferencesPrefix + "legacyCredentialMigrated.v1"),
           let oldEndpoint {
            let oldConfiguration = AnalysisAPIConfiguration(endpoint: oldEndpoint, model: model)
            if oldConfiguration.provider == provider, (try? oldConfiguration.validatedURL) == (try? selectedConfiguration.validatedURL),
               (try? oldConfiguration.validatedURL) != nil {
                legacyCredentialSource = oldEndpoint
            }
        }
        do {
            hasAPIKey = try readAPIKey(for: selectedConfiguration)?.isEmpty == false
            if cloudEnabled, !hasAPIKey || (try? selectedConfiguration.validate()) == nil {
                cloudEnabled = false
                if persistChanges { defaults.set(false, forKey: Self.preferencesPrefix + "cloudEnabled") }
            }
        } catch {
            // A locked/unavailable keychain is not evidence that no key exists.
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
                messageKey = "暂时无法打开已保存的回顾，请稍后重试。"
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
        (try? currentConfiguration.validate()) != nil && hasAPIKey
    }

    var canGenerateReview: Bool { cloudEnabled && isConfigured && store.isCollecting }

    var generationPrerequisiteKey: String? {
        if !isConfigured { return "请先在设置中填写并保存模型设置。" }
        if !cloudEnabled { return "请在设置中开启“使用这个模型生成回顾”。" }
        if !store.enabled { return "请先开启统计。" }
        if store.paused { return "请先继续统计。" }
        return nil
    }

    func setAnalysisEnabled(_ enabled: Bool) {
        guard enabled else { cloudEnabled = false; return }
        do {
            try currentConfiguration.validate()
            guard let key = try readAPIKey(for: currentConfiguration), !key.isEmpty else {
                throw AnalysisReportError.missingAPIKey
            }
            hasAPIKey = true
            cloudEnabled = true
            messageKey = nil
        } catch {
            cloudEnabled = false
            let reason = error as? AnalysisReportError ?? .keychainUnavailable
            if reason == .missingAPIKey { hasAPIKey = false }
            messageKey = reason.messageKey
        }
    }

    private var currentConfiguration: AnalysisAPIConfiguration {
        AnalysisAPIConfiguration(provider: provider, baseURL: baseURL, model: model)
    }

    func configuration(for provider: AnalysisAPIProvider) -> AnalysisAPIConfiguration {
        let profile = profiles[provider.rawValue]
        return AnalysisAPIConfiguration(provider: provider, baseURL: profile?.baseURL ?? provider.defaultBaseURL,
                                        model: profile?.model ?? "")
    }

    func hasStoredAPIKey(provider: AnalysisAPIProvider, baseURL: String) throws -> Bool {
        let configuration = AnalysisAPIConfiguration(provider: provider, baseURL: baseURL, model: "")
        _ = try configuration.validatedURL
        return try readAPIKey(for: configuration)?.isEmpty == false
    }

    /// Migrate only the saved legacy endpoint's key into the same provider and
    /// resolved URL. No model-name inference or cross-service key copying occurs.
    private func readAPIKey(for configuration: AnalysisAPIConfiguration) throws -> String? {
        _ = try configuration.validatedURL
        if let existing = try credentials.read(endpoint: configuration.credentialScope), !existing.isEmpty {
            finishLegacyMigration(for: configuration)
            return existing
        }
        guard let source = legacyCredentialSource else { return nil }
        let old = AnalysisAPIConfiguration(endpoint: source, model: configuration.model)
        guard old.provider == configuration.provider, try old.validatedURL == configuration.validatedURL else { return nil }
        let key = try credentials.read(endpoint: source)
        if let key, !key.isEmpty { try credentials.write(key, endpoint: configuration.credentialScope) }
        finishLegacyMigration(for: configuration)
        return key
    }

    private func finishLegacyMigration(for configuration: AnalysisAPIConfiguration) {
        guard let source = legacyCredentialSource else { return }
        let old = AnalysisAPIConfiguration(endpoint: source, model: configuration.model)
        guard old.provider == configuration.provider,
              (try? old.validatedURL) == (try? configuration.validatedURL) else { return }
        legacyCredentialSource = nil
        if persistChanges { defaults.set(true, forKey: Self.preferencesPrefix + "legacyCredentialMigrated.v1") }
    }

    /// A blank key preserves only the key scoped to this provider and address.
    func saveConfiguration(provider: AnalysisAPIProvider, baseURL: String, model: String, apiKey: String) throws {
        let proposed = AnalysisAPIConfiguration(provider: provider, baseURL: baseURL, model: model)
        try proposed.validate()
        let configuration = AnalysisAPIConfiguration(provider: provider, baseURL: try proposed.canonicalBaseURL, model: proposed.model)
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.contains("\r"), !key.contains("\n") else { throw AnalysisReportError.missingAPIKey }
        if !key.isEmpty { try credentials.write(key, endpoint: configuration.credentialScope) }
        let availableKey = try readAPIKey(for: configuration)
        cancelGeneration()
        self.provider = provider
        self.baseURL = configuration.baseURL
        self.endpoint = configuration.endpoint
        self.model = configuration.model
        hasAPIKey = availableKey?.isEmpty == false
        if !hasAPIKey { cloudEnabled = false }
        profiles[provider.rawValue] = ProviderProfile(baseURL: configuration.baseURL, model: configuration.model)
        attemptedAutomaticDates.removeAll()
        if persistChanges {
            defaults.set(provider.rawValue, forKey: Self.preferencesPrefix + "provider")
            defaults.set(try JSONEncoder().encode(profiles), forKey: Self.preferencesPrefix + "profiles.v1")
        }
        messageKey = nil
    }

    /// Retain the previous full-endpoint entry point for existing callers.
    func saveConfiguration(endpoint: String, model: String, apiKey: String) throws {
        let old = AnalysisAPIConfiguration(endpoint: endpoint, model: model)
        try old.validate()
        try saveConfiguration(provider: old.provider, baseURL: try old.canonicalBaseURL, model: model, apiKey: apiKey)
    }

    func removeAPIKey() {
        do {
            try credentials.remove(endpoint: currentConfiguration.credentialScope)
            finishLegacyMigration(for: currentConfiguration)
            hasAPIKey = false
            cloudEnabled = false
            cancelGeneration()
            messageKey = nil
        } catch {
            messageKey = AnalysisReportError.keychainUnavailable.messageKey
        }
    }

    func cancelConnectionTest() {
        connectionTestID = UUID()
        connectionTest?.cancel()
        connectionTest = nil
        isTestingConnection = false
        connectionMessageKey = nil
    }

    /// A connection check uses fixed fictional measurements, never a snapshot
    /// of the user's actual statistics, and never writes a daily review.
    func testConnection(provider: AnalysisAPIProvider, baseURL: String, model: String, apiKey: String) {
        cancelConnectionTest()
        guard networkAllowed else { connectionMessageKey = AnalysisReportError.networkDisabled.messageKey; return }
        let configuration = AnalysisAPIConfiguration(provider: provider, baseURL: baseURL, model: model)
        let key: String
        do {
            try configuration.validate()
            let entered = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !entered.contains("\r"), !entered.contains("\n") else { throw AnalysisReportError.missingAPIKey }
            guard let available = entered.isEmpty ? try readAPIKey(for: configuration) : entered, !available.isEmpty else {
                throw AnalysisReportError.missingAPIKey
            }
            key = available
        } catch {
            connectionMessageKey = (error as? AnalysisReportError ?? .requestFailed).messageKey
            return
        }
        let date = Date(timeIntervalSince1970: 946_684_800)
        let example = AnalysisDailyReport(dateKey: "2000-01-01", date: date, generatedAt: date, source: .local,
            observations: [AnalysisReviewObservation(id: "connection-check", kind: .applicationForeground, seconds: 60)],
            suggestions: [])
        let identifier = connectionTestID
        let privacyRevision = store.privacyRevision
        isTestingConnection = true
        let client = client
        connectionTest = Task { [weak self] in
            do {
                _ = try await client.generate(review: example, configuration: configuration, key: key,
                    languageCode: AppSettings.shared.language.rawValue)
                try Task.checkCancellation()
                guard let self, connectionTestID == identifier, store.privacyRevision == privacyRevision else { return }
                isTestingConnection = false
                connectionTest = nil
                connectionMessageKey = "连接成功。"
            } catch {
                guard let self, connectionTestID == identifier else { return }
                isTestingConnection = false
                connectionTest = nil
                if !(error is CancellationError) {
                    let reason = error as? AnalysisReportError ?? .requestFailed
                    connectionMessageKey = reason == .requestFailed ? "连接测试未完成，请稍后重试。" : reason.messageKey
                }
            }
        }
    }

    func review(for date: Date, languageCode: String? = nil) -> AnalysisDailyReport? {
        let summary = store.daySummary(for: date)
        guard let report = reports.first(where: { $0.dateKey == summary.dateKey }) else { return nil }
        // Model analysis is a saved snapshot. The local summary is rendered
        // independently and continues updating without hiding this result.
        guard report.usageAnalysis != nil else { return nil }
        if let languageCode, report.languageCode != languageCode { return nil }
        return visibleReport(report)
    }

    func localReview(for date: Date) -> AnalysisDailyReport {
        visibleReport(AnalysisReviewBuilder.make(summary: store.daySummary(for: date),
            existingLayouts: savedLayoutsProvider?() ?? [], recentSummaries: store.recentSummaries(endingAt: date, limit: 7),
            now: now(), calendar: calendar))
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

    func generate(for date: Date, languageCode: String? = nil) {
        guard !isGenerating else { return }
        beginGeneration(summary: store.daySummary(for: date), languageCode: languageCode)
    }

    func cancelGeneration() {
        cancelConnectionTest()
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
            messageKey = "回顾未能删除，请重试。"
        }
    }

    private func beginGeneration(summary: AnalysisDaySummary, languageCode: String? = nil) {
        guard networkAllowed else { messageKey = AnalysisReportError.networkDisabled.messageKey; return }
        guard cloudEnabled else { messageKey = "请在“智能分析设置”中保存模型设置，并开启“使用这个模型生成回顾”。"; return }
        guard store.enabled, !store.paused else {
            messageKey = store.enabled ? "请先继续统计。" : "请先开启统计。"
            return
        }
        let snapshot = visibleReport(AnalysisReviewBuilder.make(summary: summary,
            existingLayouts: savedLayoutsProvider?() ?? [], recentSummaries: store.recentSummaries(endingAt: summary.date, limit: 7),
            now: now(), calendar: calendar))
        guard !snapshot.observations.isEmpty, summary.observedSeconds > 0 else {
            messageKey = AnalysisReportError.noData.messageKey
            return
        }
        let configuration = currentConfiguration
        let key: String
        do {
            try configuration.validate()
            guard let saved = try readAPIKey(for: configuration), !saved.isEmpty else { throw AnalysisReportError.missingAPIKey }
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
        let language = languageCode ?? AppSettings.shared.language.rawValue
        generation = Task { [weak self] in
            do {
                let selection = try await client.generate(review: snapshot, configuration: configuration, key: key, languageCode: language)
                try Task.checkCancellation()
                guard let self, generationID == identifier, store.privacyRevision == privacyRevision,
                      cloudEnabled, store.enabled, !store.paused else { return }
                let suggestions = selection.suggestionIDs.compactMap { id in snapshot.suggestions.first { $0.id == id } }
                // Use the input capture time: a pre-midnight request answered
                // after midnight still contains an unfinished day's data.
                let report = AnalysisDailyReport(dateKey: snapshot.dateKey, date: snapshot.date, generatedAt: snapshot.generatedAt,
                    source: .cloud, observations: snapshot.observations, suggestions: suggestions,
                    inputFingerprint: snapshot.inputFingerprint, usageAnalysis: selection.usageAnalysis, languageCode: language)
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
        result.observations.removeAll { $0.kind == .unavailable || ($0.kind == .applicationForeground && $0.seconds < 10) }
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
            && !report.dateKey.isEmpty && report.observations.count <= 80 && report.suggestions.count <= 10
            && Set(report.observations.map(\.id)).count == report.observations.count
            && Set(report.suggestions.map(\.id)).count == report.suggestions.count
            && report.observations.allSatisfy { $0.seconds.isFinite && $0.seconds >= 0 && $0.count >= 0
                && ($0.openCounts?.isValid ?? true)
                && ($0.periodSeconds.map { $0.isFinite && $0 > 0 && $0 <= 1800 } ?? true) }
            && report.suggestions.allSatisfy { Set($0.evidenceIDs).isSubset(of: Set(report.observations.map(\.id))) }
            && (report.usageAnalysis == nil || ((1...3).contains(report.usageAnalysis!.count) && report.usageAnalysis!.allSatisfy {
                !$0.text.isEmpty && $0.text.count <= 400 && !$0.evidenceIDs.isEmpty
                    && Set($0.evidenceIDs).isSubset(of: Set(report.observations.map(\.id)))
            }))
    }
}
