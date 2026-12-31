@preconcurrency import ApplicationServices
import AppKit
import Combine

struct KeyboardShortcut: Codable, Equatable {
    static let modifierMask: CGEventFlags = [.maskCommand, .maskControl, .maskAlternate]
    static let allWindows = KeyboardShortcut(keyCode: 48, modifiers: .maskCommand, keyLabel: "Tab")
    static let currentApp = KeyboardShortcut(keyCode: 50, modifiers: .maskCommand, keyLabel: "`")
    static let shrinkActiveWindow = KeyboardShortcut(
        keyCode: 27, modifiers: [.maskControl, .maskAlternate, .maskCommand], keyLabel: "-"
    )

    let keyCode: UInt16
    let modifierRawValue: UInt64
    let keyLabel: String

    init(keyCode: UInt16, modifiers: CGEventFlags, keyLabel: String) {
        self.keyCode = keyCode
        modifierRawValue = modifiers.rawValue
        self.keyLabel = keyLabel
    }

    var modifiers: CGEventFlags { CGEventFlags(rawValue: modifierRawValue) }
    private var hasValidKey: Bool {
        keyCode < 128 && keyCode != 53 && !(54...63).contains(keyCode)
            && modifiers.subtracting(Self.modifierMask).isEmpty
            && !keyLabel.isEmpty && keyLabel.count <= 20
    }
    var isValid: Bool { hasValidKey && !modifiers.isEmpty }
    var isValidGroupMode: Bool {
        hasValidKey && ![36, 48, 50, 51, 76, 123, 124, 125, 126].contains(keyCode)
    }
    private static let functionKeys: [UInt16: Int] = [
        122: 1, 120: 2, 99: 3, 118: 4, 96: 5, 97: 6, 98: 7, 100: 8, 101: 9,
        109: 10, 103: 11, 111: 12, 105: 13, 107: 14, 113: 15, 106: 16, 64: 17, 79: 18, 80: 19, 90: 20
    ]
    // These characters must remain available when no modifier is being held.
    var typesInSearch: Bool {
        modifiers.isEmpty && Self.functionKeys[keyCode] == nil && ![115, 116, 117, 119, 121].contains(keyCode)
    }

    var modifierDisplay: String {
        (modifiers.contains(.maskControl) ? "⌃" : "")
            + (modifiers.contains(.maskAlternate) ? "⌥" : "")
            + (modifiers.contains(.maskCommand) ? "⌘" : "")
    }
    var display: String { modifierDisplay + keyLabel }

    func matches(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        self.keyCode == keyCode && flags.intersection(Self.modifierMask) == modifiers
    }

    func conflicts(with other: KeyboardShortcut) -> Bool {
        keyCode == other.keyCode && modifierRawValue == other.modifierRawValue
    }

    func canShrink(alongside allWindows: KeyboardShortcut, _ currentApp: KeyboardShortcut,
                   groupMode: KeyboardShortcut?) -> Bool {
        isValid && !conflicts(with: allWindows) && !conflicts(with: currentApp) && groupMode?.keyCode != keyCode
    }

    init?(event: NSEvent, groupMode: Bool = false) {
        let flags = CGEventFlags(rawValue: UInt64(event.modifierFlags.rawValue))
        guard !flags.contains(.maskShift) else { return nil }
        let names: [UInt16: String] = [
            36: "↩", 48: "Tab", 49: "Space", 51: "⌫", 76: "⌤", 117: "⌦",
            123: "←", 124: "→", 125: "↓", 126: "↑", 115: "↖", 119: "↘", 116: "⇞", 121: "⇟"
        ]
        let label = names[event.keyCode] ?? Self.functionKeys[event.keyCode].map { "F\($0)" }
            ?? event.characters(byApplyingModifiers: [])?.uppercased() ?? ""
        self.init(keyCode: event.keyCode, modifiers: flags.intersection(Self.modifierMask), keyLabel: label)
        guard groupMode ? isValidGroupMode : isValid else { return nil }
    }
}

enum ShortcutTarget: String, CaseIterable {
    case allWindows, currentApp, groupMode, shrinkActiveWindow

    var title: String {
        switch self {
        case .allWindows: "All windows"
        case .currentApp: "Current app windows"
        case .groupMode: "Toggle group mode"
        case .shrinkActiveWindow: "Shrink Active Window"
        }
    }
}

enum SwitcherAction: Equatable {
    case shrinkActiveWindow(pid_t)
    case keepOpen
    case command(SidebarKey)
    case startFiltering
    case dismissSidebar
    case begin(currentAppOnly: Bool, reverse: Bool)
    case beginSearch
    case step(Int)
    case groupArrow(Int, shifted: Bool)
    case toggleGroups
    case search(String)
    case commit
    case cancel
}

private struct ShortcutState {
    private(set) var isSwitching = false
    private(set) var isSearchSession = false
    private(set) var heldModifiers: CGEventFlags = []
    private(set) var searchQuery = ""
    // Releasing Command after M must not immediately unminimize the same window.
    // Deliberate navigation after an action restores quick-switch behavior.
    var activateOnRelease = true

    mutating func startFiltering() -> SwitcherAction {
        isSearchSession = true
        return .startFiltering
    }

    mutating func release(_ flags: CGEventFlags) -> SwitcherAction? {
        guard isSwitching, !heldModifiers.isEmpty, !flags.contains(heldModifiers) else { return nil }
        if isSearchSession {
            heldModifiers = []
            return nil
        }
        return finish(commit: activateOnRelease)
    }

    mutating func keepOpenForEditing() {
        guard isSwitching else { return }
        isSearchSession = true
        heldModifiers = []
    }

    mutating func beginSearch(allowed: Bool) -> SwitcherAction? {
        guard !isSwitching, allowed else { return nil }
        isSwitching = true
        isSearchSession = true
        heldModifiers = []
        searchQuery = ""
        return .beginSearch
    }

    mutating func begin(currentAppOnly: Bool, reverse: Bool, allowed: Bool,
                        modifiers: CGEventFlags = .maskCommand) -> SwitcherAction? {
        guard !isSwitching, allowed else { return nil }
        isSwitching = true
        isSearchSession = false
        heldModifiers = modifiers
        searchQuery = ""
        return .begin(currentAppOnly: currentAppOnly, reverse: reverse)
    }

    mutating func step(_ amount: Int) -> SwitcherAction? {
        guard isSwitching else { return nil }
        activateOnRelease = true
        return .step(amount)
    }

