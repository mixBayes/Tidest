import Charts
import SwiftUI

nonisolated enum AnalysisActivityMetric: String, CaseIterable, Identifiable, Sendable {
    case opened, concurrent, duration, switches
    var id: String { rawValue }
    var titleKey: String {
        switch self {
        case .opened: "应用与窗口"
        case .concurrent: "同时打开"
        case .duration: "停留时间"
        case .switches: "应用切换"
        }
    }
    var unitKey: String {
        switch self {
        case .opened, .concurrent: "数量"
        case .duration: "分钟"
        case .switches: "次数"
        }
    }
    var seriesKeys: [String] {
        switch self {
        case .opened, .concurrent: ["应用", "窗口"]
        case .duration, .switches: [titleKey]
        }
    }
    func values(in period: AnalysisHalfHourSummary?) -> [Double?] {
        guard let period else { return Array(repeating: nil, count: seriesKeys.count) }
        switch self {
        case .opened:
            return [period.openStatistics.map { Double($0.applicationCount) }, period.openStatistics?.windowCount.map(Double.init)]
        case .concurrent:
            return [period.openStatistics.map { Double($0.peakApplicationCount) }, period.openStatistics?.peakWindowCount.map(Double.init)]
        case .duration:
            return [period.observedSeconds > 0 ? period.foregroundSeconds / 60 : nil]
        case .switches:
            return [period.observedSeconds > 0 || period.switchCount > 0 ? Double(period.switchCount) : nil]
        }
    }
}

nonisolated struct AnalysisActivityBin: Identifiable, Sendable {
    let start: Date
    let end: Date
    let values: [Double?]
    var id: Date { start }
    var midpoint: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }

    // Explicit time bounds keep a single observed bin half an hour wide.
    // They also keep the two independent quantities side by side, not stacked.
    func barInterval(for series: Int) -> DateInterval {
        let slot = 0.8 / Double(values.count)
        let duration = end.timeIntervalSince(start)
        return DateInterval(start: start.addingTimeInterval(duration * (0.12 + Double(series) * slot)),
                            end: start.addingTimeInterval(duration * (0.08 + Double(series + 1) * slot)))
    }
}

nonisolated struct AnalysisActivityChartData: Sendable {
    let day: DateInterval
    let bins: [AnalysisActivityBin]
    let axisDates: [Date]
    let step: Double
    let upperBound: Double
    var ticks: [Double] { Array(stride(from: 0, through: upperBound, by: step)) }
    var hasValues: Bool { bins.contains { $0.values.contains { $0 != nil } } }

    init(summary: AnalysisDaySummary, metric: AnalysisActivityMetric, now: Date, calendar: Calendar = .current) {
        let day = calendar.dateInterval(of: .day, for: summary.date)!
        self.day = day
        let periods = Dictionary(uniqueKeysWithValues: summary.halfHourSummaries(calendar: calendar).map { ($0.start, $0) })
        // Use elapsed half hours within the actual local day: 46/48/50 bins
        // on DST days, without dropping or merging the repeated clock hour.
        bins = stride(from: day.start.timeIntervalSince1970, to: day.end.timeIntervalSince1970, by: 1800).map { instant in
            let start = Date(timeIntervalSince1970: instant)
            return AnalysisActivityBin(start: start, end: min(day.end, start.addingTimeInterval(1800)),
                values: metric.values(in: start <= now ? periods[start] : nil))
        }
        axisDates = [0, 4, 8, 12, 16, 20].compactMap {
            calendar.date(bySettingHour: $0, minute: 0, second: 0, of: day.start)
        } + [day.end]
        let maximum = bins.flatMap(\.values).compactMap { $0 }.max() ?? 0
        if metric == .duration {
            step = 10
            upperBound = max(30, ceil(maximum / 10) * 10)
        } else {
            let rawStep = max(1, maximum / 4)
            let magnitude = pow(10, floor(log10(rawStep)))
            step = ([1.0, 2, 5, 10].first { $0 * magnitude >= rawStep } ?? 10) * magnitude
            upperBound = max(step * 2, ceil(maximum / step) * step)
        }
    }

    func bin(at date: Date) -> AnalysisActivityBin? {
        guard date >= day.start, date < day.end else { return nil }
        return bins[Int(date.timeIntervalSince(day.start) / 1800)]
    }
}

@MainActor
struct AnalysisActivityChart: View {
    let summary: AnalysisDaySummary
    @ObservedObject var settings: AppSettings
    @Environment(\.colorScheme) private var colorScheme
    @State private var metric: AnalysisActivityMetric = .opened
    @State private var selectedStart: Date?
    @State private var showsExplanation = false
    @FocusState private var focusedMetric: AnalysisActivityMetric?
    private let colors = [Color(red: 0.14, green: 0.51, blue: 0.35), Color(red: 0.32, green: 0.48, blue: 0.80)]

