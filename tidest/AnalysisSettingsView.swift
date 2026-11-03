import AppKit
import SwiftUI

@MainActor
struct AnalysisSettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var store: IntelligentAnalysisStore
    @ObservedObject var reports: AnalysisReportCoordinator
    @State private var provider = AnalysisAPIProvider.openAI
    @State private var endpoint = ""
    @State private var model = ""
    @State private var apiKey = ""
    @State private var hasStoredKey = false
    @State private var keyLookupMessage: String?
    @State private var message: String?
    @State private var confirmsDeletion = false
    @State private var applicationChoices: [AnalysisApplication] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                settingsGroup("使用统计") {
                    Toggle(settings.text("记录使用情况"), isOn: $store.enabled)
                        .accessibilityIdentifier("analysisStatisticsToggle")
                    Text(settings.text("记录打开过的应用和窗口、应用停留时间、应用切换和窗口调整，每半小时汇总，不记录输入内容或窗口标题。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    if store.enabled {
                        Toggle(settings.text("暂停统计"), isOn: $store.paused)
                            .accessibilityIdentifier("analysisPauseToggle")
                    }
                    excludedApplications
                }
                settingsGroup("模型分析") {
                    Text(settings.text("开启后，会将应用统计和已发现的使用模式发送给所选服务，用于生成回顾和建议。"))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Text(settings.text("不发送输入内容、窗口标题、网址或截图。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Picker(settings.text("模型服务"), selection: $provider) {
                        ForEach(AnalysisAPIProvider.allCases, id: \.self) { option in
                            Text(option.displayName).tag(option)
                        }
                    }
                    .accessibilityIdentifier("analysisProviderPicker")
                    VStack(alignment: .leading, spacing: 6) {
                        Text(settings.text("服务地址")).font(.system(size: 12, weight: .medium))
                        TextField(provider.defaultBaseURL, text: $endpoint)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(settings.text("服务地址"))
                            .accessibilityIdentifier("analysisEndpointField")
                        if endpoint.trimmingCharacters(in: .whitespacesAndNewlines) == provider.defaultBaseURL {
                            Text(settings.text("已填入官方地址，通常无需修改。"))
                                .font(.system(size: 10)).foregroundStyle(.secondary)
                        }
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
                            if hasStoredKey {
                                Text(settings.text("已保存")).font(.system(size: 10)).foregroundStyle(.secondary)
                            }
                        }
                        SecureField(settings.text(hasStoredKey ? "不修改密钥时可留空" : "粘贴 API 密钥"), text: $apiKey)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityLabel(settings.text("API 密钥"))
                            .accessibilityIdentifier("analysisAPIKeyField")
                        Text(settings.text("密钥保存在这台 Mac 上。更换服务地址后需重新填写。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                        if let keyLookupMessage {
                            Text(settings.text(keyLookupMessage)).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                    }
                    HStack {
                        Button(settings.text("保存设置"), action: saveConfiguration)
                            .accessibilityIdentifier("analysisSaveConfiguration")
                        Button(settings.text(reports.isTestingConnection ? "正在测试…" : "测试连接")) {
                            message = nil
                            reports.testConnection(provider: provider, baseURL: endpoint, model: model, apiKey: apiKey)
                        }
                        .disabled(reports.isTestingConnection)
                        .accessibilityIdentifier("analysisTestConnection")
                        if hasStoredKey && !hasUnsavedChanges {
                            Button(settings.text("移除密钥")) {
                                reports.removeAPIKey()
                                apiKey = ""
                                refreshStoredKey()
                                message = "API 密钥已移除。"
                            }
                            .accessibilityIdentifier("analysisRemoveAPIKey")
                        }
                        Spacer()
                    }
                    if hasUnsavedChanges {
                        Text(settings.text("修改尚未保存，当前仍使用上次保存的设置。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisSavedConfigurationStatus")
                    }
                    Text(settings.text("连接测试仅发送示例，不发送使用记录。"))
                        .font(.system(size: 10)).foregroundStyle(.secondary)
                    if let message {
                        Text(settings.text(message)).font(.system(size: 11)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisConfigurationMessage")
                    }
                    if let connectionMessage = reports.connectionMessageKey {
                        Text(settings.text(connectionMessage)).font(.system(size: 11)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisConnectionMessage")
                    }
                    if let reportMessage = reports.messageKey, !hasUnsavedChanges {
                        Text(settings.text(reportMessage)).font(.system(size: 11)).foregroundStyle(.secondary)
                    }
                    Divider()
                    Toggle(settings.text("使用这个模型生成回顾"), isOn: Binding(
                        get: { reports.cloudEnabled },
                        set: { reports.setAnalysisEnabled($0) }))
                        // Stopping analysis is always available, including
                        // while an unfinished model configuration is on screen.
                        .disabled(!reports.cloudEnabled && (!reports.isConfigured || hasUnsavedChanges))
                        .accessibilityIdentifier("analysisModelToggle")
                    if reports.isConfigured {
                        Text(settings.text(reports.cloudEnabled ? "当前使用：%@ · %@" : "已配置：%@ · %@",
                                           reports.provider.displayName, reports.model))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisActiveModel")
                    } else {
                        Text(settings.text("填写模型名称和 API 密钥并保存后，即可开启。"))
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                            .accessibilityIdentifier("analysisModelSetupHint")
                    }
                    if !store.isCollecting {
                        Text(settings.text(store.enabled ? "请先取消“暂停统计”。" : "请先开启“记录使用情况”。"))
                            .font(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Text(settings.text("每天结束后，Tidest 会在运行时生成回顾；当天也可以手动生成。"))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                settingsGroup("历史数据") {
                    Text(settings.text("详细时段记录保留 30 天，按天统计和回顾保留 90 天。"))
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
            provider = reports.provider
            loadConfiguration(for: reports.provider)
            refreshApplicationChoices()
        }
        .onChange(of: provider) { _, selected in loadConfiguration(for: selected) }
        .onChange(of: endpoint) { _, _ in
            reports.cancelConnectionTest()
            refreshStoredKey()
        }
        .onChange(of: model) { _, _ in reports.cancelConnectionTest() }
        .onChange(of: apiKey) { _, _ in reports.cancelConnectionTest() }
        .onDisappear { reports.cancelConnectionTest() }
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
            try reports.saveConfiguration(provider: provider, baseURL: endpoint, model: model, apiKey: apiKey)
            apiKey = ""
            endpoint = reports.baseURL
            model = reports.model
            refreshStoredKey()
            message = "模型设置已保存。"
        } catch let error as AnalysisReportError {
            message = error.messageKey
        } catch {
            message = "模型设置未能保存，请重试。"
        }
    }

    private var hasUnsavedChanges: Bool {
        provider != reports.provider
            || endpoint.trimmingCharacters(in: .whitespacesAndNewlines) != reports.baseURL
            || model.trimmingCharacters(in: .whitespacesAndNewlines) != reports.model
            || !apiKey.isEmpty
    }

    private func loadConfiguration(for selected: AnalysisAPIProvider) {
        reports.cancelConnectionTest()
        let configuration = reports.configuration(for: selected)
        endpoint = configuration.baseURL
        model = configuration.model
        apiKey = ""
        message = nil
        refreshStoredKey()
    }

    private func refreshStoredKey() {
        do {
            hasStoredKey = try reports.hasStoredAPIKey(provider: provider, baseURL: endpoint)
            keyLookupMessage = nil
        } catch let error as AnalysisReportError {
            hasStoredKey = false
            // Partial addresses while typing are validated by Save/Test.
            keyLookupMessage = error == .invalidEndpoint ? nil : error.messageKey
        } catch {
            hasStoredKey = false
            keyLookupMessage = AnalysisReportError.keychainUnavailable.messageKey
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
        if let app = applicationChoices.first(where: { $0.bundleIdentifier == identifier }) { return app.displayName }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) {
            let name = FileManager.default.displayName(atPath: url.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
        return settings.text("已移除的应用")
    }
}
