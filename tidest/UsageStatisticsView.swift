import AppKit
import Charts
import SwiftUI

@MainActor
struct UsageStatisticsView: View {
    static let windowSize = CGSize(width: 480, height: 400)
    static let globalWindowSize = CGSize(width: 720, height: 720)
    private static let headerHeight: CGFloat = 53
    @ObservedObject var settings: AppSettings
    @ObservedObject var statistics: UsageStatisticsStore
    @ObservedObject var globalUsage: GlobalUsageStore
    var onPreferredSizeChange: (CGSize, Bool) -> Void = { _, _ in }
    @State private var showsGlobalUsage = ProcessInfo.processInfo.arguments.contains("--ui-preview-global-usage")
    @State private var operationHeight: CGFloat?
    @Namespace private var tabSelection
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    @Environment(\.colorScheme) private var colorScheme

    private var preferredSize: CGSize? {
        if showsGlobalUsage { return Self.globalWindowSize }
        return operationHeight.map { CGSize(width: Self.windowSize.width, height: $0 + Self.headerHeight) }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                tab("Tidest 操作", global: false, identifier: "statisticsActionsTab")
                tab("全局使用", global: true, identifier: "statisticsGlobalTab")
            }
            .padding(3)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("statisticsTabs")
            .onKeyPress(.leftArrow) { showsGlobalUsage = false; return .handled }
            .onKeyPress(.rightArrow) { showsGlobalUsage = true; return .handled }
            Divider()
            ZStack(alignment: .top) {
                if showsGlobalUsage {
                    GlobalUsageStatisticsView(settings: settings, store: globalUsage)
                        .frame(minWidth: 660, idealWidth: Self.globalWindowSize.width,
                               minHeight: 520 - Self.headerHeight,
                               idealHeight: Self.globalWindowSize.height - Self.headerHeight)
                        .transition(.opacity)
                } else {
                    TidestOperationStatisticsView(settings: settings, statistics: statistics)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { operationHeight = $0 }
                        .frame(maxWidth: .infinity)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .clipped()
            .animation(reducesMotion ? nil : .easeInOut(duration: 0.18), value: showsGlobalUsage)
        }
        .frame(minWidth: Self.windowSize.width, idealWidth: showsGlobalUsage ? Self.globalWindowSize.width : Self.windowSize.width)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, settings.locale)
        .onChange(of: preferredSize, initial: true) { _, size in
            if let size { onPreferredSizeChange(size, showsGlobalUsage) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("usageStatisticsPanel")
    }

    private func tab(_ title: String, global: Bool, identifier: String) -> some View {
        let selected = showsGlobalUsage == global
        return Button { showsGlobalUsage = global } label: {
            Text(settings.text(title))
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(selected ? .primary : .secondary)
                .frame(width: 116, height: 26)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 6)
                            .fill(colorScheme == .dark ? Color.white.opacity(0.12) : Color(nsColor: .controlBackgroundColor))
                            .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                            .matchedGeometryEffect(id: "selection", in: tabSelection)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier(identifier)
        .animation(reducesMotion ? nil : .easeInOut(duration: 0.18), value: showsGlobalUsage)
    }
}

@MainActor
private struct TidestOperationStatisticsView: View {
    static let windowSize = CGSize(width: 480, height: 340)
    @ObservedObject var settings: AppSettings
    @ObservedObject var statistics: UsageStatisticsStore
    @State private var hoveredDate: Date?
    @State private var showsExplanation = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { _ in
            // Read the clock on updates too, so a use just after midnight is
            // reflected immediately, before the next periodic refresh.
            content(on: Date())
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 16)
        .frame(width: Self.windowSize.width)
        .fixedSize(horizontal: false, vertical: true)
        .background(Color(nsColor: .windowBackgroundColor))
        .environment(\.locale, settings.locale)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("tidestOperationStatisticsPanel")
    }