    var body: some View {
        let now = Date()
        let data = AnalysisActivityChartData(summary: summary, metric: metric, now: now)
        let selected = data.bins.first { $0.start == selectedStart }
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                Text(settings.text("使用变化")).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(settings.text("每 30 分钟汇总")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            metricSelector
            HStack(spacing: 16) {
                ForEach(Array(metric.seriesKeys.enumerated()), id: \.offset) { index, key in
                    HStack(spacing: 5) {
                        RoundedRectangle(cornerRadius: 2).fill(colors[index]).frame(width: 8, height: 8)
                            .accessibilityHidden(true)
                        Text(settings.text(key))
                    }
                }
                Spacer()
                Text(settings.text(metric.unitKey)).accessibilityIdentifier("analysisChartUnit")
            }.font(.system(size: 11)).foregroundStyle(.secondary)

            plot(data: data, selected: selected, now: now)
                .frame(height: 202)
                .padding(.top, 8)
                .overlay {
                    if !data.hasValues && selected == nil {
                        Text(settings.text("还没有可显示的半小时记录"))
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
                            .accessibilityIdentifier("analysisChartEmptyState")
                    }
                }
                .focusable()
                .onMoveCommand { direction in
                    let current = data.bins.firstIndex { $0.start == selectedStart }
                    let index: Int
                    switch direction {
                    case .left: index = max(0, (current ?? data.bins.count) - 1)
                    case .right: index = min(data.bins.count - 1, (current ?? -1) + 1)
                    default: return
                    }
                    selectedStart = data.bins[index].start
                }
                .onExitCommand { selectedStart = nil }
                .accessibilityLabel(settings.text("使用变化图表"))
                .accessibilityValue(selected.map { periodLabel($0) + " · " + readoutValue($0) } ?? "")
                .accessibilityIdentifier("analysisActivityChart")

            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    RoundedRectangle(cornerRadius: 2).strokeBorder(.secondary.opacity(0.5)).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(settings.text("空白时段未采集"))
                }
                Spacer(minLength: 8)
                Text(settings.text("移动到图上查看详细数值"))
                Button { showsExplanation.toggle() } label: { Image(systemName: "info.circle") }
                    .buttonStyle(.plain)
                    .help(settings.text("统计说明"))
                    .accessibilityLabel(settings.text("统计说明"))
                    .accessibilityIdentifier("analysisChartExplanation")
                    .popover(isPresented: $showsExplanation) {
                        VStack(alignment: .leading, spacing: 10) {
                            Text(settings.text("统计说明")).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                            Text(settings.text("同一应用或窗口在当天总数中只算一次；各时段数量不能直接相加。包含后台应用和最小化窗口，不含标签页。"))
                            Text(settings.text("从开启统计时开始记录，暂停或退出期间不补记；未采集的数量显示为 —。"))
                        }.font(.system(size: 12)).foregroundStyle(.secondary)
                            .frame(width: 290, alignment: .leading).padding(16)
                    }
            }.font(.system(size: 10)).foregroundStyle(.secondary)
        }
        .onChange(of: metric) { _, _ in selectedStart = nil }
        .onChange(of: summary.dateKey) { _, _ in selectedStart = nil }
    }

    private var metricSelector: some View {
        // Match the approved HTML tabs rather than NSSegmentedControl, which
        // supplies its own accent fill, dividers, font weight and sizing.
        let dark = colorScheme == .dark
        let track = dark ? Color(white: 0.14) : Color(red: 240 / 255, green: 242 / 255, blue: 240 / 255)
        let border = dark ? Color(white: 0.24) : Color(red: 228 / 255, green: 231 / 255, blue: 228 / 255)
        let surface = dark ? Color(white: 0.25) : Color.white
        let primary = dark ? Color(white: 0.93) : Color(red: 34 / 255, green: 40 / 255, blue: 34 / 255)
        let secondary = dark ? Color(white: 0.70) : Color(red: 100 / 255, green: 107 / 255, blue: 102 / 255)
        return HStack(spacing: 3) {
            ForEach(AnalysisActivityMetric.allCases) { option in
                let selected = metric == option
                Button { metric = option } label: {
                    Text(settings.text(option.titleKey))
                        .font(.system(size: 12, weight: selected ? .medium : .regular))
                        .foregroundStyle(selected ? primary : secondary)
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .padding(.horizontal, 4)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background {
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selected ? surface : .clear)
                                .shadow(color: .black.opacity(selected ? 0.08 : 0), radius: 2, y: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 4))
                }
                .buttonStyle(.plain)
                .focused($focusedMetric, equals: option)
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("analysisChartMetric-" + option.rawValue)
                .onMoveCommand { direction in
                    let options = AnalysisActivityMetric.allCases
                    let index = options.firstIndex(of: option)!
                    let next: Int
                    switch direction {
                    case .left: next = max(0, index - 1)
                    case .right: next = min(options.count - 1, index + 1)
                    default: return
                    }
                    metric = options[next]
                    focusedMetric = options[next]
                }
            }
        }
        .padding(3)
        .background(track, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7).strokeBorder(border, lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(settings.text("统计指标"))
        .accessibilityIdentifier("analysisChartMetricPicker")
    }

    private func plot(data: AnalysisActivityChartData, selected: AnalysisActivityBin?, now: Date) -> some View {
        Chart {
            if now > data.day.start && now < data.day.end {
                RectangleMark(xStart: .value("time", now), xEnd: .value("time", data.day.end),
                    yStart: .value("value", 0), yEnd: .value("value", data.upperBound))
                    .foregroundStyle(.secondary.opacity(0.035))
                    .accessibilityHidden(true)
                RuleMark(x: .value("time", now))
                    .foregroundStyle(.secondary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [2, 3]))
                    .annotation(position: .top, alignment: .leading, spacing: 3) {
                        Text(settings.text("现在")).font(.system(size: 9)).foregroundStyle(.secondary)
                    }
                    .accessibilityHidden(true)
            }
            ForEach(data.bins) { bin in
                ForEach(Array(metric.seriesKeys.enumerated()), id: \.offset) { index, key in
                    if let value = bin.values[index] {
                        let interval = bin.barInterval(for: index)
                        // All four bounds make these vertical columns. The
                        // xStart/xEnd/y BarMark overload means horizontal bars.
                        RectangleMark(xStart: .value("time", interval.start), xEnd: .value("time", interval.end),
                                      yStart: .value(settings.text(metric.unitKey), 0),
                                      yEnd: .value(settings.text(metric.unitKey), value))
                            .cornerRadius(1.5)
                            .foregroundStyle(colors[index].opacity(selected == nil || selected?.id == bin.id ? 1 : 0.3))
                            .accessibilityLabel(periodLabel(bin) + " · " + settings.text(key))
                            .accessibilityValue(displayValue(value))
                        if value == 0 {
                            PointMark(x: .value("time", interval.start.addingTimeInterval(interval.duration / 2)), y: .value("value", 0))
                                .symbolSize(5).foregroundStyle(colors[index])
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            if let selected {
                RuleMark(x: .value("time", selected.midpoint))
                    .foregroundStyle(.secondary.opacity(0.65))
                    .lineStyle(StrokeStyle(lineWidth: 0.7, dash: [3, 3]))
                    .annotation(position: .top, spacing: 0,
                                overflowResolution: .init(x: .fit(to: .chart), y: .fit(to: .chart))) {
                        readout(selected)
                    }
            }
        }
        .chartXScale(domain: data.day.start...data.day.end)
        .chartYScale(domain: 0...data.upperBound)
        .chartLegend(.hidden)
        .chartXAxis {
            AxisMarks(values: data.axisDates) { value in
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(date == data.day.end ? "24:00" : clock(date)).font(.system(size: 10)).monospacedDigit()
                    }
                }
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading, values: data.ticks) { value in
                AxisGridLine().foregroundStyle(.primary.opacity(0.055))
                AxisValueLabel {
                    if let number = value.as(Double.self) {
                        Text(number.formatted(.number.precision(.fractionLength(0)).locale(settings.locale)))
                            .font(.system(size: 10)).monospacedDigit()
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle()).accessibilityHidden(true)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            guard let plot = proxy.plotFrame, geometry[plot].contains(location),
                                  let date: Date = proxy.value(atX: location.x - geometry[plot].minX) else {
                                selectedStart = nil
                                return
                            }
                            selectedStart = data.bin(at: date)?.start
                        case .ended: selectedStart = nil
                        }
                    }
            }
        }
    }

    private func readout(_ bin: AnalysisActivityBin) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(periodLabel(bin)).font(.system(size: 11, weight: .semibold)).monospacedDigit()
            if bin.values.allSatisfy({ $0 == nil }) {
                Text(settings.text("此时段未采集")).font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                ForEach(Array(metric.seriesKeys.enumerated()), id: \.offset) { index, key in
                    HStack(spacing: 24) {
                        Text(settings.text(key)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        Text(bin.values[index].map(displayValue) ?? "—").monospacedDigit()
                    }.font(.system(size: 11))
                }
            }
        }
        .frame(minWidth: 125).fixedSize()
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 7))
        .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(0.1)) }
        .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("analysisChartReadout")
    }

    private func readoutValue(_ bin: AnalysisActivityBin) -> String {
        if bin.values.allSatisfy({ $0 == nil }) { return settings.text("此时段未采集") }
        return metric.seriesKeys.enumerated().map { index, key in
            settings.text(key) + " " + (bin.values[index].map(displayValue) ?? "—")
        }.joined(separator: " · ")
    }

    private func displayValue(_ value: Double) -> String {
        if metric == .duration {
            let formatter = DateComponentsFormatter()
            var calendar = Calendar.current
            calendar.locale = settings.locale
            formatter.calendar = calendar
            formatter.allowedUnits = [.minute, .second]
            formatter.unitsStyle = .abbreviated
            return formatter.string(from: (value * 60).rounded()) ?? "—"
        }
        return Int(value).formatted(.number.locale(settings.locale))
    }

    private func clock(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = settings.locale
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }

    private func periodLabel(_ bin: AnalysisActivityBin) -> String { clock(bin.start) + "–" + clock(bin.end) }
}
