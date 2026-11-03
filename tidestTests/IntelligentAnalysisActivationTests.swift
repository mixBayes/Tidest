import Foundation
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisActivationTests: XCTestCase {
    func testAnalysisRequiresASavedModelAndKeyAndDoesNotStartWhenSettingsAreSaved() throws {
        let store = IntelligentAnalysisStore(persistChanges: false)
        let reports = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false)
        reports.setAnalysisEnabled(true)
        XCTAssertFalse(reports.cloudEnabled)
        XCTAssertEqual(reports.messageKey, AnalysisReportError.invalidModel.messageKey)

        try reports.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                      model: "configured-model", apiKey: "")
        reports.setAnalysisEnabled(true)
        XCTAssertFalse(reports.cloudEnabled)
        XCTAssertEqual(reports.messageKey, AnalysisReportError.missingAPIKey.messageKey)

        try reports.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                      model: "configured-model", apiKey: "test-only-key")
        XCTAssertTrue(reports.isConfigured)
        XCTAssertFalse(reports.cloudEnabled, "Saving a model must not itself authorize sending usage summaries")
        reports.setAnalysisEnabled(true)
        XCTAssertTrue(reports.cloudEnabled)
        XCTAssertFalse(reports.canGenerateReview)
        store.enabled = true
        XCTAssertTrue(reports.canGenerateReview)
        store.paused = true
        XCTAssertFalse(reports.canGenerateReview)
        reports.setAnalysisEnabled(false)
        XCTAssertFalse(reports.cloudEnabled)
    }

    func testSavingAServiceWithoutItsOwnKeyStopsAnalysis() throws {
        let reports = AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false),
                                                persistChanges: false, networkAllowed: false)
        try reports.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                      model: "first-model", apiKey: "first-service-key")
        reports.setAnalysisEnabled(true)
        XCTAssertTrue(reports.cloudEnabled)
        try reports.saveConfiguration(provider: .deepSeek, baseURL: AnalysisAPIProvider.deepSeek.defaultBaseURL,
                                      model: "second-model", apiKey: "")
        XCTAssertFalse(reports.isConfigured)
        XCTAssertFalse(reports.cloudEnabled)
        try reports.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                      model: "first-model", apiKey: "")
        XCTAssertTrue(reports.isConfigured)
        XCTAssertFalse(reports.cloudEnabled, "Restoring saved model settings must not re-enable analysis")
    }

    func testEnablingAnalysisChecksTheKeyAgainRatherThanTrustingCachedAvailability() throws {
        let keys = AnalysisMemoryKeyStorage()
        let reports = AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false),
                                                persistChanges: false, networkAllowed: false, credentials: keys)
        try reports.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                      model: "configured-model", apiKey: "test-only-key")
        try keys.remove(endpoint: reports.configuration(for: .openAI).credentialScope)
        reports.setAnalysisEnabled(true)
        XCTAssertFalse(reports.cloudEnabled)
        XCTAssertFalse(reports.hasAPIKey)
        XCTAssertEqual(reports.messageKey, AnalysisReportError.missingAPIKey.messageKey)
    }

    func testRestartClearsAnEnabledPreferenceWhenTheSavedModelHasNoKey() throws {
        let suite = "AnalysisActivationTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let archive = FileManager.default.temporaryDirectory.appendingPathComponent(suite).appendingPathComponent("reviews.json")
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: archive.deletingLastPathComponent())
        }
        defaults.set(true, forKey: "intelligentAnalysis.api.cloudEnabled")
        defaults.set("https://api.openai.com/v1/chat/completions", forKey: "intelligentAnalysis.api.endpoint")
        defaults.set("configured-model", forKey: "intelligentAnalysis.api.model")
        let reports = AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false), defaults: defaults,
            persistChanges: true, networkAllowed: false, storageURL: archive, credentials: AnalysisMemoryKeyStorage())
        XCTAssertFalse(reports.cloudEnabled)
        XCTAssertFalse(defaults.bool(forKey: "intelligentAnalysis.api.cloudEnabled"))
    }
}
