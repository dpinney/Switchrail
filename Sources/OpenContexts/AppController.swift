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

        windowService.$windowlessApps.dropFirst().sink { [weak self] _ in
            guard self?.settings.showWindowlessApps == true else { return }
            self?.schedulePanelRefresh()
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
            let previousSidebarShortcut = self?.settings.sidebarShortcut
            DispatchQueue.main.async {
                self?.updateSidebars()
                self?.configureMenuBar()
                if let self {
                    if previousSwitcherDisplayMode != self.settings.switcherDisplayMode {
                        self.switcherAnchorDisplayID = nil
                    }
                    self.applyShortcutSettings()
                    self.windowService.setIncludeAllSpaces(self.settings.showWindowsFromAllDesktops)
                    if previousSidebarShortcut != nil && self.settings.sidebarShortcut == nil { self.dismissSidebar() }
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
                onReopen: { [weak self] in self?.windowService.reopen($0) },
                canCloseWindow: { [weak self] id, completion in
                    self?.windowService.canClose(id, completion: completion)
                },
                onCloseWindow: { [weak self] in self?.windowService.close($0) },
                windowPinPosition: { [weak self] in self?.groupStore.pinPosition(id: $0) },
                onTogglePin: { [weak self] id in
                    guard let self, self.allowGroupEdit() else { return }
                    if !self.groupStore.isPinned(id: id) {
                        self.useSavedOrder(switching: self.sidebars[idForScreen]?.isSwitching == true)
                    }
                    self.groupStore.togglePin(id: id)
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
                    scale: CGFloat(settings.keyboardScale), query: rows?.query ?? "", matches: rows?.count ?? 0)
            }
            panel.allowsSwitchingDrag = rows?.mayReorder ?? true
            panel.update(
                groups: groups,
                windowsByGroup: windows,
                windowlessApps: !switching && settings.showWindowlessApps ? windowService.windowlessApps : [],
                alwaysVisible: settings.sidebarMode == .always,
                fullscreen: windowService.fullscreenScreenIDs.contains(id),
                enabled: settings.sidebarMode != .hidden,
                showUngrouped: switching || editing || !headers || settings.showUngrouped,
                showCreateGroup: !switching && (editing || (grouped && settings.showCreateGroup)),
                verticalAlignment: settings.sidebarVerticalAlignment,
                sidebarWidth: CGFloat(settings.sidebarWidth),
                position: settings.sidebarPosition,
                itemDisplayMode: switching || editing ? .iconAndTitle : settings.sidebarItemDisplayMode,
                language: settings.language, previewMode: switching ? settings.switcherPreviewMode : settings.sidebarPreviewMode,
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
                            sidebar: settings.sidebarShortcut, search: settings.activeSearchShortcut,
                            groupMode: settings.groupModeShortcut, switcherGroupsEnabled: settings.switcherGroupsEnabled)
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
        case .begin, .beginSearch, .toggleSidebar, .dismissSidebar: break
        default: guard session != nil else { return }
        }
        windowService.cancelActivation()
        switch action {
        case .toggleSidebar:
            guard NSApp.modalWindow == nil else { return }
            if sidebarKeyboard.panel != nil { dismissSidebar(); return }
            let selected = session?.selectedWindowID
            let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
            let underPointer = screen.flatMap { sidebars[Self.displayID(for: $0)] }
            let panel = (underPointer?.isSwitching == true ? underPointer : nil)
                ?? sidebars.values.first(where: { $0.isSwitching }) ?? underPointer
            if session != nil {
                // A window on a different desktop cannot be edited in this desktop's layout.
                if let selected, !windowService.windows.contains(where: { $0.id == selected && $0.isOnCurrentSpace }) {
                    finishSwitcher(activating: selected)
                    return
                }
                finishSwitcher(activating: nil, restoring: false)
            }
            if let panel { sidebarKeyboard.begin(in: panel, selection: selected) }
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
        addAction("Show Window Switcher", #selector(showWindowSwitcher))
        addAction("Focus Sidebar", #selector(focusSidebar))
        menu.addItem(.separator())
        addAction("Restart Shortcuts", #selector(restartShortcuts))
        menu.addItem(withTitle: L10n.text("Settings…", language: settings.language), action: #selector(showSettings), keyEquivalent: ",").target = self
        addAction("Check for Updates…", #selector(checkForUpdates))
        menu.addItem(withTitle: L10n.text("View Fork Builds…", language: settings.language),
                     action: #selector(showBuilds), keyEquivalent: "").target = self
        menu.addItem(withTitle: L10n.text("Accessibility Settings…", language: settings.language), action: #selector(requestAccessibility), keyEquivalent: "")
            .target = self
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
        DispatchQueue.main.async { [weak self] in self?.handle(.toggleSidebar) }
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
            let w = NSWindow(contentRect: .zero, styleMask: .titled, backing: .buffered, defer: false)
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
        app.groupStore.updateLiveWindows(app.windowService.windows)
        app.configureShortcuts()
        app.rebuildPanels()
        guard !app.sidebars.isEmpty, app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.results.count == 2, let first = app.session?.selectedWindowID,
              app.sidebars.values.allSatisfy({ $0.isVisible && $0.isSwitching }) else { return "Command-Tab did not present two windows" }
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.selectedWindowID != first, app.shortcuts.smokePress(53),
              app.session == nil, app.sidebars.values.allSatisfy({ !$0.isVisible }) else {
            return "Command-Tab did not cycle and dismiss"
        }
        guard app.sidebars.values.allSatisfy({ !$0.isVisible }),
              app.shortcuts.smokePress(11, flags: [.maskCommand, .maskControl]),
              let sidebar = app.sidebarKeyboard.panel, sidebar.isVisible, sidebar.isKeyWindow,
              sidebar.keyboardRows.contains(.window("local:test-1")) else {
            return "Control-Command-B did not focus the hidden sidebar"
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
