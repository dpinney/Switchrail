import AppKit
import ApplicationServices

@MainActor
enum AccessibilitySettings {
    static var paneTitle: String {
        if #available(macOS 27.3, *) { return "System & App Protection Override" }
        if #available(macOS 27, *) { return "Device Control and Data Access" }
        return "Accessibility"
    }

    static func instructions(language: AppLanguage) -> String {
        L10n.format("In Privacy & Security → %@, select Switchrail. Show in Finder locates this copy.",
                    L10n.text(paneTitle, language: language), language: language)
    }

    static func open(language: AppLanguage) {
        // Register the requesting app even on a fresh install. The prompt alone
        // may be suppressed after macOS has already recorded a decision.
        if !AXIsProcessTrusted() {
            let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
        }

        let pane = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        guard !NSWorkspace.shared.open(pane) else { return }

        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = L10n.text("Couldn’t open System Settings.", language: language)
        alert.informativeText = instructions(language: language)
        alert.runModal()
    }
}
