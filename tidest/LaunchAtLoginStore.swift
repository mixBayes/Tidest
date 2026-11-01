import Combine
import ServiceManagement

@MainActor
final class LaunchAtLoginStore: ObservableObject {
    @Published private(set) var status: SMAppService.Status
    @Published private(set) var errorKey: String?

    private let readStatus: () -> SMAppService.Status
    private let register: () throws -> Void
    private let unregister: () throws -> Void
    private let openSettings: () -> Void

    init(readStatus: @escaping () -> SMAppService.Status = { SMAppService.mainApp.status },
         register: @escaping () throws -> Void = { try SMAppService.mainApp.register() },
         unregister: @escaping () throws -> Void = { try SMAppService.mainApp.unregister() },
         openSettings: @escaping () -> Void = { SMAppService.openSystemSettingsLoginItems() }) {
        self.readStatus = readStatus
        self.register = register
        self.unregister = unregister
        self.openSettings = openSettings
        status = readStatus()
    }

    var isEnabled: Bool { status == .enabled }
    var requiresApproval: Bool { status == .requiresApproval }

    func refresh() {
        let current = readStatus()
        if current != status { errorKey = nil }
        status = current
    }

    func setEnabled(_ enabled: Bool) {
        errorKey = nil
        refresh()
        // Approval belongs to macOS. Re-registering a denied item cannot grant it.
        guard enabled != isEnabled, !(enabled && requiresApproval) else { return }
        do {
            if enabled { try register() }
            else { try unregister() }
            refresh()
        } catch {
            refresh()
            if enabled && requiresApproval { return }
            errorKey = enabled
                ? "未能开启自动启动，请再试一次。"
                : "未能关闭自动启动，请再试一次。"
        }
    }

    func openSystemSettings() { openSettings() }

    #if DEBUG
    // UI previews must never register the test build as a real login item.
    static func preview(requiresApproval: Bool = false) -> LaunchAtLoginStore {
        var status: SMAppService.Status = requiresApproval ? .requiresApproval : .notRegistered
        return LaunchAtLoginStore(readStatus: { status }, register: { status = .enabled },
                                  unregister: { status = .notRegistered }, openSettings: {})
    }
    #endif
}
