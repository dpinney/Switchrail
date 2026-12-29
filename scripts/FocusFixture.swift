import AppKit
import Foundation

@main @MainActor
final class FocusFixture: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    var timer: Timer?
    var changed = false
    let directory = URL(fileURLWithPath: CommandLine.arguments[1])
    static func main() {
        let application = NSApplication.shared
        let delegate = FocusFixture()
        application.setActivationPolicy(.regular)
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let screen = NSScreen.main else { exit(1) }
        let area = screen.visibleFrame
        let start = NSRect(x: area.midX - 300, y: area.midY - 200, width: 600, height: 400)
        for i in 0...1 {
            let w = NSWindow(contentRect: .zero, styleMask: [.titled,.closable,.resizable,.miniaturizable], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "Shrink test \(i)"
            w.setFrame(start.offsetBy(dx: CGFloat(22 * i), dy: CGFloat(24 * i)), display: true)
            w.minSize = CGSize(width: 470, height: 260)
            w.orderFront(nil)
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        windows[0].makeKeyAndOrderFront(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.record() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 36) { exit(0) }
    }
    func record() {
        guard NSApp.isActive else { return }
        if FileManager.default.fileExists(atPath: directory.appendingPathComponent("next").path),
           NSApp.keyWindow !== windows[1] { windows[1].makeKeyAndOrderFront(nil) }
        if !changed && FileManager.default.fileExists(atPath: directory.appendingPathComponent("fixed").path) {
            changed = true
            windows[1].styleMask.remove(.resizable)
            windows[1].minSize = windows[1].frame.size
            windows[1].maxSize = windows[1].frame.size
        }
        guard let index = windows.firstIndex(where: { NSApp.keyWindow === $0 }) else { return }
        let rows = [String(index)] + windows.flatMap { w in
            [w.frame.midX,w.frame.midY,w.frame.width,w.frame.height].map { String(Double($0)) }
        }
        try? Data(rows.joined(separator: ",").utf8).write(to: directory.appendingPathComponent("frames"), options: .atomic)
    }
}
