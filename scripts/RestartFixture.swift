// Compiled only by test-update-restart.sh, outside the application target.
// The network and UI strings are fixtures. The Process, pipes, signatures,
// NSApplication termination, open command and new launch are real.
import AppKit
import Combine
import CryptoKit

private let fixture = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
enum AppLanguage { case system }
enum L10n {
    static func text(_ key: String, language: AppLanguage) -> String { key }
    static func format(_ key: String, _ arg: String, language: AppLanguage) -> String { key }
}

struct SwitchrailRelease {
    enum Failure: Error { case rateLimit }
    let version = "1.0.4"
    let sha256: String
    static func check(currentVersion: String) async throws -> Self? {
        guard currentVersion == "1.0.2" else { return nil }
        let bytes = try Data(contentsOf: fixture.appendingPathComponent("1.0.4.zip"))
        return Self(sha256: SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined())
    }
    func download(to folder: URL) async throws -> URL {
        let destination = folder.appendingPathComponent("Switchrail.zip")
        try FileManager.default.copyItem(at: fixture.appendingPathComponent("1.0.4.zip"), to: destination)
        return destination
    }
}

@main
@MainActor
final class RestartFixture: NSObject, NSApplicationDelegate {
    private var subscription: AnyCancellable?
    static func main() {
        let application = NSApplication.shared
        let delegate = RestartFixture()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let coordinator = SwitchrailUpdater.shared
        subscription = coordinator.$status.sink { message in
            NSLog("Update test: %@", message)
            if message.hasPrefix("Couldn’t") {
                try? Data().write(to: fixture.appendingPathComponent("failed"))
                DispatchQueue.main.async { NSApp.terminate(nil) }
            }
        }
        coordinator.start(language: { .system }, canRestart: { _ in true }, save: { true })
        precondition(coordinator.canCheck && coordinator.automatic)
        if CommandLine.arguments.contains("--switchrail-updated") {
            precondition(coordinator.status == "Update installed.")
            try! Data().write(to: fixture.appendingPathComponent("started"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { NSApp.terminate(nil) }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { NSApp.terminate(nil) }
    }

    func applicationWillTerminate(_ notification: Notification) {
        SwitchrailUpdater.shared.willTerminate()
    }
}
