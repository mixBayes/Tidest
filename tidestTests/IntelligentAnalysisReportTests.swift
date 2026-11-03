import Foundation
import CoreGraphics
import Combine
import XCTest
@testable import tidest

@MainActor
final class IntelligentAnalysisReportTests: XCTestCase {
    private let appA = AnalysisApplication(bundleIdentifier: "example.editor", name: "Editor")
    private let appB = AnalysisApplication(bundleIdentifier: "example.browser", name: "Browser")
    private var date: Date { Date(timeIntervalSince1970: 1_793_664_000) }

    func testRepeatedActualCombinationProducesSaveCandidateWithoutInventingDwellTime() {
        var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        summary.layouts = [layout(source: "tidest", count: 3)]
        let report = AnalysisReviewBuilder.make(summary: summary, now: date)
        XCTAssertEqual(report.suggestions.count, 1)
        XCTAssertEqual(report.suggestions.first?.kind, .saveLayout)
        XCTAssertEqual(report.suggestions.first?.normalizedFrames.count, 2)
        let evidence = report.observations.first { $0.kind == .repeatedLayout }
        XCTAssertEqual(evidence?.count, 3)
        XCTAssertEqual(evidence?.seconds, 0)
        XCTAssertFalse(report.observations.contains { $0.kind == .stableLayout })
    }

    func testBuiltInLayoutsAreNotOfferedForSavingFromOperationsOrPatterns() {
        var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        for startingPoint in LayoutStartingPoint.allCases {
            let windows = startingPoint.makeRegion().leaves.enumerated().map { index, placement in
                AnalysisWindowGeometry(application: index.isMultiple(of: 2) ? appA : appB,
                    x: placement.frame.minX, y: placement.frame.minY,
                    width: placement.frame.width, height: placement.frame.height, displayGroup: 0, isFocused: false)
            }
            summary.layouts.append(AnalysisLayoutCount(id: startingPoint.rawValue, action: "combination", source: "tidest",
                status: "success", count: 5, successfulWindowCount: 5 * windows.count, failedWindowCount: 0, windows: windows))
            summary.patterns.append(AnalysisLayoutPattern(id: startingPoint.rawValue, windows: windows,
                observedSeconds: 1800, occurrences: 3))
        }
        XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
    }

