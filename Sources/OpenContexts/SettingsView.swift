import AppKit
import CoreGraphics
import OpenContextsCore
import SwiftUI

extension Notification.Name {
    static let switchrailShowUpdates = Notification.Name("SwitchrailShowUpdates")
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general = "General"
    case updates = "Updates"
    case views = "Views"
    case sidebar = "Sidebar"
    case shortcuts = "Shortcuts"

    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .general: "slider.horizontal.3"
        case .updates: "arrow.down.circle"
        case .views: "rectangle.on.rectangle"
        case .sidebar: "sidebar.left"
        case .shortcuts: "keyboard"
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

    private var language: AppLanguage { settings.language }

    var body: some View {
        HStack(spacing: 0) {
            List(selection: $page) {
                navigationItem(.general)
                navigationItem(.updates)
                Section(L10n.text("Features", language: language)) {
                    navigationItem(.views)
                    navigationItem(.sidebar)
                    navigationItem(.shortcuts)
                }
            }
            .listStyle(.sidebar)
            .frame(width: 170)
            Divider()
            VStack(spacing: 0) {
                groupFileWarning
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        switch page {
                        case .general: generalSettings
                        case .updates: UpdateSettings(language: language)
                        case .views: viewSettings
                        case .sidebar: sidebarSettings
                        case .shortcuts: shortcutSettings
                        }
                    }
                    .padding(30)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .font(.system(size: 13))
        .tint(Color(nsColor: appAccentColor))
        .frame(width: 840, height: 600)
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

    private func navigationItem(_ destination: SettingsPage) -> some View {
        Label(L10n.text(destination.rawValue, language: language), systemImage: destination.symbol)
            .font(.system(size: 14))
            .padding(.vertical, 5)
            .tag(destination)
    }

    private func settingsRow<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Text(L10n.text(title, language: language) + ":")
                .multilineTextAlignment(.trailing)
                .frame(width: 130, alignment: .trailing)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var generalSettings: some View {
        Group {
            settingsRow("Keyboard mode") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Center the sidebar on screen", language: language), isOn: Binding(
                        get: { settings.centerKeyboardSidebar }, set: settings.setCenterKeyboardSidebar
                    )).toggleStyle(.checkbox)
                    Picker(L10n.text("Sidebar zoom", language: language), selection: Binding(
                        get: { settings.keyboardScale }, set: settings.setKeyboardScale
                    )) {
                        ForEach(AppSettings.keyboardScales, id: \.self) { scale in
                            Text("\(Int(scale * 100))%").tag(scale)
                        }
                    }.pickerStyle(.segmented).frame(maxWidth: 320)
                    Text(L10n.text("Press Return while holding the switch shortcut to keep the sidebar open. Press ? for commands.", language: language))
                        .foregroundStyle(.secondary)
                }
            }
            settingsRow("Window switcher") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Show windows from all desktops", language: language), isOn: Binding(
                        get: { settings.showWindowsFromAllDesktops }, set: settings.setShowWindowsFromAllDesktops
                    ))
                    Text(L10n.text("The current desktop comes first. Windows on other desktops are grouped by desktop.", language: language))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
            }
            settingsRow("Show switcher on") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker(L10n.text("Show switcher on", language: language), selection: Binding(
                        get: { settings.switcherDisplayMode }, set: settings.setSwitcherDisplayMode
                    )) {
                        ForEach(SwitcherDisplayMode.allCases) { mode in
                            Text(mode.title(language)).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 200)
                    if let caption = settings.switcherDisplayMode.caption(language) {
                        Text(caption).foregroundStyle(.secondary)
                    }
                }
            }
            settingsRow("Window search") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Open the switcher with a shortcut to search", language: language), isOn: Binding(
                        get: { settings.searchShortcutEnabled }, set: settings.setSearchShortcutEnabled
                    ))
                    Text(L10n.format("Press %@, type to filter, then press Return to switch. Esc cancels.",
                                     settings.searchShortcut.display, language: language))
                        .foregroundStyle(.secondary)
                    if settings.searchShortcutEnabled, settings.searchShortcutHasConflict {
                        Text(L10n.text("This shortcut is already in use. Change it in Shortcuts.", language: language))
                            .foregroundStyle(.red)
                    }
                }
                .toggleStyle(.checkbox)
            }
            settingsRow("Menu bar") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Hide menu bar icon", language: language), isOn: Binding(
                        get: { settings.hideMenuBarIcon }, set: settings.setHideMenuBarIcon
                    ))
                    Text(L10n.text("While the icon is hidden, open OpenContexts again from Applications or Spotlight to show Settings.",
                                   language: language))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.checkbox)
            }
            settingsRow("Startup") {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle(L10n.text("Open at login", language: language), isOn: Binding(
                        get: { launchAtLogin.state.isOn }, set: launchAtLogin.setEnabled
                    ))
                    if launchAtLogin.state.needsApproval {
                        Text(L10n.text("Allow OpenContexts in System Settings to finish turning this on.", language: language))
                            .foregroundStyle(.secondary)
                        Button(L10n.text("Open System Settings", language: language)) {
                            launchAtLogin.openSystemSettings()
                        }
                    }
                    if let error = launchAtLogin.state.errorDescription {
                        Text(L10n.format("Could not change the login setting: %@", error, language: language))
                            .foregroundStyle(.red)
                    }
                }
                .toggleStyle(.checkbox)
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
                .frame(width: 200)
            }
            settingsRow(AccessibilitySettings.paneTitle) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(L10n.text(windowService.hasAccessibility ? "Granted" : "Not granted", language: language))
                        Button(L10n.text("Open System Settings", language: language)) {
                            AccessibilitySettings.open(language: language)
                        }
                        Button(L10n.text("Show in Finder", language: language)) {
                            NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                        }
                    }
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
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 12) {
                        Image(systemName: shortcuts.isRunning ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(shortcuts.isRunning ? Color.green : Color.orange)
                        Text(L10n.text(shortcuts.isRunning ? "Running" : "Not running", language: language))
                        Text(settings.allWindowsShortcut.display).fontWeight(.semibold)
                    }
                    HStack(spacing: 12) {
                        Button(L10n.text("Restart Shortcuts", language: language)) {
                            _ = shortcuts.restart()
                        }
                        .disabled(!windowService.hasAccessibility)
                        Button(L10n.text("Show Window Switcher", language: language)) {
                            _ = shortcuts.beginManualSearch()
                        }
                        .disabled(!shortcuts.isRunning || !windowService.windows.contains(where: {
                            settings.showWindowsFromAllDesktops || $0.isOnCurrentSpace
                        }))
                    }
                    if !windowService.hasAccessibility {
                        Text(L10n.text("Allow Switchrail to control windows before using global shortcuts.",
                                       language: language))
                    } else if !windowService.windows.contains(where: {
                        settings.showWindowsFromAllDesktops || $0.isOnCurrentSpace
                    }) {
                        Text(L10n.text("No windows found. Check the permission above.", language: language))
                    } else {
                        Text(L10n.text("Hold the shortcut modifier to keep the switcher open.", language: language))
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

    private var viewSettings: some View {
        Group {
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 16) {
                GridRow {
                    Color.clear.gridCellUnsizedAxes([.horizontal, .vertical])
                    Text(L10n.text("At the edge", language: language)).bold()
                    Text(L10n.text("Quick switch", language: language)).bold()
                }
                Divider()
                GridRow {
                    Text(L10n.text("Window order", language: language))
                    orderPicker("Sidebar order", selection: Binding(
                        get: { settings.sidebarUsesSavedOrder }, set: settings.setSidebarUsesSavedOrder
                    ))
                    orderPicker("Switcher order", selection: Binding(
                        get: { settings.switcherUsesSidebarOrder }, set: settings.setSwitcherUsesSidebarOrder
                    ))
                }
                GridRow(alignment: .firstTextBaseline) {
                    Text(L10n.text("Groups", language: language))
                    viewToggle("Enable groups", in: "Sidebar", isOn: Binding(
                        get: { settings.sidebarGroupsEnabled }, set: settings.setSidebarGroupsEnabled
                    ))
                    VStack(alignment: .leading, spacing: 8) {
                        viewToggle("Enable groups", in: "Window switcher", isOn: Binding(
                            get: { settings.switcherGroupsEnabled }, set: settings.setSwitcherGroupsEnabled
                        ))
                        Toggle(L10n.text("Start in group mode", language: language), isOn: Binding(
                            get: { settings.startsInGroupMode }, set: settings.setStartsInGroupMode
                        ))
                        .disabled(!settings.switcherGroupsEnabled)
                    }
                }
                GridRow {
                    Text(L10n.text("Pins", language: language))
                    viewToggle("Show pin icons", in: "Sidebar", isOn: Binding(
                        get: { settings.sidebarShowsPins }, set: settings.setSidebarShowsPins
                    ))
                    viewToggle("Show pin icons", in: "Window switcher", isOn: Binding(
                        get: { settings.switcherShowsPins }, set: settings.setSwitcherShowsPins
                    ))
                }
                if #available(macOS 14.0, *) {
                    GridRow {
                        Text(L10n.text("Previews", language: language))
                        previewPicker("Sidebar previews", selection: Binding(
                            get: { settings.sidebarPreviewMode }, set: settings.setSidebarPreviewMode
                        ))
                        previewPicker("Switcher previews", selection: Binding(
                            get: { settings.switcherPreviewMode }, set: settings.setSwitcherPreviewMode
                        ))
                    }
                }
            }
            .toggleStyle(.checkbox)
            Text(L10n.text("The sidebar keeps your groups and pins. Choose a separate order and preview style while switching.", language: language))
                .foregroundStyle(.secondary)
            Divider()
            if #available(macOS 14.0, *) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L10n.text("Previews", language: language)).bold()
                    Text(L10n.text("Snapshot captures a window once when it appears in the list. Live refreshes it while it’s visible.", language: language))
                    Text(L10n.text("Previews stay in memory on this Mac. OpenContexts never saves or uploads them.", language: language))
                        .foregroundStyle(.secondary)
                }
                if settings.sidebarPreviewMode != .off || settings.switcherPreviewMode != .off {
                    ScreenRecordingAccess(language: language)
                }
            } else {
                Text(L10n.text("Window previews require macOS 14 or later.", language: language))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func orderPicker(_ title: String, selection: Binding<Bool>) -> some View {
        Picker(L10n.text(title, language: language), selection: selection) {
            Text(L10n.text("Most recent first", language: language)).tag(false)
            Text(L10n.text("Saved order", language: language)).tag(true)
        }
        .labelsHidden()
    }

    private func viewToggle(_ label: String, in view: String, isOn: Binding<Bool>) -> some View {
        let title = L10n.text(label, language: language)
        let context = L10n.text(view, language: language)
        return Toggle(title, isOn: isOn)
            .accessibilityLabel(Text("\(context), \(title)"))
    }

    private func previewPicker(_ title: String, selection: Binding<WindowPreviewMode>) -> some View {
        Picker(L10n.text(title, language: language), selection: selection) {
            ForEach(WindowPreviewMode.allCases, id: \.self) { mode in
                Text(mode.title(language)).tag(mode)
            }
        }
        .labelsHidden()
        .frame(minWidth: 150)
    }

    private var sidebarSettings: some View {
        Group {
            settingsRow("Sidebar") {
                Picker(L10n.text("Sidebar", language: language), selection: Binding(
                    get: { settings.sidebarMode }, set: settings.setSidebarMode
                )) {
                    ForEach(SidebarVisibilityMode.allCases) { mode in
                        Text(mode.title(language)).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            settingsRow("Sidebar position") {
                Picker(L10n.text("Sidebar position", language: language), selection: Binding(
                    get: { settings.sidebarPosition }, set: settings.setSidebarPosition
                )) {
                    ForEach(SidebarPosition.allCases) { position in
                        Text(position.title(language)).tag(position)
                    }
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            if settings.sidebarPosition != .bottom {
                settingsRow("Vertical alignment") {
                    Picker(L10n.text("Vertical alignment", language: language), selection: Binding(
                        get: { settings.sidebarVerticalAlignment }, set: settings.setSidebarVerticalAlignment
                    )) {
                        ForEach(SidebarVerticalAlignment.allCases) { alignment in
                            Text(alignment.title(language)).tag(alignment)
                        }
                    }
                    .pickerStyle(.radioGroup)
                    .horizontalRadioGroupLayout()
                    .labelsHidden()
                }
            }
            settingsRow("Display") {
                Picker(L10n.text("Display", language: language), selection: Binding(
                    get: { settings.sidebarItemDisplayMode }, set: settings.setSidebarItemDisplayMode
                )) {
                    ForEach(SidebarItemDisplayMode.allCases) { mode in
                        Text(mode.title(language)).tag(mode)
                    }
                }
                .pickerStyle(.radioGroup)
                .horizontalRadioGroupLayout()
                .labelsHidden()
            }
            if settings.sidebarPosition != .bottom {
                settingsRow("Sidebar width") {
                    HStack(spacing: 12) {
                        SidebarWidthSlider(
                            value: Binding(get: { settings.sidebarWidth }, set: settings.setSidebarWidth),
                            language: language
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        Button {
                            settings.setSidebarWidth(AppSettings.defaultSidebarWidth)
                        } label: {
                            Image(systemName: "arrow.counterclockwise")
                        }
                        .help(L10n.text("Restore defaults", language: language))
                        .accessibilityLabel(L10n.text("Restore defaults", language: language))
                    }
                    .disabled(settings.sidebarItemDisplayMode == .icon)
                }
            }
            settingsRow("Groups") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(L10n.text("Show Ungrouped (hidden when empty)", language: language), isOn: Binding(
                        get: { settings.showUngrouped }, set: settings.setShowUngrouped
                    ))
                    .disabled(!settings.sidebarGroupsEnabled)
                    Toggle(L10n.text("Show New Group button", language: language), isOn: Binding(
                        get: { settings.showCreateGroup }, set: settings.setShowCreateGroup
                    ))
                    .disabled(!settings.sidebarGroupsEnabled)
                    if !settings.sidebarGroupsEnabled {
                        Button(L10n.text("Manage sidebar groups in Views", language: language)) { page = .views }
                            .buttonStyle(.link)
                    }
                    Toggle(L10n.text("Show apps without windows", language: language), isOn: Binding(
                        get: { settings.showWindowlessApps }, set: settings.setShowWindowlessApps
                    ))
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private var shortcutSettings: some View {
        Group {
            ForEach(ShortcutTarget.allCases, id: \.self) { target in
                settingsRow(target.title) {
                    HStack {
                        shortcutButton(target: target)
                        if target == .sidebar, settings.sidebarShortcut != nil {
                            Button(L10n.text("Disable", language: language)) {
                                shortcuts.cancelRecording()
                                settings.disableSidebarShortcut()
                            }
                        }
                        if target == .groupMode, settings.groupModeShortcut != nil {
                            Button(L10n.text("Restore defaults", language: language)) {
                                shortcuts.cancelRecording()
                                settings.resetGroupModeShortcut()
                            }
                        }
                    }
                    .disabled(target == .groupMode && !settings.switcherGroupsEnabled)
                }
            }
            settingsRow("Shortcuts") {
                VStack(alignment: .leading, spacing: 16) {
                    Text(L10n.text("Click a shortcut to record. Esc cancels; Shift switches backward.", language: language))
                        .foregroundStyle(.secondary)
                    Text(L10n.text("Press ? in the sidebar for keyboard commands. Esc returns to your previous app.", language: language))
                        .foregroundStyle(.secondary)
                    DisclosureGroup(L10n.text("Sidebar shortcuts", language: language)) {
                        Text(SidebarKeyboardController.help(bottom: settings.sidebarPosition == .bottom, language: language))
                            .lineSpacing(5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.top, 8)
                    }
                    Button(L10n.text("Restore defaults", language: language)) {
                        shortcuts.cancelRecording()
                        settings.resetShortcuts()
                    }
                    if let error = shortcuts.recordingErrorKey {
                        Text(L10n.text(error, language: language)).foregroundStyle(.red)
                    }
                }
            }
        }
    }

    private func shortcutButton(target: ShortcutTarget) -> some View {
        let recording = shortcuts.recordingTarget == target
        let display = settings.shortcut(for: target)?.display
            ?? (target == .groupMode ? "← / →" : L10n.text("Off", language: language))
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
        for page in SettingsPage.allCases {
            NSLog("Checking settings page %@", page.rawValue)
            for position in SidebarPosition.allCases {
                settings.setSidebarPosition(position)
                var view = Self(settings: settings, windowService: service, groupStore: groups,
                                shortcuts: shortcuts, launchAtLogin: launchAtLogin)
                view._page = State(initialValue: page)
                let host = NSHostingView(rootView: view)
                host.frame = NSRect(x: 0, y: 0, width: 840, height: 600)
                host.layoutSubtreeIfNeeded()
                let controls = sliders(in: host)
                let showsWidth = page == .sidebar && position != .bottom
                guard controls.count == (showsWidth ? 1 : 0) else { return false }
                if let slider = controls.first {
                    guard slider.doubleValue == AppSettings.defaultSidebarWidth,
                          slider.frame.width > 100 else { return false }
                }
            }
        }
        return true
    }
}

@MainActor
private struct UpdateSettings: View {
    private static let icon = Bundle.main.url(forResource: "Switchrail", withExtension: "icns")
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

private struct ScreenRecordingAccess: View {
    let language: AppLanguage
    @State private var granted = false
    @State private var failedToOpen = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L10n.text("Screen Recording", language: language)).bold()
                Text(L10n.text(granted ? "Granted" : "Not granted", language: language))
                    .foregroundStyle(.secondary)
            }
            if !granted {
                Text(L10n.text("Allow Screen Recording for previews. Until then, you’ll see app icons.", language: language))
                HStack {
                    Button(L10n.text("Request access", language: language)) {
                        granted = CGRequestScreenCaptureAccess()
                    }
                    Button(L10n.text("Open System Settings", language: language)) {
                        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                        failedToOpen = URL(string: link).map { !NSWorkspace.shared.open($0) } ?? true
                    }
                }
                if failedToOpen {
                    Text(L10n.text("Couldn’t open System Settings.", language: language)).foregroundStyle(.red)
                }
            }
        }
        .onAppear { granted = CGPreflightScreenCaptureAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = CGPreflightScreenCaptureAccess()
        }
    }
}

struct SidebarWidthSlider: NSViewRepresentable {
    @Binding var value: Double
    var language: AppLanguage

    func makeCoordinator() -> Coordinator { Coordinator(value: $value) }

    func makeNSView(context: Context) -> NSSlider { makeControl(coordinator: context.coordinator) }

    private func makeControl(coordinator: Coordinator) -> NSSlider {
        let slider = NSSlider(frame: .zero)
        slider.cell = WidthSliderCell()
        slider.minValue = AppSettings.sidebarWidthRange.lowerBound
        slider.maxValue = AppSettings.sidebarWidthRange.upperBound
        slider.doubleValue = value
        slider.isContinuous = true
        slider.target = coordinator
        slider.action = #selector(Coordinator.changed(_:))
        slider.setAccessibilityLabel(L10n.text("Sidebar width", language: language))
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.value = $value
        slider.doubleValue = value
        slider.isEnabled = context.environment.isEnabled
        slider.setAccessibilityLabel(L10n.text("Sidebar width", language: language))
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
            appAccentColor.withAlphaComponent(isEnabled ? 0.18 : 0.08).setFill()
            NSBezierPath(roundedRect: track, xRadius: 4, yRadius: 4).fill()
            let filled = NSRect(x: track.minX, y: track.minY,
                                width: min(max(0, knob.midX - track.minX), track.width), height: track.height)
            appAccentColor.withAlphaComponent(isEnabled ? 1 : 0.3).setFill()
            NSBezierPath(roundedRect: filled, xRadius: 4, yRadius: 4).fill()
        }

        override func drawKnob(_ knobRect: NSRect) {
            let knob = NSBezierPath(ovalIn: NSRect(x: knobRect.midX - 8, y: knobRect.midY - 8, width: 16, height: 16))
            NSColor.windowBackgroundColor.setFill()
            knob.fill()
            appAccentColor.withAlphaComponent(isEnabled ? 1 : 0.3).setStroke()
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
              slider.accessibilityLabel() == "侧边栏宽度" else { return false }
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
            func blueCenter(at x: CGFloat) -> Double? {
                let rows = (0..<bitmap.pixelsHigh).filter { y in
                    guard let color = bitmap.colorAt(x: Int(x * scale), y: y)?.usingColorSpace(.sRGB) else { return false }
                    return color.blueComponent > 0.8 && color.redComponent < 0.5 && color.greenComponent < 0.75
                }
                guard let first = rows.first, let last = rows.last else { return nil }
                return Double(first + last) / 2
            }
            guard let trackCenter = blueCenter(at: 30),
                  let knobCenter = blueCenter(at: cell.knobRect(flipped: slider.isFlipped).midX),
                  abs(trackCenter - knobCenter) <= 1 else { return false }
        }
        return true
    }
}
