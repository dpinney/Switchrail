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
        let request = CommandLine.arguments.last!
        let fake = Denied()
        let registry: LoginItemRegistry = request.hasPrefix("denied") ? fake : fake.real
        let controller = LaunchAtLoginController(registry: registry)
        let start = controller.state.isOn
        let enable = request.hasSuffix("On")
        print("start", request, start, fake.status, Bundle.main.bundleURL.path)
        if request.hasPrefix("read") {
            guard start == enable else { return }
        } else {
            guard start != enable else { return }
            controller.setEnabled(enable)
            RunLoop.current.run(until: Date().addingTimeInterval(2.0))
            controller.refresh()
        }
        print("result", request, controller.state, "system", fake.status)
        guard controller.state.isOn == enable, !controller.state.needsApproval,
              !controller.checking, !controller.unconfirmed, controller.state.errorDescription == nil else { return }
        print("finished")
    }
}
