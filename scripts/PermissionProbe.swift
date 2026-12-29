// Launch Services runs this unsigned-in-user-settings probe independently from the test host.
import AppKit
import ApplicationServices

@main @MainActor
final class PermissionProbe: NSObject, NSApplicationDelegate {
    let labels = MissionControlLabels()
    let folder = URL(fileURLWithPath:CommandLine.arguments.last!)
    var count:Int { NSApp.windows.filter { $0.level == .statusBar && $0.isVisible }.count }
    static func main() {
        let app = NSApplication.shared
        let delegate = PermissionProbe()
        app.setActivationPolicy(.accessory)
        app.delegate = delegate
        withExtendedLifetime(delegate){app.run()}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            // Even if enabled while untrusted, the reader itself must never request a grant.
            labels.setEnabled(true)
            let permission = AXIsProcessTrusted()
            let capture = CGPreflightScreenCaptureAccess()
            var high = 0
            for _ in 0..<150 {
                high = max(high,count)
                let info="trusted=\(permission) capture=\(capture) current=\(count) high=\(high)"
                try? Data(info.utf8).write(to:folder.appendingPathComponent("state"),options:.atomic)
                if FileManager.default.fileExists(atPath:folder.appendingPathComponent("exit").path) {break}
                try? await Task.sleep(nanoseconds:80_000_000)
            }
            labels.setEnabled(false)
            exit(0)
        }
    }
}
