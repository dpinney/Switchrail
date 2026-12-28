import AppKit
import OpenContextsCore
import SwiftUI

extension SwitcherDisplayMode {
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .allDisplays: L10n.text("All displays", language: language)
        case .primaryDisplay: L10n.text("Primary display", language: language)
        case .focusedDisplay: L10n.text("Focused display", language: language)
        }
    }

    func caption(_ language: AppLanguage) -> String? {
        switch self {
        case .allDisplays: nil
        case .primaryDisplay:
            L10n.text("The primary display is the one set as Main display in System Settings → Displays.", language: language)
        case .focusedDisplay:
            L10n.text("Shows on the display with the focused window, or on the primary display if there is none.", language: language)
        }
    }
}

enum WindowPreviewMode: String, CaseIterable {
    case off, snapshot, live

    func title(_ language: AppLanguage) -> String {
        switch self {
        case .off: L10n.text("Off", language: language)
        case .snapshot: L10n.text("Snapshot", language: language)
        case .live: L10n.text("Live", language: language)
        }
    }
}

enum SidebarVisibilityMode: String, CaseIterable, Identifiable {
    case always
    case hover
    case hidden

    var id: String { rawValue }
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .always: L10n.text("Always visible", language: language)
        case .hover: L10n.text("Show on hover", language: language)
        case .hidden: L10n.text("Off", language: language)
        }
    }
}

enum SidebarPosition: String, CaseIterable, Identifiable {
    case left
    case right
    case bottom

    var id: String { rawValue }
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .left: L10n.text("Left", language: language)
        case .right: L10n.text("Right", language: language)
        case .bottom: L10n.text("Bottom", language: language)
        }
    }
}

enum SidebarVerticalAlignment: String, CaseIterable, Identifiable {
    case top, center, bottom

    var id: String { rawValue }
    func title(_ language: AppLanguage) -> String {
        switch self {
        case .top: L10n.text("Top", language: language)
        case .center: L10n.text("Center", language: language)
        case .bottom: L10n.text("Bottom", language: language)
        }
    }
}

enum SidebarItemDisplayMode: String, CaseIterable, Identifiable {
    case icon
    case iconAndTitle

    var id: String { rawValue }
    func title(_ language: AppLanguage) -> String {
        L10n.text(self == .icon ? "Icons only" : "Icons and titles", language: language)
    }
}

@MainActor
final class AppSettings: ObservableObject {
    nonisolated static let defaultSwitcherWidthPercent = 35.0
    nonisolated static let switcherWidthRange = 20.0...80.0
    nonisolated static let defaultSidebarWidth = 188.0
    nonisolated static let sidebarWidthRange = 94.0...376.0

    static let keyboardScales = [1.0, 1.25, 1.5]
    @Published private(set) var centerKeyboardSidebar: Bool
    @Published private(set) var keyboardScale: Double
    @Published private(set) var sidebarMode: SidebarVisibilityMode
    @Published private(set) var sidebarPosition: SidebarPosition
    @Published private(set) var sidebarItemDisplayMode: SidebarItemDisplayMode
    @Published private(set) var sidebarVerticalAlignment: SidebarVerticalAlignment
    @Published private(set) var switcherWidthPercent: Double
    @Published private(set) var sidebarWidth: Double
    @Published private(set) var sidebarPreviewMode: WindowPreviewMode
    @Published private(set) var switcherPreviewMode: WindowPreviewMode
    @Published private(set) var sidebarUsesSavedOrder: Bool
    @Published private(set) var switcherUsesSidebarOrder: Bool
    @Published private(set) var sidebarShowsPins: Bool
    @Published private(set) var switcherShowsPins: Bool
    @Published private var sidebarAppNamesOverride: Bool?
    @Published private var switcherAppNamesOverride: Bool?
    @Published private(set) var showWindowlessApps: Bool
    @Published private(set) var showUngrouped: Bool
    @Published private(set) var showCreateGroup: Bool
    @Published private(set) var language: AppLanguage
    @Published private(set) var allWindowsShortcut: KeyboardShortcut
    @Published private(set) var currentAppShortcut: KeyboardShortcut
    @Published private(set) var searchShortcut: KeyboardShortcut
    @Published private(set) var searchShortcutEnabled: Bool
    @Published private(set) var groupModeShortcut: KeyboardShortcut?
    @Published private(set) var sidebarGroupsEnabled: Bool
    @Published private(set) var switcherGroupsEnabled: Bool
    @Published private(set) var startsInGroupMode: Bool
    @Published private(set) var hideMenuBarIcon: Bool
    @Published private(set) var showWindowsFromAllDesktops: Bool
    @Published private(set) var switcherDisplayMode: SwitcherDisplayMode

