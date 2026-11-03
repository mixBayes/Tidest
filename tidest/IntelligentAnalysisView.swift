import AppKit
import SwiftUI

@MainActor
struct IntelligentAnalysisView: View {
    static let windowSize = CGSize(width: 720, height: 720)
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: IntelligentAnalysisStore
    @ObservedObject var reports: AnalysisReportCoordinator
    var onPreviewSuggestion: (AnalysisSuggestion) -> Bool
    @State private var selectedDayOffset = 0
    @State private var previewMessage: String?
    @State private var showsSettings = false

    init(settings: AppSettings? = nil, store: IntelligentAnalysisStore? = nil,
         reports: AnalysisReportCoordinator? = nil,
         onPreviewSuggestion: @escaping (AnalysisSuggestion) -> Bool = { _ in false }) {
        self.settings = settings ?? .shared
        self.store = store ?? .shared
        self.reports = reports ?? .shared
        self.onPreviewSuggestion = onPreviewSuggestion
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let date = Calendar.current.date(byAdding: .day, value: selectedDayOffset, to: context.date) ?? context.date
            let summary = store.daySummary(for: date)
            let localReport = reports.localReview(for: date)
            let aiReport = reports.review(for: date, languageCode: settings.language.rawValue)
            VStack(spacing: 0) {
                header(date: date)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        usageSection(summary, report: localReport)
                        aiAnalysisSection(aiReport, localReport: localReport, date: date)
                        privacyNote
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 13))
        .frame(minWidth: 660, idealWidth: Self.windowSize.width, minHeight: 520, idealHeight: Self.windowSize.height)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, settings.locale)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("intelligentAnalysisPanel")
        .sheet(isPresented: $showsSettings) {
            VStack(spacing: 0) {
                HStack {
                    Text(settings.text("智能分析设置")).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button(settings.text("完成")) { showsSettings = false }.keyboardShortcut(.defaultAction)
                }.padding(16)
                Divider()
                AnalysisSettingsView(settings: settings, store: store, reports: reports)
            }
            .frame(width: 500, height: 620)
        }
    }

    private func header(date: Date) -> some View {
        let formatted = date.formatted(.dateTime.month().day().weekday(.wide).locale(settings.locale))
        return ZStack(alignment: .trailing) {
            HStack(spacing: 12) {
                dayButton(previous: true)
                Text(formatted).font(.system(size: 19, weight: .semibold))
                    .frame(minWidth: 190)
                    .accessibilityIdentifier("analysisSelectedDate")
                dayButton(previous: false)
            }.frame(maxWidth: .infinity)
            Button { showsSettings = true } label: { Image(systemName: "gearshape") }
                .help(settings.text("智能分析设置"))
                .accessibilityLabel(settings.text("智能分析设置"))
                .accessibilityIdentifier("analysisSettingsButton")
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
        .background(.bar)
    }

    private func dayButton(previous: Bool) -> some View {
        let title = settings.text(previous ? "前一天" : "后一天")
        return Button {
            selectedDayOffset += previous ? -1 : 1
            previewMessage = nil
        } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
        }
        .disabled(previous ? selectedDayOffset == -6 : selectedDayOffset == 0)
        .help(title).accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "analysisPreviousDay" : "analysisNextDay")
    }

    private var statisticsHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                sectionTitle(selectedDayOffset == 0 ? "今日统计" : "当日统计", icon: "chart.bar.fill", color: .accentColor)
                Spacer()
                Label(settings.text(!store.enabled ? "尚未开启统计" : store.paused ? "统计已暂停" : "正在记录使用情况"),
                      systemImage: !store.enabled ? "chart.bar" : store.paused ? "pause.circle" : "circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(store.isCollecting ? Color.accentColor : .secondary)
                    .accessibilityIdentifier("analysisCollectionStatus")
                if store.enabled {
                    Button(settings.text(store.paused ? "继续统计" : "暂停统计")) { store.paused.toggle() }
                        .accessibilityIdentifier("analysisPauseButton")
                } else {
                    Button(settings.text("开启统计")) { store.paused = false; store.enabled = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("analysisEnableButton")
                }
            }
            if !store.enabled {
                Text(settings.text("开启后，会在这台 Mac 上记录打开过的应用和窗口、应用停留时间、应用切换和窗口调整，不记录输入内容或窗口标题。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let error = store.storageError {
                Text(settings.text(error)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("analysisStorageMessage")
            }
        }
    }

    private func usageSection(_ summary: AnalysisDaySummary, report: AnalysisDailyReport) -> some View {
        let applications = summary.applications.filter { $0.foregroundSeconds >= 10 }
            .sorted { $0.foregroundSeconds > $1.foregroundSeconds }
        let states: [(AnalysisObservationState, String)] = [(.idle, "未操作电脑"), (.locked, "锁屏"), (.sleeping, "休眠")]
            .filter { summary.stateSeconds[$0.0.rawValue, default: 0] >= 10 }
        let patterns = report.observations.filter { fact in
            switch fact.kind {
            case .dominantApplication, .distributedUse, .switchingPeriod, .recurringCombination, .repeatedLayout, .stableLayout:
                true
            case .applicationSwitching:
                fact.count >= 8 && !report.observations.contains { $0.kind == .recurringCombination && $0.applications == fact.applications }
            default: false
            }
        }
        return VStack(alignment: .leading, spacing: 20) {
            statisticsHeader
            VStack(alignment: .leading, spacing: 4) {
                Grid(alignment: .topLeading, horizontalSpacing: 18, verticalSpacing: 7) {
                    GridRow {
                        overviewHeading("打开过的应用")
                        overviewHeading("打开过的窗口")
                        overviewHeading("最多同时打开应用")
                        overviewHeading("最多同时打开窗口")
                    }
                    GridRow {
                        overviewValue(optionalCount(summary.openStatistics?.applicationCount), id: "analysisOpenedApplicationCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.windowCount), id: "analysisOpenedWindowCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.peakApplicationCount), id: "analysisPeakApplicationCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.peakWindowCount), id: "analysisPeakWindowCount", prominent: true)
                    }
                    GridRow { Color.clear.frame(height: 7).gridCellColumns(4).accessibilityHidden(true) }
                    GridRow {
                        overviewHeading("统计时长")
                        overviewHeading("应用切换")
                        overviewHeading("Tidest 调整次数")
                        overviewHeading("窗口移动和调整大小")
                    }
                    GridRow {
                        overviewValue(summary.observedSeconds > 0 ? duration(summary.foregroundSeconds) : "—", id: "analysisForegroundTime")
                        overviewValue(summary.observedSeconds > 0 ? count(summary.switchCount) : "—", id: "analysisSwitchCount")
                        overviewValue(summary.isEmpty ? "—" : count(adjustedLayoutCount(summary)), id: "analysisLayoutCount")
                        overviewValue(windowChangeValue(summary), id: "analysisWindowChangeCount")
                    }
                }
                .padding(.vertical, 5)
            }
            Divider()
            AnalysisActivityChart(summary: summary, settings: settings)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                tableHeading("应用明细")
                if applications.isEmpty {
                    Text(settings.text("还没有可显示的应用记录"))
                        .font(.caption).foregroundStyle(.secondary).padding(.vertical, 6)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 24, alignment: .leading), count: 2),
                              alignment: .leading, spacing: 0) {
                        ForEach(applications) { usage in
                            tableRow(usage.application.displayName, duration(usage.foregroundSeconds), id: "analysisApp-" + usage.id)
                        }
                    }
                }
            }
            if !states.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    tableHeading("电脑状态")
                    HStack(alignment: .firstTextBaseline, spacing: 20) {
                        ForEach(states, id: \.0.rawValue) { state, title in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(settings.text(title)).foregroundStyle(.secondary)
                                Text(duration(summary.stateSeconds[state.rawValue, default: 0]))
                                    .monospacedDigit()
                                    .accessibilityIdentifier("analysisState-" + state.rawValue)
                            }
                        }
                    }
                }
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(settings.text("统计摘要")).font(.subheadline.weight(.semibold))
                VStack(alignment: .leading, spacing: 5) {
                    if patterns.isEmpty {
                        Text(settings.text("还没有可显示的统计摘要")).foregroundStyle(.secondary)
                    }
                    ForEach(patterns) { observation in Text(observation.text(using: settings)) }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.accessibilityElement(children: .contain)
             .accessibilityIdentifier("analysisLocalSummary")
        }
        .padding(18)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.09)) }
    }

    private func tableHeading(_ key: String) -> some View {
        Text(settings.text(key)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            .padding(.bottom, 4)
    }

    private func overviewHeading(_ key: String) -> some View {
        Text(settings.text(key)).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func overviewValue(_ value: String, id: String, prominent: Bool = false) -> some View {
        Text(value).font(.system(size: prominent ? 25 : 14, weight: .medium)).monospacedDigit()
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier(id)
    }

    private func tableRow(_ title: String, _ value: String, id: String) -> some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(title).lineLimit(2)
                Spacer(minLength: 0)
                Text(value).monospacedDigit().fixedSize().accessibilityIdentifier(id)
            }.padding(.vertical, 5)
            Divider()
        }
    }

    private func optionalCount(_ value: Int?) -> String { value.map { $0.formatted(.number.locale(settings.locale)) } ?? "—" }

    private func aiAnalysisSection(_ report: AnalysisDailyReport?, localReport: AnalysisDailyReport, date: Date) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                sectionTitle("AI 分析", icon: "sparkles", color: .indigo)
                Spacer()
                if reports.isGenerating {
                    ProgressView().controlSize(.small)
                    Text(settings.text("正在生成回顾…")).font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Button(settings.text(report == nil ? "生成回顾" : "重新生成")) {
                        reports.generate(for: date, languageCode: settings.language.rawValue)
                    }
                        .disabled(!reports.canGenerateReview)
                        .accessibilityIdentifier("analysisGenerateReview")
                }
            }
            if let report {
                let analysis = report.analysisTexts(using: settings)
                if !analysis.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(analysis.enumerated()), id: \.offset) { _, text in
                            Text(text).fixedSize(horizontal: false, vertical: true)
                        }
                    }.accessibilityIdentifier("analysisReviewUsageState")
                }
            } else if !reports.isGenerating {
                Text(settings.text("尚未生成 AI 分析")).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let prerequisite = reports.generationPrerequisiteKey {
                Text(settings.text(prerequisite))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let message = reports.messageKey {
                Text(settings.text(message)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("analysisReviewMessage")
            }
            let suggestionReport = report ?? localReport
            if !suggestionReport.suggestions.isEmpty {
                Divider()
                suggestionsSection(suggestionReport)
            }
        }
        .padding(16)
        .background(Color.indigo.opacity(0.065), in: RoundedRectangle(cornerRadius: 12))
        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.indigo.opacity(0.16)) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("analysisAIReview")
    }

    private func suggestionsSection(_ report: AnalysisDailyReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.text(report.source == .local ? "本机布局建议" : "建议")).font(.system(size: 13, weight: .semibold))
            ForEach(report.suggestions) { suggestion in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 14) {
                        layoutPreview(suggestion.normalizedFrames.isEmpty && suggestion.kind == .sideBySide
                            ? [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
                            : suggestion.normalizedFrames)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(settings.text(suggestion.titleKey)).font(.system(size: 13, weight: .semibold))
                            Text(suggestion.applications.map(\.displayName).joined(separator: " · "))
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                            Text(settings.text(suggestion.reasonKey)).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 10) {
                        Button(settings.text("预览布局")) {
                            previewMessage = onPreviewSuggestion(suggestion) ? nil : "请先完成或取消当前的窗口排列，再打开新预览。"
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("analysisPreviewSuggestion")
                        Button(settings.text("7 天内不再提醒")) { reports.recordFeedback(.ignored, for: suggestion) }
                        Button(settings.text("90 天内不再提醒")) { reports.recordFeedback(.notApplicable, for: suggestion) }
                        Spacer()
                    }
                    DisclosureGroup(settings.text("推荐原因")) {
                        ForEach(report.observations.filter { suggestion.evidenceIDs.contains($0.id) }) { evidence in
                            Text(evidence.text(using: settings)).font(.caption).foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(12)
                .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
            }
            Text(settings.text("预览后选择窗口，确认后才会调整。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
            if let previewMessage {
                Text(settings.text(previewMessage)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var privacyNote: some View {
        Label(settings.text("统计保存在这台 Mac；开启模型分析后，会向所选服务发送必要的使用汇总。"), systemImage: "lock")
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionTitle(_ key: String, icon: String, color: Color) -> some View {
        Label {
            Text(settings.text(key)).font(.system(size: 16, weight: .semibold))
        } icon: {
            Image(systemName: icon).foregroundStyle(color)
        }
    }

    private func layoutPreview(_ frames: [CGRect]) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: 5).fill(.primary.opacity(0.04))
                ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color.accentColor.opacity(index.isMultiple(of: 2) ? 0.22 : 0.12))
                        .frame(width: max(0, frame.width * geometry.size.width - 4), height: max(0, frame.height * geometry.size.height - 4))
                        .offset(x: frame.minX * geometry.size.width + 2, y: frame.minY * geometry.size.height + 2)
                }
            }
        }.frame(width: 92, height: 58).accessibilityHidden(true)
    }

    private func duration(_ seconds: TimeInterval) -> String { AnalysisDisplayFormatting.duration(seconds, locale: settings.locale) }
    private func count(_ value: Int) -> String { settings.text("%@ 次", value.formatted(.number.locale(settings.locale))) }
    private func windowChangeValue(_ summary: AnalysisDaySummary) -> String {
        if summary.observedWindowChangeCount > 0 { return count(summary.observedWindowChangeCount) }
        return selectedDayOffset == 0 && store.windowStatisticsAvailable && !summary.isEmpty ? count(0) : "—"
    }
    private func adjustedLayoutCount(_ summary: AnalysisDaySummary) -> Int {
        summary.layouts.filter { $0.action != "undo" && $0.successfulWindowCount > 0 }.reduce(0) { $0 + $1.count }
    }
}

nonisolated enum AnalysisDisplayFormatting {
    static func list(_ items: [String], locale: Locale) -> String {
        let formatter = ListFormatter()
        formatter.locale = locale
        return formatter.string(from: items) ?? items.joined(separator: ", ")
    }

    static func duration(_ seconds: TimeInterval, locale: Locale) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.allowedUnits = [.minute]
        formatter.unitsStyle = .full
        if seconds > 0 && seconds < 60 {
            return formatter.string(from: 60).map { "< " + $0 } ?? "—"
        }
        return formatter.string(from: floor(seconds / 60) * 60) ?? "—"
    }
}
