import ApplicationServices
import AppKit
import Combine
import OpenContextsCore
import SwiftUI

@MainActor
final class AppController: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private static let settingsWindowID = "local:settings"
    private let windowService = WindowService()
    private let groupStore: GroupStore
    private let shortcuts = ShortcutController()
    private let settings: AppSettings

    override convenience init() {
        self.init(settings: AppSettings(), groupStore: GroupStore())
    }

    private init(settings: AppSettings, groupStore: GroupStore) {
        self.settings = settings
        self.groupStore = groupStore
        super.init()
    }
    private lazy var launchAtLogin = LaunchAtLoginController()

    private lazy var sidebarKeyboard = SidebarKeyboardController(
        service: windowService, store: groupStore, settings: settings,
        render: { [weak self] in self?.updateSidebars() },
        allowEdit: { [weak self] in self?.allowGroupEdit() == true }
    )

    private var editingSwitch: Bool {
        sidebars.values.contains { $0.isSwitching && ($0.isEditingMenu || $0.isEditingDrag) }
    }

    private var sidebars: [CGDirectDisplayID: SidebarPanel] = [:]
    private var cancellables: Set<AnyCancellable> = []
    private var settingsWindow: NSWindow?
    private var statusItem: NSStatusItem?

    private var session: SwitcherSession?
    private var switcherAnchorDisplayID: CGDirectDisplayID?
    private var didRestoreGroups = false
    private var dismissMonitors: [Any] = []
    private var searchDismissObserver: NSObjectProtocol?
    private var presentationID: UUID?
    private var panelsPending = false
    private var switcherPending = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        configureMenuBar()
        configureShortcuts()
        observeState()
        rebuildPanels()
        windowService.restoreHiddenWindowHistory()
        windowService.setIncludeAllSpaces(settings.showWindowsFromAllDesktops)
        windowService.start()
        if !windowService.hasAccessibility || !shortcuts.isRunning || groupStore.isReadOnly { showSettings() }
        SwitchrailUpdater.shared.start(
            language: { [weak self] in self?.settings.language ?? .system },
            canRestart: { [weak self] automatic in
                guard let self, self.session == nil, self.sidebarKeyboard.panel == nil,
                      NSApp.modalWindow == nil, self.shortcuts.recordingTarget == nil,
                      !self.sidebars.values.contains(where: { $0.isEditingMenu || $0.isEditingDrag }),
                      NSEvent.pressedMouseButtons == 0 else { return false }
                if !automatic { return true }
                let input: [CGEventType] = [.keyDown, .flagsChanged, .mouseMoved, .scrollWheel,
                                            .leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseDragged]
                return self.settingsWindow?.isVisible != true && input.allSatisfy {
                    CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) >= 30
                }
            },
            save: { [weak self] in self?.groupStore.prepareToQuit() == true }
        )
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard !groupStore.prepareToQuit() else { return .terminateNow }
        if session != nil { finishSwitcher(activating: nil) }
        sender.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L10n.text("Group changes are unsaved.", language: settings.language)
        alert.informativeText = L10n.format("Could not save group data: %@",
                                            groupStore.persistenceErrorDetail ?? "", language: settings.language)
        alert.addButton(withTitle: L10n.text("Cancel", language: settings.language))
        alert.addButton(withTitle: L10n.text("Quit Without Saving", language: settings.language)).hasDestructiveAction = true
        if alert.runModal() == .alertSecondButtonReturn { return .terminateNow }
        showSettings()
        return .terminateCancel
    }

    func applicationWillTerminate(_ notification: Notification) {
        stopDismissal()
        shortcuts.stop()
        windowService.saveHiddenWindowHistory()
        windowService.stop()
        groupStore.flushPendingChanges()
        sidebars.values.forEach { $0.close() }
        SwitchrailUpdater.shared.willTerminate()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    private func configureShortcuts() {
        applyShortcutSettings()
        shortcuts.canBegin = { [weak self] currentAppOnly in
            guard let self, NSApp.modalWindow == nil else { return false }
            // A global switch should never block the keyboard callback on a workspace lookup.
            let pid = currentAppOnly ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
            return self.windowService.windows.contains {
                (self.settings.showWindowsFromAllDesktops || $0.isOnCurrentSpace)
                    && (!currentAppOnly || $0.processID == pid)
            }
        }
        sidebarKeyboard.startSearch = { [weak self] in self?.shortcuts.beginManualSearch() ?? false }
        shortcuts.activeWindowOwner = { [weak self] in
            guard let self, self.canShrinkWindow,
                  let app = NSWorkspace.shared.frontmostApplication, !app.isHidden, !app.isTerminated,
                  app.activationPolicy == .regular || app.processIdentifier == ProcessInfo.processInfo.processIdentifier
            else { return nil }
            return app.processIdentifier
        }
        shortcuts.editingState = { [weak self] in
            guard let self, self.session != nil else { return .idle }
            if self.sidebars.values.contains(where: { $0.isSwitching && $0.isEditingMenu }) { return .menu }
            return self.editingSwitch ? .drag : .idle
        }
        shortcuts.onAction = { [weak self] action in self?.handle(action) }
        shortcuts.canDismissSidebar = { [weak self] in
            self?.sidebars.values.contains(where: { $0.canDismissShortcut }) == true
        }
    }

    private var canShrinkWindow: Bool {
        session == nil && sidebarKeyboard.panel == nil && NSApp.modalWindow == nil
            && shortcuts.recordingTarget == nil && NSEvent.pressedMouseButtons == 0
            && !sidebars.values.contains(where: { $0.isEditingMenu || $0.isEditingDrag })
    }

    private func observeState() {
        windowService.$windows.sink { [weak self] windows in
            guard let self else { return }
            if self.windowService.hasCompletedInitialScan && !self.didRestoreGroups {
                self.didRestoreGroups = true
                self.groupStore.reconcile(windows)
            } else {
                self.groupStore.updateLiveWindows(windows)
            }
            self.schedulePanelRefresh(includingSwitcher: true)
        }.store(in: &cancellables)

        windowService.$fullscreenScreenIDs.sink { [weak self] _ in
            self?.schedulePanelRefresh()
        }
            .store(in: &cancellables)

        windowService.$appBadges.removeDuplicates().sink { [weak self] badges in
            self?.sidebars.values.forEach { $0.updateBadges(badges) }
        }.store(in: &cancellables)

        windowService.$focusedWindowID.removeDuplicates().sink { [weak self] id in
            self?.sidebars.values.forEach { $0.updateFocusedWindow(id) }
        }.store(in: &cancellables)

        windowService.$hasAccessibility.removeDuplicates().sink { [weak self] trusted in
            guard let self else { return }
            if trusted { _ = self.shortcuts.start() } else { self.shortcuts.stop() }
        }.store(in: &cancellables)

        groupStore.$persistenceErrorDetail.removeDuplicates().dropFirst().sink { [weak self] _ in
            DispatchQueue.main.async { self?.configureMenuBar() }
        }.store(in: &cancellables)

        groupStore.$revision.dropFirst().sink { [weak self] _ in
            self?.schedulePanelRefresh(includingSwitcher: true)
        }
            .store(in: &cancellables)

        // objectWillChange fires before the new value is stored, so read settings on the next turn.
        settings.objectWillChange.sink { [weak self] _ in
            let previousSwitcherDisplayMode = self?.settings.switcherDisplayMode
            DispatchQueue.main.async {
                self?.updateSidebars()
                self?.configureMenuBar()
                if let self {
                    if previousSwitcherDisplayMode != self.settings.switcherDisplayMode {
                        self.switcherAnchorDisplayID = nil
                    }
                    self.applyShortcutSettings()
                    self.windowService.setIncludeAllSpaces(self.settings.showWindowsFromAllDesktops)
                    self.settingsWindow?.title = L10n.text("OpenContexts Settings", language: self.settings.language)
                    self.refreshVisibleSwitcher()
                }
            }
        }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.rebuildPanels() }
            .store(in: &cancellables)
    }

    // A scan can publish windows, fullscreen state and groups together. Read them
    // once, after @Published has committed the new values.
    private func schedulePanelRefresh(includingSwitcher: Bool = false) {
        switcherPending = switcherPending || includingSwitcher
        guard !panelsPending else { return }
        panelsPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let refreshSwitcher = self.switcherPending
            self.panelsPending = false
            self.switcherPending = false
            if refreshSwitcher, self.session != nil { self.refreshVisibleSwitcher() }
            else { self.updateSidebars() }
        }
    }

    private func allowGroupEdit() -> Bool {
        guard groupStore.isReadOnly else { return true }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.groupStore.isReadOnly else { return }
            if self.session != nil { self.finishSwitcher(activating: nil) }
            self.showSettings()
        }
        return false
    }

    private func rebuildPanels() {
        sidebarKeyboard.end()
        if editingSwitch { finishSwitcher(activating: nil) }
        sidebars.values.forEach { $0.close() }
        sidebars = [:]

        for screen in NSScreen.screens {
            let id = Self.displayID(for: screen)
            let idForScreen = id
            sidebars[id] = SidebarPanel(
                screen: screen,
                onActivate: { [weak self] windowID in
                    guard let self else { return }
                    if self.session != nil { self.finishSwitcher(activating: windowID) }
                    else { self.windowService.activate(windowID) }
                },
                canCloseWindow: { [weak self] id, completion in
                    self?.windowService.canClose(id, completion: completion)
                },
                onCloseWindow: { [weak self] in self?.windowService.close($0) },
                windowPinPosition: { [weak self] in self?.groupStore.pinPosition(id: $0) },
                onTogglePin: { [weak self] id in
                    guard let self else { return }
                    self.togglePin(id, switching: self.sidebars[idForScreen]?.isSwitching == true)
                },
                onMoveWindow: { [weak self] id, groupID, beforeID, order in
                    guard let self, self.allowGroupEdit() else { return }
                    let switching = self.sidebars[idForScreen]?.isSwitching == true
                    self.useSavedOrder(switching: switching)
                    let grouped = switching ? self.quickGroups : (self.sidebarKeyboard.panel === self.sidebars[idForScreen] || self.settings.sidebarGroupsEnabled)
                    if grouped {
                        self.groupStore.moveWindow(id: id, to: groupID, before: beforeID, visibleOrderByGroup: order)
                    } else {
                        self.groupStore.reorderInGroup(id: id, flatOrder: order[GroupStore.ungroupedID] ?? [])
                    }
                },
                onMoveGroup: { [weak self] id, beforeID in
                    guard let self, self.allowGroupEdit() else { return }
                    self.groupStore.moveGroup(id: id, before: beforeID)
                },
                onCreateGroup: { [weak self] name in
                    guard let self, self.allowGroupEdit() else { return }
                    self.groupStore.createGroup(name: name)
                },
                onRenameGroup: { [weak self] id, name in
                    guard let self, self.allowGroupEdit() else { return }
                    self.groupStore.renameGroup(id: id, name: name)
                },
                onDeleteGroup: { [weak self] id in
                    guard let self, self.allowGroupEdit() else { return }
                    self.groupStore.deleteGroup(id: id)
                }
            )
            sidebars[id]?.onSwitchingHover = { [weak self] in self?.selectSwitcherWindow(id: $0) }
            sidebars[id]?.onBeginEditing = { [weak self] in
                guard let self, self.session != nil else { return }
                self.shortcuts.keepOpenForEditing()
                self.trackSearchFocus()
            }
            sidebars[id]?.windowGroupMenu = { [weak self] in self?.groupMenu(for: $0) }
        }
        updateSidebars()
    }

    private func togglePin(_ id: String, switching: Bool) {
        guard allowGroupEdit() else { return }
        if !groupStore.isPinned(id: id) { useSavedOrder(switching: switching) }
        groupStore.togglePin(id: id)
    }

    private func useSavedOrder(switching: Bool) {
        if switching { settings.setSwitcherUsesSidebarOrder(true) }
        else { settings.setSidebarUsesSavedOrder(true) }
    }

    private func groupMenu(for id: String) -> NSMenu? {
        guard groupStore.groups.count > 1 else { return nil }
        let menu = NSMenu()
        let current = groupStore.groupIDsByWindowID[id] ?? GroupStore.ungroupedID
        for group in groupStore.groups {
            let name = group.id == GroupStore.ungroupedID
                ? L10n.text("Ungrouped", language: settings.language) : group.name
            let item = menu.addItem(withTitle: name, action: #selector(moveToGroup(_:)), keyEquivalent: "")
            item.representedObject = [id, group.id]
            item.target = self
            item.state = group.id == current ? .on : .off
        }
        return menu
    }

    @objc private func moveToGroup(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2,
              windowService.windows.contains(where: { $0.id == pair[0] }),
              (groupStore.groupIDsByWindowID[pair[0]] ?? GroupStore.ungroupedID) != pair[1],
              allowGroupEdit() else { return }
        groupStore.moveWindow(id: pair[0], to: pair[1])
    }

    // A flat list keeps recency, search ranking and desktop sections in exactly the
    // same order as Tab. Saved order can show the actual group headings.
    private var quickGroups: Bool {
        guard let session, settings.switcherGroupsEnabled, session.query.isEmpty else { return false }
        return session.groupID != nil || (settings.switcherUsesSidebarOrder && !settings.showWindowsFromAllDesktops)
    }

    private func updateSidebars() {
        let targets = session != nil ? switcherTargetDisplayIDs() : []
        let grouped = settings.sidebarGroupsEnabled
        let regular = groupStore.sidebarWindows(recent: windowService.windows, grouped: grouped,
                                               savedOrder: settings.sidebarUsesSavedOrder)
        let pins = groupStore.pinnedWindowIDs
        let quick = session.map {
            SwitchingRows(session: $0, groups: groupStore.groups, grouped: quickGroups,
                          showDesktops: settings.showWindowsFromAllDesktops, language: settings.language)
        }
        for (id, panel) in sidebars {
            let editing = sidebarKeyboard.panel === panel
            let switching = targets.contains(id)
            let rows = switching ? quick : nil
            let headers = switching ? quickGroups : (editing || grouped)
            let groups = rows?.groups ?? (headers ? groupStore.groups : groupStore.groups.filter { $0.id == GroupStore.ungroupedID })
            let windows = rows?.windows ?? (editing && !grouped
                ? groupStore.sidebarWindows(recent: windowService.windows, grouped: true, savedOrder: settings.sidebarUsesSavedOrder)
                : regular)
            if panel.isSwitching && !switching { panel.setSwitching(false) }
            if editing || switching {
                panel.setKeyboardPresentation(centered: settings.centerKeyboardSidebar,
                    scale: CGFloat(settings.keyboardScale), query: rows?.query ?? "", matches: rows?.count ?? 0,
                    searchActive: switching && searchDismissObserver != nil,
                    showCommandsHint: switching && searchDismissObserver == nil)
            }
            panel.allowsSwitchingDrag = rows?.mayReorder ?? true
            panel.update(
                groups: groups,
                windowsByGroup: windows,
                alwaysVisible: settings.sidebarMode == .always,
                fullscreen: windowService.fullscreenScreenIDs.contains(id),
                enabled: settings.sidebarMode != .hidden,
                showUngrouped: switching || editing || !headers || settings.showUngrouped,
                showCreateGroup: !switching && (editing || (grouped && settings.showCreateGroup)),
                verticalAlignment: settings.sidebarVerticalAlignment,
                sidebarWidth: CGFloat(settings.sidebarWidth),
                switcherWidthPercent: (switching || editing) ? CGFloat(settings.switcherWidthPercent) : nil,
                position: settings.sidebarPosition,
                itemDisplayMode: switching || editing ? .iconAndTitle : settings.sidebarItemDisplayMode,
                language: settings.language, previewMode: (switching || editing) ? settings.switcherPreviewMode : settings.sidebarPreviewMode,
                showsAppNames: (switching || editing) ? settings.switcherShowsAppNames : settings.sidebarShowsAppNames,
                showsHeaders: headers,
                pins: (switching ? settings.switcherShowsPins : (editing || settings.sidebarShowsPins)) ? pins : []
            )
            panel.updateBadges(windowService.appBadges)
            panel.updateFocusedWindow(windowService.focusedWindowID)
            if switching {
                panel.setSwitching(true)
                panel.setKeyboardSelection(session?.selectedWindowID.map(SidebarTarget.window))
            }
        }
        sidebarKeyboard.refresh()
    }

    private func applyShortcutSettings() {
        shortcuts.bottomBar = settings.sidebarPosition == .bottom
        shortcuts.configure(allWindows: settings.allWindowsShortcut, currentApp: settings.currentAppShortcut,
                            groupMode: settings.groupModeShortcut, switcherGroupsEnabled: settings.switcherGroupsEnabled,
                            shrink: settings.shrinkActiveWindowShortcut)
    }

    private var switcherOrder: [String]? {
        settings.switcherUsesSidebarOrder ? groupStore.orderedWindowIDs : nil
    }

    private var groupAssignments: [String: String]? {
        settings.switcherGroupsEnabled ? groupStore.groupIDsByWindowID : nil
    }

    private var availableSwitcherGroupIDs: [String] {
        groupStore.groups.map(\.id).filter { session?.groupCounts[$0] != nil }
    }

    private func toggleSwitcherGroups() {
        guard let session else { return }
        if session.groupID != nil {
            changeSwitcherGroup(to: nil)
        } else if let groupID = session.selectedWindowID.flatMap({ session.groupIDs[$0] })
                    ?? windowService.focusedWindowID.flatMap({ session.groupIDs[$0] })
                    ?? availableSwitcherGroupIDs.first {
            changeSwitcherGroup(to: groupID)
        }
    }

    private func changeSwitcherGroup(to groupID: String?) {
        guard settings.switcherGroupsEnabled, session?.changeGroup(to: groupID) == true else { return }
        updateSidebars()
    }

    private var activeGroupShortcut: KeyboardShortcut? {
        guard let key = settings.groupModeShortcut else { return nil }
        return searchDismissObserver != nil && key.typesInSearch ? nil : key
    }

    private func handle(_ action: SwitcherAction) {
        // A deferred key event can arrive after a mouse click finished switching.
        // In that case the click's in-flight activation must be left alone.
        switch action {
        case .shrinkActiveWindow, .begin, .beginSearch, .dismissSidebar: break
        default: guard session != nil else { return }
        }
        if case .shrinkActiveWindow = action {
            guard canShrinkWindow else { return }
        } else {
            windowService.cancelActivation()
        }
        switch action {
        case .shrinkActiveWindow(let owner):
            windowService.shrinkActiveWindow(owner: owner)
        case .keepOpen:
            focusCommands()
        case .startFiltering:
            trackSearchFocus()
            updateSidebars()
        case .command(let key):
            performSwitchCommand(key)
        case .dismissSidebar:
            dismissSidebar()
        case .beginSearch:
            beginSwitcher(currentAppOnly: false, reverse: false, searchSession: true)
        case let .begin(currentAppOnly, reverse):
            beginSwitcher(currentAppOnly: currentAppOnly, reverse: reverse, searchSession: false)
        case let .step(amount):
            session?.step(amount)
            updateSelection()
        case let .groupArrow(direction, shifted):
            if let switchingGroupID = session?.groupID {
                if shifted {
                    if activeGroupShortcut == nil { changeSwitcherGroup(to: nil) }
                } else {
                    let groups = availableSwitcherGroupIDs
                    guard !groups.isEmpty else { return }
                    let index = groups.firstIndex(of: switchingGroupID).map {
                        ($0 + direction + groups.count) % groups.count
                    } ?? (direction < 0 ? groups.count - 1 : 0)
                    changeSwitcherGroup(to: groups[index])
                }
            } else if !shifted, activeGroupShortcut == nil {
                toggleSwitcherGroups()
            }
        case .toggleGroups:
            toggleSwitcherGroups()
        case let .search(query):
            let previous = session?.query
            session?.search(query)
            if session?.query != previous { updateSidebars() }
        case .commit:
            finishSwitcher(activating: session?.selectedWindowID)
        case .cancel:
            finishSwitcher(activating: nil)
        }
    }

    private func performSwitchCommand(_ key: SidebarKey) {
        // Resolve the ID here on the main queue, after any pending Tab steps.
        // Never fall back to the frontmost window or to the first sidebar row.
        guard let current = session, let id = current.selectedWindowID,
              windowService.windows.contains(where: { $0.id == id }) else {
            finishSwitcher(activating: nil)
            return
        }
        switch key {
        case let .window(action):
            sidebarKeyboard.performWindowAction(action, id: id)
        case .pin:
            togglePin(id, switching: true)
            refreshVisibleSwitcher()
        case let .jump(end):
            if let row = end ? current.results.last : current.results.first {
                selectSwitcherWindow(id: row.window.id)
            }
        case let .move(delta, across):
            guard current.query.isEmpty, current.processID == nil,
                  current.results.allSatisfy({ $0.window.isOnCurrentSpace }), allowGroupEdit() else {
                NSSound.beep()
                return
            }
            let rows = groupStore.sidebarWindows(recent: windowService.windows, grouped: true,
                                                 savedOrder: settings.switcherUsesSidebarOrder)
                .mapValues { $0.map(\.id) }
            guard groupStore.moveSidebarTarget(.window(id), direction: delta, acrossGroups: across, visible: rows)
                else { NSSound.beep(); return }
            if !settings.switcherUsesSidebarOrder { useSavedOrder(switching: true) }
            refreshVisibleSwitcher()
        case .close:
            finishSwitcher(activating: nil)
            windowService.close(id)
        case .newWindow:
            finishSwitcher(activating: nil)
            sidebarKeyboard.newWindow(for: id)
        case .newGroup, .rename, .help:
            focusCommands(performing: key)
        default:
            // Selection, search and dismissal are handled by ShortcutController.
            assertionFailure("Unexpected switch command")
            finishSwitcher(activating: nil)
        }
    }

    private func focusCommands(performing key: SidebarKey? = nil) {
        guard NSApp.modalWindow == nil else { finishSwitcher(activating: nil); return }
        if sidebarKeyboard.panel != nil { dismissSidebar(); return }
        let selected = session?.selectedWindowID
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let underPointer = screen.flatMap { sidebars[Self.displayID(for: $0)] }
        guard let panel = (underPointer?.isSwitching == true ? underPointer : nil)
                ?? sidebars.values.first(where: { $0.isSwitching }) ?? underPointer else {
            finishSwitcher(activating: nil)
            return
        }
        if session != nil {
            guard let selected, let window = windowService.windows.first(where: { $0.id == selected }) else {
                finishSwitcher(activating: nil)
                return
            }
            guard window.isOnCurrentSpace else {
                finishSwitcher(activating: key == nil ? selected : nil)
                if key != nil { NSSound.beep() }
                return
            }
            finishSwitcher(activating: nil, restoring: false)
        }
        sidebarKeyboard.begin(in: panel, selection: selected)
        guard let key, let selected, sidebarKeyboard.selected == .window(selected) else { return }
        if key == .rename {
            guard let group = groupStore.groupIDsByWindowID[selected], group != GroupStore.ungroupedID else {
                NSSound.beep()
                return
            }
            sidebarKeyboard.refresh(preferred: .group(group))
        }
        sidebarKeyboard.perform(key)
    }

    private func beginSwitcher(currentAppOnly: Bool, reverse: Bool, searchSession: Bool) {
        stopDismissal()
        let selected = sidebarKeyboard.selected
        dismissSidebar()
        let pid = currentAppOnly ? NSWorkspace.shared.frontmostApplication?.processIdentifier : nil
        guard !currentAppOnly || pid != nil else { finishSwitcher(activating: nil); return }
        session = SwitcherSession(windows: windowService.windows, processID: pid,
                                  allSpaces: settings.showWindowsFromAllDesktops,
                                  assignments: groupAssignments, startsInGroupMode: settings.startsInGroupMode,
                                  focusedID: windowService.focusedWindowID, reverse: reverse, savedOrder: switcherOrder)
        guard session != nil else { finishSwitcher(activating: nil); return }
        switcherAnchorDisplayID = nil
        startOutsideClickDismissal()
        if searchSession {
            if case let .window(id) = selected { _ = session?.select(id: id) }
            trackSearchFocus()
        }
        updateSidebars()
        for panel in sidebars.values where panel.isSwitching {
            panel.orderFrontRegardless()
            panel.displayIfNeeded()
        }
    }

    private func startOutsideClickDismissal() {
        let sessionID = UUID()
        presentationID = sessionID
        let mask: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        // Cancel before modifier release can commit a stale selection. Let the original
        // click reach its destination, including other windows belonging to this app.
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissPresentation(sessionID) }
        }) { dismissMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { [weak self] event in
            if (event.window as? SidebarPanel)?.isSwitching != true {
                MainActor.assumeIsolated { self?.dismissPresentation(sessionID) }
            }
            return event
        }) { dismissMonitors.append(monitor) }
    }

    private func trackSearchFocus() {
        guard let sessionID = presentationID, searchDismissObserver == nil else { return }
        searchDismissObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.dismissPresentation(sessionID) }
        }
    }

    private func dismissPresentation(_ sessionID: UUID) {
        guard presentationID == sessionID, !editingSwitch else { return }
        finishSwitcher(activating: nil)
    }

    private func stopDismissal() {
        dismissMonitors.forEach(NSEvent.removeMonitor)
        dismissMonitors = []
        if let searchDismissObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(searchDismissObserver)
        }
        searchDismissObserver = nil
        presentationID = nil
    }

    private func refreshVisibleSwitcher() {
        guard session != nil, !editingSwitch else { return }
        guard session?.refresh(windows: windowService.windows, allSpaces: settings.showWindowsFromAllDesktops,
                               assignments: groupAssignments, savedOrder: switcherOrder) == true else {
            finishSwitcher(activating: nil)
            return
        }
        updateSidebars()
    }

    private func dismissSidebar() {
        sidebarKeyboard.end()
        sidebars.values.filter { $0.isShortcutExpanded && !$0.isSwitching }.forEach { $0.setShortcutExpanded(false) }
    }

    private func selectSwitcherWindow(id: String) {
        guard session?.select(id: id) == true else { return }
        updateSelection()
    }

    private func updateSelection() {
        guard let session, !editingSwitch else { return }
        for panel in sidebars.values where panel.isSwitching {
            panel.setKeyboardSelection(session.selectedWindowID.map(SidebarTarget.window))
        }
    }

    private func switcherTargetDisplayIDs() -> Set<CGDirectDisplayID> {
        let displays = NSScreen.screens.map(Self.displayID)
        let mode = settings.switcherDisplayMode
        if mode.usesAnchorDisplay {
            if switcherAnchorDisplayID.map(displays.contains) != true {
                switcherAnchorDisplayID = currentFocusedDisplayID() ?? displays.first
            }
        } else {
            switcherAnchorDisplayID = nil
        }
        return Set(mode.targetDisplays(from: displays, anchor: switcherAnchorDisplayID))
    }

    private func currentFocusedDisplayID() -> CGDirectDisplayID? {
        let displays = NSScreen.screens.map(Self.displayID).map { (id: $0, bounds: CGDisplayBounds($0)) }
        return SwitcherDisplayMode.focusedDisplay(windowFrame: windowService.frontmostWindowFrame(), in: displays)
    }

    private func finishSwitcher(activating id: String?, restoring: Bool = true) {
        stopDismissal()
        session = nil
        shortcuts.resetState()
        switcherAnchorDisplayID = nil
        if restoring { updateSidebars() }
        if let id { windowService.activate(id) }
    }

    private func configureMenuBar() {
        if settings.hideMenuBarIcon {
            if let statusItem {
                NSStatusBar.system.removeStatusItem(statusItem)
                self.statusItem = nil
            }
            return
        }

        let item = statusItem ?? NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let groupWarning = groupStore.persistenceErrorDetail
        let image = groupWarning == nil
            ? SwitchrailIcon.menuBar
            : NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: groupWarning)
        image?.size = NSSize(width: 18, height: 18)
        image?.isTemplate = true
        item.button?.image = image
        item.button?.toolTip = groupWarning ?? "Switchrail"
        item.button?.setAccessibilityLabel(groupWarning.map { "Switchrail — " + $0 } ?? "Switchrail")
        let menu = NSMenu()
        func addAction(_ title: String, _ action: Selector) {
            menu.addItem(withTitle: L10n.text(title, language: settings.language),
                         action: action, keyEquivalent: "").target = self
        }
        addAction("Show Switch Rail", #selector(showWindowSwitcher))
        addAction("Focus Switch Bar", #selector(focusSidebar))
        menu.addItem(.separator())
        addAction("Restart Shortcuts", #selector(restartShortcuts))
        menu.addItem(withTitle: L10n.text("Settings…", language: settings.language), action: #selector(showSettings), keyEquivalent: ",").target = self
        addAction("Check for Updates…", #selector(checkForUpdates))
        menu.addItem(withTitle: L10n.text("View Fork Builds…", language: settings.language),
                     action: #selector(showBuilds), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.text(AccessibilitySettings.paneTitle, language: settings.language) + "…",
                     action: #selector(requestAccessibility), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: L10n.text("Quit OpenContexts", language: settings.language), action: #selector(quit), keyEquivalent: "q").target = self
        item.menu = menu
        statusItem = item
    }

    @objc private func showWindowSwitcher() {
        // Let the status menu finish tracking before installing dismissal monitors.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if self.session != nil { self.finishSwitcher(activating: nil) }
            if !self.shortcuts.beginManualSearch() { self.showSettings() }
        }
    }

    @objc private func focusSidebar() {
        DispatchQueue.main.async { [weak self] in self?.focusCommands() }
    }

    @objc private func restartShortcuts() {
        if !shortcuts.restart() { showSettings() }
    }

    @objc private func checkForUpdates() {
        showSettings()
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .switchrailShowUpdates, object: nil)
            SwitchrailUpdater.shared.checkNow()
        }
    }

    // The upstream Sparkle feed would replace this fork and its saved-order controls.
    @objc private func showBuilds() {
        if let url = URL(string: "https://github.com/dpinney/Switchrail/actions/workflows/mac-checks.yml") {
            NSWorkspace.shared.open(url)
        }
    }

    @objc private func showSettings() {
        dismissSidebar()
        if settingsWindow == nil {
            let controller = NSHostingController(rootView: SettingsView(
                settings: settings,
                windowService: windowService,
                groupStore: groupStore,
                shortcuts: shortcuts,
                launchAtLogin: launchAtLogin
            ))
            let window = NSWindow(contentViewController: controller)
            window.title = L10n.text("OpenContexts Settings", language: settings.language)
            window.styleMask = [.titled, .closable]
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            settingsWindow = window
        } else {
            launchAtLogin.refresh()
        }
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.makeKeyAndOrderFront(nil)
        if let settingsWindow {
            windowService.registerLocalWindow(settingsWindow, id: Self.settingsWindowID)
        }
    }

    @objc private func requestAccessibility() {
        AccessibilitySettings.open(language: settings.language)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        shortcuts.cancelRecording()
        windowService.unregisterLocalWindow(id: Self.settingsWindowID)
    }

    func windowDidResignKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        shortcuts.cancelRecording()
    }

    func windowDidBecomeKey(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === settingsWindow else { return }
        windowService.registerLocalWindow(window, id: Self.settingsWindowID)
    }

    private static func displayID(for screen: NSScreen) -> CGDirectDisplayID {
        (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value ?? 0
    }
}

@MainActor
extension AppController {
    /// Exercise the full presentation path with two in-process windows and a private
    /// preference domain. No system-wide tap, Accessibility grant or real app input.
    static func shortcutPresentationFailure() -> String? {
        let suite = "Switchrail.Presentation." + UUID().uuidString
        guard let defaults = UserDefaults(suiteName: suite) else { return "test preferences unavailable" }
        defer { defaults.removePersistentDomain(forName: suite) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        let app = AppController(settings: AppSettings(defaults: defaults), groupStore: GroupStore(fileURL: file))
        app.settings.setSidebarMode(.hidden)
        let fixtures = (1...2).map { index in
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 180, height: 120),
                             styleMask: .titled, backing: .buffered, defer: false)
            w.title = "Test window " + String(index)
            app.windowService.registerLocalWindow(w, id: "local:test-" + String(index))
            return w
        }
        defer {
            app.dismissSidebar()
            app.finishSwitcher(activating: nil)
            app.sidebars.values.forEach { $0.close() }
            withExtendedLifetime(fixtures) {}
        }
        defer { try? FileManager.default.removeItem(at: file) }
        app.groupStore.updateLiveWindows(app.windowService.windows)
        app.configureShortcuts()
        app.rebuildPanels()
        guard !app.sidebars.isEmpty else { return "missing display panels" }
        for percent in [20.0, 65.0] {
            app.settings.setSwitcherWidthPercent(percent)
            guard app.shortcuts.smokePress(48, flags: .maskCommand),
                  app.sidebars.values.allSatisfy({ $0.smokeSwitcherWidthIs(CGFloat(percent)) }),
                  app.shortcuts.smokePress(53) else { return "Command-Tab width mismatch at \(percent)%" }
        }
        app.settings.setSwitcherWidthPercent(AppSettings.defaultSwitcherWidthPercent)
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.results.count == 2, let first = app.session?.selectedWindowID,
              app.sidebars.values.allSatisfy({ $0.isVisible && $0.isSwitching }) else { return "Command-Tab did not present two windows" }
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.selectedWindowID != first, app.shortcuts.smokePress(53),
              app.session == nil, app.sidebars.values.allSatisfy({ !$0.isVisible }) else {
            return "Command-Tab did not cycle and dismiss"
        }
        guard !app.shortcuts.smokePress(11, flags: [.maskCommand, .maskControl]),
              !app.shortcuts.smokePress(11, flags: [.maskCommand, .maskControl, .maskAlternate]),
              app.shortcuts.smokePress(48, flags: .maskCommand),
              app.shortcuts.smokePress(48, flags: .maskCommand),
              let selected = app.session?.selectedWindowID, let position = fixtures.indices.first(where: {
                  selected == "local:test-" + String($0 + 1)
              }) else { return "retired focus binding or Command-Tab setup failed" }
        let original = fixtures.map(\.frame)
        guard app.shortcuts.smokePress(8, flags: .maskCommand, characters: "c"),
              fixtures[position].frame != original[position], fixtures[1 - position].frame == original[1 - position],
              app.shortcuts.smokePress(35, flags: .maskCommand, characters: "p"),
              app.groupStore.pinnedWindowIDs == [selected], app.settings.switcherUsesSidebarOrder,
              app.session?.selectedWindowID == selected else { return "held commands missed selected window" }
        app.shortcuts.smokeRelease()
        guard app.session == nil, app.sidebars.values.allSatisfy({ !$0.isVisible }),
              app.shortcuts.smokePress(48, flags: .maskCommand),
              app.shortcuts.smokePress(1, flags: .maskCommand, characters: "s") else {
            return "command release or search transition failed"
        }
        app.shortcuts.smokeRelease()
        guard app.shortcuts.smokePress(35, characters: "p"), app.session?.query == "p",
              app.groupStore.pinnedWindowIDs == [selected], app.shortcuts.smokePress(53),
              app.shortcuts.smokePress(48, flags: .maskCommand),
              app.shortcuts.smokePress(36, flags: .maskCommand),
              let sidebar = app.sidebarKeyboard.panel, sidebar.isVisible, sidebar.isKeyWindow,
              sidebar.keyboardRows.contains(.window("local:test-1")) else {
            return "search intercepted a command or Return failed to keep the sidebar open"
        }
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.sidebarKeyboard.panel == nil, sidebar.isVisible, sidebar.isSwitching,
              app.sidebars.values.allSatisfy({ $0.isVisible && $0.isSwitching }) else {
            return "Command-Tab did not take over from the sidebar"
        }
        guard let id = app.session?.selectedWindowID,
              app.shortcuts.smokePress(36, flags: .maskCommand), app.session == nil,
              app.sidebarKeyboard.panel === sidebar, !sidebar.isSwitching, sidebar.isKeyWindow,
              app.sidebarKeyboard.selected == .window(id) else { return "selection lost entering command mode" }
        app.dismissSidebar()
        app.settings.setSwitcherUsesSidebarOrder(false)
        guard !sidebar.isVisible, app.shortcuts.smokePress(48, flags: .maskCommand) else {
            return "could not restore and reveal the same sidebar"
        }
        app.handle(.search("Test window 2"))
        guard sidebar.keyboardRows == [.window("local:test-2")] else { return "filtered sidebar mismatch" }
        app.handle(.search("missing"))
        guard sidebar.isVisible, sidebar.keyboardRows.isEmpty, app.session?.selectedWindowID == nil else {
            return "empty query results left an actionable window"
        }
        app.handle(.search(""))
        guard sidebar.keyboardRows.count == 2, app.shortcuts.smokePress(53), !sidebar.isVisible else {
            return "clearing search failed to restore all rows"
        }
        return nil
    }
}