    private let defaults: UserDefaults

    static func migrateLegacyPreferences() {
        guard let destination = Bundle.main.bundleIdentifier, destination == "com.dpinney.Switchrail" else { return }
        migrateLegacyPreferences(defaults: .standard, source: "local.opencontexts.app", destination: destination)
    }

    private static func migrateLegacyPreferences(defaults: UserDefaults, source: String, destination: String) {
        let marker = "didMigrateOpenContextsPreferences"
        let current = defaults.persistentDomain(forName: destination) ?? [:]
        guard current[marker] == nil else { return }
        // Only copy saved settings. Leave framework defaults and transient window history behind.
        let keys = [
            "sidebarMode", "sidebarPosition", "sidebarItemDisplayMode", "sidebarVerticalAlignment",
            "sidebarWidth", "sidebarPreviewMode", "switcherPreviewMode", "sidebarUsesSavedOrder",
            "switcherUsesSidebarOrder", "sidebarShowsPins", "switcherShowsPins", "showWindowlessApps",
            "showUngrouped", "showCreateGroup", "language", "searchShortcutEnabled",
            "sidebarGroupsEnabled", "switcherGroupsEnabled", "startsInGroupMode", "hideMenuBarIcon",
            "showWindowsFromAllDesktops", "switcherDisplayMode"
        ] + ShortcutTarget.allCases.map { $0.rawValue + "Shortcut" }
        if let legacy = defaults.persistentDomain(forName: source) {
            for key in keys where current[key] == nil {
                if let value = legacy[key] { defaults.set(value, forKey: key) }
            }
        }
        // A reset deliberately removes keys. Never restore them on the next launch.
        defaults.set(true, forKey: marker)
    }

    var searchShortcutHasConflict: Bool {
        [allWindowsShortcut, currentAppShortcut]
            .contains { searchShortcut.conflicts(with: $0) }
            || groupModeShortcut?.keyCode == searchShortcut.keyCode
    }

    var activeSearchShortcut: KeyboardShortcut? {
        searchShortcutEnabled && !searchShortcutHasConflict ? searchShortcut : nil
    }

    func setSearchShortcutEnabled(_ enabled: Bool) {
        searchShortcutEnabled = enabled
        defaults.set(enabled, forKey: "searchShortcutEnabled")
    }