    // NSEvent also encodes navigation and function keys as private-use scalars.
    static func acceptsText(_ characters: String) -> Bool {
        !characters.isEmpty && characters.unicodeScalars.allSatisfy { scalar in
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned: false
            default: true
            }
        }
    }

    mutating func appendToSearch(_ characters: String) -> SwitcherAction? {
        guard isSwitching, Self.acceptsText(characters) else { return nil }
        searchQuery += characters
        return .search(searchQuery)
    }

    mutating func deleteFromSearch() -> SwitcherAction? {
        guard isSwitching else { return nil }
        if !searchQuery.isEmpty { searchQuery.removeLast() }
        return .search(searchQuery)
    }

    mutating func finish(commit: Bool) -> SwitcherAction? {
        guard isSwitching else { return nil }
        isSwitching = false
        activateOnRelease = true
        isSearchSession = false
        heldModifiers = []
        searchQuery = ""
        return commit ? .commit : .cancel
    }
}

// No AX access is needed to exercise retry timing and overlapping sleep/session changes.
private struct TapMaintenance {
    var requested = false
    var sessionInactive = false
    var sleeping = false
    var displaysAsleep = false
    var allowed: Bool { requested && !sessionInactive && !sleeping && !displaysAsleep }
    private var retryDelay = 0.5

    mutating func nextDelay(healthy: Bool) -> TimeInterval? {
        guard allowed else { return nil }
        if healthy {
            retryDelay = 0.5
            return 5
        }
        defer { retryDelay = min(30, retryDelay * 2) }
        return retryDelay
    }
}

