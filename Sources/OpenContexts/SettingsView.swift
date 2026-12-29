import AppKit
import CoreGraphics
import OpenContextsCore
import SwiftUI

// Thin strokes and text need a brighter accent in dark mode than filled selections do.
let settingsDetailColor = NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(srgbRed: 1, green: 0.52, blue: 0.37, alpha: 1) : appAccentColor
}

extension Notification.Name {
    static let switchrailShowUpdates = Notification.Name("SwitchrailShowUpdates")
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General"
    case bar = "Switch Bar"
    case rail = "Switch Rail"
    case layout = "Layout"
    case shortcuts = "Shortcuts"
    case keyGuide = "Key Guide"
    case updates = "Updates"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .updates: "arrow.down.circle"
        case .bar: "sidebar.left"
        case .rail: "rectangle.on.rectangle"
        case .layout: "rectangle.split.3x1"
        case .shortcuts: "keyboard"
        case .keyGuide: "command"
        }
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var windowService: WindowService
    @ObservedObject var groupStore: GroupStore
    @ObservedObject var shortcuts: ShortcutController
    @ObservedObject var launchAtLogin: LaunchAtLoginController
    @State private var page: SettingsPage = .general
    @FocusState private var focusedPage: SettingsPage?
    @State private var hoveredPage: SettingsPage?
    private static let size = NSSize(width: 884, height: 624)
    private static let navigationWidth: CGFloat = 214

    private var language: AppLanguage { settings.language }

    var body: some View {
        HStack(spacing: 0) {
            navigation
            Divider()
            VStack(spacing: 0) {
                groupFileWarning
                ScrollView { pageContent(page) }
                    .id(page)
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .font(.system(size: 13))
        .tint(Color(nsColor: appAccentColor))
        .frame(width: Self.size.width, height: Self.size.height)
        .onChange(of: page) { _ in shortcuts.cancelRecording() }
        .onReceive(NotificationCenter.default.publisher(for: .switchrailShowUpdates)) { _ in
            page = .updates
        }
        .onDisappear { shortcuts.cancelRecording() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            shortcuts.cancelRecording()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            launchAtLogin.refresh()
        }
    }

    private func pageContent(_ page: SettingsPage) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            switch page {
            case .general:
                heading("General")
                generalSettings
            case .bar:
                heading("Switch Bar")
                SwitchBarSettings(settings: settings, showLayout: { self.page = .layout })
            case .rail:
                heading("Switch Rail", shortcut: true)
                SwitchRailSettings(settings: settings)
            case .layout:
                heading("Switch Bar Layout")
                SwitchBarLayout(settings: settings)
                Text(L10n.text("Switch Rail uses this edge when Center on screen is off.", language: language))
                    .font(.callout).foregroundStyle(.secondary)
            case .shortcuts:
                heading("Shortcuts")
                shortcutSettings.tint(Color(nsColor: settingsDetailColor))
            case .keyGuide: keyGuide
            case .updates: UpdateSettings(language: language)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 9) {
                if let icon = UpdateSettings.icon {
                    Image(nsImage: icon).resizable().frame(width: 44, height: 44).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: "Switchrail").font(.system(size: 16, weight: .semibold))
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(L10n.format("Version %@", version, language: language))
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.leading, 4).padding(.bottom, 16)
            ForEach(SettingsPage.allCases) { destination in
                if [.bar, .shortcuts, .updates].contains(destination) { Divider().padding(.vertical, 7) }
                navigationItem(destination)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 22)
        .frame(width: Self.navigationWidth)
        .background(Color(nsColor: .windowBackgroundColor).overlay(Color.primary.opacity(0.035)))
    }

    private func navigationItem(_ destination: SettingsPage) -> some View {
        let selected = page == destination
        return Button {
            page = destination
        } label: {
            HStack(spacing: 9) {
                Image(systemName: destination.symbol).frame(width: 20).accessibilityHidden(true)
                Text(L10n.text(destination.rawValue, language: language))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .font(.system(size: 13, weight: selected ? .semibold : .regular))
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(selected ? Color(nsColor: appAccentColor) : Color.primary.opacity(hoveredPage == destination ? 0.06 : 0),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in hoveredPage = inside ? destination : nil }
        .focused($focusedPage, equals: destination)
        .onMoveCommand { direction in
            let pages = SettingsPage.allCases
            guard direction == .up || direction == .down, let index = pages.firstIndex(of: destination) else { return }
            let next = index + (direction == .up ? -1 : 1)
            guard pages.indices.contains(next) else { return }
            focusedPage = pages[next]
            page = pages[next]
        }
    }

    private func settingsRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        SettingsRow(L10n.text(title, language: language), content: content)
    }

    private var loginSettings: some View {
        let state = launchAtLogin.state
        let failed = state.errorDescription != nil || launchAtLogin.unconfirmed
        return VStack(alignment: .leading, spacing: 6) {
            Toggle(L10n.text("Open at login", language: language), isOn: Binding(
                get: { launchAtLogin.state.isOn }, set: launchAtLogin.setEnabled
            ))
            .toggleStyle(.checkbox)
            .disabled(launchAtLogin.checking || state.needsApproval)

            if launchAtLogin.checking {
                Text(L10n.text("Checking login status…", language: language)).foregroundStyle(.secondary)
            } else if state.needsApproval || failed {
                if state.needsApproval {
                    Text(L10n.text("Allow OpenContexts in System Settings to finish turning this on.", language: language))
                } else if MainAppLoginItem.isTranslocated {
                    Text(L10n.text("Open Switchrail from Applications to change this setting.", language: language))
                } else {
                    if let error = state.errorDescription {
                        Text(L10n.format("Could not change the login setting: %@", error, language: language))
                    } else {
                        Text(L10n.text("macOS didn’t confirm the change.", language: language))
                    }
                    Text(L10n.text(state.isOn
                        ? "In Open at Login, select Switchrail and click − to remove it."
                        : "In Open at Login, click + and choose Switchrail from Applications.", language: language))
                        .foregroundStyle(.secondary)
                }
                HStack(spacing: 16) {
                    Button(L10n.text("Open Login Items", language: language)) { launchAtLogin.openSystemSettings() }
                    if !state.needsApproval && !MainAppLoginItem.isTranslocated {
                        Button(L10n.text("Show in Finder", language: language)) {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                    }
                }
                .buttonStyle(.link)
            }
        }
        .onAppear { launchAtLogin.refresh() }
    }

    private var generalSettings: some View {
        Group {
            settingsRow("Startup") { loginSettings }
            settingsRow("Menu bar") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Hide menu bar icon", language: language), isOn: Binding(
                        get: { settings.hideMenuBarIcon }, set: settings.setHideMenuBarIcon
                    ))
                    if settings.hideMenuBarIcon {
                        Text(L10n.text("While the icon is hidden, open OpenContexts again from Applications or Spotlight to show Settings.",
                                       language: language))
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
            settingsRow("Mission Control") {
                VStack(alignment: .leading, spacing: 6) {
                    Toggle(L10n.text("Show window titles, app names and icons", language: language), isOn: Binding(
                        get: { settings.missionControlLabels }, set: settings.setMissionControlLabels
                    ))
                    .toggleStyle(.checkbox)
                    if settings.missionControlLabels && !windowService.hasAccessibility {
                        Text(L10n.format("Enable %@ for window labels.",
                                         L10n.text(AccessibilitySettings.paneTitle, language: language), language: language))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            settingsRow("Language") {
                Picker(L10n.text("Language", language: language), selection: Binding(
                    get: { settings.language }, set: settings.setLanguage
                )) {
                    ForEach(AppLanguage.allCases) { option in
                        Text(option == .system ? L10n.text("System", language: language) : option.name).tag(option)
                    }
                }
                .labelsHidden()
                .frame(width: 200, alignment: .leading)
            }
            Divider()
            permissionSettings
            Divider()
            settingsRow("Feedback") { ReportBugButton(language: language) }
        }
    }

    private func status(_ active: Bool, success: String, failure: String) -> some View {
        Label {
            Text(L10n.text(active ? success : failure, language: language))
        } icon: {
            Image(systemName: active ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(active ? Color.green : Color.orange)
        }
    }

    private var permissionSettings: some View {
        let hasWindows = windowService.windows.contains { settings.showWindowsFromAllDesktops || $0.isOnCurrentSpace }
        return Group {
            settingsRow(AccessibilitySettings.paneTitle) {
                VStack(alignment: .leading, spacing: 6) {
                    status(windowService.hasAccessibility, success: "Granted", failure: "Not granted")
                    HStack(spacing: 16) {
                        Button(L10n.text("Open System Settings", language: language)) {
                            AccessibilitySettings.open(language: language)
                        }
                        Button(L10n.text("Show in Finder", language: language)) {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                    }
                    .buttonStyle(.link)
                    if !windowService.hasAccessibility {
                        Text(AccessibilitySettings.instructions(language: language))
                            .foregroundStyle(.secondary)
                    } else if windowService.hasCompletedInitialScan &&
                                !windowService.windows.contains(where: { $0.processID != ProcessInfo.processInfo.processIdentifier }) {
                        Text(L10n.text("No other windows detected. If other apps have open windows, turn access off and on again for OpenContexts.", language: language))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            settingsRow("Global shortcuts") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        status(shortcuts.isRunning, success: "Running", failure: "Not running")
                        Button(settings.allWindowsShortcut.display) { page = .shortcuts }
                            .buttonStyle(.link)
                            .help(L10n.text("Shortcuts", language: language))
                    }
                    HStack(spacing: 16) {
                        Button(L10n.text("Restart Shortcuts", language: language)) {
                            _ = shortcuts.restart()
                        }
                        .disabled(!windowService.hasAccessibility)
                        Button(L10n.text("Show Switch Rail", language: language)) {
                            _ = shortcuts.beginManualSearch()
                        }
                        .disabled(!shortcuts.isRunning || !hasWindows)
                    }
                    .buttonStyle(.link)
                    if windowService.hasAccessibility && windowService.hasCompletedInitialScan &&
                        !windowService.windows.isEmpty && !hasWindows {
                        Text(L10n.text("No windows found. Check the permission above.", language: language))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var groupFileWarning: some View {
        if let detail = groupStore.persistenceErrorDetail {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L10n.text(groupStore.isReadOnly ? "Groups are read-only." : "Group changes are unsaved.",
                                   language: language)).bold()
                    Text(L10n.format(groupStore.isReadOnly ? "Could not read group data: %@" : "Could not save group data: %@",
                                     detail, language: language))
                        .textSelection(.enabled)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    Button(L10n.text("Retry", language: language)) { _ = groupStore.retryPersistence() }
                    Button(L10n.text("Save a Copy…", language: language)) { saveRecoveryCopy() }
                }
            }
            .padding()
            Divider()
        }
    }

    private func saveRecoveryCopy() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "Switchrail-groups-\(Int(Date().timeIntervalSince1970)).json"
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let destination = panel.url else { return }
        do {
            try groupStore.saveRecoveryCopy(to: destination)
        } catch {
            NSAlert(error: error).runModal()
        }
    }

    private func heading(_ key: String, shortcut: Bool = false) -> some View {
        HStack(spacing: 10) {
            Text(L10n.text(key, language: language))
                .font(.title2.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
            if shortcut { keycap(settings.allWindowsShortcut.display) }
        }
    }

    private func keycap(_ value: String) -> some View {
        Text(verbatim: value)
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .padding(.horizontal, 7)
            .frame(minWidth: 26, minHeight: 21)
            .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 5))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(.primary.opacity(0.12), lineWidth: 1))
            .fixedSize()
    }

    private var shortcutSettings: some View {
        Group {
            Text(L10n.text("Click a shortcut to record. Esc cancels. Shift reverses direction.", language: language))
                .foregroundStyle(.secondary)
            GroupBox {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(ShortcutTarget.allCases, id: \.self) { target in
                        settingsRow(target.title) {
                            HStack {
                                shortcutButton(target: target)
                                    .disabled(target == .groupMode && !settings.switcherGroupsEnabled)
                                if target == .shrinkActiveWindow, settings.shrinkActiveWindowShortcut != nil {
                                    Button {
                                        shortcuts.cancelRecording()
                                        settings.clearShrinkShortcut()
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                    .buttonStyle(.plain)
                                    .foregroundStyle(.secondary)
                                    .help(L10n.text("Clear shortcut", language: language))
                                    .accessibilityLabel(L10n.text("Clear shortcut", language: language))
                                }
                                if target == .groupMode, settings.groupModeShortcut != nil {
                                    Button {
                                        shortcuts.cancelRecording()
                                        settings.resetGroupModeShortcut()
                                    } label: {
                                        Image(systemName: "arrow.counterclockwise")
                                    }
                                    .help(L10n.text("Restore defaults", language: language))
                                    .accessibilityLabel(L10n.text("Restore defaults", language: language))
                                }
                            }
                        }
                    }
                    if let error = shortcuts.recordingErrorKey {
                        Text(L10n.text(error, language: language)).foregroundStyle(.red)
                    }
                    Divider()
                    Button(L10n.text("Restore defaults", language: language)) {
                        shortcuts.cancelRecording()
                        settings.resetShortcuts()
                    }
                }
                .padding(10)
            }
            Button {
                page = .keyGuide
            } label: {
                Label(L10n.text("Key Guide", language: language), systemImage: "command")
            }
            .buttonStyle(.link)
        }
    }

    private func commandSection(_ section: SidebarKeyboardController.CommandGroup) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.text(section.title, language: language))
                .font(.headline).accessibilityAddTraits(.isHeader)
            Divider()
            ForEach(section.entries.indices, id: \.self) { index in
                let entry = section.entries[index]
                HStack(spacing: 8) {
                    Text(L10n.text(entry.action, language: language))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    keycap(entry.keys)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var keyGuide: some View {
        let sections = SidebarKeyboardController.commandGroups(bottom: settings.sidebarPosition == .bottom)
        return VStack(alignment: .leading, spacing: 14) {
            heading("Key Guide", shortcut: true)
            Text(L10n.format("Press Return before releasing %@ to keep Switch Bar open.",
                             settings.allWindowsShortcut.modifierDisplay, language: language))
                .foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 30) {
                ForEach([sections.prefix(2), sections.dropFirst(2)], id: \.startIndex) { column in
                    VStack(alignment: .leading, spacing: 24) {
                        ForEach(column, id: \.title) { section in commandSection(section) }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }.padding(.top, 6)
        }
    }

    private func shortcutButton(target: ShortcutTarget) -> some View {
        let recording = shortcuts.recordingTarget == target
        let groupArrows = settings.sidebarPosition == .bottom ? "↑ / ↓" : "← / →"
        let display = settings.shortcut(for: target)?.display
            ?? (target == .groupMode ? groupArrows : L10n.text("Off", language: language))
        return Button(recording ? L10n.text("Press shortcut…", language: language) : display) {
            if recording {
                shortcuts.cancelRecording()
            } else {
                shortcuts.beginRecording(target: target) { shortcut in
                    settings.setShortcut(shortcut, target: target)
                }
            }
        }
        .accessibilityLabel(L10n.text(target.title, language: language))
        .accessibilityValue(recording ? L10n.text("Press shortcut…", language: language) : display)
    }

    @MainActor
    static func selfCheck() -> Bool {
        let suite = "OpenContexts.settings-layout-check.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let service = WindowService()
        let groups = GroupStore(fileURL: FileManager.default.temporaryDirectory
            .appendingPathComponent("\(suite).json"))
        let shortcuts = ShortcutController()
        let launchAtLogin = LaunchAtLoginController(registry: LaunchAtLoginController.SelfCheckRegistry())
        func sliders(in view: NSView) -> [NSSlider] {
            (view as? NSSlider).map { [$0] } ?? view.subviews.flatMap { sliders(in: $0) }
        }
        let proofPath = ProcessInfo.processInfo.environment["SWITCHRAIL_SIDEBAR_PROOFS"]
        func export(_ host: NSView, name: String) -> Bool {
            guard let path = proofPath, path.hasPrefix("/") else { return true }
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                host.wantsLayer = true
                try PanelSmokeCheck.exportView(host, to: directory, name: "settings-\(name)")
                return true
            } catch {
                NSLog("Settings export failed: %@", String(describing: error))
                return false
            }
        }
        func fits(_ view: Self, _ page: SettingsPage) -> Bool {
            // Measure the actual document, including padding. ScrollView itself always fits.
            let document = NSHostingView(rootView: view.pageContent(page)
                .font(.system(size: 13))
                .frame(width: Self.size.width - Self.navigationWidth - 1)
                .fixedSize(horizontal: false, vertical: true))
            let height = document.fittingSize.height
            NSLog("Settings %@ %@ needs %.0f of %.0f pt", page.rawValue, settings.language.rawValue, height, Self.size.height)
            return height > 0 && height <= Self.size.height
        }
        settings.setLanguage(.en)
        for page in SettingsPage.allCases {
            NSLog("Checking settings page %@", page.rawValue)
            for position in SidebarPosition.allCases {
                settings.setSidebarPosition(position)
                settings.setSidebarItemDisplayMode(position == .left ? .icon : .iconAndTitle)
                settings.setSidebarGroupsEnabled(position != .left)
                var view = Self(settings: settings, windowService: service, groupStore: groups,
                                shortcuts: shortcuts, launchAtLogin: launchAtLogin)
                view._page = State(initialValue: page)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(origin: .zero, size: Self.size)
                host.layoutSubtreeIfNeeded()
                let controls = sliders(in: host)
                if position == .right {
                    guard export(host, name: page.rawValue) else { return false }
                    if page != .updates && page != .general && !fits(view, page) { return false }
                } else if position == .bottom && [.layout, .keyGuide].contains(page) {
                    guard export(host, name: page.rawValue + "-bottom") else { return false }
                }
                if position == .left && [.bar, .layout].contains(page) {
                    guard export(host, name: page.rawValue + "-icons") else { return false }
                }
                func hasSlider(_ range: ClosedRange<Double>, _ value: Double, label: String, enabled: Bool = true) -> Bool {
                    controls.count == 1 && controls.contains {
                        $0.minValue == range.lowerBound && $0.maxValue == range.upperBound
                            && $0.doubleValue == value && $0.frame.width > 100
                            && $0.isEnabled == enabled && $0.accessibilityLabel() == label
                    }
                }
                switch page {
                case .rail:
                    guard hasSlider(AppSettings.switcherWidthRange, AppSettings.defaultSwitcherWidthPercent,
                                    label: "Switch Rail width") else { return false }
                case .layout where position != .bottom:
                    guard hasSlider(AppSettings.sidebarWidthRange, AppSettings.defaultSidebarWidth,
                                    label: "Switch Bar width", enabled: settings.sidebarItemDisplayMode != .icon) else { return false }
                default:
                    guard controls.isEmpty else { return false }
                }
            }
        }
        // Include the Screen Recording explanation and all group options at the same time.
        settings.setSidebarPosition(.left)
        settings.setSidebarItemDisplayMode(.iconAndTitle)
        settings.setSidebarGroupsEnabled(true)
        settings.setSidebarVerticalAlignment(.center)
        settings.setSidebarPreviewMode(.snapshot)
        settings.setSwitcherPreviewMode(.live)
        settings.setShowWindowsFromAllDesktops(true)
        settings.setSwitcherDisplayMode(.focusedDisplay)
        settings.setMissionControlLabels(true)
        for language in AppLanguage.allCases where language != .system {
            settings.setLanguage(language)
            for page in [SettingsPage.general, .bar, .rail, .layout, .shortcuts, .keyGuide] {
                var view = Self(settings: settings, windowService: service, groupStore: groups,
                                shortcuts: shortcuts, launchAtLogin: launchAtLogin)
                view._page = State(initialValue: page)
                if language == .en, proofPath != nil {
                    let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
                    host.appearance = NSAppearance(named: .darkAqua)
                    host.frame = NSRect(origin: .zero, size: Self.size)
                    host.layoutSubtreeIfNeeded()
                    guard export(host, name: page.rawValue + "-dark") else { return false }
                }
                guard fits(view, page) else { return false }
            }
        }
        return true
    }
}

@MainActor
private struct UpdateSettings: View {
    static let icon = Bundle.main.url(forResource: "Switchrail", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }
    private let language: AppLanguage
    @ObservedObject private var updater = SwitchrailUpdater.shared

    init(language: AppLanguage) { self.language = language }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                if let icon = Self.icon {
                    Image(nsImage: icon)
                        .resizable().frame(width: 56, height: 56)
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: "Switchrail").font(.title2).bold()
                    if let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String {
                        Text(L10n.format("Version %@", version, language: language))
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if updater.waitingVersion != nil {
                    Button(L10n.text("Install and Restart", language: language)) { updater.installNow() }
                        .buttonStyle(.borderedProminent)
                } else {
                    Button(L10n.text("Check for Updates…", language: language)) { updater.checkNow() }
                        .disabled(!updater.canCheck || updater.isBusy)
                }
            }
            HStack(spacing: 8) {
                if let version = updater.waitingVersion {
                    Image(systemName: "checkmark.circle")
                    Text(L10n.format("Version %@", version, language: language))
                } else if updater.isBusy {
                    ProgressView().controlSize(.small).accessibilityHidden(true)
                }
                Text(verbatim: updater.status)
            }
            Divider()
            VStack(alignment: .leading, spacing: 8) {
                Toggle(L10n.text("Install updates automatically", language: language), isOn: $updater.automatic)
                    .toggleStyle(.checkbox)
                Text(L10n.text("Switchrail checks at launch and once a day. When idle, it installs the update and restarts.", language: language))
                    .foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.text("Switchrail trusts releases from dpinney/Switchrail on GitHub. Your Mac signs each update with the same key in Keychain.", language: language))
                    .foregroundStyle(.secondary)
                if let releases = URL(string: "https://github.com/dpinney/Switchrail/releases") {
                    Button(L10n.text("View releases on GitHub", language: language)) {
                        NSWorkspace.shared.open(releases)
                    }.buttonStyle(.link)
                }
            }
        }
    }
}

struct SidebarWidthSlider: NSViewRepresentable {
    @Binding var value: Double
    var language: AppLanguage
    var range = AppSettings.sidebarWidthRange
    var label = "Switch Bar width"

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSSlider { makeControl(coordinator: context.coordinator) }

    private func makeControl(coordinator: Coordinator) -> NSSlider {
        let slider = NSSlider(frame: .zero)
        slider.cell = WidthSliderCell()
        slider.minValue = range.lowerBound
        slider.maxValue = range.upperBound
        slider.doubleValue = value
        slider.isContinuous = true
        slider.target = coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setAccessibilityLabel(L10n.text(label, language: language))
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        slider.doubleValue = value
        slider.isEnabled = context.environment.isEnabled
        slider.setAccessibilityLabel(L10n.text(label, language: language))
    }

    final class Coordinator: NSObject {
        var value: Binding<Double>
        init(value: Binding<Double>) { self.value = value }

        @objc func changed(_ slider: NSSlider) { value.wrappedValue = slider.doubleValue.rounded() }
    }

    private final class WidthSliderCell: NSSliderCell {
        override func drawBar(inside rect: NSRect, flipped: Bool) {
            let knob = knobRect(flipped: flipped)
            let track = NSRect(x: rect.minX + knob.width / 2, y: knob.midY - 4,
                               width: max(0, rect.width - knob.width), height: 8)
            settingsDetailColor.withAlphaComponent(isEnabled ? 0.18 : 0.08).setFill()
            NSBezierPath(roundedRect: track, xRadius: 4, yRadius: 4).fill()
            let filled = NSRect(x: track.minX, y: track.minY,
                                width: min(max(0, knob.midX - track.minX), track.width), height: track.height)
            settingsDetailColor.withAlphaComponent(isEnabled ? 1 : 0.3).setFill()
            NSBezierPath(roundedRect: filled, xRadius: 4, yRadius: 4).fill()
        }

        override func drawKnob(_ knobRect: NSRect) {
            let knob = NSBezierPath(ovalIn: NSRect(x: knobRect.midX - 8, y: knobRect.midY - 8, width: 16, height: 16))
            NSColor.windowBackgroundColor.setFill()
            knob.fill()
            settingsDetailColor.withAlphaComponent(isEnabled ? 1 : 0.3).setStroke()
            knob.lineWidth = 2
            knob.stroke()
        }
    }

    static func selfCheck() -> Bool {
        var width = AppSettings.defaultSidebarWidth
        let view = Self(value: Binding(get: { width }, set: { width = $0 }), language: .zh)
        let coordinator = view.makeCoordinator()
        let slider = view.makeControl(coordinator: coordinator)
        guard slider.isContinuous, slider.numberOfTickMarks == 0,
              slider.accessibilityLabel() == "Switch Bar 宽度" else { return false }
        for value in [94.0, 188.4, 376.0] {
            slider.doubleValue = value
            guard slider.sendAction(slider.action, to: slider.target), width == value.rounded() else { return false }
        }
        slider.doubleValue = AppSettings.defaultSidebarWidth
        slider.appearance = NSAppearance(named: .aqua)
        for height in [20.0, 28.0] {
            slider.frame = NSRect(x: 0, y: 0, width: 400, height: height)
            guard let bitmap = slider.bitmapImageRepForCachingDisplay(in: slider.bounds),
                  let cell = slider.cell as? NSSliderCell else { return false }
            slider.cacheDisplay(in: slider.bounds, to: bitmap)
            let scale = CGFloat(bitmap.pixelsWide) / slider.bounds.width
            func accentCenter(at x: CGFloat) -> Double? {
                let rows = (0..<bitmap.pixelsHigh).filter { y in
                    guard let color = bitmap.colorAt(x: Int(x * scale), y: y)?.usingColorSpace(.sRGB) else { return false }
                    // Match the rendered accent in sRGB, allowing for edge antialiasing.
                    return color.alphaComponent >= 0.5
                        && abs(color.redComponent - appAccentColor.redComponent) < 0.15
                        && abs(color.greenComponent - appAccentColor.greenComponent) < 0.15
                        && abs(color.blueComponent - appAccentColor.blueComponent) < 0.15
                }
                guard let first = rows.first, let last = rows.last else { return nil }
                return Double(first + last) / 2
            }
            guard let trackCenter = accentCenter(at: 30),
                  let knobCenter = accentCenter(at: cell.knobRect(flipped: slider.isFlipped).midX),
                  abs(trackCenter - knobCenter) <= 1 else { return false }
        }
        return true
    }
}
