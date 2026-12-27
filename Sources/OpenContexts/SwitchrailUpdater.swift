import AppKit
import Combine
import OpenContextsCore

/// The feed only names releases. Installation always uses the currently installed
/// helper and the identity pinned by the user's original local install.
@MainActor
final class SwitchrailUpdater: ObservableObject {
    static let shared = SwitchrailUpdater()

    private static let preference = "SwitchrailAutomaticUpdates"
    private static let application = "/Applications/Switchrail.app"
    private let state = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/Switchrail/Local Signing", isDirectory: true)
    private let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    private var language: () -> AppLanguage = { .system }
    private var canRestart: (_ automatic: Bool) -> Bool = { _ in false }
    private var save: () -> Bool = { false }
    private var schedule: Task<Void, Never>?
    private var operation: Task<Void, Never>?
    private var backgroundCheck = false
    private var failedVersion: String?
    private var approval: FileHandle?
    private var helper: Process?

    @Published private(set) var status = ""
    @Published private(set) var isBusy = false
    @Published private(set) var waitingVersion: String?
    @Published private(set) var canCheck = false
    @Published var automatic = UserDefaults.standard.object(forKey: preference) as? Bool ?? true {
        didSet {
            guard automatic != oldValue else { return }
            UserDefaults.standard.set(automatic, forKey: Self.preference)
            if !automatic && backgroundCheck { operation?.cancel() }
            if !isBusy { showDefaultStatus() }
            scheduleChecks()
        }
    }

    private func show(_ key: String) { status = L10n.text(key, language: language()) }

    private func showDefaultStatus() {
        if !canCheck { show("Run the local installer once to enable updates.") }
        else if failedVersion != nil { show("Update failed. Your previous version was kept.") }
        else { show(automatic ? "Ready to check for updates." : "Automatic updates are off.") }
    }

    func start(language: @escaping () -> AppLanguage, canRestart: @escaping (Bool) -> Bool,
               save: @escaping () -> Bool) {
        self.language = language
        self.canRestart = canRestart
        self.save = save
        let files = FileManager.default
        canCheck = Bundle.main.bundlePath == Self.application &&
            Bundle.main.bundleIdentifier == "com.dpinney.Switchrail" &&
            files.isReadableFile(atPath: state.appendingPathComponent("identity").path) &&
            files.isReadableFile(atPath: Self.application + "/Contents/Resources/update-locally.sh")
        let failure = state.appendingPathComponent("update-failed")
        if canCheck {
            failedVersion = try? String(contentsOf: failure, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        showDefaultStatus()
        let args = CommandLine.arguments
        if canCheck, let i = args.firstIndex(of: "--switchrail-updated"), args.indices.contains(i + 1),
           let token = UUID(uuidString: args[i + 1]), token.uuidString == args[i + 1] {
            // The helper only commits the swap after our AppKit startup completed.
            do {
                try Data(version.utf8).write(to: state.appendingPathComponent("ready-" + token.uuidString),
                                             options: .withoutOverwriting)
                try? files.removeItem(at: failure)
                failedVersion = nil
                show("Update installed.")
            } catch { show("Couldn’t sign or install. Check your login Keychain and Applications permissions.") }
        }
        scheduleChecks()
    }

    private func scheduleChecks() {
        schedule?.cancel()
        guard canCheck, automatic else { return }
        schedule = Task {
            // Launch and shortcut registration never wait for GitHub or Keychain.
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            while !Task.isCancelled && automatic {
                check(background: true)
                try? await Task.sleep(nanoseconds: 86_400_000_000_000)
            }
        }
    }

    func checkNow() {
        if let waitingVersion {
            if confirm(waitingVersion) { installNow() }
        } else {
            check(background: false)
        }
    }

    // A user who opens Settings while an automatic update waits for idle
    // can approve that same download without starting a second request.
    func installNow() {
        guard waitingVersion != nil, operation?.isCancelled == false else { return }
        backgroundCheck = false
        waitingVersion = nil
    }

    private func waitForIdle(_ version: String, limit: Int? = nil) async throws -> Bool {
        defer { waitingVersion = nil }
        var attempts = 0
        while !canRestart(backgroundCheck) {
            if let limit, attempts >= limit { return false }
            if backgroundCheck { waitingVersion = version }
            show("Waiting for Switchrail to be idle…")
            try await Task.sleep(nanoseconds: 2_000_000_000)
            attempts += 1
        }
        try Task.checkCancellation()
        return true
    }

    private func check(background: Bool) {
        guard canCheck, !isBusy else { return }
        backgroundCheck = background
        isBusy = true
        operation = Task {
            defer {
                isBusy = false
                operation = nil
                backgroundCheck = false
                if Task.isCancelled { showDefaultStatus() }
            }
            do {
                show("Checking for updates…")
                guard let release = try await SwitchrailRelease.check(currentVersion: version) else {
                    show("Switchrail is up to date.")
                    return
                }
                try Task.checkCancellation()
                // Never get caught in a crash / rollback / immediate reinstallation loop.
                if background && release.version == failedVersion { showDefaultStatus(); return }
                if !background && !confirm(release.version) { showDefaultStatus(); return }
                let directory = FileManager.default.temporaryDirectory
                    .appendingPathComponent("SwitchrailDownload." + UUID().uuidString, isDirectory: true)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false,
                                                        attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: directory) }
                show("Downloading and verifying the update…")
                let archive = try await release.download(to: directory)
                try Task.checkCancellation()
                guard try await waitForIdle(release.version) else { return }
                guard save() else { show("Save your group changes before updating."); return }
                show("Signing with your saved Keychain identity…")
                do {
                    let gate = try await stage(archive, release: release)
                    defer {
                        try? gate.close()
                        approval = nil
                        helper = nil
                    }
                    try Task.checkCancellation()
                    // Keychain may have prompted while staging. Give the user time to finish.
                    guard try await waitForIdle(release.version, limit: 100), helper?.isRunning == true else {
                        showDefaultStatus()
                        return
                    }
                    guard save() else { show("Save your group changes before updating."); return }
                    try FileManager.default.removeItem(at: directory)
                    show("Restarting Switchrail…")
                    approval = gate
                    NSApp.terminate(nil)
                    // Any cancelled termination closes stdin without authorizing replacement.
                    showDefaultStatus()
                } catch {
                    helper = nil
                    show("Couldn’t sign or install. Check your login Keychain and Applications permissions.")
                }
            } catch SwitchrailRelease.Failure.rateLimit {
                show("GitHub’s request limit was reached. Try again later.")
            } catch {
                show("Couldn’t verify the update. Try again later.")
            }
        }
    }

