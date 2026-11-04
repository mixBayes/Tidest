import AppKit
import SwiftUI

@MainActor
struct GlobalUsageSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: GlobalUsageStore
    @State private var confirmsDeletion = false
    @State private var applicationChoices: [UsageApplication] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsGroup("使用统计") {
                    Toggle(settings.text("记录使用情况"), isOn: $store.enabled)
                        .accessibilityIdentifier("globalUsageStatisticsToggle")
                    Text(settings.text("记录打开过的应用和窗口、应用停留时间、应用切换和窗口调整，每半小时汇总，不记录输入内容或窗口标题。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    if store.enabled {
                        Toggle(settings.text("暂停统计"), isOn: $store.paused)
                            .accessibilityIdentifier("globalUsagePauseToggle")
                    }
                    excludedApplications
                }
                settingsGroup("历史数据") {
                    Text(settings.text("详细时段记录保留 30 天，按天统计保留 90 天。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    if confirmsDeletion {
                        Text(settings.text("删除这台 Mac 上的全局使用统计？删除后无法恢复，Tidest 操作次数会保留。"))
                            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button(settings.text("确认删除"), role: .destructive) {
                                store.deleteHistory()
                                confirmsDeletion = false
                            }
                            .accessibilityIdentifier("globalUsageConfirmDeleteHistory")
                            Button(settings.text("取消")) { confirmsDeletion = false }
                        }
                    } else {
                        Button(settings.text("删除统计历史"), role: .destructive) { confirmsDeletion = true }
                            .accessibilityIdentifier("globalUsageDeleteHistory")
                    }
                    if let error = store.storageError {
                        Text(settings.text(error)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 13))
        .environment(\.locale, settings.locale)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("globalUsageSettingsPanel")
        .onAppear { refreshApplicationChoices() }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didLaunchApplicationNotification)) { _ in
            refreshApplicationChoices()
        }
    }

    private var excludedApplications: some View {
        VStack(alignment: .leading, spacing: 9) {
            Divider()
            HStack {
                Text(settings.text("不统计这些应用")).font(.system(size: 12, weight: .medium))
                Spacer()
                Menu(settings.text("添加应用")) {
                    ForEach(applicationChoices.filter { !store.excludedBundleIDs.contains($0.bundleIdentifier) }, id: \.bundleIdentifier) { application in
                        Button(application.displayName) {
                            store.excludedBundleIDs.insert(application.bundleIdentifier)
                        }
                    }
                    if applicationChoices.allSatisfy({ store.excludedBundleIDs.contains($0.bundleIdentifier) }) {
                        Text(settings.text("打开应用后可在这里选择"))
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("globalUsageExcludeApplication")
            }
            if store.excludedBundleIDs.isEmpty {
                Text(settings.text("暂未排除应用"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            } else {
                ForEach(store.excludedBundleIDs.sorted(), id: \.self) { identifier in
                    HStack {
                        Text(applicationName(for: identifier)).font(.system(size: 12)).lineLimit(1)
                        Spacer()
                        Button(settings.text("恢复统计")) { store.excludedBundleIDs.remove(identifier) }
                            .font(.system(size: 11))
                    }
                }
            }
            Text(settings.text("排除后会删除该应用已有的统计记录；恢复统计后只记录新的使用情况。"))
                .font(.system(size: 10)).foregroundStyle(.secondary)
        }
    }

    private func settingsGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(settings.text(title)).font(.system(size: 13, weight: .semibold))
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.primary.opacity(0.06)))
    }

    private func refreshApplicationChoices() {
        var applications = Dictionary(uniqueKeysWithValues: applicationChoices.map { ($0.bundleIdentifier, $0) })
        for summary in store.recentSummaries(limit: 90) {
            for usage in summary.applications { applications[usage.id] = usage.application }
        }
        for application in NSWorkspace.shared.runningApplications where application.activationPolicy == .regular {
            guard let identifier = application.bundleIdentifier, identifier != Bundle.main.bundleIdentifier,
                  let name = application.localizedName, !name.isEmpty else { continue }
            applications[identifier] = UsageApplication(bundleIdentifier: identifier, name: name)
        }
        applicationChoices = applications.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func applicationName(for identifier: String) -> String {
        if let app = applicationChoices.first(where: { $0.bundleIdentifier == identifier }) { return app.displayName }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return settings.text("已移除的应用")
    }
}
