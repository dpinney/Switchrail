import AppKit
import OpenContextsCore

/// Shared by held-modifier switching and the focused sidebar.
enum SidebarKey: Equatable {
    case step(Int, groups: Bool), move(Int, across: Bool), jump(end: Bool)
    case window(WindowCommand), search
    case open, cancel, pin, newWindow, close, newGroup(withWindow: Bool), rename, deleteGroup, help

    static func command(code: UInt16, flags: NSEvent.ModifierFlags, bottom: Bool,
                        characters: String? = nil) -> Self? {
        let modifiers = flags.intersection([.command, .control, .shift, .option])
        if (123...126).contains(code), modifiers.isEmpty || modifiers == .option {
            let horizontal = code == 123 || code == 124
            let delta = (code == 123 || code == 126) ? -1 : 1
            let across = horizontal != bottom
            return modifiers.isEmpty ? .step(delta, groups: across) : .move(delta, across: across)
        }
        if code == 48, modifiers.isEmpty || modifiers == .shift {
            return .step(modifiers.isEmpty ? 1 : -1, groups: true)
        }
        // Follow the user's keyboard layout for letters. In particular, a key that
        // produces Z on AZERTY must not close a window just because of its position.
        if let key = characters?.lowercased() {
            if modifiers == .command && key == "f" { return .search }
            if modifiers == .command && key == "m" { return .window(.minimize) }
            if modifiers.isEmpty {
                switch key {
                case "j": return .step(1, groups: false)
                case "k": return .step(-1, groups: false)
                case "m": return .window(.minimize)
                case "u": return .window(.restore)
                case "z": return .window(.zoom)
                case "f": return .window(.fullscreen)
                case "h": return .window(.leftHalf)
                case "l": return .window(.rightHalf)
                case "c": return .window(.center)
                case "s": return .search
                case "n": return .newWindow
                case "g": return .newGroup(withWindow: false)
                case "r": return .rename
                default: break
                }
            }
        }
        let code = logicalKey(code, characters: characters)
        if code == 5, modifiers == [.command, .shift] { return .newGroup(withWindow: true) }
        if code == 44, modifiers == .shift { return .help }
        if modifiers == .command {
            switch code {
            case 45: return .newWindow
            case 13: return .close
            case 5: return .newGroup(withWindow: false)
            case 15: return .rename
            case 51, 117: return .deleteGroup
            default: return nil
            }
        }
        guard modifiers.isEmpty else { return nil }
        switch code {
        case 53: return .cancel
        case 36, 49, 76: return .open
        case 35: return .pin
        case 115, 119: return .jump(end: code == 119)
        case 120: return .rename
        case 44: return .help
        default: return nil
        }
    }

    /// Treat the held cycling chord as the mode, leaving Option and Shift
    /// available for editing. Destructive chords still require a physical ⌘.
    static func switchingCommand(code: UInt16, flags: CGEventFlags, held: CGEventFlags,
                                 bottom: Bool, characters: String?) -> Self? {
        if code == 48 || code == 50 { return nil } // Cycle keys have priority.
        let extra = flags.subtracting(held)
        let local = NSEvent.ModifierFlags(rawValue: UInt(extra.rawValue))
        if (123...126).contains(code), !extra.contains(.maskAlternate) { return nil }
        if extra.intersection([.maskShift, .maskCommand, .maskControl, .maskAlternate]).isEmpty,
           characters == "/" { return .search }
        if let key = command(code: code, flags: local, bottom: bottom, characters: characters) {
            if key == .close, characters?.lowercased() != "w" { return nil }
            return key
        }
        guard held.contains(.maskCommand) else { return nil }
        // Only window close and group-with-window have no unmodified form.
        let chord = command(code: code, flags: local.union(.command), bottom: bottom, characters: characters)
        if chord == .close, characters?.lowercased() != "w" { return nil }
        return chord == .close || chord == .newGroup(withWindow: true) ? chord : nil
    }

