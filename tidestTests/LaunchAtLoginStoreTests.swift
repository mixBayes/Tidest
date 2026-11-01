import ServiceManagement
import XCTest
@testable import tidest

final class LaunchAtLoginStoreTests: XCTestCase {
    @MainActor
    func testReadingAndRefreshingSystemStateNeverChangesRegistration() {
        var status: SMAppService.Status = .enabled
        let store = LaunchAtLoginStore(readStatus: { status },
            register: { XCTFail("Reading must not enable login launch") },
            unregister: { XCTFail("Reading must not disable login launch") })
        XCTAssertTrue(store.isEnabled)
        status = .requiresApproval
        store.refresh()
        XCTAssertFalse(store.isEnabled)
        XCTAssertTrue(store.requiresApproval)
        status = .notRegistered
        store.refresh()
        XCTAssertFalse(store.isEnabled)
        XCTAssertFalse(store.requiresApproval)
    }

    @MainActor
    func testEnableDisableAndRestartReadSystemState() {
        var status: SMAppService.Status = .notRegistered
        var registrations = 0
        var removals = 0
        let store = LaunchAtLoginStore(readStatus: { status }, register: {
            registrations += 1
            status = .enabled
        }, unregister: {
            removals += 1
            status = .notRegistered
        })
        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(registrations, 0)
        store.setEnabled(true)
        store.setEnabled(true)
        XCTAssertTrue(store.isEnabled)
        XCTAssertEqual(registrations, 1)
        XCTAssertTrue(LaunchAtLoginStore(readStatus: { status }).isEnabled)
        store.setEnabled(false)
        store.setEnabled(false)
        XCTAssertFalse(store.isEnabled)
        XCTAssertEqual(removals, 1)
        XCTAssertNil(store.errorKey)
    }

    @MainActor
    func testFailedChangesKeepActualStateAndCanBeRetried() {
        for enabled in [false, true] {
            var status: SMAppService.Status = enabled ? .notRegistered : .enabled
            var shouldFail = true
            let change = {
                if shouldFail { throw CocoaError(.fileWriteNoPermission) }
                status = enabled ? .enabled : .notRegistered
            }
            let store = LaunchAtLoginStore(readStatus: { status }, register: change, unregister: change)
            store.setEnabled(enabled)
            XCTAssertEqual(store.isEnabled, !enabled)
            XCTAssertEqual(store.errorKey, enabled
                ? "未能开启自动启动，请再试一次。" : "未能关闭自动启动，请再试一次。")
            shouldFail = false
            store.setEnabled(enabled)
            XCTAssertEqual(store.isEnabled, enabled)
            XCTAssertNil(store.errorKey)
        }
    }

    @MainActor
    func testApprovalIsPendingUntilSystemAllowsItEvenWhenRegistrationThrows() {
        for throwsError in [false, true] {
            var status: SMAppService.Status = .notRegistered
            var registrations = 0
            var openedSettings = false
            let store = LaunchAtLoginStore(readStatus: { status }, register: {
                registrations += 1
                status = .requiresApproval
                if throwsError { throw CocoaError(.fileWriteNoPermission) }
            }, openSettings: { openedSettings = true })
            store.setEnabled(true)
            XCTAssertFalse(store.isEnabled)
            XCTAssertTrue(store.requiresApproval)
            XCTAssertNil(store.errorKey)
            store.setEnabled(true)
            XCTAssertEqual(registrations, 1)
            store.openSystemSettings()
            XCTAssertTrue(openedSettings)
            status = .enabled
            store.refresh()
            XCTAssertTrue(store.isEnabled)
            XCTAssertFalse(store.requiresApproval)
        }
    }

    @MainActor
    func testSuccessfulRequestDoesNotPretendSystemEnabledIt() {
        let store = LaunchAtLoginStore(readStatus: { .notRegistered }, register: {})
        store.setEnabled(true)
        XCTAssertFalse(store.isEnabled)
    }
}
