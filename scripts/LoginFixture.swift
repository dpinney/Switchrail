import AppKit
import ServiceManagement

// Simulate EPERM only at the two SMAppService write calls. The controller,
// refresh, current-user login item and all status reads use real system APIs.
final class Denied: LoginItemRegistry {
    let real = MainAppLoginItem()
    var status: LaunchAtLoginStatus { real.status }
    func register() throws { throw POSIXError(.EPERM) }
    func unregister() throws { throw POSIXError(.EPERM) }
    func refreshApplicationRegistration() -> Bool { real.refreshApplicationRegistration() }
    func setSessionLoginItem(_ enabled: Bool) -> Bool {
        print("session write", enabled)
        return real.setSessionLoginItem(enabled)
    }
}

@main
struct LoginFixture {
    @MainActor static func main() {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        let fake = Denied()
        print("start", fake.status, Bundle.main.bundleURL.path)
        guard !LaunchAtLoginState(status: fake.status).isRegistered else { exit(2) }
        defer { _ = fake.real.setSessionLoginItem(false) }
        for registry in [fake as LoginItemRegistry, fake.real as LoginItemRegistry] {
            let controller = LaunchAtLoginController(registry: registry)
            for enabled in [true, true, false, false] {
                controller.setEnabled(enabled)
                RunLoop.current.run(until: Date().addingTimeInterval(2.0))
                controller.refresh()
                let reopened = LaunchAtLoginController(registry: fake.real)
                print("request", enabled, "system", fake.status, "state", controller.state, "reopened", reopened.state)
                guard fake.status == (enabled ? .enabled : fake.status), controller.state.isOn == enabled,
                      !controller.state.needsApproval, reopened.state.isOn == enabled, !controller.checking,
                      !controller.unconfirmed, controller.state.errorDescription == nil else { return }
            }
        }
        print("finished")
    }
}
