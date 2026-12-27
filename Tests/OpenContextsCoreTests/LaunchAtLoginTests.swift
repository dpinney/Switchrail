import XCTest
@testable import OpenContextsCore

private struct RegistryError: Error, LocalizedError {
    var errorDescription: String? { "Operation not permitted" }
}

private final class FakeRegistry: LoginItemRegistry {
    private var currentStatus: LaunchAtLoginStatus
    private(set) var statusReads = 0
    var status: LaunchAtLoginStatus {
        get {
            statusReads += 1
            return currentStatus
        }
        set { currentStatus = newValue }
    }
    var statusOnFailure: LaunchAtLoginStatus?
    var statusAfterRegister: LaunchAtLoginStatus = .enabled
    var failure: Error?
    private(set) var registerCount = 0
    private(set) var unregisterCount = 0
    private(set) var refreshCount = 0
    var refreshSucceeds = false
    var clearFailureOnRefresh = true
    var sessionWriteSucceeds = false
    var sessionRequests: [Bool] = []
    func setSessionLoginItem(_ enabled: Bool) -> Bool {
        sessionRequests.append(enabled)
        if sessionWriteSucceeds { status = enabled ? .enabled : .disabled }
        return sessionWriteSucceeds
    }

    func refreshApplicationRegistration() -> Bool {
        refreshCount += 1
        if refreshSucceeds && clearFailureOnRefresh { failure = nil }
        return refreshSucceeds
    }

    init(_ status: LaunchAtLoginStatus) { currentStatus = status }

    func register() throws {
        registerCount += 1
        if let failure {
            if let statusOnFailure { status = statusOnFailure }
            throw failure
        }
        status = statusAfterRegister
    }

    func unregister() throws {
        unregisterCount += 1
        if let failure {
            if let statusOnFailure { status = statusOnFailure }
            throw failure
        }
        status = .disabled
    }
}

final class LaunchAtLoginTests: XCTestCase {
    func testStateReflectsSystemStatus() {
        XCTAssertTrue(LaunchAtLoginState(status: .enabled).isOn)
        XCTAssertFalse(LaunchAtLoginState(status: .requiresApproval).isOn)
        XCTAssertTrue(LaunchAtLoginState(status: .requiresApproval).needsApproval)
        XCTAssertFalse(LaunchAtLoginState(status: .disabled).isOn)
        XCTAssertFalse(LaunchAtLoginState(status: .unavailable).isOn)
        XCTAssertFalse(LaunchAtLoginState(status: .enabled).needsApproval)
    }

    func testEnablingRegistersTheApp() {
        let registry = FakeRegistry(.disabled)
        let state = LaunchAtLoginState.set(true, using: registry)
        XCTAssertEqual(registry.registerCount, 1)
        XCTAssertEqual(state, LaunchAtLoginState(status: .enabled))
    }

    func testDisablingUnregistersTheApp() {
        let registry = FakeRegistry(.enabled)
        let state = LaunchAtLoginState.set(false, using: registry)
        XCTAssertEqual(registry.unregisterCount, 1)
        XCTAssertEqual(state, LaunchAtLoginState(status: .disabled))
    }

    func testMatchingStatusSkipsRegistration() {
        let enabled = FakeRegistry(.enabled)
        XCTAssertTrue(LaunchAtLoginState.set(true, using: enabled).isOn)
        XCTAssertEqual(enabled.statusReads, 1)
        let disabled = FakeRegistry(.disabled)
        XCTAssertFalse(LaunchAtLoginState.set(false, using: disabled).isOn)
        let unavailable = FakeRegistry(.unavailable)
        XCTAssertFalse(LaunchAtLoginState.set(false, using: unavailable).isOn)
        XCTAssertEqual(enabled.registerCount + disabled.unregisterCount + unavailable.unregisterCount, 0)
    }

    func testRegistrationAwaitingApprovalIsNotReportedAsEnabled() {
        let registry = FakeRegistry(.disabled)
        registry.statusAfterRegister = .requiresApproval
        let state = LaunchAtLoginState.set(true, using: registry)
        XCTAssertFalse(state.isOn)
        XCTAssertTrue(state.needsApproval)
        XCTAssertEqual(LaunchAtLoginState.set(true, using: registry), state)
        XCTAssertEqual(registry.registerCount, 1)
        XCTAssertNil(state.errorDescription)
    }

    func testDisablingWhileAwaitingApprovalUnregisters() {
        let registry = FakeRegistry(.requiresApproval)
        let state = LaunchAtLoginState.set(false, using: registry)
        XCTAssertEqual(registry.unregisterCount, 1)
        XCTAssertFalse(state.isOn)
    }

