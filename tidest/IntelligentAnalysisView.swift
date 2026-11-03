import AppKit
import SwiftUI

@MainActor
struct IntelligentAnalysisView: View {
    static let windowSize = CGSize(width: 720, height: 640)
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
            let report = reports.review(for: date) ?? reports.localReview(for: date)
            VStack(spacing: 0) {
                header(now: context.date)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        collectionStatus
                        usageSection(summary)
                        reviewSection(report, date: date)
                        suggestionsSection(report)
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

    private func header(now: Date) -> some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(settings.text("智能分析")).font(.system(size: 20, weight: .semibold))
                Text(settings.text("了解使用习惯，少做重复整理"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Picker(settings.text("日期"), selection: $selectedDayOffset) {
                ForEach((-6...0).reversed(), id: \.self) { offset in
                    let date = Calendar.current.date(byAdding: .day, value: offset, to: now) ?? now
                    Text(offset == 0 ? settings.text("今天") : date.formatted(.dateTime.month().day().locale(settings.locale)))
                        .tag(offset)
                }
            }
            .labelsHidden().frame(width: 120)
            .accessibilityLabel(settings.text("日期"))
            .accessibilityIdentifier("analysisDatePicker")
            Button { showsSettings = true } label: { Image(systemName: "gearshape") }
                .help(settings.text("智能分析设置"))
                .accessibilityLabel(settings.text("智能分析设置"))
                .accessibilityIdentifier("analysisSettingsButton")
        }.padding(.horizontal, 22).padding(.vertical, 16)
    }

    private var collectionStatus: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(settings.text(!store.enabled ? "尚未开启统计" : store.paused ? "统计已暂停" : "正在记录使用情况"),
                      systemImage: !store.enabled ? "chart.bar" : store.paused ? "pause.circle" : "circle.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(store.isCollecting ? Color.accentColor : .secondary)
                    .accessibilityIdentifier("analysisCollectionStatus")
                Spacer()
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
                Text(settings.text("开启后，在这台 Mac 上统计应用使用和窗口调整；不会记录输入内容或窗口标题。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let error = store.storageError {
                Text(settings.text(error)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("analysisStorageMessage")
            }
        }
        .padding(14)
        .background(Color.accentColor.opacity(0.055), in: RoundedRectangle(cornerRadius: 10))
    }

    private func usageSection(_ summary: AnalysisDaySummary) -> some View {
        section(selectedDayOffset == 0 ? "今日使用" : "当日使用") {
            HStack(alignment: .top, spacing: 28) {
                metric("应用前台时长", value: summary.observedSeconds > 0 ? duration(summary.foregroundSeconds) : "—", identifier: "analysisForegroundTime")
                metric("应用切换", value: summary.observedSeconds > 0 ? number(summary.switchCount) : "—", identifier: "analysisSwitchCount")
                metric("布局调整", value: summary.isEmpty ? "—" : number(adjustedLayoutCount(summary)), identifier: "analysisLayoutCount")
                metric("窗口变化", value: windowChangeValue(summary), identifier: "analysisWindowChangeCount")
            }
            Text(settings.text("前台停留包含阅读和等待，不代表有效工作时间。布局调整只计实际结果，快捷键次数见“操作统计”。"))
                .font(.system(size: 11)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if selectedDayOffset == 0 && store.enabled && !store.windowStatisticsAvailable {
                Text(settings.text("当前无法记录窗口变化，应用使用统计仍可继续。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("analysisWindowAvailability")
            }
            if summary.applications.isEmpty {
                emptyState("还没有应用使用记录", detail: "统计开始后，使用一会儿电脑再来查看。")
            } else {
                VStack(spacing: 10) {
                    ForEach(summary.applications.sorted { $0.foregroundSeconds > $1.foregroundSeconds }.prefix(8)) { usage in
                        HStack {
                            Text(usage.application.name).lineLimit(1)
                            Spacer()
                            Text(duration(usage.foregroundSeconds)).monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }.padding(.top, 4)
            }
            if !summary.stateSeconds.isEmpty {
                Divider()
                let states: [(AnalysisObservationState, String)] = [(.idle, "无输入活动"), (.locked, "锁屏"), (.sleeping, "休眠"), (.unavailable, "未能采集")]
                HStack(spacing: 18) {
                    ForEach(states, id: \.0.rawValue) { state, title in
                        let seconds = summary.stateSeconds[state.rawValue]
                        VStack(alignment: .leading, spacing: 3) {
                            Text(settings.text(title)).font(.system(size: 10)).foregroundStyle(.secondary)
                            Text(seconds.map(duration) ?? "—").font(.system(size: 12)).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                Text(settings.text("无输入活动可能是在阅读或开会；“—”表示没有可用记录。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    private func reviewSection(_ report: AnalysisDailyReport, date: Date) -> some View {
        section("每日回顾") {
            HStack {
                Label(settings.text(report.source == .cloud ? "云端分析" : "本机统计回顾"),
                      systemImage: report.source == .cloud ? "cloud" : "desktopcomputer")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                if reports.isGenerating {
                    ProgressView().controlSize(.small)
                    Text(settings.text("正在生成回顾…")).font(.system(size: 12)).foregroundStyle(.secondary)
                } else {
                    Button(settings.text("生成回顾")) { reports.generate(for: date) }
                        .disabled(!reports.cloudEnabled || !store.enabled)
                        .accessibilityIdentifier("analysisGenerateReview")
                }
            }
            if report.observations.isEmpty {
                emptyState("还没有足够的数据生成回顾", detail: "有了使用记录后，这里会显示主要应用和反复出现的使用模式。")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(report.observations) { observation in
                        Text(observation.text(using: settings))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !reports.cloudEnabled && report.source == .local {
                Text(settings.text("当前只显示本机统计。需要云端分析时，可在智能分析设置中单独开启。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let message = reports.messageKey {
                Text(settings.text(message)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("analysisReviewMessage")
            }
        }
    }

    private func suggestionsSection(_ report: AnalysisDailyReport) -> some View {
        section("布局建议") {
            if report.suggestions.isEmpty {
                emptyState("暂时没有布局建议", detail: "只有发现重复出现的模式时才会建议，不会为了凑数推荐。")
            } else {
                ForEach(report.suggestions) { suggestion in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .top, spacing: 14) {
                            layoutPreview(suggestion.normalizedFrames.isEmpty && suggestion.kind == .sideBySide
                                ? [CGRect(x: 0, y: 0, width: 0.5, height: 1), CGRect(x: 0.5, y: 0, width: 0.5, height: 1)]
                                : suggestion.normalizedFrames)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(settings.text(suggestion.titleKey)).font(.system(size: 13, weight: .semibold))
                                Text(suggestion.applications.map(\.name).joined(separator: " · "))
                                    .font(.system(size: 12)).foregroundStyle(.secondary)
                                Text(settings.text(suggestion.reasonKey)).font(.system(size: 12)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        HStack(spacing: 10) {
                            Button(settings.text("预览布局")) {
                                previewMessage = onPreviewSuggestion(suggestion) ? nil : "请先关闭正在编辑的布局后再试。"
                            }
                            .buttonStyle(.borderedProminent)
                            .accessibilityIdentifier("analysisPreviewSuggestion")
                            Button(settings.text("忽略")) { reports.recordFeedback(.ignored, for: suggestion) }
                            Button(settings.text("不适用")) { reports.recordFeedback(.notApplicable, for: suggestion) }
                            Spacer()
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(settings.text("建议依据")).font(.system(size: 10, weight: .medium)).foregroundStyle(.secondary)
                            ForEach(report.observations.filter { suggestion.evidenceIDs.contains($0.id) }) { evidence in
                                Text(evidence.text(using: settings)).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(12)
                    .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 8))
                }
                Text(settings.text("先选择要排列的窗口，再确认应用。预览不会移动窗口，也不会覆盖已保存的布局。"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            if let previewMessage {
                Text(settings.text(previewMessage)).font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private var privacyNote: some View {
        Label(settings.text("统计保存在本机；输入内容、窗口标题、网址和截图不会用于分析。"), systemImage: "lock")
            .font(.system(size: 11)).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.text(title)).font(.system(size: 15, weight: .semibold))
            content()
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func metric(_ title: String, value: String, identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(settings.text(title)).font(.system(size: 11)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 25, weight: .medium, design: .rounded)).monospacedDigit()
                .accessibilityIdentifier(identifier)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func emptyState(_ title: String, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(settings.text(title)).font(.system(size: 12))
            Text(settings.text(detail)).font(.system(size: 11)).foregroundStyle(.secondary)
        }.padding(.vertical, 6)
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
    private func number(_ value: Int) -> String { value.formatted(.number.locale(settings.locale)) }
    private func windowChangeValue(_ summary: AnalysisDaySummary) -> String {
        if summary.observedWindowChangeCount > 0 { return number(summary.observedWindowChangeCount) }
        return selectedDayOffset == 0 && store.windowStatisticsAvailable && !summary.isEmpty ? number(0) : "—"
    }
    private func adjustedLayoutCount(_ summary: AnalysisDaySummary) -> Int {
        summary.layouts.filter { $0.action != "undo" && $0.successfulWindowCount > 0 }.reduce(0) { $0 + $1.count }
    }
}

nonisolated enum AnalysisDisplayFormatting {
    static func duration(_ seconds: TimeInterval, locale: Locale) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "—" }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = locale
        formatter.calendar = calendar
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : seconds >= 60 ? [.minute] : [.second]
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? "—"
    }
}