    private static func logicalKey(_ code: UInt16, characters: String?) -> UInt16 {
        guard let key = characters?.lowercased(), key.count == 1 else { return code }
        switch key {
        case "n": return 45
        case "w": return 13
        case "g": return 5
        case "r": return 15
        case "p": return 35
        case "?", "/": return 44
        default:
            if let ascii = key.first?.asciiValue, (33...126).contains(ascii) { return .max }
            return code
        }
    }

    var repeats: Bool {
        switch self {
        case .step, .move: true
        default: false
        }
    }

    static func selfCheck() -> Bool {
        for bottom in [false, true] {
            let next: UInt16 = bottom ? 124 : 125
            let previousGroup: UInt16 = bottom ? 126 : 123
            guard command(code: next, flags: [.numericPad, .function], bottom: bottom) == .step(1, groups: false),
                  command(code: next, flags: .option, bottom: bottom) == .move(1, across: false),
                  command(code: previousGroup, flags: .option, bottom: bottom) == .move(-1, across: true),
                  command(code: previousGroup, flags: [], bottom: bottom) == .step(-1, groups: true),
                  command(code: 48, flags: .shift, bottom: bottom) == .step(-1, groups: true),
                  command(code: 13, flags: .command, bottom: bottom) == .close,
                  command(code: 13, flags: .command, bottom: bottom, characters: "z") == nil,
                  command(code: 6, flags: .command, bottom: bottom, characters: "w") == .close,
                  command(code: 13, flags: [], bottom: bottom) == nil,
                  command(code: 5, flags: [.command, .shift], bottom: bottom) == .newGroup(withWindow: true),
                  command(code: 45, flags: .command, bottom: bottom) == .newWindow,
                  command(code: 51, flags: .command, bottom: bottom) == .deleteGroup,
                  command(code: 51, flags: [], bottom: bottom) == nil else { return false }
        }
        for (letter, command) in ["h": WindowCommand.leftHalf, "l": .rightHalf, "c": .center,
                                  "m": .minimize, "u": .restore, "z": .zoom, "f": .fullscreen] {
            guard Self.command(code: 0, flags: [], bottom: false, characters: letter) == .window(command),
                  Self.command(code: 0, flags: .control, bottom: true, characters: letter) == nil,
                  !Self.window(command).repeats else { return false }
        }
        return !Self.close.repeats && !Self.deleteGroup.repeats && !Self.newWindow.repeats && !Self.pin.repeats
    }
}

@MainActor
final class SidebarKeyboardController {
    private(set) weak var panel: SidebarPanel?
    private var cursor = SidebarCursor()
    private let service: WindowService
    private let store: GroupStore
    private let settings: AppSettings
    private let render: () -> Void
    private let allowEdit: () -> Bool
    private var presentingDialog = false
    private var generation = 0

    init(service: WindowService, store: GroupStore, settings: AppSettings,
         render: @escaping () -> Void, allowEdit: @escaping () -> Bool) {
        self.service = service
        self.store = store
        self.settings = settings
        self.render = render
        self.allowEdit = allowEdit
    }

    var selected: SidebarTarget? { cursor.selected }
    var startSearch: (() -> Bool)?

    func begin(in panel: SidebarPanel, selection: String? = nil) {
        guard self.panel == nil else { return }
        self.panel = panel
        cursor = SidebarCursor()
        panel.onKeyboardEvent = { [weak self] event in self?.handle(event) ?? false }
        panel.onKeyboardDismiss = { [weak self] in self?.end() }
        render()
        guard panel.beginKeyboardFocus() else { end(); NSSound.beep(); return }
        refresh(preferred: (selection ?? service.focusedWindowID).map(SidebarTarget.window))
    }

    func end() {
        guard let panel else { return }
        generation &+= 1
        self.panel = nil
        panel.onKeyboardEvent = nil
        panel.onKeyboardDismiss = nil
        panel.endKeyboardFocus()
        cursor = SidebarCursor()
        // Do not rebuild the stack from inside a mouse or window callback.
        DispatchQueue.main.async { [weak self] in self?.render() }
    }