    func testAlreadySavedCustomLayoutIsNotRecommendedAgain() throws {
        var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        summary.layouts = [layout(source: "tidest", count: 3)]
        let report = AnalysisReviewBuilder.make(summary: summary)
        let suggestion = try XCTUnwrap(report.suggestions.first)
        let saved = try XCTUnwrap(IntelligentAnalysisLayout.region(for: suggestion.normalizedFrames))
        XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary, existingLayouts: [saved]).suggestions.isEmpty)
        // Compare visible geometry rather than the freshly generated region IDs.
        let sameGeometry = try XCTUnwrap(IntelligentAnalysisLayout.region(for: suggestion.normalizedFrames))
        XCTAssertNotEqual(saved.id, sameGeometry.id)
        XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary, existingLayouts: [sameGeometry]).suggestions.isEmpty)
    }

    func testPixelRoundedBuiltInAndSavedLayoutsAreNotRecommendedAgain() throws {
        let custom = LayoutRegion.split(UUID(), .columns, 0.58, .leaf(UUID()), .leaf(UUID()))
        for width in stride(from: 1000, through: 2560, by: 17) {
            for scale in [1.0, 2.0] {
                let area = CGRect(x: -1512, y: 47, width: width, height: 901)
                for root in LayoutStartingPoint.allCases.map({ $0.makeRegion() }) + [custom] {
                    let frames = root.placements(in: area, scale: scale).compactMap { placement -> CGRect? in
                        guard case .leaf = placement.region else { return nil }
                        return IntelligentAnalysisLayout.normalized(placement.frame, in: area)
                    }
                    let windows = frames.enumerated().map { index, frame in
                        AnalysisWindowGeometry(application: index == 0 ? appA : appB,
                            x: frame.minX, y: frame.minY, width: frame.width, height: frame.height,
                            displayGroup: 0, isFocused: false)
                    }
                    var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
                    summary.layouts = [AnalysisLayoutCount(id: "rounded", action: "combination", source: "tidest",
                        status: "success", count: 3, successfulWindowCount: frames.count * 3, failedWindowCount: 0,
                        windows: windows, layoutFrames: root.leaves.map(\.frame))]
                    XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary, existingLayouts: [custom]).suggestions.isEmpty)
                }
            }
        }

        // A different visible split must remain eligible; do not hide nearby
        // layouts with an arbitrary percentage tolerance.
        let frames = [CGRect(x: 0, y: 0, width: 0.581, height: 1), CGRect(x: 0.581, y: 0, width: 0.419, height: 1)]
        XCTAssertTrue(AnalysisReviewBuilder.canOfferSaveLayout(frames, existingLayouts: [custom]))
    }

    func testSavingOriginalTemplateSuppressesAnAlreadyGeneratedRoundedSuggestion() throws {
        let store = IntelligentAnalysisStore(persistChanges: false, now: { self.date })
        store.enabled = true
        let root = LayoutRegion.split(UUID(), .columns, 0.58, .leaf(UUID()), .leaf(UUID()))
        let area = CGRect(x: 0, y: 0, width: 1512, height: 900)
        let windows = root.placements(in: area, scale: 2).compactMap { placement -> AnalysisWindowGeometry? in
            guard case .leaf = placement.region,
                  let frame = IntelligentAnalysisLayout.normalized(placement.frame, in: area) else { return nil }
            return AnalysisWindowGeometry(application: appA, x: frame.minX, y: frame.minY,
                width: frame.width, height: frame.height, displayGroup: 0, isFocused: false)
        }
        for _ in 0..<3 {
            store.recordLayoutOutcome(AnalysisLayoutOutcome(action: "combination", source: "tidest", status: "success",
                successfulWindowCount: 2, failedWindowCount: 0, windows: windows, layoutFrames: root.leaves.map(\.frame)), at: date)
        }
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false, now: { self.date })
        let suggestion = try XCTUnwrap(coordinator.localReview(for: date).suggestions.first)
        XCTAssertTrue(try XCTUnwrap(IntelligentAnalysisLayout.region(for: suggestion.normalizedFrames)).hasSameLayout(as: root))
        coordinator.savedLayoutsProvider = { [root] }
        XCTAssertFalse(coordinator.isSuggestionVisible(suggestion, at: date))
        XCTAssertTrue(coordinator.localReview(for: date).suggestions.isEmpty)
    }

    func testCoordinatorSuppressesSaveSuggestionAsSoonAsLayoutBecomesSaved() throws {
        let store = IntelligentAnalysisStore(persistChanges: false, now: { self.date })
        store.enabled = true
        let entry = layout(source: "tidest", count: 1)
        for _ in 0..<3 {
            store.recordLayoutOutcome(AnalysisLayoutOutcome(action: entry.action, source: entry.source, status: entry.status,
                successfulWindowCount: 2, failedWindowCount: 0, windows: entry.windows), at: date)
        }
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false, now: { self.date })
        let suggestion = try XCTUnwrap(coordinator.localReview(for: date).suggestions.first)
        let saved = try XCTUnwrap(IntelligentAnalysisLayout.region(for: suggestion.normalizedFrames))
        coordinator.savedLayoutsProvider = { [saved] }
        XCTAssertTrue(coordinator.localReview(for: date).suggestions.isEmpty)
        XCTAssertFalse(coordinator.isSuggestionVisible(suggestion, at: date))
    }

    func testSuggestionsObservedChangesUndoAndFailedActionsDoNotCreateLayoutPreference() {
        for source in ["suggestion", "observed"] {
            var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
            summary.layouts = [layout(source: source, count: 50)]
            XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
        }
        for action in ["undo", "windowChange"] {
            var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
            summary.layouts = [layout(source: "tidest", count: 50, action: action)]
            XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
        }
        var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        summary.layouts = [layout(source: "tidest", count: 50, status: "failure")]
        let review = AnalysisReviewBuilder.make(summary: summary)
        XCTAssertTrue(review.suggestions.isEmpty)
        XCTAssertFalse(review.observations.contains { $0.kind == .layoutOperations })
    }

    func testOverlappingOrDifferentScreenWindowsNeverBecomeSaveCandidate() {
        for windows in [[geometry(appA, x: 0, width: 0.75), geometry(appB, x: 0.25, width: 0.75)],
                        [geometry(appA, x: 0, width: 0.5), geometry(appB, x: 0.5, width: 0.5, group: 1)]] {
            var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
            summary.layouts = [AnalysisLayoutCount(id: "repeat", action: "combination", source: "tidest", status: "success",
                count: 10, successfulWindowCount: 20, failedWindowCount: 0, windows: windows)]
            XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
        }
    }

    func testSwitchingRecommendationRequiresRepeatedBothDirectionsAndEnoughObservedUse() {
        var summary = AnalysisDaySummary(dateKey: "2026-11-03", date: date)
        summary.applications = [AnalysisApplicationUsage(application: appA, foregroundSeconds: 600),
                                AnalysisApplicationUsage(application: appB, foregroundSeconds: 600)]
        summary.transitions = [AnalysisTransitionCount(from: appA, to: appB, count: 8)]
        XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
        summary.transitions = [AnalysisTransitionCount(from: appA, to: appB, count: 4),
                               AnalysisTransitionCount(from: appB, to: appA, count: 4)]
        XCTAssertEqual(AnalysisReviewBuilder.make(summary: summary).suggestions.first?.kind, .sideBySide)
        summary.applications[1].foregroundSeconds = 20
        XCTAssertTrue(AnalysisReviewBuilder.make(summary: summary).suggestions.isEmpty)
    }

    func testUploadUsesAllowlistAndKeepsCredentialOutOfBody() throws {
        var report = reviewFixture()
        report.inputFingerprint = "local-only-input-fingerprint"
        let request = try AnalysisReportClient.makeRequest(review: report, configuration: configuration, key: "test-only-key")
        XCTAssertEqual(request.url?.absoluteString, configuration.endpoint)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-only-key")
        let body = try XCTUnwrap(request.httpBody)
        let text = String(decoding: body, as: UTF8.self)
        XCTAssertFalse(text.contains("test-only-key"))
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let messages = try XCTUnwrap(json["messages"] as? [[String: Any]])
        let userJSON = try XCTUnwrap(messages.last?["content"] as? String)
        let input = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(userJSON.utf8)) as? [String: Any])
        XCTAssertEqual(Set(input.keys), ["date", "observations", "suggestions"])
        for forbidden in ["normalizedFrames", "layoutFrames", "inputFingerprint", "windows", "displayGroup", "captureID", "title", "url", "path", "x", "width"] {
            XCTAssertFalse(userJSON.contains("\"\(forbidden)\""), forbidden)
        }
        XCTAssertEqual(json["store"] as? Bool, false)
    }

    func testInvalidEndpointCannotReceiveCredentials() {
        for endpoint in ["http://example.com/v1/chat/completions", "https://user:pass@example.com/v1/chat/completions",
                         "https://example.com/v1/chat/completions?key=secret", "https://example.com/v1/chat/completions#secret",
                         "https://example.com"] {
            XCTAssertThrowsError(try AnalysisReportClient.makeRequest(review: reviewFixture(),
                configuration: AnalysisAPIConfiguration(endpoint: endpoint, model: "configured-model"), key: "test-key"))
        }
    }

    func testUnknownIDsProseDuplicatesMissingEvidenceAndIncompleteResponsesAreRejected() throws {
        let report = reviewFixture()
        let valid = try envelope(["observation_ids": ["fact"], "suggestion_ids": ["candidate"]])
        XCTAssertEqual(try AnalysisReportClient.parseResponse(valid, review: report).suggestionIDs, ["candidate"])
        for selection: [String: Any] in [
            ["observation_ids": ["invented"], "suggestion_ids": []],
            ["observation_ids": ["fact", "fact"], "suggestion_ids": []],
            ["observation_ids": ["other"], "suggestion_ids": ["candidate"]],
            ["observation_ids": ["fact"], "suggestion_ids": ["invented"]],
            ["observation_ids": ["fact"], "suggestion_ids": [], "summary": "You completed a project"]
        ] {
            XCTAssertThrowsError(try AnalysisReportClient.parseResponse(envelope(selection), review: report))
        }
        XCTAssertThrowsError(try AnalysisReportClient.parseResponse(envelope(["observation_ids": ["fact"], "suggestion_ids": []], finish: "length"), review: report))
    }

    func testCredentialsAreScopedToEndpointAndPreviewGenerationCannotReachTransport() throws {
        let store = IntelligentAnalysisStore(persistChanges: false)
        let credentials = AnalysisMemoryKeyStorage()
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false,
            credentials: credentials, client: AnalysisReportClient(transport: { _ in
                XCTFail("Preview must not issue a request")
                throw AnalysisReportError.requestFailed
            }))
        try coordinator.saveConfiguration(endpoint: configuration.endpoint, model: configuration.model, apiKey: "test-key")
        XCTAssertTrue(coordinator.hasAPIKey)
        try coordinator.saveConfiguration(endpoint: "https://different.example/v1/chat/completions", model: configuration.model, apiKey: "")
        XCTAssertFalse(coordinator.hasAPIKey)
        XCTAssertEqual(try credentials.read(endpoint: configuration.endpoint), "test-key")
        coordinator.cloudEnabled = true
        coordinator.generate(for: date)
        XCTAssertEqual(coordinator.messageKey, AnalysisReportError.networkDisabled.messageKey)
        XCTAssertFalse(coordinator.isGenerating)
    }

    func testIgnoredSuggestionReturnsAfterSevenDaysAndNotApplicableLastsLonger() {
        let store = IntelligentAnalysisStore(persistChanges: false)
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false)
        let suggestion = reviewFixture().suggestions[0]
        coordinator.recordFeedback(.ignored, for: suggestion, at: date)
        XCTAssertFalse(coordinator.isSuggestionVisible(suggestion, at: date.addingTimeInterval(6 * 86400)))
        XCTAssertTrue(coordinator.isSuggestionVisible(suggestion, at: date.addingTimeInterval(8 * 86400)))
        coordinator.recordFeedback(.notApplicable, for: suggestion, at: date)
        XCTAssertFalse(coordinator.isSuggestionVisible(suggestion, at: date.addingTimeInterval(30 * 86400)))
        store.deleteHistory()
        XCTAssertTrue(coordinator.isSuggestionVisible(suggestion, at: date))
    }

    func testReviewRetentionIncludesTodayAndPreviousEightyNineDates() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let today = calendar.startOfDay(for: date)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("reviews.json")
        let saved = (0...90).map { offset -> AnalysisDailyReport in
            let day = calendar.date(byAdding: .day, value: -offset, to: today)!
            let components = calendar.dateComponents([.year, .month, .day], from: day)
            let key = String(format: "%04d-%02d-%02d", components.year!, components.month!, components.day!)
            return AnalysisDailyReport(dateKey: key, date: day, generatedAt: day, source: .cloud,
                                       observations: [], suggestions: [])
        }
        let reportsJSON = try JSONSerialization.jsonObject(with: JSONEncoder().encode(saved))
        let archive = try JSONSerialization.data(withJSONObject: ["version": 1, "reports": reportsJSON, "feedback": [:]])
        try archive.write(to: url)
        let suite = "AnalysisReportRetention.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = AnalysisReportCoordinator(store: IntelligentAnalysisStore(persistChanges: false),
            defaults: defaults, persistChanges: true, networkAllowed: false, storageURL: url, calendar: calendar,
            credentials: AnalysisMemoryKeyStorage(), now: { self.date })
        XCTAssertEqual(coordinator.reports.count, 90)
        XCTAssertEqual(coordinator.reports.first?.date, today)
        XCTAssertEqual(coordinator.reports.last?.date, calendar.date(byAdding: .day, value: -89, to: today))
    }

    func testLockedKeychainReportsUnavailableAndKeepsLocalReviewUsable() {
        let store = IntelligentAnalysisStore(persistChanges: false, now: { self.date })
        store.enabled = true
        store.recordForegroundInterval(application: appA, from: date, to: date.addingTimeInterval(600))
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: false,
            credentials: UnavailableAnalysisKeyStorage(), now: { self.date })
        XCTAssertEqual(coordinator.messageKey, AnalysisReportError.keychainUnavailable.messageKey)
        XCTAssertNotEqual(coordinator.messageKey, AnalysisReportError.missingAPIKey.messageKey)
        XCTAssertFalse(coordinator.localReview(for: date).observations.isEmpty)
        XCTAssertFalse(coordinator.isGenerating)
    }

    func testEarlyReviewDoesNotHideNewUsageAndIsRegeneratedAfterDayEnds() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let start = date
        var current = start.addingTimeInterval(600)
        let store = IntelligentAnalysisStore(persistChanges: false, calendar: calendar, now: { current })
        store.enabled = true
        store.recordForegroundInterval(application: appA, from: start, to: current)
        let data = try envelope(["observation_ids": ["foreground:\(appA.bundleIdentifier)"], "suggestion_ids": []])
        let responseURL = URL(string: configuration.endpoint)!
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: true,
            calendar: calendar, credentials: AnalysisMemoryKeyStorage(), client: AnalysisReportClient(transport: { _ in
                (data, HTTPURLResponse(url: responseURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }), now: { current })
        try coordinator.saveConfiguration(endpoint: configuration.endpoint, model: configuration.model, apiKey: "test-key")
        coordinator.cloudEnabled = true
        coordinator.generate(for: start)
        await waitForGeneration(coordinator)
        XCTAssertEqual(coordinator.review(for: start)?.observations.first?.seconds, 600)

        current = current.addingTimeInterval(3600)
        store.recordForegroundInterval(application: appA, from: start.addingTimeInterval(600), to: current)
        XCTAssertNil(coordinator.review(for: start), "The view should use the fresh local review instead of stale cloud facts")
        XCTAssertEqual(coordinator.localReview(for: start).observations.first?.seconds, 4200)
        current = calendar.dateInterval(of: .day, for: start)!.end.addingTimeInterval(60)
        coordinator.checkForDailyReview(now: current)
        XCTAssertTrue(coordinator.isGenerating)
        await waitForGeneration(coordinator)
        XCTAssertEqual(coordinator.review(for: start)?.observations.first?.seconds, 4200)
        coordinator.checkForDailyReview(now: current)
        XCTAssertFalse(coordinator.isGenerating, "A completed daily review must not generate again every minute")

        // Historical reviews remain readable when their detailed buckets expire.
        current = current.addingTimeInterval(31 * 86400)
        store.pruneHistory()
        XCTAssertTrue(store.daySummary(for: start).buckets.isEmpty)
        XCTAssertEqual(coordinator.review(for: start)?.observations.first?.seconds, 4200)
    }

    func testPreMidnightRequestAnsweredNextDayIsStillAnUnfinishedReview() async throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let end = calendar.dateInterval(of: .day, for: date)!.end
        var current = end.addingTimeInterval(-10)
        let store = IntelligentAnalysisStore(persistChanges: false, calendar: calendar, now: { current })
        store.enabled = true
        store.recordForegroundInterval(application: appA, from: current.addingTimeInterval(-600), to: current)
        let started = expectation(description: "Pre-midnight request started")
        let gate = ReportResponseGate()
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: true,
            calendar: calendar, credentials: AnalysisMemoryKeyStorage(), client: AnalysisReportClient(transport: { request in
                started.fulfill()
                return await gate.wait(request)
            }), now: { current })
        try coordinator.saveConfiguration(endpoint: configuration.endpoint, model: configuration.model, apiKey: "test-key")
        coordinator.cloudEnabled = true
        coordinator.generate(for: date)
        await fulfillment(of: [started], timeout: 2)
        current = end.addingTimeInterval(10)
        await gate.finish(data: try envelope(["observation_ids": ["foreground:\(appA.bundleIdentifier)"], "suggestion_ids": []]))
        await waitForGeneration(coordinator)
        XCTAssertLessThan(try XCTUnwrap(coordinator.review(for: date)).generatedAt, end)
        // No next-day request is left pending in this transport: cancellation
        // is tested separately. Here the old result must remain eligible.
        XCTAssertEqual(coordinator.reports.first?.generatedAt, end.addingTimeInterval(-10))
    }

    func testDeletingHistoryDiscardsAnAlreadySentButLateResponse() async throws {
        let store = IntelligentAnalysisStore(persistChanges: false, now: { self.date })
        store.enabled = true
        store.recordForegroundInterval(application: appA, from: date, to: date.addingTimeInterval(600))
        let started = expectation(description: "Request started")
        let finished = expectation(description: "Transport completed")
        let gate = ReportResponseGate()
        let credentials = AnalysisMemoryKeyStorage()
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: true,
            credentials: credentials, client: AnalysisReportClient(transport: { request in
                started.fulfill()
                let result = await gate.wait(request)
                finished.fulfill()
                return result
            }), now: { self.date })
        try coordinator.saveConfiguration(endpoint: configuration.endpoint, model: configuration.model, apiKey: "test-key")
        coordinator.cloudEnabled = true
        coordinator.generate(for: date)
        await fulfillment(of: [started], timeout: 2)
        store.deleteHistory()
        await gate.finish(data: try envelope(["observation_ids": ["foreground:\(appA.bundleIdentifier)"], "suggestion_ids": []]))
        await fulfillment(of: [finished], timeout: 2)
        for _ in 0..<10 { await Task.yield() }
        XCTAssertTrue(coordinator.reports.isEmpty)
        XCTAssertFalse(coordinator.isGenerating)
    }

    func testChangingExclusionsInvalidatesAggregateOnlyCloudReviewWithoutDeletingOtherApps() async throws {
        let store = IntelligentAnalysisStore(persistChanges: false, now: { self.date })
        store.enabled = true
        store.recordForegroundInterval(application: appA, from: date, to: date.addingTimeInterval(600))
        store.recordForegroundInterval(application: appB, from: date.addingTimeInterval(600), to: date.addingTimeInterval(900))
        for application in [appA, appB] {
            store.recordLayoutOutcome(AnalysisLayoutOutcome(action: "single", source: "tidest", status: "success",
                successfulWindowCount: 1, failedWindowCount: 0,
                windows: [geometry(application, x: 0, width: 1)]), at: date)
        }
        let data = try envelope(["observation_ids": ["layout-operations"], "suggestion_ids": []])
        let responseURL = URL(string: configuration.endpoint)!
        let coordinator = AnalysisReportCoordinator(store: store, persistChanges: false, networkAllowed: true,
            credentials: AnalysisMemoryKeyStorage(), client: AnalysisReportClient(transport: { _ in
                (data, HTTPURLResponse(url: responseURL, statusCode: 200, httpVersion: nil, headerFields: nil)!)
            }), now: { self.date })
        try coordinator.saveConfiguration(endpoint: configuration.endpoint, model: configuration.model, apiKey: "test-key")
        coordinator.cloudEnabled = true
        let generated = expectation(description: "Cloud review contains only unattributed aggregate")
        let observation = coordinator.$reports.first(where: { $0.first?.source == .cloud }).sink { _ in generated.fulfill() }
        defer { observation.cancel() }
        coordinator.generate(for: date)
        await fulfillment(of: [generated], timeout: 2)
        let cloud = try XCTUnwrap(coordinator.review(for: date))
        XCTAssertEqual(cloud.observations.count, 1)
        XCTAssertEqual(cloud.observations.first?.kind, .layoutOperations)
        XCTAssertEqual(cloud.observations.first?.count, 2)
        XCTAssertTrue(cloud.observations.first?.applications.isEmpty == true)

        // Pausing/closing collection cancels requests but preserves prior reviews.
        store.paused = true
        XCTAssertNotNil(coordinator.review(for: date))
        store.paused = false
        store.enabled = false
        XCTAssertNotNil(coordinator.review(for: date))
        store.enabled = true
        let ignored = reviewFixture().suggestions[0]
        coordinator.recordFeedback(.ignored, for: ignored, at: date)
        XCTAssertFalse(coordinator.isSuggestionVisible(ignored, at: date))

        store.excludedBundleIDs.insert(appA.bundleIdentifier)
        XCTAssertNil(coordinator.review(for: date))
        XCTAssertTrue(coordinator.reports.isEmpty)
        XCTAssertTrue(coordinator.isSuggestionVisible(ignored, at: date))
        let summary = store.daySummary(for: date)
        XCTAssertEqual(summary.applications.map(\.id), [appB.bundleIdentifier])
        XCTAssertEqual(summary.applications.first?.foregroundSeconds, 300)
        XCTAssertEqual(coordinator.localReview(for: date).observations.first { $0.kind == .layoutOperations }?.count, 1)
    }

    private var configuration: AnalysisAPIConfiguration {
        AnalysisAPIConfiguration(endpoint: "https://models.example/v1/chat/completions", model: "configured-model")
    }

    private func waitForGeneration(_ coordinator: AnalysisReportCoordinator) async {
        guard coordinator.isGenerating else { return }
        let finished = expectation(description: "Review generation finished")
        let observation = coordinator.$isGenerating.dropFirst().first(where: { !$0 }).sink { _ in finished.fulfill() }
        defer { observation.cancel() }
        await fulfillment(of: [finished], timeout: 2)
    }

    private func geometry(_ application: AnalysisApplication, x: Double, width: Double, group: Int = 0) -> AnalysisWindowGeometry {
        AnalysisWindowGeometry(application: application, x: x, y: 0, width: width, height: 1, displayGroup: group, isFocused: false)
    }

    private func layout(source: String, count: Int, action: String = "combination", status: String = "success") -> AnalysisLayoutCount {
        AnalysisLayoutCount(id: "repeat", action: action, source: source, status: status, count: count,
            successfulWindowCount: count * 2, failedWindowCount: 0,
            windows: [geometry(appA, x: 0, width: 0.58), geometry(appB, x: 0.58, width: 0.42)])
    }

    private func reviewFixture() -> AnalysisDailyReport {
        AnalysisDailyReport(dateKey: "2026-11-03", date: date, generatedAt: date, source: .local,
            observations: [AnalysisReviewObservation(id: "fact", kind: .applicationSwitching, applications: [appA, appB], count: 8),
                           AnalysisReviewObservation(id: "other", kind: .applicationForeground, applications: [appA], seconds: 600)],
            suggestions: [AnalysisSuggestion(id: "candidate", kind: .sideBySide, applications: [appA, appB], evidenceIDs: ["fact"],
                normalizedFrames: [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)])])
    }

    private func envelope(_ selection: [String: Any], finish: String = "stop") throws -> Data {
        let content = String(decoding: try JSONSerialization.data(withJSONObject: selection), as: UTF8.self)
        return try JSONSerialization.data(withJSONObject: ["choices": [["finish_reason": finish, "message": ["content": content]]]])
    }
}

@MainActor
private final class UnavailableAnalysisKeyStorage: AnalysisAPIKeyStorage {
    func read(endpoint: String) throws -> String? { throw AnalysisReportError.keychainUnavailable }
    func write(_ value: String, endpoint: String) throws { throw AnalysisReportError.keychainUnavailable }
    func remove(endpoint: String) throws { throw AnalysisReportError.keychainUnavailable }
}

private actor ReportResponseGate {
    private var continuation: CheckedContinuation<(Data, URLResponse), Never>?
    private var request: URLRequest?

    func wait(_ request: URLRequest) async -> (Data, URLResponse) {
        self.request = request
        return await withCheckedContinuation { continuation = $0 }
    }

    func finish(data: Data) {
        guard let request, let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil) else { return }
        continuation?.resume(returning: (data, response))
        continuation = nil
    }
}
