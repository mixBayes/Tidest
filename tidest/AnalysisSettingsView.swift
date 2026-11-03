import AppKit
import SwiftUI

@MainActor
struct AnalysisSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: IntelligentAnalysisStore
    @ObservedObject var reports: AnalysisReportCoordinator
    @State private var endpoint = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var message: String?
    @State private var confirmsDeletion = false
    @State private var applicationChoices: [AnalysisApplication] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsGroup("使用统计") {
                    Toggle(settings.text("记录使用情况"), isOn: $store.enabled)
                        .accessibilityIdentifier("analysisStatisticsToggle")
                    Text(settings.text("仅记录应用名称、前台时长、切换和窗口位置尺寸，不记录输入内容或窗口标题。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    if store.enabled {
                        Toggle(settings.text("暂停统计"), isOn: $store.paused)
                            .accessibilityIdentifier("analysisPauseToggle")
                    }
                    excludedApplications
                }
                settingsGroup("云端分析") {
                    Text(settings.text("开启后，将应用使用汇总、模式依据和候选布局发送到你配置的服务，用于生成每日回顾。"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(settings.text("不发送输入内容、窗口标题、网址、截图或原始操作记录。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Toggle(settings.text("使用云端分析"), isOn: $reports.cloudEnabled)
                        .accessibilityIdentifier("analysisCloudToggle")
                    Text(settings.text("每日回顾在 Tidest 运行时生成；退出或休眠后，下次运行再检查。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Divider()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.text("API 地址")).font(.system(size: 12, weight: .medium))
                        TextField("https://example.com/v1/chat/completions", text: $endpoint)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(settings.text("API 地址"))
                            .accessibilityIdentifier("analysisEndpointField")
                        Text(settings.text("填写兼容 Chat Completions 的完整 HTTPS 地址。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        Text(settings.text("服务需支持按指定格式返回结果（Structured Outputs）。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.text("模型名称")).font(.system(size: 12, weight: .medium))
                        TextField(settings.text("填写服务提供的模型名称"), text: $model)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(settings.text("模型名称"))
                            .accessibilityIdentifier("analysisModelField")
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(settings.text("API 密钥")).font(.system(size: 12, weight: .medium))
                            Spacer()
                            if reports.hasAPIKey {
                                Text(settings.text("已保存在钥匙串")).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        SecureField(settings.text(reports.hasAPIKey ? "留空保留当前密钥" : "填写 API 密钥"), text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(settings.text("API 密钥"))
                            .accessibilityIdentifier("analysisAPIKeyField")
                        Text(settings.text("密钥只保存在 macOS 钥匙串，不写入统计文件。更换服务地址时请重新填写。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    HStack {
                        Button(settings.text("保存模型设置"), action: saveConfiguration)
                            .accessibilityIdentifier("analysisSaveConfiguration")
                        if reports.hasAPIKey {
                            Button(settings.text("移除密钥")) {
                                reports.removeAPIKey()
                                apiKey = ""
                                message = nil
                            }
                            .accessibilityIdentifier("analysisRemoveAPIKey")
                        }
                        Spacer()
                    }
                    if let message {
                        Text(settings.text(message)).font(.system(size: 11)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisConfigurationMessage")
                    }
                    if let reportMessage = reports.messageKey {
                        Text(settings.text(reportMessage)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                }
                settingsGroup("历史数据") {
                    Text(settings.text("分时统计保留 30 天，每日汇总与回顾保留 90 天。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    if confirmsDeletion {
                        Text(settings.text("删除这台 Mac 上的智能分析历史？此操作无法撤销，不影响窗口布局和操作统计。"))
                            .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                        HStack {
                            Button(settings.text("确认删除"), role: .destructive) {
                                let deleted = store.deleteHistory()
                                reports.deleteReports()
                                confirmsDeletion = false
                                if !deleted { message = store.storageError }
                            }
                            .accessibilityIdentifier("analysisConfirmDeleteHistory")
                            Button(settings.text("取消")) { confirmsDeletion = false }
                        }
                    } else {
                        Button(settings.text("删除分析历史"), role: .destructive) { confirmsDeletion = true }
                            .accessibilityIdentifier("analysisDeleteHistory")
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
        .accessibilityIdentifier("analysisSettingsPanel")
        .onAppear {
            endpoint = reports.endpoint
            model = reports.model
            refreshApplicationChoices()
        }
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
                        Button(application.name) {
                            store.excludedBundleIDs.insert(application.bundleIdentifier)
                        }
                    }
                    if applicationChoices.allSatisfy({ store.excludedBundleIDs.contains($0.bundleIdentifier) }) {
                        Text(settings.text("打开应用后可在这里选择"))
                    }
                }
                .fixedSize()
                .accessibilityIdentifier("analysisExcludeApplication")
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
            Text(settings.text("排除后会删除该应用已有的分析记录；恢复统计后只记录新的使用情况。"))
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

    private func saveConfiguration() {
        do {
            try reports.saveConfiguration(endpoint: endpoint, model: model, apiKey: apiKey)
            apiKey = ""
            endpoint = reports.endpoint
            model = reports.model
            message = "模型设置已保存。"
        } catch let error as AnalysisReportError {
            message = error.messageKey
        } catch {
            message = "模型设置未能保存，请重试。"
        }
    }

    private func refreshApplicationChoices() {
        var applications = Dictionary(uniqueKeysWithValues: applicationChoices.map { ($0.bundleIdentifier, $0) })
        for summary in store.recentSummaries(limit: 90) {
            for usage in summary.applications { applications[usage.id] = usage.application }
        }
        for application in NSWorkspace.shared.runningApplications where application.activationPolicy == .regular {
            guard let identifier = application.bundleIdentifier, identifier != Bundle.main.bundleIdentifier,
                  let name = application.localizedName, !name.isEmpty else { continue }
            applications[identifier] = AnalysisApplication(bundleIdentifier: identifier, name: name)
        }
        applicationChoices = applications.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private func applicationName(for identifier: String) -> String {
        if let app = applicationChoices.first(where: { $0.bundleIdentifier == identifier }) { return app.name }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return settings.text("已移除的应用")
    }
}