    func refresh(preferred: SidebarTarget? = nil) {
        guard let panel, !presentingDialog else { return }
        cursor.refresh(panel.keyboardRows, preferred: preferred)
        if let selected = cursor.selected { panel.setKeyboardSelection(selected) }
    }

    private func handle(_ event: NSEvent) -> Bool {
        guard let key = SidebarKey.command(code: event.keyCode, flags: event.modifierFlags,
                                           bottom: settings.sidebarPosition == .bottom,
                                           characters: event.charactersIgnoringModifiers) else { return false }
        guard !event.isARepeat || key.repeats else { return true }
        return perform(key)
    }

    @discardableResult
    func perform(_ key: SidebarKey) -> Bool {
        guard let target = cursor.selected, let panel, !presentingDialog else { return false }
        switch key {
        case let .step(delta, groups):
            cursor.step(delta, groupsOnly: groups)
        case let .jump(end):
            cursor.jump(toEnd: end)
        case .cancel:
            self.end()
        case .open:
            open(target)
        case let .move(delta, across):
            guard allowEdit() else { end(); break }
            let visible = store.sidebarWindows(recent: service.windows, grouped: true,
                                               savedOrder: settings.sidebarUsesSavedOrder)
                .mapValues { $0.map(\.id) }
            if store.moveSidebarTarget(target, direction: delta, acrossGroups: across, visible: visible) {
                if case .window = target, !settings.sidebarUsesSavedOrder { settings.setSidebarUsesSavedOrder(true) }
                render()
            } else { NSSound.beep() }
        case .search:
            if startSearch?() != true { NSSound.beep() }
        case .window(let action):
            guard case let .window(id) = target else { NSSound.beep(); break }
            performWindowAction(action, id: id)
        case .pin:
            guard case let .window(id) = target else { NSSound.beep(); break }
            guard allowEdit() else { end(); break }
            if !store.isPinned(id: id), !settings.sidebarUsesSavedOrder { settings.setSidebarUsesSavedOrder(true) }
            store.togglePin(id: id)
            render()
        case .newWindow:
            guard case let .window(id) = target else { NSSound.beep(); break }
            end()
            newWindow(for: id)
        case .close:
            switch target {
            case .window(let id):
                // Release keyboard ownership so the app can present its own Save dialog.
                end()
                service.close(id)
            case .group: delete(target)
            default: NSSound.beep()
            }
        case .deleteGroup:
            delete(target)
        case .newGroup(let withWindow):
            if withWindow {
                guard case let .window(id) = target else { NSSound.beep(); break }
                nameGroup(moving: id)
            } else { nameGroup() }
        case .rename:
            guard case let .group(id) = target, id != GroupStore.ungroupedID else { NSSound.beep(); break }
            nameGroup(renaming: id)
        case .help:
            dialog { _ in
                let alert = NSAlert()
                alert.messageText = self.label("Sidebar shortcuts")
                alert.informativeText = Self.help(bottom: self.settings.sidebarPosition == .bottom,
                                                  language: self.settings.language)
                alert.runModal()
                return target
            }
        }
        if self.panel === panel, !presentingDialog { panel.setKeyboardSelection(cursor.selected) }
        return true
    }

    func performWindowAction(_ action: WindowCommand, id: String) {
        service.perform(action, id: id) { ok in
            if !ok { NSSound.beep() }
        }
    }

    func newWindow(for id: String) {
        guard let window = service.windows.first(where: { $0.id == id }) else { NSSound.beep(); return }
        NewWindowCommand.perform(for: window) { success in
            if !success { NSSound.beep() }
        }
    }

    private func open(_ target: SidebarTarget) {
        switch target {
        case let .window(id):
            end()
            service.activate(id)
        case let .group(group):
            let membership = store.groupIDsByWindowID
            if let window = service.windows.first(where: {
                $0.isOnCurrentSpace && (membership[$0.id] ?? GroupStore.ungroupedID) == group
            }) {
                end()
                service.activate(window.id)
            } else { NSSound.beep() }
        case .create: nameGroup()
        }
    }

