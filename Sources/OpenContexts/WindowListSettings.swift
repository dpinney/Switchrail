import AppKit
import CoreGraphics
import OpenContextsCore
import SwiftUI

struct SettingsRow<Content: View>: View {
    let title: String
    let alignment: VerticalAlignment
    let content: Content

    init(_ title: String, alignment: VerticalAlignment = .firstTextBaseline, @ViewBuilder content: () -> Content) {
        self.title = title
        self.alignment = alignment
        self.content = content()
    }

    var body: some View {
        HStack(alignment: alignment, spacing: 16) {
            Text(title).frame(width: 150, alignment: .leading)
            content.frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct SwitchBarSettings: View {
    @ObservedObject var settings: AppSettings
    let showLayout: () -> Void
    private var language: AppLanguage { settings.language }

    private var placement: String {
        var parts = [settings.sidebarPosition.title(language)]
        if settings.sidebarPosition != .bottom { parts.append(settings.sidebarVerticalAlignment.title(language)) }
        parts.append(settings.sidebarItemDisplayMode.title(language))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        SettingsBox {
            SettingsRow(L10n.text("Visibility", language: language)) {
                Picker(L10n.text("Visibility", language: language), selection: Binding(
                    get: { settings.sidebarMode }, set: settings.setSidebarMode
                )) {
                    ForEach(SidebarVisibilityMode.allCases) { mode in
                        Text(mode.title(language)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }
            SettingsRow(L10n.text("Layout", language: language)) {
                Button(action: showLayout) {
                    HStack(spacing: 6) {
                        Text(placement)
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }
                }
                .buttonStyle(.link)
                .accessibilityLabel(L10n.text("Switch Bar Layout", language: language))
                .accessibilityValue(placement)
            }
        }
        SettingsBox {
            WindowListOptions(language: language,
                              savedOrder: Binding(get: { settings.sidebarUsesSavedOrder }, set: settings.setSidebarUsesSavedOrder),
                              previews: Binding(get: { settings.sidebarPreviewMode }, set: settings.setSidebarPreviewMode),
                              appNames: Binding(get: { settings.sidebarShowsAppNames }, set: settings.setSidebarShowsAppNames),
                              pins: Binding(get: { settings.sidebarShowsPins }, set: settings.setSidebarShowsPins),
                              titlesVisible: settings.sidebarItemDisplayMode == .iconAndTitle)
            Divider()
            groups
        }
        PreviewAccess(language: language, mode: settings.sidebarPreviewMode)
    }

    private var groups: some View {
        SettingsRow(L10n.text("Groups", language: language), alignment: .top) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    ForEach([false, true], id: \.self) { grouped in
                        LayoutChoice(L10n.text(grouped ? "Grouped" : "One list", language: language),
                                     diagram: .groups(grouped), selected: settings.sidebarGroupsEnabled == grouped) {
                            settings.setSidebarGroupsEnabled(grouped)
                        }
                    }
                }
                if settings.sidebarGroupsEnabled {
                    HStack(spacing: 20) {
                        Toggle(L10n.text("Show Ungrouped", language: language), isOn: Binding(
                            get: { settings.showUngrouped }, set: settings.setShowUngrouped
                        ))
                        Toggle(L10n.text("Show New Group button", language: language), isOn: Binding(
                            get: { settings.showCreateGroup }, set: settings.setShowCreateGroup
                        ))
                    }
                    .toggleStyle(.checkbox)
                }
            }
        }
    }
}

struct SwitchRailSettings: View {
    @ObservedObject var settings: AppSettings
    private var language: AppLanguage { settings.language }

    var body: some View {
        SettingsBox {
            WidthControl(label: "Switch Rail width", language: language,
                         value: Binding(get: { settings.switcherWidthPercent }, set: settings.setSwitcherWidthPercent),
                         range: AppSettings.switcherWidthRange, reset: AppSettings.defaultSwitcherWidthPercent, unit: "%")
                .help(L10n.text("Width of the usable area on each display.", language: language))
            SettingsRow(L10n.text("Zoom", language: language)) {
                HStack(spacing: 20) {
                    Picker(L10n.text("Zoom", language: language), selection: Binding(
                        get: { settings.keyboardScale }, set: settings.setKeyboardScale
                    )) {
                        ForEach(AppSettings.keyboardScales, id: \.self) { scale in
                            Text("\(Int(scale * 100))%").tag(scale)
                        }
                    }
                    .labelsHidden().pickerStyle(.segmented).fixedSize()
                    Toggle(L10n.text("Center on screen", language: language), isOn: Binding(
                        get: { settings.centerKeyboardSidebar }, set: settings.setCenterKeyboardSidebar
                    )).toggleStyle(.checkbox)
                }
            }
            Divider()
            displays
        }
        SettingsBox {
            WindowListOptions(language: language,
                              savedOrder: Binding(get: { settings.switcherUsesSidebarOrder }, set: settings.setSwitcherUsesSidebarOrder),
                              previews: Binding(get: { settings.switcherPreviewMode }, set: settings.setSwitcherPreviewMode),
                              appNames: Binding(get: { settings.switcherShowsAppNames }, set: settings.setSwitcherShowsAppNames),
                              pins: Binding(get: { settings.switcherShowsPins }, set: settings.setSwitcherShowsPins),
                              titlesVisible: true)
            Divider()
            SettingsRow(L10n.text("Groups", language: language)) {
                HStack(spacing: 20) {
                    Toggle(L10n.text("Enable groups", language: language), isOn: Binding(
                        get: { settings.switcherGroupsEnabled }, set: settings.setSwitcherGroupsEnabled
                    ))
                    Toggle(L10n.text("Start in group mode", language: language), isOn: Binding(
                        get: { settings.startsInGroupMode }, set: settings.setStartsInGroupMode
                    )).disabled(!settings.switcherGroupsEnabled)
                }
                .toggleStyle(.checkbox)
            }
        }
        PreviewAccess(language: language, mode: settings.switcherPreviewMode)
    }

    private var displays: some View {
        SettingsRow(L10n.text("Show on", language: language)) {
            VStack(alignment: .leading, spacing: 10) {
                Picker(L10n.text("Show on", language: language), selection: Binding(
                    get: { settings.switcherDisplayMode }, set: settings.setSwitcherDisplayMode
                )) {
                    ForEach(SwitcherDisplayMode.allCases) { mode in
                        Text(mode.title(language)).tag(mode)
                    }
                }
                .labelsHidden().frame(width: 208, alignment: .leading)
                .help(settings.switcherDisplayMode.caption(language) ?? settings.switcherDisplayMode.title(language))
                Toggle(L10n.text("Show windows from all desktops", language: language), isOn: Binding(
                    get: { settings.showWindowsFromAllDesktops }, set: settings.setShowWindowsFromAllDesktops
                ))
                .toggleStyle(.checkbox)
                .help(L10n.text("The current desktop comes first. Windows on other desktops are grouped by desktop.", language: language))
            }
        }
    }
}

private struct SettingsBox<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) { content }
                .padding(10)
        }
    }
}

