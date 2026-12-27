import Combine
import Foundation
import CoreServices
import OpenContextsCore
import ServiceManagement
import SwitchrailLoginItems

final class MainAppLoginItem: LoginItemRegistry {
    var status: LaunchAtLoginStatus {
        switch SMAppService.mainApp.status {
        case .enabled: .enabled
        case .notRegistered: .disabled
        case .requiresApproval: .requiresApproval
        case .notFound: .unavailable
        @unknown default: .unavailable
        }
    }

    static var isTranslocated: Bool {
        Bundle.main.bundleURL.pathComponents.contains("AppTranslocation")
    }

    func refreshApplicationRegistration() -> Bool {
        let bundle = Bundle.main.bundleURL
        guard bundle.pathExtension == "app", !Self.isTranslocated else { return false }
        return LSRegisterURL(bundle as CFURL, true) == noErr
    }

    func setSessionLoginItem(_ enabled: Bool) -> Bool {
        let app = Bundle.main.bundleURL.standardizedFileURL
        let applications = FileManager.default.urls(for: .applicationDirectory, in: [.localDomainMask, .userDomainMask])
        guard !Self.isTranslocated, app.lastPathComponent == "Switchrail.app",
              applications.contains(where: { $0.standardizedFileURL.path == app.deletingLastPathComponent().path }),
              status != .requiresApproval else { return false }
        return SwitchrailSetSessionLoginItem(app as CFURL, enabled)
    }

    func register() throws { try SMAppService.mainApp.register() }
    func unregister() throws { try SMAppService.mainApp.unregister() }
}

/// Mirrors the system login item for the Settings toggle. Nothing is stored in UserDefaults because users can
/// also change the login item in System Settings.
@MainActor
final class LaunchAtLoginController: ObservableObject {
    @Published private(set) var state: LaunchAtLoginState
    @Published private(set) var checking = false
    @Published private(set) var unconfirmed = false
    private var verification: Task<Void, Never>?
    private let registry: LoginItemRegistry

    init(registry: LoginItemRegistry = MainAppLoginItem()) {
        self.registry = registry
        state = LaunchAtLoginState(status: registry.status)
    }

    func refresh() {
        let next = LaunchAtLoginState(status: registry.status)
        guard next.status != state.status else { return }
        unconfirmed = false
        state = next
    }

    func setEnabled(_ enabled: Bool) {
        verification?.cancel()
        unconfirmed = false
        state = LaunchAtLoginState.set(enabled, using: registry)
        checking = state.isRegistered != enabled && state.errorDescription == nil
        guard state.isRegistered != enabled else { return }
        // Service Management can return before the system status settles.
        // Only re-read here, never repeat a registration in the background.
        verification = Task { [weak self] in
            for delay in [200, 500, 1000] {
                try? await Task.sleep(nanoseconds: UInt64(delay) * 1_000_000)
                guard !Task.isCancelled, let self else { return }
                self.refresh()
                if self.state.isRegistered == enabled { break }
            }
            self?.finishChecking(enabled)
        }
    }

    private func finishChecking(_ enabled: Bool) {
        checking = false
        unconfirmed = state.isRegistered != enabled && state.errorDescription == nil
    }

    func openSystemSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    final class SelfCheckRegistry: LoginItemRegistry {
        var status = LaunchAtLoginStatus.disabled
        var failRegistration = false
        var delayed = false
        func refreshApplicationRegistration() -> Bool { false }
        func setSessionLoginItem(_ enabled: Bool) -> Bool { false }
        func register() throws {
            if failRegistration { throw CocoaError(.fileWriteNoPermission) }
            if !delayed { status = .requiresApproval }
        }
        func unregister() throws { status = .disabled }
    }

    static func selfCheck() -> Bool {
        let registry = SelfCheckRegistry()
        let controller = LaunchAtLoginController(registry: registry)
        guard !controller.state.isOn else { return false }
        controller.setEnabled(true)
        guard !controller.state.isOn, controller.state.needsApproval else { return false }
        // Approving or removing the login item in System Settings shows up on the next refresh.
        registry.status = .enabled
        controller.refresh()
        guard controller.state == LaunchAtLoginState(status: .enabled) else { return false }
        registry.status = .disabled
        controller.refresh()
        guard !controller.state.isOn else { return false }
        registry.failRegistration = true
        controller.setEnabled(true)
        guard controller.state.errorDescription != nil else { return false }
        // Returning to Settings must not erase the recovery steps if nothing changed.
        controller.refresh()
        guard controller.state.errorDescription != nil else { return false }
        registry.failRegistration = false
        registry.delayed = true
        controller.setEnabled(true)
        guard controller.checking, !controller.state.isOn else { return false }
        controller.finishChecking(true)
        guard controller.unconfirmed else { return false }
        registry.status = .enabled
        controller.refresh()
        guard controller.state.isOn, !controller.unconfirmed else { return false }
        controller.setEnabled(false)
        return controller.state == LaunchAtLoginState(status: .disabled)
    }
}