    private func label(_ key: String) -> String { L10n.text(key, language: settings.language) }

    private func nameGroup(renaming id: String? = nil, moving window: String? = nil) {
        guard allowEdit() else { end(); return }
        dialog { panel in
            var result: SidebarTarget?
            let original = self.store.groups.first { $0.id == id }?.name ?? ""
            panel.requestName(title: self.label(id == nil ? "New Group" : "Rename Group"), value: original) { name in
                guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
                if let id {
                    self.store.renameGroup(id: id, name: name)
                    result = .group(id)
                } else {
                    self.store.createGroup(name: name)
                    guard let newID = self.store.groups.last?.id else { return }
                    result = .group(newID)
                    if let window, self.service.windows.contains(where: { $0.id == window && $0.isOnCurrentSpace }) {
                        self.store.moveWindow(id: window, to: newID)
                        result = .window(window)
                    }
                }
            }
            return result
        }
    }

    private func delete(_ target: SidebarTarget) {
        guard case let .group(id) = target, id != GroupStore.ungroupedID,
              let group = store.groups.first(where: { $0.id == id }) else { NSSound.beep(); return }
        guard allowEdit() else { end(); return }
        dialog { _ in
            let alert = NSAlert()
            alert.messageText = self.label("Delete Group") + " — " + group.name
            alert.informativeText = self.label("Windows stay open and move to Ungrouped.")
            alert.addButton(withTitle: self.label("Cancel"))
            alert.addButton(withTitle: self.label("Delete Group")).hasDestructiveAction = true
            if alert.runModal() == .alertSecondButtonReturn { self.store.deleteGroup(id: id) }
            return nil
        }
    }

    private func dialog(_ body: (SidebarPanel) -> SidebarTarget?) {
        guard let panel, !presentingDialog else { return }
        presentingDialog = true
        let token = generation
        let previous = NSWorkspace.shared.frontmostApplication
        panel.endKeyboardFocus()
        NSApp.activate(ignoringOtherApps: true)
        let target = body(panel)
        presentingDialog = false
        if NSApp.isActive, let previous, previous.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            _ = previous.activate(options: [])
        }
        guard generation == token, self.panel === panel else { return }
        render()
        guard panel.beginKeyboardFocus() else { end(); return }
        refresh(preferred: target)
    }

    struct CommandGroup {
        let title: String
        let entries: [(keys: String, action: String)]
    }

    static func commandGroups(bottom: Bool) -> [CommandGroup] {
        let row = bottom ? "← →" : "↑ ↓"
        let group = bottom ? "↑ ↓" : "← →"
        return [
            CommandGroup(title: "Navigation", entries: [
                (row, "Select a row"), ("J / K", "Next / previous row"),
                (group + " / Tab", "Jump between groups"), ("S", "Search windows"),
                ("↩", "Open window or most recent window in group"), ("Esc", "Cancel")
            ]),
            CommandGroup(title: "Window layout", entries: [
                ("H / L", "Left / right half"), ("C", "Center window"),
                ("M / U", "Minimize / restore"), ("Z / F", "Zoom / full screen")
            ]),
            CommandGroup(title: "Windows", entries: [
                ("P", "Pin or unpin"), ("N", "New Window"), ("⌘W", "Close Window")
            ]),
            CommandGroup(title: "Groups", entries: [
                ("⌥ " + row, "Reorder a window or group"), ("⌥ " + group, "Move a window between groups"),
                ("G", "New Group"), ("⇧⌘G", "Group selected window"), ("R", "Rename Group"),
                ("⌘⌫", "Delete Group")
            ])
        ]
    }

    static func help(bottom: Bool, language: AppLanguage) -> String {
        commandGroups(bottom: bottom).flatMap(\.entries).map {
            $0.keys + "    " + L10n.text($0.action, language: language)
        }.joined(separator: "\n")
    }
}
