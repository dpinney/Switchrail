import AppKit
import ServiceManagement

@main
struct LoginFixture {
    @MainActor static func main() {
        _ = NSApplication.shared
        let item = MainAppLoginItem()
        print("before:", item.status)
        guard item.status != .enabled && item.status != .requiresApproval else { exit(1) }
        for attempt in 1...2 {
            do { try item.register(); print("register ok", attempt) }
            catch { print("register failed", error as NSError) }
            for delay in [0.0, 0.3, 1.0] {
                if delay > 0 { RunLoop.current.run(until: Date().addingTimeInterval(delay)) }
                print("after register", delay, item.status)
            }
            do { try item.unregister(); print("unregister ok") }
            catch { print("unregister failed", error as NSError) }
            print("after unregister", item.status)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            print("after 1 second", item.status)
        }
    }
}