@MainActor
final class ShortcutController: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var recordingTarget: ShortcutTarget?
    @Published private(set) var recordingErrorKey: String?
    var onAction: ((SwitcherAction) -> Void)?
    var canBegin: ((Bool) -> Bool)?
    var activeWindowOwner: (() -> pid_t?)?
    var canDismissSidebar: (() -> Bool)?
    enum EditingState { case idle, menu, drag }
    var editingState: (() -> EditingState)?
    private(set) var allWindowsShortcut = KeyboardShortcut.allWindows
    private(set) var currentAppShortcut = KeyboardShortcut.currentApp
    private var groupModeShortcut: KeyboardShortcut?
    private var shrinkShortcut: KeyboardShortcut? = .shrinkActiveWindow
    private var switcherGroupsEnabled = true
    var bottomBar = false

    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var workspaceObservers = Set<AnyCancellable>()
    private var maintenance = TapMaintenance()
    private var maintenanceTask: Task<Void, Never>?
    private var tapGeneration = 0
    private var state = ShortcutState()
    // A command can dismiss the panel before the physical key is released.
    // Never let the resulting autorepeat (especially Cmd-W) hit another app.
    private var consumedKeys: Set<UInt16> = []
    private var nonRepeatingKeys: Set<UInt16> = []
    var switchingWithControl: Bool { state.heldModifiers.contains(.maskControl) }
    private var recordingMonitor: Any?
    private var saveRecording: ((KeyboardShortcut) -> Bool)?

    func configure(allWindows: KeyboardShortcut, currentApp: KeyboardShortcut,
                   groupMode: KeyboardShortcut? = nil, switcherGroupsEnabled: Bool = true,
                   shrink: KeyboardShortcut? = .shrinkActiveWindow) {
        // A saved switching or group binding always wins on upgrade.
        let shrink = shrink.flatMap { $0.canShrink(alongside: allWindows, currentApp, groupMode: groupMode) ? $0 : nil }
        guard allWindows.isValid, currentApp.isValid, !allWindows.conflicts(with: currentApp),
              groupMode?.isValidGroupMode != false,
              allWindows != allWindowsShortcut || currentApp != currentAppShortcut
                || groupMode != groupModeShortcut || shrink != shrinkShortcut
                || switcherGroupsEnabled != self.switcherGroupsEnabled else { return }
        if let action = state.finish(commit: false) { onAction?(action) }
        allWindowsShortcut = allWindows
        currentAppShortcut = currentApp
        groupModeShortcut = groupMode
        shrinkShortcut = shrink
        self.switcherGroupsEnabled = switcherGroupsEnabled
    }

    func beginRecording(target: ShortcutTarget, onSave: @escaping (KeyboardShortcut) -> Bool) {
        cancelRecording()
        if let action = state.finish(commit: false) { onAction?(action) }
        onAction?(.dismissSidebar)
        recordingTarget = target
        saveRecording = onSave
        // Also records in Settings before Accessibility permission is granted.
        recordingMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let captured = MainActor.assumeIsolated {
                guard let self, self.recordingTarget != nil else { return false }
                self.record(event)
                return true
            }
            return captured ? nil : event
        }
    }

    func cancelRecording() {
        if let recordingMonitor { NSEvent.removeMonitor(recordingMonitor) }
        recordingMonitor = nil
        saveRecording = nil
        recordingTarget = nil
        recordingErrorKey = nil
    }

    private func record(_ event: NSEvent) {
        guard let recordingTarget, !event.isARepeat else { return }
        if event.keyCode == 53 {
            cancelRecording()
        } else if let shortcut = KeyboardShortcut(event: event, groupMode: recordingTarget == .groupMode) {
            if saveRecording?(shortcut) == true {
                cancelRecording()
            } else {
                recordingErrorKey = "Shortcuts must be different."
            }
        } else {
            recordingErrorKey = recordingTarget == .groupMode
                ? "Choose a key other than Shift, Return, Enter or a window navigation key."
                : "Use Command, Option or Control with a key; Shift is reserved for reverse switching."
        }
    }

    func start() -> Bool {
        if workspaceObservers.isEmpty { observeSessionChanges() }
        maintenance.requested = true
        return checkTap()
    }

    /// Reinsert at the head of the session tap chain, even if the old tap still reports enabled.
    @discardableResult
    func restart() -> Bool {
        removeTap()
        return start()
    }

    /// Open Switch Rail in search mode from the menu or General settings.
    @discardableResult
    func beginManualSearch() -> Bool {
        guard maintenance.allowed, onAction != nil, !state.isSwitching, checkTap() else { return false }
        cancelRecording()
        return openSearch()
    }

    private func openSearch() -> Bool {
        guard let onAction, let action = state.beginSearch(allowed: canBegin?(false) ?? true) else { return false }
        onAction(action)
        return state.isSearchSession
    }

    private var tapIsHealthy: Bool {
        guard let eventTap, let runLoopSource, CFMachPortIsValid(eventTap),
              CFRunLoopSourceIsValid(runLoopSource) else { return false }
        return CGEvent.tapIsEnabled(tap: eventTap)
    }

    // A tap can disappear without a disabled callback. A first installation can also fail
    // before Accessibility settles, in which case there is no callback to recover it.
    @discardableResult
    private func checkTap() -> Bool {
        maintenanceTask?.cancel()
        maintenanceTask = nil
        guard maintenance.allowed else { return false }
        let trusted = AXIsProcessTrusted()
        if !trusted || !tapIsHealthy {
            if eventTap != nil { removeTap() }
            if trusted { installTap() }
        }
        let healthy = trusted && tapIsHealthy
        if !healthy, eventTap != nil { removeTap() }
        if healthy != isRunning { isRunning = healthy }
        if let delay = maintenance.nextDelay(healthy: healthy) {
            maintenanceTask = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard !Task.isCancelled else { return }
                _ = self?.checkTap()
            }
        }
        return healthy
    }

    private func installTap() {
        let mask = CGEventMask(1 << CGEventType.keyDown.rawValue)
            | CGEventMask(1 << CGEventType.keyUp.rawValue)
            | CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: shortcutEventCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return }
        guard let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
            CFMachPortInvalidate(tap)
            return
        }
        eventTap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    func stop() {
        maintenance.requested = false
        removeTap()
    }

    private func removeTap() {
        maintenanceTask?.cancel()
        maintenanceTask = nil
        tapGeneration &+= 1
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
            CFRunLoopSourceInvalidate(source)
        }
        if let tap = eventTap, CFMachPortIsValid(tap) {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        runLoopSource = nil
        eventTap = nil
        consumedKeys.removeAll()
        nonRepeatingKeys.removeAll()
        if isRunning { isRunning = false }
        cancelRecording()
        _ = state.finish(commit: false)
        // A queued commit may have already cleared ShortcutState but not reached the panel.
        onAction?(.cancel)
        onAction?(.dismissSidebar)
    }

    func keepOpenForEditing() {
        state.keepOpenForEditing()
    }

    func resetState() {
        _ = state.finish(commit: false)
    }

    fileprivate func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        guard maintenance.allowed else { return Unmanaged.passUnretained(event) }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput || !AXIsProcessTrusted() {
            // Cancel queued actions immediately, but finish this callback before invalidating the port.
            tapGeneration &+= 1
            let generation = tapGeneration
            DispatchQueue.main.async { [weak self] in
                guard let self, generation == self.tapGeneration, self.maintenance.allowed else { return }
                self.removeTap()
                self.checkTap()
            }
            return Unmanaged.passUnretained(event)
        }

        if type == .flagsChanged {
            if let action = modifierAction(flags: event.flags) { emit(action, deferred: true) }
            return Unmanaged.passUnretained(event)
        }
        return handleKey(type: type, event: event)
    }

    private func handleKey(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        let flags = event.flags
        let keyCode = UInt16(event.getIntegerValueField(.keyboardEventKeycode))
        if type == .keyUp {
            nonRepeatingKeys.remove(keyCode)
            return consumedKeys.remove(keyCode) != nil ? nil : Unmanaged.passUnretained(event)
        }
        guard type == .keyDown else { return Unmanaged.passUnretained(event) }
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        if !isRepeat {
            consumedKeys.remove(keyCode)
            nonRepeatingKeys.remove(keyCode)
        }
        if isRepeat, nonRepeatingKeys.contains(keyCode) { return nil }
        if isRepeat, consumedKeys.contains(keyCode), !state.isSwitching { return nil }

        // A swallowed press can outlive recording, a drag or the switcher itself.
        // A repeat alone does not mean we own the original press or its release.
        func rememberPress(blockRepeats: Bool = true) {
            guard !isRepeat else { return }
            consumedKeys.insert(keyCode)
            if blockRepeats { nonRepeatingKeys.insert(keyCode) }
        }

        if recordingTarget != nil {
            rememberPress()
            // Defer AppKit/UI work until after the event tap returns, and swallow even ⌘Tab.
            if let keyEvent = NSEvent(cgEvent: event) {
                let generation = tapGeneration
                DispatchQueue.main.async { [weak self] in
                    guard let self, generation == self.tapGeneration else { return }
                    self.record(keyEvent)
                }
            }
            return nil
        }

        if state.isSwitching {
            switch editingState?() ?? .idle {
            case .menu: return Unmanaged.passUnretained(event)
            case .drag where keyCode != 53:
                rememberPress()
                return nil
            default: break
            }
        }
        guard onAction != nil else { return Unmanaged.passUnretained(event) }
        let characters = state.isSwitching ? NSEvent(cgEvent: event).flatMap(Self.searchCharacters) : nil
        guard let action = keyAction(keyCode: keyCode, flags: flags, characters: characters, isRepeat: isRepeat) else {
            // No key commands may reach the frontmost app while the switcher owns input.
            guard state.isSwitching else { return Unmanaged.passUnretained(event) }
            rememberPress()
            return nil
        }
        rememberPress(blockRepeats: action == .startFiltering)
        emit(action, deferred: true)
        return nil
    }

    private func modifierAction(flags: CGEventFlags) -> SwitcherAction? {
        state.release(flags)
    }

    private static func searchCharacters(_ event: NSEvent) -> String? {
        event.characters(byApplyingModifiers: event.modifierFlags.intersection([.shift, .capsLock]))
    }

    private func keyAction(keyCode: UInt16, flags: CGEventFlags, characters: String? = nil,
                           isRepeat: Bool = false) -> SwitcherAction? {
        let shifted = flags.contains(.maskShift)
        let modifiers = flags.intersection(KeyboardShortcut.modifierMask)
        // Reserve Return for a transition to local commands. End capture now so
        // a queued modifier release cannot activate a window after the handoff.
        if state.isSwitching, !state.isSearchSession, keyCode == 36 || keyCode == 76,
           !allWindowsShortcut.matches(keyCode: keyCode, flags: flags),
           !currentAppShortcut.matches(keyCode: keyCode, flags: flags) {
            guard !isRepeat else { return nil }
            _ = state.finish(commit: false)
            return .keepOpen
        }
        let previousGroup: UInt16 = bottomBar ? 126 : 123
        let nextGroup: UInt16 = bottomBar ? 125 : 124
        // An arrow assigned to a switching shortcut still cycles on subsequent presses.
        if switcherGroupsEnabled, state.isSwitching, modifiers == state.heldModifiers, keyCode == previousGroup || keyCode == nextGroup {
            if allWindowsShortcut.matches(keyCode: keyCode, flags: flags)
                || currentAppShortcut.matches(keyCode: keyCode, flags: flags) {
                return state.step(shifted ? -1 : 1)
            }
            if !isRepeat { state.activateOnRelease = true }
            return isRepeat ? nil : .groupArrow(keyCode == previousGroup ? -1 : 1, shifted: shifted)
        }
        if !state.isSwitching, keyCode == 53, canDismissSidebar?() == true {
            return .dismissSidebar
        }
        if state.isSwitching {
            if state.isSearchSession, keyCode == 36 || keyCode == 76 {
                return state.finish(commit: true)
            }
            if switcherGroupsEnabled, let groupModeShortcut, keyCode == groupModeShortcut.keyCode, !shifted,
               modifiers == state.heldModifiers.union(groupModeShortcut.modifiers) {
                // Preserve a user's bare group shortcut during modifier-held switching.
                // In the persistent search field it is ordinary text. Function keys still work.
                if state.isSearchSession, groupModeShortcut.typesInSearch {
                    return characters.flatMap { state.appendToSearch($0) }
                }
                if !isRepeat { state.activateOnRelease = true }
                return isRepeat ? nil : .toggleGroups
            }
            if !state.isSearchSession,
               allWindowsShortcut.matches(keyCode: keyCode, flags: flags)
                || currentAppShortcut.matches(keyCode: keyCode, flags: flags) {
                return state.step(flags.contains(.maskShift) ? -1 : 1)
            }
            if !state.isSearchSession, modifiers.contains(state.heldModifiers),
               let key = SidebarKey.switchingCommand(code: keyCode, flags: flags, held: state.heldModifiers,
                                                     bottom: bottomBar, characters: characters) {
                guard !isRepeat || key.repeats else { return nil }
                switch key {
                case .step(let amount, _): return state.step(amount)
                case .search: return state.startFiltering()
                case .jump: state.activateOnRelease = true
                case .cancel: return state.finish(commit: false)
                case .open: return state.finish(commit: true)
                case .window, .pin, .move:
                    state.activateOnRelease = false
                default:
                    // Dialogs and commands that transfer ownership to AppKit must
                    // take effect before a queued flagsChanged can commit the window.
                    _ = state.finish(commit: false)
                }
                return .command(key)
            }
            switch keyCode {
            case 48, 50:
                return state.step(flags.contains(.maskShift) ? -1 : 1)
            case 126, 125:
                return bottomBar ? nil : state.step(keyCode == 126 ? -1 : 1)
            case 123, 124:
                return bottomBar ? state.step(keyCode == 123 ? -1 : 1) : nil
            case 51:
                return state.isSearchSession ? state.deleteFromSearch() : nil
            case 53:
                return state.finish(commit: false)
            default:
                guard state.isSearchSession,
                      modifiers.subtracting(state.heldModifiers).intersection([.maskCommand, .maskControl]).isEmpty else { return nil }
                return characters.flatMap { state.appendToSearch($0) }
            }
        }

        // Only a fresh press outside Switch Rail may resize an application window.
        if !shifted, !isRepeat, shrinkShortcut?.matches(keyCode: keyCode, flags: flags) == true,
           let owner = activeWindowOwner?() {
            return .shrinkActiveWindow(owner)
        }
        let currentAppOnly: Bool
        let shortcut: KeyboardShortcut
        if allWindowsShortcut.matches(keyCode: keyCode, flags: flags) {
            currentAppOnly = false
            shortcut = allWindowsShortcut
        } else if currentAppShortcut.matches(keyCode: keyCode, flags: flags) {
            currentAppOnly = true
            shortcut = currentAppShortcut
        } else {
            return nil
        }

        return state.begin(
            currentAppOnly: currentAppOnly,
            reverse: flags.contains(.maskShift),
            allowed: canBegin?(currentAppOnly) ?? true,
            modifiers: shortcut.modifiers
        )
    }

    private func emit(_ action: SwitcherAction, deferred: Bool) {
        guard deferred else {
            onAction?(action)
            return
        }
        let generation = tapGeneration
        DispatchQueue.main.async { [weak self] in
            guard let self, generation == self.tapGeneration else { return }
            self.onAction?(action)
        }
    }

    // Keep these observers across trust changes so a resign/sleep is always paired with
    // its activation/wake. They do not collect input and are released with the controller.
    private func observeSessionChanges() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification,
                     NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.willSleepNotification, NSWorkspace.didWakeNotification] {
            center.publisher(for: name).receive(on: DispatchQueue.main).sink { [weak self] notification in
                guard let self else { return }
                switch notification.name {
                case NSWorkspace.sessionDidResignActiveNotification: self.maintenance.sessionInactive = true
                case NSWorkspace.sessionDidBecomeActiveNotification: self.maintenance.sessionInactive = false
                case NSWorkspace.screensDidSleepNotification: self.maintenance.displaysAsleep = true
                case NSWorkspace.screensDidWakeNotification: self.maintenance.displaysAsleep = false
                case NSWorkspace.willSleepNotification: self.maintenance.sleeping = true
                case NSWorkspace.didWakeNotification: self.maintenance.sleeping = false
                default: return
                }
                guard self.maintenance.requested else { return }
                if self.maintenance.allowed {
                    self.checkTap()
                } else {
                    self.removeTap()
                }
            }.store(in: &workspaceObservers)
        }
    }

    /// Use the actual shortcut bindings and action handler without posting global keystrokes.
    func smokePress(_ keyCode: UInt16, flags: CGEventFlags = [], characters: String? = nil) -> Bool {
        guard eventTap == nil, let action = keyAction(keyCode: keyCode, flags: flags, characters: characters) else { return false }
        emit(action, deferred: false)
        return true
    }

    func smokeRelease() {
        guard eventTap == nil, let action = modifierAction(flags: []) else { return }
        emit(action, deferred: false)
    }

    // Use an in-memory event. Do not install a tap or post a keystroke.
    private static func keyReleaseSelfCheck() -> Bool {
        let controller = ShortcutController()
        controller.onAction = { _ in }
        guard let event = CGEvent(keyboardEventSource: nil, virtualKey: 13, keyDown: true) else { return false }
        event.flags = .maskCommand
        func consumed(_ type: CGEventType, repeated: Bool = false) -> Bool {
            event.setIntegerValueField(.keyboardEventAutorepeat, value: repeated ? 1 : 0)
            return controller.handleKey(type: type, event: event) == nil
        }

        // Search ignores Command-W. Dismissing it must not hand the held key to the next app.
        guard controller.openSearch(), consumed(.keyDown) else { return false }
        controller.resetState()
        guard consumed(.keyDown, repeated: true), consumed(.keyUp),
              !consumed(.keyDown), !consumed(.keyUp) else { return false }

        // If another app got the original press, it still needs its release.
        event.flags = []
        event.setIntegerValueField(.keyboardEventKeycode, value: 125) // Down Arrow
        guard !consumed(.keyDown), controller.openSearch(), consumed(.keyDown, repeated: true)
            else { return false }
        controller.resetState()
        return !consumed(.keyUp)
    }

    private static func recoverySelfCheck() -> Bool {
        let bottom = ShortcutController()
        bottom.bottomBar = true
        guard bottom.keyAction(keyCode: 48, flags: .maskCommand) != nil,
              bottom.keyAction(keyCode: 124, flags: .maskCommand) == .step(1),
              bottom.keyAction(keyCode: 126, flags: .maskCommand) == .groupArrow(-1, shifted: false),
              bottom.keyAction(keyCode: 53, flags: .maskCommand) == .cancel else { return false }
        var plan = TapMaintenance()
        guard plan.nextDelay(healthy: false) == nil else { return false }
        plan.requested = true
        for seconds in [0.5, 1, 2, 4, 8, 16, 30, 30] {
            guard plan.nextDelay(healthy: false) == seconds else { return false }
        }
        plan.sessionInactive = true
        plan.sleeping = true
        plan.displaysAsleep = true
        guard !plan.allowed else { return false }
        plan.sleeping = false
        guard plan.nextDelay(healthy: true) == nil else { return false }
        plan.displaysAsleep = false
        guard plan.nextDelay(healthy: true) == nil else { return false }
        plan.sessionInactive = false
        guard plan.nextDelay(healthy: true) == 5, plan.nextDelay(healthy: false) == 0.5 else { return false }

        let controller = ShortcutController()
        var actions: [SwitcherAction] = []
        controller.onAction = { actions.append($0) }
        controller.canBegin = { _ in false }
        guard !controller.beginManualSearch(), !controller.openSearch(), actions.isEmpty else { return false }
        controller.canBegin = { !$0 }
        guard controller.openSearch(), actions == [.beginSearch],
              !controller.openSearch(), controller.modifierAction(flags: []) == nil,
              controller.keyAction(keyCode: 48, flags: []) == .step(1),
              controller.keyAction(keyCode: 36, flags: []) == .commit else { return false }
        controller.stop()
        return !controller.isRunning && !controller.maintenance.allowed && controller.maintenanceTask == nil
            && !controller.tapIsHealthy && !controller.beginManualSearch()
    }

    static func selfCheck() -> Bool {
        var state = ShortcutState()
        guard KeyboardShortcut.allWindows.display == "⌘Tab",
              KeyboardShortcut.currentApp.display == "⌘`",
              state.begin(currentAppOnly: false, reverse: false, allowed: false) == nil,
              state.begin(currentAppOnly: false, reverse: false, allowed: true) == .begin(currentAppOnly: false, reverse: false),
              state.step(1) == .step(1),
              state.finish(commit: false) == .cancel,
              state.begin(currentAppOnly: true, reverse: true, allowed: true) == .begin(currentAppOnly: true, reverse: true),
              state.finish(commit: true) == .commit,
              state.finish(commit: true) == nil else { return false }

        let controller = ShortcutController()
        guard controller.keyAction(keyCode: 48, flags: []) == nil,
              controller.keyAction(keyCode: 48, flags: [.maskCommand, .maskControl]) == nil,
              controller.keyAction(keyCode: 48, flags: [.maskCommand, .maskShift])
                == .begin(currentAppOnly: false, reverse: true),
              controller.keyAction(keyCode: 48, flags: [.maskCommand, .maskShift]) == .step(-1),
              controller.keyAction(keyCode: 50, flags: .maskCommand) == .step(1),
              controller.modifierAction(flags: [.maskCommand, .maskShift]) == nil,
              controller.modifierAction(flags: .maskShift) == .commit,
              controller.keyAction(keyCode: 50, flags: .maskCommand)
                == .begin(currentAppOnly: true, reverse: false),
              controller.keyAction(keyCode: 53, flags: .maskCommand) == .cancel else { return false }

        let custom = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        let sameKey = KeyboardShortcut(keyCode: 16, modifiers: .maskCommand, keyLabel: "Y")
        guard custom.isValid, custom.display == "⌃⌥Y", !custom.conflicts(with: sameKey),
              !KeyboardShortcut(keyCode: 16, modifiers: [], keyLabel: "Y").isValid,
              !KeyboardShortcut(keyCode: 16, modifiers: [.maskCommand, .maskShift], keyLabel: "Y").isValid,
              !KeyboardShortcut(keyCode: 53, modifiers: .maskCommand, keyLabel: "Esc").isValid else { return false }
        controller.configure(allWindows: custom, currentApp: sameKey)
        guard controller.keyAction(keyCode: 48, flags: .maskCommand) == nil,
              controller.keyAction(keyCode: 50, flags: .maskCommand) == nil,
              controller.keyAction(keyCode: 16, flags: .maskControl) == nil,
              controller.keyAction(keyCode: 16, flags: [.maskControl, .maskAlternate, .maskShift])
                == .begin(currentAppOnly: false, reverse: true),
              controller.keyAction(keyCode: 16, flags: custom.modifiers) == .step(1),
              controller.keyAction(keyCode: 48, flags: [.maskControl, .maskAlternate, .maskShift]) == .step(-1),
              controller.keyAction(keyCode: 126, flags: custom.modifiers) == .step(-1),
              controller.keyAction(keyCode: 125, flags: custom.modifiers) == .step(1),
              controller.keyAction(keyCode: 0, flags: custom.modifiers) == nil,
              controller.modifierAction(flags: [.maskControl, .maskAlternate, .maskShift]) == nil,
              controller.modifierAction(flags: .maskControl) == .commit,
              controller.keyAction(keyCode: 16, flags: .maskCommand)
                == .begin(currentAppOnly: true, reverse: false),
              controller.modifierAction(flags: []) == .commit else { return false }
        controller.canBegin = { _ in false }
        guard controller.keyAction(keyCode: 16, flags: custom.modifiers) == nil else { return false }
        controller.canBegin = nil
        guard controller.keyAction(keyCode: 16, flags: custom.modifiers) != nil else { return false }
        var cancelled = false
        controller.onAction = { cancelled = $0 == .cancel }
        controller.configure(allWindows: .allWindows, currentApp: .currentApp)
        guard cancelled, controller.modifierAction(flags: []) == nil else { return false }
        controller.configure(allWindows: .allWindows, currentApp: .allWindows)
        guard controller.currentAppShortcut == .currentApp else { return false }

        guard controller.keyAction(keyCode: 11, flags: [.maskControl, .maskCommand]) == nil,
              controller.keyAction(keyCode: 11, flags: [.maskControl, .maskAlternate, .maskCommand]) == nil,
              controller.keyAction(keyCode: 53, flags: []) == nil else { return false }
        controller.canDismissSidebar = { true }
        guard controller.keyAction(keyCode: 53, flags: []) == .dismissSidebar,
              controller.keyAction(keyCode: 48, flags: .maskCommand) != nil,
              controller.keyAction(keyCode: 53, flags: .maskCommand) == .cancel else { return false }

        guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero,
                                          modifierFlags: [.control, .option], timestamp: 0,
                                          windowNumber: 0, context: nil, characters: "y",
                                          charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16),
              let recorded = KeyboardShortcut(event: event),
              recorded.matches(keyCode: 16, flags: custom.modifiers), recorded.keyLabel == "Y",
              Self.searchCharacters(event) == "y" else { return false }

        var acceptRecording = false
        var saved: KeyboardShortcut?
        controller.beginRecording(target: .allWindows) { shortcut in
            guard acceptRecording else { return false }
            saved = shortcut
            return true
        }
        defer { controller.cancelRecording() }
        controller.record(event)
        guard controller.recordingTarget == .allWindows,
              controller.recordingErrorKey == "Shortcuts must be different.", saved == nil else { return false }
        acceptRecording = true
        controller.record(event)
        guard saved == recorded, controller.recordingTarget == nil,
              controller.recordingMonitor == nil, controller.recordingErrorKey == nil else { return false }
        controller.beginRecording(target: .currentApp) { _ in false }
        guard let invalid = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                            windowNumber: 0, context: nil, characters: "y",
                                            charactersIgnoringModifiers: "y", isARepeat: false, keyCode: 16),
              let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                           windowNumber: 0, context: nil, characters: "\u{1b}",
                                           charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53) else { return false }
        controller.record(invalid)
        guard controller.recordingTarget == .currentApp, controller.recordingErrorKey != nil else { return false }
        controller.record(escape)
        guard controller.recordingTarget == nil, controller.recordingMonitor == nil,
              controller.recordingErrorKey == nil else { return false }

        guard switchingCommandSelfCheck(), shrinkShortcutSelfCheck() else { return false }
        let groupKey = KeyboardShortcut(keyCode: 118, modifiers: .maskAlternate, keyLabel: "F4")
        let arrow = KeyboardShortcut(keyCode: 124, modifiers: .maskCommand, keyLabel: "→")
        let arrows = ShortcutController()
        arrows.configure(allWindows: arrow, currentApp: .currentApp)
        guard arrows.keyAction(keyCode: 124, flags: .maskCommand) == .begin(currentAppOnly: false, reverse: false),
              arrows.keyAction(keyCode: 124, flags: .maskCommand) == .step(1),
              arrows.keyAction(keyCode: 124, flags: [.maskCommand, .maskShift]) == .step(-1),
              arrows.modifierAction(flags: []) == .commit else { return false }
        let grouped = ShortcutController()
        grouped.configure(allWindows: .allWindows, currentApp: .currentApp, groupMode: groupKey)
        guard grouped.keyAction(keyCode: 123, flags: .maskCommand) == nil,
              grouped.keyAction(keyCode: 124, flags: .maskCommand) == nil,
              grouped.keyAction(keyCode: 118, flags: [.maskCommand, .maskAlternate]) == nil,
              grouped.keyAction(keyCode: 48, flags: .maskCommand) == .begin(currentAppOnly: false, reverse: false),
              grouped.keyAction(keyCode: 123, flags: .maskCommand) == .groupArrow(-1, shifted: false),
              grouped.keyAction(keyCode: 124, flags: .maskCommand) == .groupArrow(1, shifted: false),
              grouped.keyAction(keyCode: 124, flags: [.maskCommand, .maskShift]) == .groupArrow(1, shifted: true),
              grouped.keyAction(keyCode: 124, flags: .maskCommand, isRepeat: true) == nil,
              grouped.keyAction(keyCode: 118, flags: .maskCommand) == nil,
              grouped.keyAction(keyCode: 118, flags: [.maskCommand, .maskAlternate]) == .toggleGroups,
              grouped.keyAction(keyCode: 118, flags: [.maskCommand, .maskAlternate], isRepeat: true) == nil,
              grouped.modifierAction(flags: .maskCommand) == nil,
              grouped.modifierAction(flags: []) == .commit else { return false }
        grouped.configure(allWindows: .allWindows, currentApp: .currentApp,
                          groupMode: groupKey, switcherGroupsEnabled: false)
        guard grouped.keyAction(keyCode: 48, flags: .maskCommand) == .begin(currentAppOnly: false, reverse: false),
              grouped.keyAction(keyCode: 123, flags: .maskCommand) == nil,
              grouped.keyAction(keyCode: 118, flags: [.maskCommand, .maskAlternate]) == nil,
              grouped.keyAction(keyCode: 48, flags: .maskCommand) == .step(1),
              grouped.keyAction(keyCode: 124, flags: .maskCommand) == nil,
              grouped.modifierAction(flags: []) == .commit else { return false }
        return recoverySelfCheck() && filteringSelfCheck() && keyReleaseSelfCheck()
    }

    private static func shrinkShortcutSelfCheck() -> Bool {
        let controller = ShortcutController()
        let key = KeyboardShortcut.shrinkActiveWindow
        controller.activeWindowOwner = { 42 }
        guard key.display == "⌃⌥⌘-",
              controller.keyAction(keyCode: 27, flags: key.modifiers) == .shrinkActiveWindow(42),
              controller.keyAction(keyCode: 27, flags: key.modifiers, isRepeat: true) == nil,
              controller.keyAction(keyCode: 27, flags: key.modifiers) == .shrinkActiveWindow(42),
              controller.keyAction(keyCode: 27, flags: .maskCommand) == nil,
              controller.keyAction(keyCode: 27, flags: [.maskAlternate, .maskCommand]) == nil,
              controller.keyAction(keyCode: 27, flags: key.modifiers.union(.maskShift)) == nil,
              controller.modifierAction(flags: []) == nil,
              controller.keyAction(keyCode: 48, flags: .maskCommand) != nil,
              controller.keyAction(keyCode: 27, flags: key.modifiers) == nil,
              controller.modifierAction(flags: []) == .commit,
              controller.state.beginSearch(allowed: true) == .beginSearch,
              controller.keyAction(keyCode: 27, flags: key.modifiers, characters: "-") == nil,
              controller.keyAction(keyCode: 53, flags: []) == .cancel else { return false }
        let custom = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        controller.configure(allWindows: .allWindows, currentApp: .currentApp, shrink: custom)
        guard controller.keyAction(keyCode: 27, flags: key.modifiers) == nil,
              controller.keyAction(keyCode: 16, flags: custom.modifiers) == .shrinkActiveWindow(42) else { return false }
        controller.activeWindowOwner = { nil }
        guard controller.keyAction(keyCode: 16, flags: custom.modifiers) == nil else { return false }
        controller.activeWindowOwner = { 42 }
        controller.configure(allWindows: .allWindows, currentApp: .currentApp, shrink: nil)
        guard controller.keyAction(keyCode: 16, flags: custom.modifiers) == nil else { return false }
        controller.configure(allWindows: key, currentApp: .currentApp)
        return controller.keyAction(keyCode: 27, flags: key.modifiers) == .begin(currentAppOnly: false, reverse: false)
    }

    private static func switchingCommandSelfCheck() -> Bool {
        let controller = ShortcutController()
        let letters: [(String, SidebarKey)] = [
            ("m", .window(.minimize)), ("u", .window(.restore)), ("z", .window(.zoom)),
            ("f", .window(.fullscreen)), ("h", .window(.leftHalf)), ("l", .window(.rightHalf)),
            ("c", .window(.center)), ("p", .pin), ("n", .newWindow), ("g", .newGroup(withWindow: false)),
            ("r", .rename), ("w", .close), ("?", .help)
        ]
        for (letter, command) in letters {
            let flags: CGEventFlags = letter == "?" ? [.maskCommand, .maskShift] : .maskCommand
            guard controller.keyAction(keyCode: 0, flags: flags, characters: letter) == nil,
                  controller.keyAction(keyCode: 48, flags: .maskCommand) != nil,
                  controller.keyAction(keyCode: 0, flags: flags, characters: letter, isRepeat: true) == nil,
                  controller.keyAction(keyCode: 0, flags: flags, characters: letter) == .command(command),
                  controller.modifierAction(flags: []) != .commit,
                  !controller.state.isSwitching else { return false }
        }
        for bottom in [false, true] {
            controller.bottomBar = bottom
            let next: UInt16 = bottom ? 124 : 125
            guard controller.keyAction(keyCode: 50, flags: .maskCommand) != nil,
                  controller.keyAction(keyCode: next, flags: [.maskCommand, .maskAlternate])
                    == .command(.move(1, across: false)),
                  controller.keyAction(keyCode: 46, flags: .maskCommand, characters: "m") == .command(.window(.minimize)),
                  controller.modifierAction(flags: []) == .cancel,
                  controller.keyAction(keyCode: 48, flags: .maskCommand) != nil,
                  controller.keyAction(keyCode: 35, flags: .maskCommand, characters: "p") == .command(.pin),
                  controller.keyAction(keyCode: 38, flags: .maskCommand, characters: "j") == .step(1),
                  controller.keyAction(keyCode: 40, flags: .maskCommand, characters: "k") == .step(-1),
                  controller.modifierAction(flags: []) == .commit else { return false }
        }
        guard controller.keyAction(keyCode: 48, flags: .maskCommand) != nil,
              controller.keyAction(keyCode: 5, flags: [.maskCommand, .maskShift], characters: "G")
                == .command(.newGroup(withWindow: true)),
              controller.modifierAction(flags: []) == nil else { return false }
        let custom = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        controller.configure(allWindows: custom, currentApp: .currentApp)
        guard controller.keyAction(keyCode: 16, flags: custom.modifiers) != nil,
              controller.keyAction(keyCode: 13, flags: custom.modifiers, characters: "w") == nil,
              controller.keyAction(keyCode: 13, flags: custom.modifiers, characters: "z") == .command(.window(.zoom)),
              controller.keyAction(keyCode: 1, flags: custom.modifiers, characters: "s") == .startFiltering,
              controller.keyAction(keyCode: 13, flags: custom.modifiers, characters: "w") == .search("w"),
              controller.modifierAction(flags: []) == nil,
              controller.keyAction(keyCode: 35, flags: [], characters: "p") == .search("wp"),
              controller.keyAction(keyCode: 0, flags: [], characters: "中") == .search("wp中"),
              controller.keyAction(keyCode: 0, flags: [], characters: "é") == .search("wp中é"),
              controller.keyAction(keyCode: 51, flags: []) == .search("wp中"),
              controller.keyAction(keyCode: 0, flags: [], characters: "\n") == nil,
              controller.keyAction(keyCode: 122, flags: [], characters: "\u{f704}") == nil,
              controller.keyAction(keyCode: 36, flags: []) == .commit,
              controller.state.searchQuery.isEmpty else { return false }
        return true
    }

    private static func filteringSelfCheck() -> Bool {
        func check(_ passed: Bool, _ message: String) -> Bool {
            if !passed {
                FileHandle.standardError.write(Data("ShortcutController.selfCheck assertion failed: \(message)\n".utf8))
            }
            return passed
        }
        var searchState = ShortcutState()
        guard check(searchState.beginSearch(allowed: false) == nil && !searchState.isSwitching,
                    "disallowed search must not capture input"),
              check(searchState.beginSearch(allowed: true) == .beginSearch && searchState.isSwitching
                  && searchState.isSearchSession && searchState.heldModifiers.isEmpty,
                    "allowed search must begin without held modifiers"),
              check(searchState.beginSearch(allowed: true) == nil, "search must not begin twice"),
              check(searchState.finish(commit: false) == .cancel && !searchState.isSearchSession,
                    "search cancellation must clear its state"),
              check(searchState.begin(currentAppOnly: false, reverse: false, allowed: true)
                  == .begin(currentAppOnly: false, reverse: false) && !searchState.isSearchSession,
                    "ordinary switching must clear search mode") else { return false }

        _ = searchState.appendToSearch("doc")
        searchState.keepOpenForEditing()
        guard check(searchState.isSearchSession && searchState.heldModifiers.isEmpty
                    && searchState.searchQuery == "doc" && searchState.finish(commit: false) == .cancel,
                    "editing must keep the current query and survive modifier release") else { return false }
        let controller = ShortcutController()
        controller.onAction = { _ in }
        guard check(controller.keyAction(keyCode: 49, flags: .maskAlternate) == nil
                  && controller.keyAction(keyCode: 49, flags: [.maskAlternate, .maskShift]) == nil
                  && controller.keyAction(keyCode: 49, flags: .maskAlternate, isRepeat: true) == nil
                  && !controller.state.isSwitching, "Option-Space must pass through by default"),
              check(controller.keyAction(keyCode: 48, flags: .maskCommand) != nil
                  && controller.keyAction(keyCode: 44, flags: .maskCommand, characters: "/") == .startFiltering,
                    "the in-panel filter must remain available"),
              check(controller.modifierAction(flags: []) == nil && controller.state.isSearchSession,
                    "releasing modifiers must keep search open"),
              check(controller.keyAction(keyCode: 13, flags: [], characters: "w") == .search("w"),
                    "plain characters must filter"),
              check(controller.keyAction(keyCode: 0, flags: .maskAlternate, characters: "a") == .search("wa"),
                    "Option-held characters must filter"),
              check(controller.keyAction(keyCode: 8, flags: .maskCommand, characters: "c") == nil
                  && controller.keyAction(keyCode: 9, flags: .maskControl, characters: "v") == nil
                  && controller.state.searchQuery == "wa", "Command/Control characters must not enter query"),
              check(controller.keyAction(keyCode: 126, flags: []) == .step(-1)
                  && controller.keyAction(keyCode: 125, flags: []) == .step(1)
                  && controller.keyAction(keyCode: 48, flags: []) == .step(1)
                  && controller.keyAction(keyCode: 48, flags: .maskShift) == .step(-1),
                    "search navigation must move selection"),
              check(controller.keyAction(keyCode: 51, flags: []) == .search("w"),
                    "Backspace must delete one character"),
              check(controller.keyAction(keyCode: 49, flags: .maskAlternate, characters: " ") == .search("w "),
                    "Option-Space must no longer cancel filtering"),
              check(controller.keyAction(keyCode: 36, flags: []) == .commit && !controller.state.isSearchSession,
                    "Return must commit search") else { return false }
        for keyCode: UInt16 in [76, 53] {
            guard check(controller.openSearch(), "menu search must reopen after finishing"),
                  check(controller.keyAction(keyCode: keyCode, flags: []) == (keyCode == 76 ? .commit : .cancel),
                        "Enter must commit and Esc must cancel") else { return false }
        }
        guard check(controller.keyAction(keyCode: 49, flags: .maskAlternate, isRepeat: true) == nil
                  && !controller.state.isSwitching, "autorepeat must not reopen a cancelled search"),
              check(controller.keyAction(keyCode: 48, flags: .maskCommand)
                  == .begin(currentAppOnly: false, reverse: false), "ordinary switching must still begin"),
              check(controller.keyAction(keyCode: 36, flags: .maskCommand) == .keepOpen
                    && !controller.state.isSwitching && controller.modifierAction(flags: []) == nil,
                    "Return must transfer selection without a release commit"),
              check(controller.keyAction(keyCode: 48, flags: .maskCommand) != nil
                    && controller.modifierAction(flags: []) == .commit,
                    "modifier release must still commit ordinary switching") else { return false }
        guard check(controller.openSearch()
                  && controller.keyAction(keyCode: 11, flags: [.maskControl, .maskCommand]) == nil
                  && controller.keyAction(keyCode: 53, flags: []) == .cancel, "old binding interrupted search") else { return false }
        let letter = KeyboardShortcut(keyCode: 5, modifiers: [], keyLabel: "G")
        controller.configure(allWindows: .allWindows, currentApp: .currentApp, groupMode: letter)
        guard check(letter.typesInSearch
                  && !KeyboardShortcut(keyCode: 118, modifiers: [], keyLabel: "F4").typesInSearch
                  && !KeyboardShortcut(keyCode: 5, modifiers: .maskCommand, keyLabel: "G").typesInSearch,
                    "only unmodified typing keys yield to search"),
              check(!KeyboardShortcut(keyCode: 36, modifiers: [], keyLabel: "Return").isValidGroupMode
                  && !KeyboardShortcut(keyCode: 76, modifiers: .maskCommand, keyLabel: "Enter").isValidGroupMode,
                    "Return and keypad Enter are reserved"),
              check(controller.openSearch()
                  && controller.keyAction(keyCode: 5, flags: [], characters: "g") == .search("g")
                  && controller.keyAction(keyCode: 123, flags: []) == .groupArrow(-1, shifted: false)
                  && controller.keyAction(keyCode: 53, flags: []) == .cancel,
                    "bare letters are text while searching"),
              check(controller.keyAction(keyCode: 48, flags: .maskCommand) != nil
                  && controller.keyAction(keyCode: 5, flags: .maskCommand, characters: "g") == .toggleGroups
                  && controller.keyAction(keyCode: 53, flags: .maskCommand) == .cancel,
                    "a bare group binding still works while holding the switcher shortcut") else { return false }
        let groupKey = KeyboardShortcut(keyCode: 118, modifiers: [], keyLabel: "F4")
        controller.configure(allWindows: .allWindows, currentApp: .currentApp, groupMode: groupKey)
        guard check(controller.openSearch(),
                    "search must begin alongside group mode"),
              check(controller.keyAction(keyCode: 124, flags: []) == .groupArrow(1, shifted: false)
                  && controller.keyAction(keyCode: 118, flags: []) == .toggleGroups,
                    "group navigation must work in search"),
              check(controller.keyAction(keyCode: 36, flags: []) == .commit, "Return must still commit grouped search")
        else { return false }
        let optionSpace = KeyboardShortcut(keyCode: 49, modifiers: .maskAlternate, keyLabel: "Space")
        controller.configure(allWindows: optionSpace, currentApp: .currentApp)
        guard check(controller.keyAction(keyCode: 49, flags: .maskAlternate) == .begin(currentAppOnly: false, reverse: false)
                  && controller.modifierAction(flags: []) == .commit, "Option-Space must be assignable") else { return false }
        return true
    }
}

private let shortcutEventCallback: CGEventTapCallBack = { _, type, event, userInfo in
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let controller = Unmanaged<ShortcutController>.fromOpaque(userInfo).takeUnretainedValue()
    return MainActor.assumeIsolated { controller.handle(type: type, event: event) }
}