// Only built on the disposable GitHub-hosted Mac verification branch.
extension AppController {
    static func verifyShrinkShortcut() async -> String? {
        let suite = "Switchrail.shrink-verify." + UUID().uuidString
        guard let d = UserDefaults(suiteName: suite), let screen = NSScreen.main else { return "Missing local defaults/display" }
        let groupFile = FileManager.default.temporaryDirectory.appendingPathComponent(suite + ".json")
        defer {
            d.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: groupFile)
        }
        d.set(47, forKey: "switcherWidthPercent")
        d.set(205, forKey: "sidebarWidth")
        d.set("snapshot", forKey: "sidebarPreviewMode")
        d.set("live", forKey: "switcherPreviewMode")
        d.set(true, forKey: "sidebarGroupsEnabled")
        d.set(true, forKey: "searchShortcutEnabled")
        NSLog("Focus test step 0")
        let app = AppController(settings: AppSettings(defaults: d), groupStore: GroupStore(fileURL: groupFile))
        NSLog("Focus test step 1")
        app.configureShortcuts()
        let frames = [CGRect(x: 44, y: 72, width: 600, height: 400),
                      CGRect(x: 98, y: 88, width: 520, height: 380)]
        NSLog("Focus test step 2")
        let windows = frames.enumerated().map { i, frame -> NSWindow in
            let w = NSWindow(contentRect: .zero, styleMask: [.titled,.closable,.resizable], backing: .buffered, defer: false)
            w.title = "Shrink Verify \(i)"
            w.isReleasedWhenClosed = false
            w.setFrame(frame.offsetBy(dx: screen.visibleFrame.minX, dy: screen.visibleFrame.minY), display: true)
            w.minSize = CGSize(width: 470, height: 260)
            w.orderFront(nil)
            app.windowService.registerLocalWindow(w, id: "local:shrink-\(i)")
            return w
        }
        defer { NSLog("Closing windows"); windows.forEach { $0.close() }; NSLog("Closed windows") }
        NSLog("Focus test step 3")
        NSApp.activate(ignoringOtherApps: true)
        let shortcut = KeyboardShortcut.shrinkActiveWindow
        func press(_ key: KeyboardShortcut = .shrinkActiveWindow) -> Bool {
            app.shortcuts.smokePress(key.keyCode, flags: key.modifiers)
        }
        func focus(_ w: NSWindow) async -> Bool {
            w.makeKeyAndOrderFront(nil)
            for _ in 0..<40 {
                try? await Task.sleep(nanoseconds: 100_000_000)
                if NSApp.keyWindow === w, NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                    return true
                }
            }
            return false
        }
        NSLog("Focus test step 4")
        guard await focus(windows[0]) else { return "Could not focus first fixture" }
        NSLog("Focus test step 5")
        let first = windows[0].frame
        let second = windows[1].frame
        let expected = [CGSize(width: 540, height: 360), CGSize(width: 486, height: 324),
                        CGSize(width: 470, height: 292), CGSize(width: 470, height: 263),
                        CGSize(width: 470, height: 260), CGSize(width: 470, height: 260)]
        for (i, size) in expected.enumerated() {
            NSLog("Focus test step 6")
            guard press() else { return "Shortcut was not handled at press \(i)" }
            NSLog("Focus test step 7")
            let frame = windows[0].frame
            print("Press \(i+1) -> \(frame), original \(first)")
            guard frame.size == size, abs(frame.midX - first.midX) <= 1, abs(frame.midY - first.midY) <= 1,
                windows[1].frame == second, NSApp.keyWindow === windows[0], app.session == nil else {
                return "Size or focus mismatch on press \(i + 1)"
            }
        }
        let now = windows[0].frame
        NSLog("Focus test step 8")
        guard await focus(windows[1]) else { return "Could not focus second fixture" }
        NSLog("Focus test step 9")
        let alternate = KeyboardShortcut(keyCode: 16, modifiers: [.maskControl, .maskAlternate], keyLabel: "Y")
        guard app.settings.setShortcut(alternate, target: .shrinkActiveWindow) else { return "Recording failed" }
        NSLog("Focus test step 10")
        app.applyShortcutSettings()
        guard !press(shortcut), press(alternate), windows[0].frame == now, windows[1].frame.width == 470,
            windows[1].frame.height == 342, NSApp.keyWindow === windows[1] else { return "Retarget/custom mismatch" }
        NSLog("Focus test step 11")
        let saved = AppSettings(defaults: d)
        guard saved.shrinkActiveWindowShortcut == alternate, saved.switcherWidthPercent == 47, saved.sidebarWidth == 205,
              saved.sidebarPreviewMode == .snapshot, saved.switcherPreviewMode == .live,
              saved.sidebarGroupsEnabled else { return "Other settings changed" }
        app.settings.clearShrinkShortcut()
        NSLog("Focus test step 10")
        app.applyShortcutSettings()
        guard !press(alternate), !press(shortcut) else { return "Disabled shortcut still active" }
        print("PASS: two live AppKit windows, 6 presses, minimum size, focus change, custom binding, disabled binding, saved settings")
        NSLog("Focus test step 12")
        return await verifyExternalShrink(app)
    }

    static func verifyExternalShrink(_ app: AppController) async -> String? {
        guard AXIsProcessTrusted() else {
            NSLog("Host lacks Accessibility. No access changes were requested.")
            return nil
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let helper = Process()
        guard let path = ProcessInfo.processInfo.environment["SHRINK_FIXTURE"] else { return "Missing fixture binary" }
        helper.executableURL = URL(fileURLWithPath: path)
        helper.arguments = [folder.path]
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            try helper.run()
        } catch { return "Launch failed: \(error)" }
        defer { if helper.isRunning { helper.terminate() } }
        func sample(expect: Int, width: Double, height: Double) async -> [Double]? {
            var last = ""
            for _ in 0..<60 {
                try? await Task.sleep(nanoseconds: 60_000_000)
                guard let raw = try? String(contentsOf: folder.appendingPathComponent("frames"), encoding: .utf8) else { continue }
                last = raw
                let r = raw.split(separator: ",").compactMap { Double($0) }
                if r.count == 9 && r[0] == Double(expect) && r[3 + expect*4] == width && r[4 + expect*4] == height {
                    NSLog("Fixture frames %@", raw)
                    return r
                }
            }
            NSLog("Last sampled frames %@", last)
            return nil
        }
        app.settings.resetShortcuts()
        app.applyShortcutSettings()
        guard app.windowService.verifyGrant(), let original = await sample(expect: 0, width: 600, height: 400)
        else { return "Waiting for an active fixture" }
        func press() -> Bool {
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == helper.processIdentifier else { return false }
            let k = KeyboardShortcut.shrinkActiveWindow
            return app.shortcuts.smokePress(k.keyCode, flags: k.modifiers)
        }
        for (w,h) in [(540.0,360.0),(486.0,324.0),(470.0,292.0),(470.0,263.0),(470.0,260.0),(470.0,260.0)] {
            guard press() else { return "Missed external shortcut" }
            await app.windowService.waitForShrinkWrites()
            guard let s = await sample(expect: 0, width: w, height: h),
                  abs(s[1] - original[1]) <= 1.5, abs(s[2] - original[2]) <= 1.5,
                  s[5...] == original[5...] else { return "External AX mismatch at \(w) by \(h)" }
        }
        try? await Task.sleep(nanoseconds: 250_000_000)
        try? Data().write(to: folder.appendingPathComponent("next"))
        guard await sample(expect: 1,width: 600,height:400) != nil,
              press(), press() else { return "Missed quick external shortcuts" }
        await app.windowService.waitForShrinkWrites()
        guard let last = await sample(expect: 1, width: 486, height: 324),
              abs(last[5] - original[5]) <= 1.5, abs(last[6] - original[6]) <= 1.5,
              last[3] == 470 && last[4] == 260 else { return "New focused AX window/rapid presses failed" }
        try? Data().write(to: folder.appendingPathComponent("fixed"))
        try? await Task.sleep(nanoseconds: 350_000_000)
        guard press() else { return "No fixture window for fixed-size test" }
        try? await Task.sleep(nanoseconds: 600_000_000)
        guard let fixed = await sample(expect: 1, width: 486, height: 324), fixed == last else {
            return "Resized a fixed-size window"
        }
        NSLog("PASS: external fixed-size window ignored")
        NSLog("PASS: genuine external AX writes to a second process, app minimum, two key windows and rapid presses")
        return nil
    }
}