    func setHideMenuBarIcon(_ hidden: Bool) {
        hideMenuBarIcon = hidden
        defaults.set(hidden, forKey: "hideMenuBarIcon")
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        centerKeyboardSidebar = defaults.object(forKey: "centerKeyboardSidebar") as? Bool ?? true
        let scale = defaults.double(forKey: "keyboardScale")
        keyboardScale = Self.keyboardScales.contains(scale) ? scale : 1.25
        sidebarPreviewMode = WindowPreviewMode(rawValue: defaults.string(forKey: "sidebarPreviewMode") ?? "") ?? .off
        switcherPreviewMode = WindowPreviewMode(rawValue: defaults.string(forKey: "switcherPreviewMode") ?? "") ?? .off
        sidebarUsesSavedOrder = defaults.object(forKey: "sidebarUsesSavedOrder") as? Bool ?? true
        switcherUsesSidebarOrder = defaults.bool(forKey: "switcherUsesSidebarOrder")
        sidebarShowsPins = defaults.object(forKey: "sidebarShowsPins") as? Bool ?? true
        switcherShowsPins = defaults.object(forKey: "switcherShowsPins") as? Bool ?? true
        sidebarAppNamesOverride = defaults.object(forKey: "sidebarShowsAppNames") as? Bool
        switcherAppNamesOverride = defaults.object(forKey: "switcherShowsAppNames") as? Bool
        sidebarGroupsEnabled = defaults.object(forKey: "sidebarGroupsEnabled") as? Bool ?? true
        switcherGroupsEnabled = defaults.object(forKey: "switcherGroupsEnabled") as? Bool ?? true
        startsInGroupMode = defaults.bool(forKey: "startsInGroupMode")
        showWindowsFromAllDesktops = defaults.object(forKey: "showWindowsFromAllDesktops") as? Bool ?? false
        switcherDisplayMode = SwitcherDisplayMode(rawValue: defaults.string(forKey: "switcherDisplayMode") ?? "") ?? .allDisplays
        func loadShortcut(_ key: String, fallback: KeyboardShortcut) -> KeyboardShortcut {
            guard let data = defaults.data(forKey: key),
                  let shortcut = try? JSONDecoder().decode(KeyboardShortcut.self, from: data),
                  shortcut.isValid else { return fallback }
            return shortcut
        }
        let allWindows = loadShortcut("allWindowsShortcut", fallback: .allWindows)
        searchShortcut = loadShortcut("searchShortcut", fallback: .search)
        searchShortcutEnabled = defaults.object(forKey: "searchShortcutEnabled") as? Bool ?? false
        hideMenuBarIcon = defaults.bool(forKey: "hideMenuBarIcon")
        let currentApp = loadShortcut("currentAppShortcut", fallback: .currentApp)
        let conflict = allWindows.conflicts(with: currentApp)
        allWindowsShortcut = conflict ? .allWindows : allWindows
        currentAppShortcut = conflict ? .currentApp : currentApp
        language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .system
        sidebarMode = SidebarVisibilityMode(rawValue: defaults.string(forKey: "sidebarMode") ?? "") ?? .always
        sidebarVerticalAlignment = SidebarVerticalAlignment(
            rawValue: defaults.string(forKey: "sidebarVerticalAlignment") ?? ""
        ) ?? .bottom
        showWindowlessApps = defaults.object(forKey: "showWindowlessApps") as? Bool ?? true
        showUngrouped = defaults.object(forKey: "showUngrouped") as? Bool ?? true
        showCreateGroup = defaults.object(forKey: "showCreateGroup") as? Bool ?? true
        let percent = defaults.object(forKey: "switcherWidthPercent") as? Double ?? Self.defaultSwitcherWidthPercent
        switcherWidthPercent = Self.clampedSwitcherWidth(percent)
        let savedWidth = defaults.object(forKey: "sidebarWidth") as? Double ?? Self.defaultSidebarWidth
        sidebarWidth = savedWidth.isFinite
            ? min(max(savedWidth, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
            : Self.defaultSidebarWidth
        sidebarItemDisplayMode = SidebarItemDisplayMode(
            rawValue: defaults.string(forKey: "sidebarItemDisplayMode") ?? ""
        ) ?? .iconAndTitle
        let savedPosition = defaults.string(forKey: "sidebarPosition")
        if let savedPosition, let position = SidebarPosition(rawValue: savedPosition) {
            sidebarPosition = position
        } else {
            sidebarPosition = .right
            if savedPosition != nil { defaults.set(SidebarPosition.right.rawValue, forKey: "sidebarPosition") }
        }
        if let data = defaults.data(forKey: "groupModeShortcut"),
           let shortcut = try? JSONDecoder().decode(KeyboardShortcut.self, from: data),
           shortcut.isValidGroupMode,
           ![allWindowsShortcut, currentAppShortcut].contains(where: {
               $0.keyCode == shortcut.keyCode
           }) {
            groupModeShortcut = shortcut
        }
    }

    func setCenterKeyboardSidebar(_ enabled: Bool) {
        centerKeyboardSidebar = enabled
        defaults.set(enabled, forKey: "centerKeyboardSidebar")
    }

    func setKeyboardScale(_ scale: Double) {
        guard Self.keyboardScales.contains(scale) else { return }
        keyboardScale = scale
        defaults.set(scale, forKey: "keyboardScale")
    }

    func setSidebarMode(_ mode: SidebarVisibilityMode) {
        sidebarMode = mode
        defaults.set(mode.rawValue, forKey: "sidebarMode")
    }

    func setSwitcherDisplayMode(_ mode: SwitcherDisplayMode) {
        switcherDisplayMode = mode
        defaults.set(mode.rawValue, forKey: "switcherDisplayMode")
    }

    func setSidebarPreviewMode(_ mode: WindowPreviewMode) {
        sidebarPreviewMode = mode
        defaults.set(mode.rawValue, forKey: "sidebarPreviewMode")
    }

    func setSwitcherPreviewMode(_ mode: WindowPreviewMode) {
        switcherPreviewMode = mode
        defaults.set(mode.rawValue, forKey: "switcherPreviewMode")
    }

    func setSidebarUsesSavedOrder(_ enabled: Bool) {
        sidebarUsesSavedOrder = enabled
        defaults.set(enabled, forKey: "sidebarUsesSavedOrder")
    }

    func setSwitcherUsesSidebarOrder(_ enabled: Bool) {
        switcherUsesSidebarOrder = enabled
        defaults.set(enabled, forKey: "switcherUsesSidebarOrder")
    }

    func setSidebarShowsPins(_ show: Bool) {
        sidebarShowsPins = show
        defaults.set(show, forKey: "sidebarShowsPins")
    }

    func setSwitcherShowsPins(_ show: Bool) {
        switcherShowsPins = show
        defaults.set(show, forKey: "switcherShowsPins")
    }

    // Until explicitly changed, preserve the bottom bar's app line and compact sidebars.
    var sidebarShowsAppNames: Bool { sidebarAppNamesOverride ?? (sidebarPosition == .bottom) }
    var switcherShowsAppNames: Bool { switcherAppNamesOverride ?? (sidebarPosition == .bottom) }

    func setSidebarShowsAppNames(_ show: Bool) {
        sidebarAppNamesOverride = show
        defaults.set(show, forKey: "sidebarShowsAppNames")
    }

    func setSwitcherShowsAppNames(_ show: Bool) {
        switcherAppNamesOverride = show
        defaults.set(show, forKey: "switcherShowsAppNames")
    }

    func setSidebarPosition(_ position: SidebarPosition) {
        sidebarPosition = position
        defaults.set(position.rawValue, forKey: "sidebarPosition")
    }

    func setSidebarVerticalAlignment(_ alignment: SidebarVerticalAlignment) {
        sidebarVerticalAlignment = alignment
        defaults.set(alignment.rawValue, forKey: "sidebarVerticalAlignment")
    }

    func setShowUngrouped(_ show: Bool) {
        showUngrouped = show
        defaults.set(show, forKey: "showUngrouped")
    }

    private static func clampedSwitcherWidth(_ percent: Double) -> Double {
        guard percent.isFinite else { return defaultSwitcherWidthPercent }
        return min(max(percent.rounded(), switcherWidthRange.lowerBound), switcherWidthRange.upperBound)
    }

    func setSwitcherWidthPercent(_ percent: Double) {
        guard percent.isFinite else { return }
        switcherWidthPercent = Self.clampedSwitcherWidth(percent)
        defaults.set(switcherWidthPercent, forKey: "switcherWidthPercent")
    }

    func setSidebarWidth(_ width: Double) {
        guard width.isFinite else { return }
        sidebarWidth = min(max(width, Self.sidebarWidthRange.lowerBound), Self.sidebarWidthRange.upperBound)
        defaults.set(sidebarWidth, forKey: "sidebarWidth")
    }

    func setShowWindowlessApps(_ show: Bool) {
        showWindowlessApps = show
        defaults.set(show, forKey: "showWindowlessApps")
    }

    func setShowCreateGroup(_ show: Bool) {
        showCreateGroup = show
        defaults.set(show, forKey: "showCreateGroup")
    }

    func setSidebarItemDisplayMode(_ mode: SidebarItemDisplayMode) {
        sidebarItemDisplayMode = mode
        defaults.set(mode.rawValue, forKey: "sidebarItemDisplayMode")
    }

    func setLanguage(_ language: AppLanguage) {
        self.language = language
        defaults.set(language.rawValue, forKey: "language")
    }

    func setShowWindowsFromAllDesktops(_ enabled: Bool) {
        showWindowsFromAllDesktops = enabled
        defaults.set(enabled, forKey: "showWindowsFromAllDesktops")
    }

    func setSidebarGroupsEnabled(_ enabled: Bool) {
        sidebarGroupsEnabled = enabled
        defaults.set(enabled, forKey: "sidebarGroupsEnabled")
    }

    func setSwitcherGroupsEnabled(_ enabled: Bool) {
        switcherGroupsEnabled = enabled
        defaults.set(enabled, forKey: "switcherGroupsEnabled")
    }

    func setStartsInGroupMode(_ enabled: Bool) {
        startsInGroupMode = enabled
        defaults.set(enabled, forKey: "startsInGroupMode")
    }

    @discardableResult
    func setShortcut(_ shortcut: KeyboardShortcut, target: ShortcutTarget) -> Bool {
        let conflicts = ShortcutTarget.allCases.filter {
            $0 != target && (searchShortcutEnabled || $0 != .search)
        }.contains { other in
            guard let assigned = self.shortcut(for: other) else { return false }
            if target == .groupMode || other == .groupMode { return shortcut.keyCode == assigned.keyCode }
            return shortcut.conflicts(with: assigned)
        }
        guard (target == .groupMode ? shortcut.isValidGroupMode : shortcut.isValid), !conflicts,
              let data = try? JSONEncoder().encode(shortcut) else { return false }
        switch target {
        case .allWindows: allWindowsShortcut = shortcut
        case .currentApp: currentAppShortcut = shortcut
        case .search: searchShortcut = shortcut
        case .groupMode: groupModeShortcut = shortcut
        }
        defaults.set(data, forKey: target.rawValue + "Shortcut")
        return true
    }

    func shortcut(for target: ShortcutTarget) -> KeyboardShortcut? {
        switch target {
        case .allWindows: allWindowsShortcut
        case .currentApp: currentAppShortcut
        case .search: searchShortcut
        case .groupMode: groupModeShortcut
        }
    }

    func resetGroupModeShortcut() {
        groupModeShortcut = nil
        defaults.removeObject(forKey: "groupModeShortcut")
    }

    func resetShortcuts() {
        resetGroupModeShortcut()
        allWindowsShortcut = .allWindows
        currentAppShortcut = .currentApp
        searchShortcut = .search
        defaults.removeObject(forKey: "allWindowsShortcut")
        defaults.removeObject(forKey: "currentAppShortcut")
        defaults.removeObject(forKey: "sidebarShortcut")
        defaults.removeObject(forKey: "sidebarShortcutEnabled")
        defaults.removeObject(forKey: "searchShortcut")
    }

    static func selfCheck() -> Bool {
        guard migrationSelfCheck(), searchShortcutSelfCheck() else { return false }
        let suite = "OpenContexts.self-check.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        let keyboard = AppSettings(defaults: defaults)
        guard keyboard.centerKeyboardSidebar, keyboard.keyboardScale == 1.25 else { return false }
        guard keyboard.switcherWidthPercent == Self.defaultSwitcherWidthPercent else { return false }
        for (input, expected) in [(1.0, 20.0), (51.7, 52.0), (150.0, 80.0), (Double.nan, 80.0)] {
            keyboard.setSwitcherWidthPercent(input)
            let saved = AppSettings(defaults: defaults)
            guard saved.switcherWidthPercent == expected, saved.sidebarWidth == Self.defaultSidebarWidth else { return false }
        }
        defaults.set(Double.infinity, forKey: "switcherWidthPercent")
        guard AppSettings(defaults: defaults).switcherWidthPercent == Self.defaultSwitcherWidthPercent else { return false }
        keyboard.setSwitcherWidthPercent(Self.defaultSwitcherWidthPercent)
        keyboard.setCenterKeyboardSidebar(false)
        keyboard.setKeyboardScale(1.5)
        keyboard.setKeyboardScale(.nan)
        let restored = AppSettings(defaults: defaults)
        guard !restored.centerKeyboardSidebar, restored.keyboardScale == 1.5 else { return false }
        defaults.set(0.05, forKey: "keyboardScale")
        guard AppSettings(defaults: defaults).keyboardScale == 1.25 else { return false }
        let initial = AppSettings(defaults: defaults)
        guard initial.sidebarPreviewMode == .off, initial.switcherPreviewMode == .off,
              initial.sidebarUsesSavedOrder, !initial.switcherUsesSidebarOrder,
              initial.sidebarGroupsEnabled, initial.switcherGroupsEnabled,
              initial.sidebarShowsPins, initial.switcherShowsPins else { return false }
        initial.setSidebarPreviewMode(.snapshot)
        initial.setSwitcherPreviewMode(.live)
        initial.setSidebarUsesSavedOrder(false)
        initial.setSwitcherUsesSidebarOrder(true)
        initial.setSidebarGroupsEnabled(false)
        initial.setSidebarShowsPins(false)
        let savedViews = AppSettings(defaults: defaults)
        guard savedViews.sidebarPreviewMode == .snapshot, savedViews.switcherPreviewMode == .live,
              !savedViews.sidebarUsesSavedOrder, savedViews.switcherUsesSidebarOrder,
              !savedViews.sidebarGroupsEnabled, savedViews.switcherGroupsEnabled,
              !savedViews.sidebarShowsPins, savedViews.switcherShowsPins,
              savedViews.showUngrouped, savedViews.showCreateGroup else { return false }
        defaults.set("invalid", forKey: "sidebarPreviewMode")
        defaults.set("invalid", forKey: "switcherPreviewMode")
        initial.setSidebarUsesSavedOrder(true)
        initial.setSwitcherUsesSidebarOrder(false)
        initial.setSidebarGroupsEnabled(true)
        initial.setSidebarShowsPins(true)
        initial.setSwitcherShowsPins(false)
        let fallbackViews = AppSettings(defaults: defaults)
        guard fallbackViews.sidebarPreviewMode == .off, fallbackViews.switcherPreviewMode == .off,
              fallbackViews.sidebarUsesSavedOrder, !fallbackViews.switcherUsesSidebarOrder,
              fallbackViews.sidebarGroupsEnabled, fallbackViews.sidebarShowsPins,
              !fallbackViews.switcherShowsPins else { return false }
        initial.setSwitcherShowsPins(true)
        guard initial.switcherDisplayMode == .allDisplays else { return false }
        for mode in SwitcherDisplayMode.allCases {
            initial.setSwitcherDisplayMode(mode)
            guard initial.switcherDisplayMode == mode,
                  AppSettings(defaults: defaults).switcherDisplayMode == mode else { return false }
        }
        defaults.set("invalid", forKey: "switcherDisplayMode")
        guard AppSettings(defaults: defaults).switcherDisplayMode == .allDisplays else { return false }
        initial.setSwitcherDisplayMode(.allDisplays)
        guard !initial.showWindowsFromAllDesktops, initial.switcherGroupsEnabled, !initial.startsInGroupMode,
              initial.groupModeShortcut == nil else { return false }
        initial.setStartsInGroupMode(true)
        let groupKey = KeyboardShortcut(keyCode: 118, modifiers: [], keyLabel: "F4")
        guard initial.setShortcut(groupKey, target: .groupMode),
              !initial.setShortcut(.allWindows, target: .groupMode),
              !initial.setShortcut(KeyboardShortcut(keyCode: 118, modifiers: .maskCommand, keyLabel: "F4"),
                                   target: .allWindows),
              AppSettings(defaults: defaults).startsInGroupMode,
              AppSettings(defaults: defaults).groupModeShortcut == groupKey else { return false }
        initial.setSwitcherGroupsEnabled(false)
        let groupsDisabled = AppSettings(defaults: defaults)
        guard !groupsDisabled.switcherGroupsEnabled, groupsDisabled.sidebarGroupsEnabled,
              groupsDisabled.startsInGroupMode,
              groupsDisabled.groupModeShortcut == groupKey else { return false }
        initial.setSwitcherGroupsEnabled(true)
        guard AppSettings(defaults: defaults).switcherGroupsEnabled else { return false }
        initial.resetGroupModeShortcut()
        guard AppSettings(defaults: defaults).groupModeShortcut == nil else { return false }
        guard !initial.hideMenuBarIcon else { return false }
        initial.setHideMenuBarIcon(true)
        guard AppSettings(defaults: defaults).hideMenuBarIcon else { return false }
        initial.setHideMenuBarIcon(false)
        guard !AppSettings(defaults: defaults).hideMenuBarIcon else { return false }
        initial.setShowWindowsFromAllDesktops(true)
        guard AppSettings(defaults: defaults).showWindowsFromAllDesktops else { return false }
        initial.setShowWindowsFromAllDesktops(false)
        guard !AppSettings(defaults: defaults).showWindowsFromAllDesktops else { return false }
        guard initial.sidebarMode == .always, initial.sidebarVerticalAlignment == .bottom,
              initial.showUngrouped, initial.showCreateGroup, initial.showWindowlessApps,
              initial.sidebarWidth == Self.defaultSidebarWidth else { return false }
        for width in [Self.sidebarWidthRange.lowerBound, Self.defaultSidebarWidth, Self.sidebarWidthRange.upperBound] {
            initial.setSidebarWidth(width)
            guard AppSettings(defaults: defaults).sidebarWidth == width else { return false }
        }
        initial.setSidebarWidth(1000)
        guard initial.sidebarWidth == Self.sidebarWidthRange.upperBound else { return false }
        initial.setSidebarWidth(.nan)
        guard initial.sidebarWidth == Self.sidebarWidthRange.upperBound else { return false }
        initial.setSidebarWidth(Self.defaultSidebarWidth)
        guard initial.sidebarWidth == Self.defaultSidebarWidth,
              AppSettings(defaults: defaults).sidebarWidth == Self.defaultSidebarWidth else { return false }
        defaults.set(-1.0, forKey: "sidebarWidth")
        guard AppSettings(defaults: defaults).sidebarWidth == Self.sidebarWidthRange.lowerBound else { return false }
        defaults.set(Double.infinity, forKey: "sidebarWidth")
        guard AppSettings(defaults: defaults).sidebarWidth == Self.defaultSidebarWidth else { return false }
        defaults.set("invalid", forKey: "sidebarWidth")
        guard AppSettings(defaults: defaults).sidebarWidth == Self.defaultSidebarWidth else { return false }
        initial.setSidebarMode(.hidden)
        initial.setSidebarVerticalAlignment(.top)
        initial.setShowWindowlessApps(false)
        initial.setShowUngrouped(false)
        initial.setShowCreateGroup(false)
        let hidden = AppSettings(defaults: defaults)
        guard hidden.sidebarMode == .hidden, hidden.sidebarVerticalAlignment == .top,
              !hidden.showWindowlessApps, !hidden.showUngrouped, !hidden.showCreateGroup else { return false }
        initial.setSidebarVerticalAlignment(.bottom)
        guard AppSettings(defaults: defaults).sidebarVerticalAlignment == .bottom else { return false }
        defaults.set("invalid", forKey: "sidebarVerticalAlignment")
        defaults.set("invalid", forKey: "sidebarMode")
        guard AppSettings(defaults: defaults).sidebarVerticalAlignment == .bottom,
              AppSettings(defaults: defaults).sidebarMode == .always else { return false }
        defaults.set(16, forKey: "allWindowsKeyCode")
        defaults.set(17, forKey: "currentAppKeyCode")
        defaults.set("top", forKey: "sidebarPosition")
        let migratedTop = AppSettings(defaults: defaults)
        guard migratedTop.sidebarPosition == .right,
              defaults.string(forKey: "sidebarPosition") == SidebarPosition.right.rawValue else { return false }
        defaults.set("bottom", forKey: "sidebarPosition")
        defaults.set("icon", forKey: "sidebarItemDisplayMode")
        let bottom = AppSettings(defaults: defaults)
        guard bottom.sidebarPosition == .bottom,
              bottom.sidebarItemDisplayMode == .icon,
              defaults.string(forKey: "sidebarPosition") == SidebarPosition.bottom.rawValue else { return false }
        guard bottom.sidebarShowsAppNames, bottom.switcherShowsAppNames else { return false }
        bottom.setSidebarPosition(.left)
        guard !bottom.sidebarShowsAppNames, !bottom.switcherShowsAppNames else { return false }
        bottom.setSidebarShowsAppNames(true)
        let edge = AppSettings(defaults: defaults)
        guard edge.sidebarShowsAppNames, !edge.switcherShowsAppNames else { return false }
        edge.setSidebarPosition(.bottom)
        guard edge.sidebarShowsAppNames, edge.switcherShowsAppNames else { return false }
        edge.setSwitcherShowsAppNames(false)
        let bar = AppSettings(defaults: defaults)
        guard bar.sidebarShowsAppNames, !bar.switcherShowsAppNames else { return false }
        defaults.set("left", forKey: "sidebarPosition")
        let settings = AppSettings(defaults: defaults)
        settings.setLanguage(.ja)
        guard AppSettings(defaults: defaults).language == .ja,
              defaults.string(forKey: "language") == "ja" else { return false }
        defaults.set("unsupported", forKey: "language")
        guard AppSettings(defaults: defaults).language == .system else { return false }
        let custom = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        // Ignore pre-0.12 focus bindings, including a customized chord. It is
        // available for reassignment, while other preferences keep their values.
        defaults.set(true, forKey: "sidebarShortcutEnabled")
        defaults.set(try? JSONEncoder().encode(custom), forKey: "sidebarShortcut")
        guard AppSettings(defaults: defaults).setShortcut(custom, target: .search) else { return false }
        defaults.removeObject(forKey: "searchShortcut")
        guard settings.allWindowsShortcut == .allWindows, settings.currentAppShortcut == .currentApp,
              !settings.setShortcut(.currentApp, target: .allWindows),
              settings.setShortcut(custom, target: .allWindows),
              AppSettings(defaults: defaults).allWindowsShortcut == custom,
              !settings.setShortcut(custom, target: .currentApp),
              settings.setShortcut(KeyboardShortcut(keyCode: 16, modifiers: .maskCommand, keyLabel: "Y"),
                                   target: .currentApp),
              AppSettings(defaults: defaults).currentAppShortcut.keyCode == 16 else { return false }
        // Corrupt or conflicting saved values fall back to the original shortcuts.
        defaults.set(try? JSONEncoder().encode(custom), forKey: "currentAppShortcut")
        guard AppSettings(defaults: defaults).allWindowsShortcut == .allWindows,
              AppSettings(defaults: defaults).currentAppShortcut == .currentApp else { return false }
        defaults.set(Data("invalid".utf8), forKey: "allWindowsShortcut")
        guard AppSettings(defaults: defaults).allWindowsShortcut == .allWindows else { return false }
        settings.resetShortcuts()
        return AppSettings(defaults: defaults).allWindowsShortcut == .allWindows
            && AppSettings(defaults: defaults).currentAppShortcut == .currentApp
            && defaults.object(forKey: "sidebarShortcut") == nil
            && defaults.object(forKey: "sidebarShortcutEnabled") == nil
            && settings.sidebarPosition == .left
            && settings.sidebarItemDisplayMode == .icon
            && defaults.string(forKey: "sidebarPosition") == SidebarPosition.left.rawValue
    }

    private static func migrationSelfCheck() -> Bool {
        let destination = "Switchrail.migration-check.\(UUID().uuidString)"
        let source = destination + ".legacy"
        let shortcut = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        guard let defaults = UserDefaults(suiteName: destination),
              let data = try? JSONEncoder().encode(shortcut) else { return false }
        defer {
            defaults.removePersistentDomain(forName: source)
            defaults.removePersistentDomain(forName: destination)
        }
        func migrate() {
            migrateLegacyPreferences(defaults: defaults, source: source, destination: destination)
        }
        defaults.setPersistentDomain([
            "sidebarWidth": 220.0, "sidebarShortcutEnabled": false, "allWindowsShortcut": data,
            "showUngrouped": true, "unrelated": "legacy"
        ], forName: source)
        defaults.set(false, forKey: "showUngrouped")
        defaults.set("keep", forKey: "existing")
        migrate()
        let settings = AppSettings(defaults: defaults)
        guard settings.sidebarWidth == 220,
              settings.allWindowsShortcut == shortcut, !settings.showUngrouped,
              defaults.persistentDomain(forName: destination)?["unrelated"] == nil,
              defaults.string(forKey: "existing") == "keep",
              defaults.persistentDomain(forName: source)?["allWindowsShortcut"] as? Data == data else { return false }
        settings.resetShortcuts()
        migrate()
        let reset = AppSettings(defaults: defaults)
        guard reset.allWindowsShortcut == .allWindows else { return false }

        // A fresh install must not import preferences created later by a separate OpenContexts install.
        defaults.removePersistentDomain(forName: destination)
        defaults.removePersistentDomain(forName: source)
        migrate()
        defaults.setPersistentDomain(["sidebarWidth": 230.0], forName: source)
        migrate()
        return defaults.persistentDomain(forName: destination)?["sidebarWidth"] == nil
    }

    private static func searchShortcutSelfCheck() -> Bool {
        let suite = "OpenContexts.search-shortcut-check.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else { return false }
        defer { defaults.removePersistentDomain(forName: suite) }
        func check(_ passed: Bool, _ message: String) -> Bool {
            if !passed {
                FileHandle.standardError.write(Data("AppSettings.selfCheck assertion failed: \(message)\n".utf8))
            }
            return passed
        }
        let settings = AppSettings(defaults: defaults)
        guard check(!settings.searchShortcutEnabled && settings.searchShortcut == .search
                  && settings.activeSearchShortcut == nil, "search must default to disabled") else { return false }
        settings.setSearchShortcutEnabled(true)
        guard check(AppSettings(defaults: defaults).searchShortcutEnabled
                  && settings.activeSearchShortcut == .search, "enabled search must persist and become active") else { return false }
        let custom = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        guard check(settings.setShortcut(custom, target: .search)
                  && AppSettings(defaults: defaults).searchShortcut == custom, "custom search shortcut must persist") else { return false }
        settings.setSearchShortcutEnabled(false)
        guard check(settings.activeSearchShortcut == nil && AppSettings(defaults: defaults).searchShortcut == custom,
                    "disabling must preserve custom shortcut") else { return false }
        settings.setSearchShortcutEnabled(true)
        guard check(settings.activeSearchShortcut == custom, "reenabling must restore custom shortcut") else { return false }
        settings.resetShortcuts()
        guard check(settings.searchShortcut == .search && settings.searchShortcutEnabled
                  && AppSettings(defaults: defaults).activeSearchShortcut == .search
                  && defaults.object(forKey: "searchShortcut") == nil, "reset must restore shortcut and preserve enabled state") else { return false }
        settings.setSearchShortcutEnabled(false)
        settings.resetShortcuts()
        guard check(!AppSettings(defaults: defaults).searchShortcutEnabled,
                    "reset must preserve disabled state"),
              check(settings.setShortcut(.search, target: .allWindows),
                    "disabled search must not reserve Option-Space") else { return false }
        settings.setSearchShortcutEnabled(true)
        guard check(settings.searchShortcutHasConflict && settings.activeSearchShortcut == nil
                  && AppSettings(defaults: defaults).activeSearchShortcut == nil,
                    "enabling conflicting search must expose conflict and stay inactive"),
              check(settings.setShortcut(.allWindows, target: .allWindows)
                  && !settings.searchShortcutHasConflict && settings.activeSearchShortcut == .search,
                    "resolving conflict must activate search"),
              check(!settings.setShortcut(.search, target: .currentApp), "enabled search must reserve its shortcut"),
              check(!settings.setShortcut(.currentApp, target: .search),
                    "search must reject other active shortcuts"),
              check(!settings.setShortcut(KeyboardShortcut(keyCode: 49, modifiers: [], keyLabel: "Space"),
                                          target: .groupMode), "group mode must not reuse the search key") else { return false }
        return true
    }
}