    func testFailureAfterReachingRequestedStateDoesNotReportAnError() {
        for target in [LaunchAtLoginStatus.requiresApproval, .enabled, .disabled] {
            let enabling = target != .disabled
            let registry = FakeRegistry(enabling ? .disabled : .enabled)
            registry.failure = RegistryError()
            registry.statusOnFailure = target
            XCTAssertEqual(LaunchAtLoginState.set(enabling, using: registry), LaunchAtLoginState(status: target))
        }
    }

    func testFailureKeepsSystemStatusAndReportsTheError() {
        let registry = FakeRegistry(.disabled)
        registry.failure = RegistryError()
        let enabling = LaunchAtLoginState.set(true, using: registry)
        XCTAssertFalse(enabling.isOn)
        XCTAssertEqual(enabling.errorDescription, "Operation not permitted")

        registry.status = .enabled
        let disabling = LaunchAtLoginState.set(false, using: registry)
        XCTAssertTrue(disabling.isOn)
        XCTAssertEqual(disabling.errorDescription, "Operation not permitted")
    }

    func testPermissionFailureReindexesAndRetriesOnce() {
        for status in [LaunchAtLoginStatus.unavailable, .disabled] {
            let registry = FakeRegistry(status)
            registry.failure = POSIXError(.EPERM)
            registry.refreshSucceeds = true
            XCTAssertEqual(LaunchAtLoginState.set(true, using: registry), LaunchAtLoginState(status: .enabled))
            XCTAssertEqual(registry.registerCount, 2)
            XCTAssertEqual(registry.refreshCount, 1)
            XCTAssertEqual(registry.unregisterCount, 0)
        }
    }

    func testWrappedPermissionFailureRetries() {
        let registry = FakeRegistry(.disabled)
        registry.failure = NSError(domain: "SMAppServiceErrorDomain", code: -1,
                                   userInfo: [NSUnderlyingErrorKey: POSIXError(.EPERM) as NSError])
        registry.refreshSucceeds = true
        XCTAssertTrue(LaunchAtLoginState.set(true, using: registry).isOn)
        XCTAssertEqual(registry.registerCount, 2)
        XCTAssertTrue(registry.sessionRequests.isEmpty)
    }

    func testPermissionFailureStillRequiresApproval() {
        let registry = FakeRegistry(.disabled)
        registry.failure = POSIXError(.EPERM)
        registry.statusOnFailure = .requiresApproval
        let state = LaunchAtLoginState.set(true, using: registry)
        XCTAssertTrue(state.needsApproval)
        XCTAssertFalse(state.isOn)
        XCTAssertNil(state.errorDescription)
        XCTAssertEqual(registry.refreshCount, 0)
        XCTAssertTrue(registry.sessionRequests.isEmpty)
        XCTAssertEqual(registry.registerCount, 1)
    }

    func testPersistentPermissionFailureRemainsOff() {
        let registry = FakeRegistry(.unavailable)
        registry.failure = POSIXError(.EPERM)
        registry.refreshSucceeds = true
        registry.clearFailureOnRefresh = false
        let state = LaunchAtLoginState.set(true, using: registry)
        XCTAssertFalse(state.isOn)
        XCTAssertNotNil(state.errorDescription)
        XCTAssertEqual(registry.registerCount, 2)
        XCTAssertEqual(registry.refreshCount, 1)
    }

    func testDeniedRegistrationAndRemovalUseSessionListOnlyOnce() {
        let registry = FakeRegistry(.unavailable)
        registry.failure = NSError(domain: "SMAppServiceErrorDomain", code: 1)
        registry.refreshSucceeds = true
        registry.clearFailureOnRefresh = false
        registry.sessionWriteSucceeds = true
        for enabled in [true, true, false, false] {
            let result = LaunchAtLoginState.set(enabled, using: registry)
            XCTAssertEqual(result.isOn, enabled)
            XCTAssertNil(result.errorDescription)
        }
        XCTAssertEqual(registry.sessionRequests, [true, false])
        XCTAssertEqual(registry.refreshCount, 1)
    }

    func testUnrelatedErrorsAndApprovalDoNotTouchSessionList() {
        let registry = FakeRegistry(.disabled)
        registry.failure = NSError(domain: "OtherDomain", code: 1)
        XCTAssertNotNil(LaunchAtLoginState.set(true, using: registry).errorDescription)
        registry.status = .requiresApproval
        registry.failure = POSIXError(.EPERM)
        XCTAssertTrue(LaunchAtLoginState.set(false, using: registry).needsApproval)
        XCTAssertTrue(registry.sessionRequests.isEmpty)
        XCTAssertEqual(registry.refreshCount, 0)
    }
}