    private func content(on date: Date) -> some View {
        let days = statistics.lastSevenDays(endingAt: date)
        let selected = days.first { Calendar.current.isDate($0.date, inSameDayAs: hoveredDate ?? date) }
            ?? days.last!
        let step = max(1, Int(ceil(Double(days.map(\.count).max() ?? 0) / 2)))
        let ticks = [0, step, step * 2]
        return VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(settings.text("今日使用"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(number(statistics.count(on: date)))
                        .font(.system(size: 40, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("statisticsToday")
                }
                Spacer(minLength: 24)
                VStack(alignment: .trailing, spacing: 7) {
                    Text(settings.text("累计使用"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Text(number(statistics.totalCount))
                        .font(.system(size: 22, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.7)
                        .accessibilityIdentifier("statisticsTotal")
                }
                .padding(.bottom, 5)
            }

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(settings.text("最近 7 天")).font(.system(size: 12, weight: .medium))
                    Spacer()
                    Text(settings.text("%@ · %@ 次", shortDate(selected.date), number(selected.count)))
                        .font(.system(size: 11)).monospacedDigit().foregroundStyle(.secondary)
                        .accessibilityIdentifier("statisticsSelectedDay")
                }
                Chart(days) { day in
                    BarMark(x: .value(settings.text("日期"), day.date),
                            y: .value(settings.text("使用次数"), day.count), width: .fixed(28))
                        .cornerRadius(4)
                        .foregroundStyle(day.id == selected.id ? Color.accentColor : Color.accentColor.opacity(0.25))
                        .accessibilityLabel(fullDate(day.date))
                        .accessibilityValue(settings.text("%@ 次", number(day.count)))
                }
                .chartXScale(range: .plotDimension(startPadding: 18, endPadding: 18))
                .chartYScale(domain: 0...(step * 2))
                .chartXAxis {
                    AxisMarks(values: days.map(\.date)) { value in
                        AxisValueLabel(centered: false, anchor: .top, collisionResolution: .disabled) {
                            if let date = value.as(Date.self) {
                                Text(date.formatted(.dateTime.month(.twoDigits).day(.twoDigits).locale(settings.locale)))
                                    .font(.system(size: 10))
                            }
                        }
                    }
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: ticks) { value in
                        AxisGridLine().foregroundStyle(.primary.opacity(0.055))
                        AxisValueLabel {
                            if let count = value.as(Int.self) { Text(number(count)) }
                        }
                    }
                }
                .chartOverlay { proxy in
                    GeometryReader { geometry in
                        Color.clear.contentShape(Rectangle())
                            .accessibilityHidden(true)
                            .onContinuousHover { phase in
                                switch phase {
                                case .active(let location):
                                    guard let frame = proxy.plotFrame,
                                          geometry[frame].contains(location),
                                          let date: Date = proxy.value(atX: location.x - geometry[frame].minX) else {
                                        hoveredDate = nil
                                        return
                                    }
                                    hoveredDate = days.min {
                                        abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date))
                                    }?.date
                                case .ended: hoveredDate = nil
                                }
                            }
                    }
                }
                .frame(height: 144)
                .accessibilityIdentifier("statisticsChart")
            }

            VStack(spacing: 12) {
                Divider().overlay(.primary.opacity(0.03))
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(settings.text("仅本机保存"))
                    Text("·").accessibilityHidden(true)
                    Text(settings.text("始于 %@", statistics.startedAt.formatted(.dateTime
                        .year().month(.twoDigits).day(.twoDigits).locale(settings.locale))))
                    Spacer(minLength: 8)
                    Button { showsExplanation.toggle() } label: {
                        Image(systemName: "info.circle")
                            .font(.system(size: 12))
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(settings.text("统计说明"))
                    .accessibilityLabel(settings.text("统计说明"))
                    .accessibilityIdentifier("statisticsExplanation")
                    .popover(isPresented: $showsExplanation, arrowEdge: .bottom) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(settings.text("统计说明"))
                                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                            Text(settings.text("切换窗口、单窗布局、组合布局、停靠窗口和截图，每按一次快捷键计一次。"))
                            Text(settings.text("无需继续操作；取消或失败也计入，后续操作不重复计数。"))
                            Text(settings.text("从 %@ 开始统计，仅保存在这台 Mac 上。", fullDate(statistics.startedAt)))
                        }
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(width: 260, alignment: .leading)
                        .padding(16)
                        .environment(\.locale, settings.locale)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("statisticsExplanationPanel")
                    }
                }
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func number(_ value: Int) -> String { value.formatted(.number.locale(settings.locale)) }
    private func shortDate(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().locale(settings.locale))
    }
    private func fullDate(_ date: Date) -> String {
        date.formatted(.dateTime.year().month().day().locale(settings.locale))
    }
}
