import AppKit
import SwiftUI

@MainActor
struct GlobalUsageStatisticsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: GlobalUsageStore
    @State private var selectedDayOffset = 0
    @State private var showsSettings = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let date = Calendar.current.date(byAdding: .day, value: selectedDayOffset, to: context.date) ?? context.date
            let summary = store.daySummary(for: date)
            VStack(spacing: 0) {
                header(date: date)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        usageSection(summary)
                        privacyNote
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 13))
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, settings.locale)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("globalUsageStatisticsPanel")
        .sheet(isPresented: $showsSettings) {
            VStack(spacing: 0) {
                HStack {
                    Text(settings.text("全局统计设置")).font(.system(size: 14, weight: .semibold))
                    Spacer()
                    Button(settings.text("完成")) { showsSettings = false }.keyboardShortcut(.defaultAction)
                }.padding(16)
                Divider()
                GlobalUsageSettingsView(settings: settings, store: store)
            }
            .frame(width: 500, height: 500)
        }
    }

    private func header(date: Date) -> some View {
        let formatted = date.formatted(.dateTime.month().day().weekday(.wide).locale(settings.locale))
        return ZStack(alignment: .trailing) {
            HStack(spacing: 12) {
                dayButton(previous: true)
                Text(formatted).font(.system(size: 19, weight: .semibold))
                    .frame(minWidth: 190)
                    .accessibilityIdentifier("globalUsageSelectedDate")
                dayButton(previous: false)
            }.frame(maxWidth: .infinity)
            Button { showsSettings = true } label: { Image(systemName: "gearshape") }
                .help(settings.text("全局统计设置"))
                .accessibilityLabel(settings.text("全局统计设置"))
                .accessibilityIdentifier("globalUsageSettingsButton")
        }
        .padding(.horizontal, 22).padding(.vertical, 12)
        .background(.bar)
    }

    private func dayButton(previous: Bool) -> some View {
        let title = settings.text(previous ? "前一天" : "后一天")
        return Button {
            selectedDayOffset += previous ? -1 : 1
        } label: {
            Image(systemName: previous ? "chevron.left" : "chevron.right")
        }
        .disabled(previous ? selectedDayOffset == -6 : selectedDayOffset == 0)
        .help(title).accessibilityLabel(title)
        .accessibilityIdentifier(previous ? "globalUsagePreviousDay" : "globalUsageNextDay")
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
                    .accessibilityIdentifier("globalUsageCollectionStatus")
                if store.enabled {
                    Button(settings.text(store.paused ? "继续统计" : "暂停统计")) { store.paused.toggle() }
                        .accessibilityIdentifier("globalUsagePauseButton")
                } else {
                    Button(settings.text("开启统计")) { store.paused = false; store.enabled = true }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("globalUsageEnableButton")
                }
            }
            if !store.enabled {
                Text(settings.text("开启后，会在这台 Mac 上记录打开过的应用和窗口、应用停留时间、应用切换和窗口调整，不记录输入内容或窗口标题。"))
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
            if let error = store.storageError {
                Text(settings.text(error)).font(.system(size: 12)).foregroundStyle(.secondary)
                    .accessibilityIdentifier("globalUsageStorageMessage")
            }
        }
    }

    private func usageSection(_ summary: UsageDaySummary) -> some View {
        let applications = summary.applications.filter { $0.foregroundSeconds >= 10 }
            .sorted { $0.foregroundSeconds == $1.foregroundSeconds ? $0.id < $1.id : $0.foregroundSeconds > $1.foregroundSeconds }
        let states: [(UsageObservationState, String)] = [(.idle, "未操作电脑"), (.locked, "锁屏"), (.sleeping, "休眠")]
            .filter { summary.stateSeconds[$0.0.rawValue, default: 0] >= 10 }
        let switchPairs = summary.switchingPairs
        let busiestPeriod = summary.halfHourSummaries().max { $0.switchCount < $1.switchCount }
        var summaryLines: [String] = []
        if let topApp = applications.first, summary.foregroundSeconds > 0 {
            let share = topApp.foregroundSeconds / summary.foregroundSeconds
            let percent = share.formatted(.percent.precision(.fractionLength(0)).locale(settings.locale))
            summaryLines.append(settings.text("在记录到的应用使用时间里，%@ 占了约 %@。", topApp.application.displayName, percent))
        }
        if let busiestPeriod, busiestPeriod.switchCount >= 4 {
            let format = Date.FormatStyle.dateTime.hour().minute().locale(settings.locale)
            summaryLines.append(settings.text("%@–%@ 切换应用最频繁，共 %@ 次。",
                busiestPeriod.start.formatted(format),
                busiestPeriod.start.addingTimeInterval(1800).formatted(format),
                busiestPeriod.switchCount.formatted(.number.locale(settings.locale))))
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
                        overviewValue(optionalCount(summary.openStatistics?.applicationCount), id: "globalUsageOpenedApplicationCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.windowCount), id: "globalUsageOpenedWindowCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.peakApplicationCount), id: "globalUsagePeakApplicationCount", prominent: true)
                        overviewValue(optionalCount(summary.openStatistics?.peakWindowCount), id: "globalUsagePeakWindowCount", prominent: true)
                    }
                    GridRow { Color.clear.frame(height: 7).gridCellColumns(4).accessibilityHidden(true) }
                    GridRow {
                        overviewHeading("统计时长")
                        overviewHeading("应用切换")
                        overviewHeading("Tidest 调整次数")
                        overviewHeading("窗口移动和调整大小")
                    }
                    GridRow {
                        overviewValue(summary.observedSeconds > 0 ? duration(summary.foregroundSeconds) : "—", id: "globalUsageForegroundTime")
                        overviewValue(summary.observedSeconds > 0 ? count(summary.switchCount) : "—", id: "globalUsageSwitchCount")
                        overviewValue(summary.isEmpty ? "—" : count(adjustedLayoutCount(summary)), id: "globalUsageLayoutCount")
                        overviewValue(windowChangeValue(summary), id: "globalUsageWindowChangeCount")
                    }
                }
                .padding(.vertical, 5)
            }
            Divider()
            UsageActivityChart(summary: summary, settings: settings)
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
                            tableRow(usage.application.displayName, duration(usage.foregroundSeconds), id: "globalUsageApp-" + usage.id)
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
                                    .accessibilityIdentifier("globalUsageState-" + state.rawValue)
                            }
                        }
                    }
                }
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(settings.text("统计摘要")).font(.subheadline.weight(.semibold))
                if summaryLines.isEmpty {
                    Text(settings.text("还没有可显示的统计摘要")).foregroundStyle(.secondary)
                } else {
                    Text(verbatim: summaryLines.joined(separator: "\n"))
                        .lineSpacing(5)
                        .textSelection(.enabled)
                }
            }.accessibilityElement(children: .contain)
             .accessibilityIdentifier("globalUsageLocalSummary")
            if !switchPairs.isEmpty {
                DisclosureGroup(settings.text("当天应用切换明细")) {
                    ForEach(switchPairs) { pair in
                        tableRow(pair.applications.map(\.displayName).joined(separator: " ↔ "),
                                 count(pair.count), id: pair.id)
                    }
                }
            }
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

    private var privacyNote: some View {
        Label(settings.text("使用统计仅保存在这台 Mac 上。"), systemImage: "lock")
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

    private func duration(_ seconds: TimeInterval) -> String { UsageDisplayFormatting.duration(seconds, locale: settings.locale) }
    private func count(_ value: Int) -> String { settings.text("%@ 次", value.formatted(.number.locale(settings.locale))) }
    private func windowChangeValue(_ summary: UsageDaySummary) -> String {
        if summary.observedWindowChangeCount > 0 { return count(summary.observedWindowChangeCount) }
        return selectedDayOffset == 0 && store.windowStatisticsAvailable && !summary.isEmpty ? count(0) : "—"
    }
    private func adjustedLayoutCount(_ summary: UsageDaySummary) -> Int {
        summary.layouts.filter { $0.action != "undo" && $0.successfulWindowCount > 0 }.reduce(0) { $0 + $1.count }
    }
}

nonisolated enum UsageDisplayFormatting {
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