    private func confirm(_ newVersion: String) -> Bool {
        let prompt = NSAlert()
        prompt.messageText = L10n.format("Install Switchrail %@?", newVersion, language: language())
        prompt.informativeText = L10n.text("Switchrail trusts releases from dpinney/Switchrail on GitHub. Your Mac signs each update with the same key in Keychain.", language: language())
        prompt.addButton(withTitle: L10n.text("Install and Restart", language: language()))
        prompt.addButton(withTitle: L10n.text("Cancel", language: language()))
        return prompt.runModal() == .alertFirstButtonReturn
    }

    /// The child stages and signs before we quit. Only an explicit GO from
    /// applicationWillTerminate permits it to replace the app after this PID exits.
    private func stage(_ archive: URL, release: SwitchrailRelease) async throws -> FileHandle {
        let task = Process()
        let input = Pipe(), output = Pipe()
        task.executableURL = URL(fileURLWithPath: "/bin/bash")
        task.arguments = [Self.application + "/Contents/Resources/update-locally.sh",
                          "--update", archive.path, release.sha256, release.version,
                          version, String(ProcessInfo.processInfo.processIdentifier)]
        // Keep Keychain's user context, without inheriting shell startup overrides.
        task.environment = ["HOME": NSHomeDirectory(), "TMPDIR": NSTemporaryDirectory(),
                            "USER": NSUserName(), "LOGNAME": NSUserName(),
                            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        task.currentDirectoryURL = URL(fileURLWithPath: "/", isDirectory: true)
        task.standardInput = input
        task.standardOutput = output
        task.standardError = FileHandle.nullDevice
        let writer = input.fileHandleForWriting
        guard fcntl(writer.fileDescriptor, F_SETNOSIGPIPE, 1) != -1 else { throw CocoaError(.fileWriteUnknown) }
        try task.run()
        helper = task
        do {
            for try await line in output.fileHandleForReading.bytes.lines {
                try Task.checkCancellation()
                if line == "SWITCHRAIL_READY" { return writer }
            }
            throw CocoaError(.fileReadCorruptFile)
        } catch {
            try? writer.close()
            throw error
        }
    }

    func willTerminate() {
        schedule?.cancel()
        if let approval {
            try? approval.write(contentsOf: Data("GO\n".utf8))
            try? approval.close()
        } else {
            operation?.cancel()
        }
    }
}
