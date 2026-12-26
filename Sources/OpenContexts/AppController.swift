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

    private lazy var switcherEditor = SwitcherEditor(store: groupStore, settings: settings, onBegin: { [weak self] id in
        guard let self, self.session != nil else { return }
        _ = self.session?.select(id: id)
        self.shortcuts.keepOpenForEditing()
        self.trackSearchFocus()
    }, onEnd: { [weak self] in
        self?.refreshVisibleSwitcher(resetHover: true)
    }, switchingWithControl: { [weak self] in self?.shortcuts.switchingWithControl == true },
       allowEdit: { [weak self] in self?.allowGroupEdit() == true })

    private var sidebars: [CGDirectDisplayID: SidebarPanel] = [:]
    private var switchers: [CGDirectDisplayID: SwitcherPanel] = [:]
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
        switchers.values.forEach { $0.close() }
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
        shortcuts.editingState = { [weak self] in
            guard let editor = self?.switcherEditor, editor.sourceID != nil else { return .idle }
            return editor.isShowingMenu ? .menu : .drag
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
            self.updateSidebars()
            if refreshSwitcher { self.refreshVisibleSwitcher() }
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
        if switcherEditor.sourceID != nil { finishSwitcher(activating: nil) }
        sidebars.values.forEach { $0.close() }
        switchers.values.forEach { $0.close() }
        sidebars = [:]
        switchers = [:]

        for screen in NSScreen.screens {
            let id = Self.displayID(for: screen)
            sidebars[id] = SidebarPanel(
                screen: screen,
                onActivate: { [weak self] in self?.windowService.activate($0) },
                onReopen: { [weak self] in self?.windowService.reopen($0) },
                canCloseWindow: { [weak self] id, completion in
                    self?.windowService.canClose(id, completion: completion)
                },
                onCloseWindow: { [weak self] in self?.windowService.close($0) },
                windowPinPosition: { [weak self] in self?.groupStore.pinPosition(id: $0) },
                onTogglePin: { [weak self] id in
                    guard let self, self.allowGroupEdit() else { return }
                    if !self.groupStore.isPinned(id: id) { self.settings.setSidebarUsesSavedOrder(true) }
                    self.groupStore.togglePin(id: id)
                },
                onMoveWindow: { [weak self] id, groupID, beforeID, order in
                    guard let self, self.allowGroupEdit() else { return }
                    self.settings.setSidebarUsesSavedOrder(true)
                    if self.settings.sidebarGroupsEnabled {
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
            switchers[id] = SwitcherPanel(
                screen: screen, editor: switcherEditor,
                onActivate: { [weak self] id in self?.finishSwitcher(activating: id) },
                onSelect: { [weak self] id in self?.selectSwitcherWindow(id: id) },
                onSelectGroup: { [weak self] id in self?.changeSwitcherGroup(to: id) },
                onToggleGroups: { [weak self] in self?.toggleSwitcherGroups() }
            )
        }
        updateSidebars()
        updateSwitchers(resetHover: true)
    }

    private func updateSidebars() {
        // Keyboard mode exposes group destinations on its display only. Restore the
        // exact visibility preferences on exit, including a normally hidden sidebar.
        let regular = groupStore.sidebarWindows(recent: windowService.windows, grouped: settings.sidebarGroupsEnabled,
                                                savedOrder: settings.sidebarUsesSavedOrder)
        let pins = settings.sidebarShowsPins || sidebarKeyboard.panel != nil ? groupStore.pinnedWindowIDs : []
        for (id, panel) in sidebars {
            let editing = sidebarKeyboard.panel === panel
            let grouped = editing || settings.sidebarGroupsEnabled
            let groups = grouped ? groupStore.groups : groupStore.groups.filter { $0.id == GroupStore.ungroupedID }
            let windowsByGroup = editing && !settings.sidebarGroupsEnabled
                ? groupStore.sidebarWindows(recent: windowService.windows, grouped: true,
                                            savedOrder: settings.sidebarUsesSavedOrder)
                : regular
            panel.update(
                groups: groups,
                windowsByGroup: windowsByGroup,
                windowlessApps: settings.showWindowlessApps ? windowService.windowlessApps : [],
                alwaysVisible: settings.sidebarMode == .always,
                fullscreen: windowService.fullscreenScreenIDs.contains(id),
                enabled: settings.sidebarMode != .hidden,
                showUngrouped: editing || !grouped || settings.showUngrouped,
                showCreateGroup: editing || (grouped && settings.showCreateGroup),
                verticalAlignment: settings.sidebarVerticalAlignment,
                sidebarWidth: CGFloat(settings.sidebarWidth),
                position: settings.sidebarPosition,
                itemDisplayMode: settings.sidebarItemDisplayMode,
                language: settings.language, previewMode: settings.sidebarPreviewMode,
                showsHeaders: grouped, pins: (editing || settings.sidebarShowsPins) ? pins : []
            )
            panel.updateBadges(windowService.appBadges)
            panel.updateFocusedWindow(windowService.focusedWindowID)
        }
        sidebarKeyboard.refresh()
    }

    private func applyShortcutSettings() {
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
        updateSwitchers(resetHover: true)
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
            if session != nil { finishSwitcher(activating: nil) }
            if sidebarKeyboard.panel != nil { dismissSidebar(); return }
            guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) })
                    ?? NSScreen.main,
                  let panel = sidebars[Self.displayID(for: screen)] else { return }
            sidebarKeyboard.begin(in: panel)
        case .dismissSidebar:
            dismissSidebar()
        case .beginSearch:
            beginSwitcher(currentAppOnly: false, reverse: false, searchSession: true)
        case let .begin(currentAppOnly, reverse):
            beginSwitcher(currentAppOnly: currentAppOnly, reverse: reverse, searchSession: false)
        case let .step(amount):
            session?.step(amount)
            updateSelection(resetHover: true)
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
            if session?.query != previous { updateSwitchers(resetHover: true) }
        case .commit:
            finishSwitcher(activating: session?.selectedWindowID)
        case .cancel:
            finishSwitcher(activating: nil)
        }
    }

    private func beginSwitcher(currentAppOnly: Bool, reverse: Bool, searchSession: Bool) {
        stopDismissal()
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
        if searchSession { trackSearchFocus() }
        updateSwitchers(resetHover: true, bringForward: true)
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
            if !(event.window is SwitcherPanel) {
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
        guard presentationID == sessionID, switcherEditor.sourceID == nil else { return }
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

    private func refreshVisibleSwitcher(resetHover: Bool = false) {
        guard session != nil, switcherEditor.sourceID == nil else { return }
        guard session?.refresh(windows: windowService.windows, allSpaces: settings.showWindowsFromAllDesktops,
                               assignments: groupAssignments, savedOrder: switcherOrder) == true else {
            finishSwitcher(activating: nil)
            return
        }
        updateSwitchers(resetHover: resetHover)
    }

    private func dismissSidebar() {
        sidebarKeyboard.end()
        sidebars.values.filter { $0.isShortcutExpanded }.forEach { $0.setShortcutExpanded(false) }
    }

    private func selectSwitcherWindow(id: String) {
        guard session?.select(id: id) == true else { return }
        updateSelection(resetHover: false)
    }

    private func updateSelection(resetHover: Bool) {
        guard let session, switcherEditor.sourceID == nil else { return }
        for panel in switchers.values where panel.isVisible {
            panel.updateSelection(index: session.selectedIndex, resetHover: resetHover)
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

    private func updateSwitchers(resetHover: Bool = false, bringForward: Bool = false) {
        guard let session, switcherEditor.sourceID == nil else { return }
        let scope = switcherGroupScope(session)
        let targets = switcherTargetDisplayIDs()
        for (id, panel) in switchers {
            guard targets.contains(id) else { panel.hideSwitcher(); continue }
            let isPresented = panel.isVisible
            panel.update(results: session.results, selectedIndex: session.selectedIndex, resetHover: resetHover || !isPresented,
                         groupBySpace: settings.showWindowsFromAllDesktops,
                         query: session.query, totalWindowCount: session.windowCount, language: settings.language,
                         searchFocused: searchDismissObserver != nil, scope: scope, previewMode: settings.switcherPreviewMode)
            if bringForward || !isPresented { panel.present() }
        }
    }

    private func switcherGroupScope(_ session: SwitcherSession) -> SwitcherPanel.GroupScope? {
        guard settings.switcherGroupsEnabled else { return nil }
        let groups = groupStore.groups.filter {
            $0.id != GroupStore.ungroupedID || session.groupCounts[$0.id, default: 0] > 0
        }
        let names = Dictionary(uniqueKeysWithValues: groups.filter { $0.id != GroupStore.ungroupedID }
            .map { ($0.id, $0.name) })
        return SwitcherPanel.GroupScope(
            selectedID: session.groupID,
            tabs: groups.map { SwitcherPanel.GroupTab(group: $0, count: session.groupCounts[$0.id, default: 0]) },
            windowGroupNames: session.groupIDs.compactMapValues { names[$0] },
            shortcut: activeGroupShortcut?.display
        )
    }

    private func finishSwitcher(activating id: String?) {
        stopDismissal()
        session = nil
        switcherEditor.finish()
        shortcuts.resetState()
        switchers.values.forEach { $0.hideSwitcher() }
        switcherAnchorDisplayID = nil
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

    // The upstream Sparkle feed would replace this fork and its saved-order controls.
    @objc private func showBuilds() {
        if let url = URL(string: "https://github.com/dpinney/open-contexts/actions/workflows/mac-checks.yml") {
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
            app.switchers.values.forEach { $0.close() }
            withExtendedLifetime(fixtures) {}
        }
        app.groupStore.updateLiveWindows(app.windowService.windows)
        app.configureShortcuts()
        app.rebuildPanels()
        guard !app.switchers.isEmpty, app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.results.count == 2, let first = app.session?.selectedWindowID,
              app.switchers.values.allSatisfy({ $0.isVisible }) else { return "Command-Tab did not present two windows" }
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.session?.selectedWindowID != first, app.shortcuts.smokePress(53),
              app.session == nil, app.switchers.values.allSatisfy({ !$0.isVisible }) else {
            return "Command-Tab did not cycle and dismiss"
        }
        guard app.sidebars.values.allSatisfy({ !$0.isVisible }),
              app.shortcuts.smokePress(11, flags: [.maskCommand, .maskControl]),
              let sidebar = app.sidebarKeyboard.panel, sidebar.isVisible, sidebar.isKeyWindow,
              sidebar.keyboardRows.contains(.window("local:test-1")) else {
            return "Control-Command-B did not focus the hidden sidebar"
        }
        guard app.shortcuts.smokePress(48, flags: .maskCommand),
              app.sidebarKeyboard.panel == nil, !sidebar.isVisible,
              app.switchers.values.allSatisfy({ $0.isVisible }) else {
            return "Command-Tab did not take over from the sidebar"
        }
        return nil
    }
}