/// Same controls in both panes, with bindings to each view's own preferences.
private struct WindowListOptions: View {
    let language: AppLanguage
    @Binding var savedOrder: Bool
    @Binding var previews: WindowPreviewMode
    @Binding var appNames: Bool
    @Binding var pins: Bool
    let titlesVisible: Bool

    var body: some View {
        SettingsRow(L10n.text("Window order", language: language)) {
            Picker(L10n.text("Window order", language: language), selection: $savedOrder) {
                Text(L10n.text("Most recent first", language: language)).tag(false)
                Text(L10n.text("Saved order", language: language)).tag(true)
            }
            .labelsHidden().frame(width: 208, alignment: .leading)
        }
        if #available(macOS 14.0, *) {
            SettingsRow(L10n.text("Previews", language: language)) {
                Picker(L10n.text("Previews", language: language), selection: $previews) {
                    ForEach(WindowPreviewMode.allCases, id: \.self) { mode in
                        Text(mode.title(language)).tag(mode)
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
                .help(L10n.text("Snapshot captures a window once when it appears in the list. Live refreshes it while it’s visible.", language: language))
            }
        }
        SettingsRow(L10n.text("Details", language: language)) {
            HStack(spacing: 20) {
                Toggle(L10n.text("Show app names", language: language), isOn: $appNames)
                    .disabled(!titlesVisible)
                    .help(L10n.text(titlesVisible ? "Show app names" : "Choose Icons and titles in Layout to show app names.", language: language))
                Toggle(L10n.text("Show pin icons", language: language), isOn: $pins)
            }
            .toggleStyle(.checkbox)
        }
    }
}

struct WidthControl: View {
    let label: String
    let language: AppLanguage
    @Binding var value: Double
    let range: ClosedRange<Double>
    let reset: Double
    let unit: String

