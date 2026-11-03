import Foundation
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisProviderTests: XCTestCase {
    func testOfficialServiceAddressesAndPreviouslyCompleteURLsResolveOnce() throws {
        let cases: [(AnalysisAPIProvider, String, String)] = [
            (.openAI, "https://api.openai.com/v1", "https://api.openai.com/v1/chat/completions"),
            (.openAI, "https://api.openai.com/", "https://api.openai.com/v1/chat/completions"),
            (.openAI, "https://api.openai.com/v1/chat/completions/", "https://api.openai.com/v1/chat/completions"),
            (.deepSeek, "https://api.deepseek.com", "https://api.deepseek.com/chat/completions"),
            (.deepSeek, "https://api.deepseek.com/v1/", "https://api.deepseek.com/v1/chat/completions"),
            (.deepSeek, "https://api.deepseek.com/chat/completions", "https://api.deepseek.com/chat/completions")
        ]
        for (provider, address, endpoint) in cases {
            let configuration = AnalysisAPIConfiguration(provider: provider, baseURL: address, model: "chosen-model")
            XCTAssertEqual(try configuration.validatedURL.absoluteString, endpoint)
            let canonical = AnalysisAPIConfiguration(provider: provider, baseURL: try configuration.canonicalBaseURL, model: "chosen-model")
            XCTAssertEqual(canonical.endpoint, endpoint)
            XCTAssertEqual(canonical.credentialScope, provider.rawValue + "|" + endpoint)
        }
    }

    func testInvalidServiceAddressesAreRejectedBeforeReceivingAKey() {
        for address in ["http://api.deepseek.com", "https://user:secret@api.deepseek.com", "https://api.deepseek.com?key=secret",
                        "https://api.deepseek.com/#fragment", "https://api.deepseek.com/v1/messages",
                        "https://api.deepseek.com/v1/responses", "https://api.deepseek.com/v1//chat/completions",
                        "https://api.deepseek.com/v1/%2e%2e/chat/completions"] {
            let configuration = AnalysisAPIConfiguration(provider: .deepSeek, baseURL: address, model: "chosen-model")
            XCTAssertThrowsError(try AnalysisReportClient.makeRequest(review: fixture, configuration: configuration, key: "test-key"), address)
        }
    }

    func testOpenAIAndDeepSeekUseTheirDocumentedRequestFormats() throws {
        for provider in AnalysisAPIProvider.allCases {
            let configuration = AnalysisAPIConfiguration(provider: provider, baseURL: provider.defaultBaseURL, model: "chosen-model")
            let request = try AnalysisReportClient.makeRequest(review: fixture, configuration: configuration, key: "test-secret")
            let body = try XCTUnwrap(request.httpBody)
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
            let format = try XCTUnwrap(json["response_format"] as? [String: Any])
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-secret")
            XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("test-secret"))
            let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
            let prompt = try XCTUnwrap(messages.first?["content"] as? String)
            XCTAssertTrue(prompt.contains("Example shape"))
            if provider == .openAI {
                XCTAssertEqual(format["type"] as? String, "json_schema")
                XCTAssertEqual(json["store"] as? Bool, false)
                XCTAssertEqual(json["max_completion_tokens"] as? Int, 2048)
                XCTAssertNil(json["max_tokens"])
                XCTAssertNil(json["thinking"])
            } else {
                XCTAssertEqual(format["type"] as? String, "json_object")
                XCTAssertEqual(Set(format.keys), ["type"])
                XCTAssertEqual(json["max_tokens"] as? Int, 2048)
                XCTAssertEqual((json["thinking"] as? [String: String])?["type"], "disabled")
                XCTAssertNil(json["store"])
                XCTAssertNil(json["max_completion_tokens"])
                XCTAssertFalse(String(decoding: body, as: UTF8.self).contains("json_schema"))
            }
        }
    }

    func testProfilesAndKeysRemainIndependentEvenAtTheSameProxyAddress() throws {
        let credentials = AnalysisMemoryKeyStorage()
        let coordinator = makeCoordinator(credentials: credentials)
        let address = "https://models.example/v1"
        try coordinator.saveConfiguration(provider: .openAI, baseURL: address, model: "openai-model", apiKey: "openai-test-key")
        try coordinator.saveConfiguration(provider: .deepSeek, baseURL: address, model: "deepseek-model", apiKey: "")
        XCTAssertFalse(coordinator.hasAPIKey)
        XCTAssertEqual(coordinator.configuration(for: .openAI).model, "openai-model")
        XCTAssertEqual(coordinator.configuration(for: .deepSeek).model, "deepseek-model")
        try coordinator.saveConfiguration(provider: .deepSeek, baseURL: address, model: "deepseek-model", apiKey: "deepseek-test-key")
        let openAI = coordinator.configuration(for: .openAI)
        let deepSeek = coordinator.configuration(for: .deepSeek)
        XCTAssertEqual(try credentials.read(endpoint: openAI.credentialScope), "openai-test-key")
        XCTAssertEqual(try credentials.read(endpoint: deepSeek.credentialScope), "deepseek-test-key")
        XCTAssertNil(try credentials.read(endpoint: openAI.endpoint), "New credentials are never duplicated into legacy accounts")
        XCTAssertFalse(try coordinator.hasStoredAPIKey(provider: .deepSeek, baseURL: "https://another.example/v1"))
    }

    func testProviderProfilesSurviveRestartWithoutStoringKeysInPreferences() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = AnalysisMemoryKeyStorage()
        let archive = temporaryArchive()
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
        let store = IntelligentAnalysisStore(persistChanges: false)
        let coordinator = AnalysisReportCoordinator(store: store, defaults: defaults, persistChanges: true,
            networkAllowed: false, storageURL: archive, credentials: credentials)
        try coordinator.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
            model: "openai-model", apiKey: "openai-test-key")
        try coordinator.saveConfiguration(provider: .deepSeek, baseURL: "https://api.deepseek.com/",
            model: "deepseek-model", apiKey: "deepseek-test-key")
        let restarted = AnalysisReportCoordinator(store: store, defaults: defaults, persistChanges: true,
            networkAllowed: false, storageURL: archive, credentials: credentials)
        XCTAssertEqual(restarted.provider, .deepSeek)
        XCTAssertEqual(restarted.baseURL, "https://api.deepseek.com")
        XCTAssertEqual(restarted.configuration(for: .openAI).model, "openai-model")
        XCTAssertEqual(restarted.configuration(for: .deepSeek).model, "deepseek-model")
        XCTAssertTrue(restarted.hasAPIKey)
        let profileData = try XCTUnwrap(defaults.data(forKey: "intelligentAnalysis.api.profiles.v1"))
        XCTAssertFalse(String(decoding: profileData, as: UTF8.self).contains("test-key"))
    }

    func testLegacyDeepSeekKeyMigratesOnlyToItsMatchingProviderAndURL() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = AnalysisMemoryKeyStorage()
        let oldEndpoint = "https://api.deepseek.com/chat/completions"
        defaults.set(oldEndpoint, forKey: "intelligentAnalysis.api.endpoint")
        defaults.set("old-model", forKey: "intelligentAnalysis.api.model")
        try credentials.write("legacy-test-key", endpoint: oldEndpoint)
        let archive = temporaryArchive()
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
        let coordinator = AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false), defaults: defaults,
            persistChanges: true, networkAllowed: false, storageURL: archive, credentials: credentials)
        XCTAssertEqual(coordinator.provider, .deepSeek)
        XCTAssertTrue(coordinator.hasAPIKey)
        XCTAssertEqual(try credentials.read(endpoint: coordinator.configuration(for: .deepSeek).credentialScope), "legacy-test-key")
        XCTAssertFalse(try coordinator.hasStoredAPIKey(provider: .openAI, baseURL: "https://api.deepseek.com"))
        XCTAssertFalse(try coordinator.hasStoredAPIKey(provider: .deepSeek, baseURL: "https://different.example"))
        XCTAssertEqual(AnalysisAPIProvider.inferred(fromLegacyEndpoint: "https://proxy.example/v1/chat/completions"), .openAI,
                       "Model names never determine where a key is migrated")
    }

    func testRemovedScopedKeyCannotBeResurrectedFromLegacyAccount() throws {
        let (defaults, suite) = makeDefaults()
        defer { defaults.removePersistentDomain(forName: suite) }
        let credentials = AnalysisMemoryKeyStorage()
        let endpoint = "https://api.deepseek.com/chat/completions"
        let configuration = AnalysisAPIConfiguration(endpoint: endpoint, model: "chosen-model")
        defaults.set(endpoint, forKey: "intelligentAnalysis.api.endpoint")
        defaults.set("chosen-model", forKey: "intelligentAnalysis.api.model")
        try credentials.write("old-test-key", endpoint: endpoint)
        try credentials.write("new-test-key", endpoint: configuration.credentialScope)
        let archive = temporaryArchive()
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
        let store = IntelligentAnalysisStore(persistChanges: false)
        let coordinator = AnalysisReportCoordinator(store: store, defaults: defaults, persistChanges: true,
            networkAllowed: false, storageURL: archive, credentials: credentials)
        XCTAssertTrue(coordinator.hasAPIKey)
        coordinator.removeAPIKey()
        XCTAssertFalse(try coordinator.hasStoredAPIKey(provider: .deepSeek, baseURL: "https://api.deepseek.com"))
        let restarted = AnalysisReportCoordinator(store: store, defaults: defaults, persistChanges: true,
            networkAllowed: false, storageURL: archive, credentials: credentials)
        XCTAssertFalse(restarted.hasAPIKey)
        XCTAssertNil(try credentials.read(endpoint: configuration.credentialScope))
    }

    func testHTTPFailuresHaveSpecificNonblockingReasons() async throws {
        let statuses: [(Int, AnalysisReportError)] = [(400, .requestRejected), (401, .unauthorized), (402, .insufficientBalance), (403, .unauthorized),
            (404, .modelUnavailable), (422, .requestRejected), (429, .rateLimited), (503, .requestFailed)]
        for (status, expected) in statuses {
            let client = AnalysisReportClient(transport: { request in
                (Data(), HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
            })
            do {
                _ = try await client.generate(review: fixture, configuration: configuration, key: "test-key")
                XCTFail("Expected HTTP \(status) to fail")
            } catch let error as AnalysisReportError { XCTAssertEqual(error, expected) }
        }
    }

    func testTimeoutAndUnavailableNetworkAreDistinct() async throws {
        for (code, expected) in [(URLError.timedOut, AnalysisReportError.timedOut), (.notConnectedToInternet, .connectionFailed)] {
            let client = AnalysisReportClient(transport: { _ in throw URLError(code) })
            do {
                _ = try await client.generate(review: fixture, configuration: configuration, key: "test-key")
                XCTFail("Expected network error")
            } catch let error as AnalysisReportError { XCTAssertEqual(error, expected) }
        }
    }

    func testOpenAIQuotaExhaustionIsNotPresentedAsATemporaryRateLimit() async throws {
        let configuration = AnalysisAPIConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                                                       model: "chosen-model")
        for code in ["insufficient_quota", "credit_balance_exhausted", "organization_spend_limit_exceeded",
                     "project_spend_limit_exceeded", "organization_usage_limit_exceeded", "slow_down"] {
            let body = try JSONSerialization.data(withJSONObject: ["error": ["code": code]])
            let client = AnalysisReportClient(transport: { request in
                (body, HTTPURLResponse(url: request.url!, statusCode: 429, httpVersion: nil, headerFields: nil)!)
            })
            do {
                _ = try await client.generate(review: fixture, configuration: configuration, key: "test-key")
                XCTFail("Expected quota or rate error")
            } catch let error as AnalysisReportError {
                XCTAssertEqual(error, code == "slow_down" ? .rateLimited : .insufficientBalance)
            }
        }
    }

    func testConnectionUsesOnlyFictionalInputAndDoesNotSaveAReportOrKey() async throws {
        let capture = ProviderRequestCapture()
        let client = AnalysisReportClient(transport: { request in
            await capture.record(request)
            return (Self.selection("connection-check"), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        })
        let coordinator = makeCoordinator(client: client, networkAllowed: true)
        coordinator.testConnection(provider: .deepSeek, baseURL: AnalysisAPIProvider.deepSeek.defaultBaseURL,
            model: "chosen-model", apiKey: "unsaved-test-key")
        await waitUntilFinished(coordinator)
        XCTAssertEqual(coordinator.connectionMessageKey, "连接成功。")
        XCTAssertTrue(coordinator.reports.isEmpty)
        XCTAssertFalse(coordinator.hasAPIKey)
        XCTAssertFalse(coordinator.cloudEnabled)
        let captured = await capture.request
        let request = try XCTUnwrap(captured)
        let body = try XCTUnwrap(request.httpBody)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        let inputText = try XCTUnwrap(messages.last?["content"] as? String)
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(inputText.utf8)) as? [String: Any])
        XCTAssertEqual(input["date"] as? String, "2000-01-01")
        let observations = try XCTUnwrap(input["observations"] as? [[String: Any]])
        XCTAssertEqual(observations.count, 1)
        XCTAssertEqual(observations.first?["id"] as? String, "connection-check")
        XCTAssertEqual((observations.first?["applications"] as? [[String: String]])?.count, 0)
    }

    func testPreviewCannotSendAConnectionCheck() {
        let coordinator = makeCoordinator(client: AnalysisReportClient(transport: { _ in
            XCTFail("Preview must not reach transport")
            throw AnalysisReportError.requestFailed
        }))
        coordinator.testConnection(provider: .deepSeek, baseURL: AnalysisAPIProvider.deepSeek.defaultBaseURL,
            model: "chosen-model", apiKey: "test-key")
        XCTAssertFalse(coordinator.isTestingConnection)
        XCTAssertEqual(coordinator.connectionMessageKey, AnalysisReportError.networkDisabled.messageKey)
    }

    func testCancelledOrPrivacyInvalidatedConnectionCannotShowALateSuccess() async throws {
        for action in 0..<3 {
            let gate = ProviderResponseGate()
            let started = expectation(description: "Connection request started")
            let store = IntelligentAnalysisStore(persistChanges: false)
            let client = AnalysisReportClient(transport: { request in
                started.fulfill()
                await gate.wait()
                return (Self.selection("connection-check"), HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            })
            let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: true, client: client)
            coordinator.testConnection(provider: .deepSeek, baseURL: AnalysisAPIProvider.deepSeek.defaultBaseURL,
                model: "chosen-model", apiKey: "test-key")
            await fulfillment(of: [started], timeout: 2)
            if action == 0 { coordinator.cancelConnectionTest() }
            else if action == 1 { store.enabled = true }
            else {
                try coordinator.saveConfiguration(provider: .openAI, baseURL: AnalysisAPIProvider.openAI.defaultBaseURL,
                    model: "another-model", apiKey: "another-key")
            }
            await gate.release()
            for _ in 0..<20 { await Task.yield() }
            XCTAssertFalse(coordinator.isTestingConnection)
            XCTAssertNil(coordinator.connectionMessageKey)
            XCTAssertTrue(coordinator.reports.isEmpty)
        }
    }

    private var configuration: AnalysisAPIConfiguration {
        AnalysisAPIConfiguration(provider: .deepSeek, baseURL: AnalysisAPIProvider.deepSeek.defaultBaseURL, model: "chosen-model")
    }

    private var fixture: AnalysisDailyReport {
        let date = Date(timeIntervalSince1970: 946_684_800)
        return AnalysisDailyReport(dateKey: "2000-01-01", date: date, generatedAt: date, source: .local,
            observations: [AnalysisReviewObservation(id: "fact", kind: .applicationForeground, seconds: 60)], suggestions: [])
    }

    private func makeCoordinator(credentials: AnalysisAPIKeyStorage? = nil, client: AnalysisReportClient = AnalysisReportClient(),
                                 networkAllowed: Bool = false) -> AnalysisReportCoordinator {
        AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false), persistChanges: false,
            networkAllowed: networkAllowed, credentials: credentials, client: client)
    }

    private func waitUntilFinished(_ coordinator: AnalysisReportCoordinator) async {
        for _ in 0..<200 {
            if !coordinator.isTestingConnection { return }
            try? await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Connection check did not finish")
    }

    private func makeDefaults() -> (UserDefaults, String) {
        let suite = "com.mixbayes.tidest.tests.providers.\(UUID().uuidString)"
        return (UserDefaults(suiteName: suite)!, suite)
    }

    private func temporaryArchive() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString).appendingPathComponent("reviews.json")
    }

    private nonisolated static func selection(_ id: String) -> Data {
        let response: [String: Any] = ["usage_analysis": [["text": "Recorded time centers on the supplied app.", "evidence_ids": [id]]], "suggestion_ids": []]
        let content = String(decoding: try! JSONSerialization.data(withJSONObject: response), as: UTF8.self)
        return try! JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": "stop", "message": ["content": content]]]])
    }
}

private actor ProviderRequestCapture {
    private(set) var request: URLRequest?
    func record(_ request: URLRequest) { self.request = request }
}

private actor ProviderResponseGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false
    func wait() async {
        if released { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