    var body: some View {
        SettingsRow(L10n.text("Width", language: language), alignment: .center) {
            HStack(spacing: 12) {
                SidebarWidthSlider(value: $value, language: language, range: range, label: label)
                    .frame(maxWidth: .infinity)
                    .frame(height: 28)
                Text(verbatim: "\(Int(value))\(unit)")
                    .monospacedDigit().frame(minWidth: 48, alignment: .trailing)
                Button {
                    value = reset
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                }
                .tint(Color(nsColor: settingsDetailColor))
                .help(L10n.text("Restore defaults", language: language))
                .accessibilityLabel(L10n.text("Restore defaults", language: language) + " · " + L10n.text(label, language: language))
            }
        }
    }
}

private struct PreviewAccess: View {
    let language: AppLanguage
    let mode: WindowPreviewMode

    var body: some View {
        if #available(macOS 14.0, *) {
            if mode != .off { ScreenRecordingAccess(language: language) }
        } else {
            Text(L10n.text("Window previews require macOS 14 or later.", language: language))
                .foregroundStyle(.secondary)
        }
    }
}

private struct ScreenRecordingAccess: View {
    let language: AppLanguage
    @State private var granted = false
    @State private var requestedAccess = false
    @State private var failedToOpen = false

    var body: some View {
        SettingsRow(L10n.text("Screen Recording", language: language)) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 14) {
                    Label {
                        Text(L10n.text(granted ? "Granted" : "Not granted", language: language))
                    } icon: {
                        Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(granted ? Color.green : Color.orange)
                    }
                    Button(L10n.text("Open System Settings", language: language)) {
                        let link = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
                        failedToOpen = URL(string: link).map { !NSWorkspace.shared.open($0) } ?? true
                        requestedAccess = !failedToOpen
                    }
                    .buttonStyle(.link)
                }
                if requestedAccess {
                    Text(L10n.text("If previews still show app icons after granting access, quit and reopen Switchrail.", language: language))
                        .foregroundStyle(.secondary)
                } else if !granted {
                    Text(L10n.text("Allow Screen Recording for previews. Until then, you’ll see app icons.", language: language))
                        .foregroundStyle(.secondary)
                }
                if !granted {
                    Button(L10n.text("Request access", language: language)) {
                        requestedAccess = true
                        granted = CGRequestScreenCaptureAccess()
                    }
                    .buttonStyle(.borderedProminent)
                }
                if failedToOpen {
                    Text(L10n.text("Couldn’t open System Settings.", language: language)).foregroundStyle(.red)
                }
            }
        }
        .padding(.horizontal, 15)
        .help(L10n.text("Previews stay in memory on this Mac. OpenContexts never saves or uploads them.", language: language))
        .onAppear { granted = CGPreflightScreenCaptureAccess() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            granted = CGPreflightScreenCaptureAccess()
        }
    }
}
