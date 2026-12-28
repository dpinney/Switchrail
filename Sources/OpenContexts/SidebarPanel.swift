import AppKit
import OpenContextsCore
import QuartzCore

@MainActor
final class SidebarPanel: NSPanel, NSMenuDelegate {
    typealias WindowMove = (_ id: String, _ groupID: String, _ beforeWindowID: String?,
                            _ visibleOrderByGroup: [String: [String]]) -> Void
    typealias CloseProbe = (String, @escaping (Bool) -> Void) -> Void
    typealias GroupMove = (_ id: String, _ beforeGroupID: String?) -> Void

    private var sidebarWidth = CGFloat(AppSettings.defaultSidebarWidth)
    private var switcherWidthPercent: CGFloat?
    private let edgeWidth: CGFloat = 8
    private let rootView = NSView()
    private let canvas = NSView()
    // Auto Layout anchors on a scaled NSView use its physical frame, not its
    // logical bounds. A plain child keeps all four anchors in document points.
    private let layoutHost = NSView()
    private let effect = NSView()
    private let scroll = SidebarScrollView()
    private lazy var scrollTop = scroll.topAnchor.constraint(equalTo: effect.topAnchor)
    private lazy var bottomBarHeight = effect.heightAnchor.constraint(equalToConstant: 44)
    private let searchIcon = NSImageView()
    private let searchQuery = NSTextField(labelWithString: "")
    private let searchCount = NSTextField(labelWithString: "")
    private let commandsHint = NSTextField(labelWithString: "")
    private let emptyLabel = NSTextField(labelWithString: "")
    private let materialContent = NSView()
    private lazy var material = panelSurface(content: materialContent, fallback: .sidebar, radius: SidebarPaint.panelRadius)
    private var materialConstraints: [NSLayoutConstraint] = []
    private weak var createButton: CallbackButton?
    private let stack = SidebarStackView()
    private let onReopen: (RunningApp) -> Void
    private let onActivate: (String) -> Void
    private let canCloseWindow: CloseProbe
    private let onCloseWindow: (String) -> Void
    private let windowPinPosition: (String) -> Int?
    private let onTogglePin: (String) -> Void
    private let onMoveWindow: WindowMove
    private let onMoveGroup: GroupMove
    private let onCreateGroup: (String) -> Void
    private let onRenameGroup: (String, String) -> Void
    private let onDeleteGroup: (String) -> Void
    private let displayScreen: NSScreen
    private var alwaysVisible = false
    private var fullscreen = false
    private var enabled = true
    private var showUngrouped = true
    private var showCreateGroup = true
    private var hasVisibleContent = true
    private var verticalAlignment: SidebarVerticalAlignment = .center
    private var position: SidebarPosition = .right
    private var itemDisplayMode: SidebarItemDisplayMode = .iconAndTitle
    private var language: AppLanguage = .system
    private var hoverState = SidebarHoverState()
    private var hoverTimer: Timer?
    private var contextMenuOpen = false
    private var dragging = false
    private var sourceDragging = false
    private var destinationDragging = false
    private var originalRowOrder: [SidebarItemView]?
    private var renderedGroups: [WindowGroup] = []
    private var renderedApps: [RunningApp] = []
    private var renderedWindows: [String: [WindowInfo]] = [:]
    private var renderedPosition: SidebarPosition = .right
    private var renderedItemDisplayMode: SidebarItemDisplayMode = .iconAndTitle
    private var previewMode: WindowPreviewMode = .off
    private var showsAppNames = false
    private var stacksAppNames: Bool {
        showsAppNames && (position == .bottom || previewMode != .off || (switcherWidthPercent == nil && sidebarWidth < 160))
    }
    private var showsHeaders = true
    private var pins: Set<String> = []
    private var renderedLanguage: AppLanguage = .system
    private var naturalContentHeight: CGFloat = 52
    private var naturalContentWidth: CGFloat = 52
    private var pendingUpdate: PendingSidebarUpdate?
    private var iconRetryTasks: [String: Task<Void, Never>] = [:]
    private var iconRetrySchedules: [String: IconRetrySchedule] = [:]
    private var iconCache: [String: NSImage] = [:]
    private var renderedBadges: [String: String] = [:]
    private var focusedWindowID: String?
    private var positionConstraints: [NSLayoutConstraint] = []
    private var stackCrossAxisConstraint: NSLayoutConstraint?
    private var bottomItemWidthConstraints: [NSLayoutConstraint] = []
    private var previewDrop: SidebarDrop?
    var onKeyboardEvent: ((NSEvent) -> Bool)?
    var onKeyboardDismiss: (() -> Void)?
    var onBeginEditing: (() -> Void)?
    var onSwitchingHover: ((String) -> Void)?
    var windowGroupMenu: ((String) -> NSMenu?)?
    var allowsSwitchingDrag = true
    private(set) var isSwitching = false
    var isEditingMenu: Bool { contextMenuOpen }
    var isEditingDrag: Bool { dragging }
    private var lastSwitchingPointer: NSPoint?
    private var keyboardActive = false
    private var presenting: Bool { isSwitching || keyboardActive }
    private struct KeyboardPresentation: Equatable {
        var centered = false
        var scale: CGFloat = 1
        var query = ""
        var matches = 0
        var searchActive = false
        var showCommandsHint = false
    }
    private var keyboardPresentation = KeyboardPresentation()
    private var keyboardZoom: CGFloat { presenting ? keyboardPresentation.scale : 1 }
    private var centered: Bool { presenting && keyboardPresentation.centered }
    private var searching: Bool { presenting && (keyboardPresentation.searchActive || !keyboardPresentation.query.isEmpty) }
    private var headerHeight: CGFloat { searching ? 32 : (commandsHint.isHidden ? 0 : 24) }
    private var showingEmptyState: Bool {
        presenting && (searching ? keyboardPresentation.matches == 0 : !hasVisibleContent)
    }
    private var searchWidth: CGFloat { searching || showingEmptyState ? 208 : 0 }
    private var keyboardSelection: SidebarTarget?
    private weak var keyboardView: NSView?
    private var keyboardClickPending = false
    private var keyboardMonitors: [Any] = []

    private struct PendingSidebarUpdate {
        let groups: [WindowGroup]
        let windowlessApps: [RunningApp]
        let windowsByGroup: [String: [WindowInfo]]
        let alwaysVisible: Bool
        let fullscreen: Bool
        let enabled: Bool
        let showUngrouped: Bool
        let showCreateGroup: Bool
        let verticalAlignment: SidebarVerticalAlignment
        let sidebarWidth: CGFloat
        let switcherWidthPercent: CGFloat?
        let position: SidebarPosition
        let itemDisplayMode: SidebarItemDisplayMode
        let language: AppLanguage
        let previewMode: WindowPreviewMode
        let showsAppNames: Bool
        let showsHeaders: Bool
        let pins: Set<String>
    }

    private enum SidebarDrop: Equatable {
        case window(id: String, groupID: String, beforeWindowID: String?)
        case group(id: String, beforeGroupID: String?)
    }

    init(screen: NSScreen, onActivate: @escaping (String) -> Void,
         onReopen: @escaping (RunningApp) -> Void,
         canCloseWindow: @escaping CloseProbe, onCloseWindow: @escaping (String) -> Void,
         windowPinPosition: @escaping (String) -> Int?,
         onTogglePin: @escaping (String) -> Void,
         onMoveWindow: @escaping WindowMove, onMoveGroup: @escaping GroupMove,
         onCreateGroup: @escaping (String) -> Void,
         onRenameGroup: @escaping (String, String) -> Void,
         onDeleteGroup: @escaping (String) -> Void) {
        self.displayScreen = screen
        self.onReopen = onReopen
        self.onActivate = onActivate
        self.canCloseWindow = canCloseWindow
        self.onCloseWindow = onCloseWindow
        self.windowPinPosition = windowPinPosition
        self.onTogglePin = onTogglePin
        self.onMoveWindow = onMoveWindow
        self.onMoveGroup = onMoveGroup
        self.onCreateGroup = onCreateGroup
        self.onRenameGroup = onRenameGroup
        self.onDeleteGroup = onDeleteGroup
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)

        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        hidesOnDeactivate = false

        effect.wantsLayer = true
        effect.layer?.cornerRadius = SidebarPaint.panelRadius
        effect.layer?.cornerCurve = .continuous
        effect.layer?.masksToBounds = true
        effect.translatesAutoresizingMaskIntoConstraints = false
        material.translatesAutoresizingMaskIntoConstraints = false

        scroll.drawsBackground = false
        scroll.scrollerStyle = .overlay
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false

        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 0
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.onDraggingUpdated = { [weak self] in self?.updateDragPreview($0) ?? [] }
        stack.onPerformDrag = { [weak self] in self?.performDrop($0) ?? false }
        stack.onDraggingChanged = { [weak self] active, restore in
            self?.destinationDraggingChanged(active, restorePreview: restore)
        }
        scroll.documentView = stack

        rootView.addSubview(canvas)
        canvas.addSubview(layoutHost)
        layoutHost.addSubview(effect)
        effect.addSubview(material)
        materialContent.addSubview(scroll)
        searchIcon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)
        searchIcon.contentTintColor = .secondaryLabelColor
        searchQuery.font = .systemFont(ofSize: 13, weight: .medium)
        searchQuery.lineBreakMode = .byTruncatingHead
        searchQuery.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        searchCount.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        searchCount.textColor = .secondaryLabelColor
        searchCount.alignment = .right
        commandsHint.font = .systemFont(ofSize: 11, weight: .medium)
        commandsHint.textColor = .secondaryLabelColor
        commandsHint.alignment = .center
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.alignment = .center
        emptyLabel.lineBreakMode = .byTruncatingTail
        for view in [searchIcon, searchQuery, searchCount, commandsHint, emptyLabel] as [NSView] {
            view.isHidden = true
            view.translatesAutoresizingMaskIntoConstraints = false
            materialContent.addSubview(view)
        }
        contentView = rootView
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(accessibilityDisplayChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
        let countTrailing = searchCount.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -10)
        countTrailing.priority = .defaultHigh
        NSLayoutConstraint.activate([
            scroll.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            scrollTop,
            scroll.bottomAnchor.constraint(equalTo: effect.bottomAnchor),
            searchIcon.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 10),
            searchIcon.centerYAnchor.constraint(equalTo: effect.topAnchor, constant: 16),
            searchIcon.widthAnchor.constraint(equalToConstant: 14),
            searchIcon.heightAnchor.constraint(equalToConstant: 14),
            searchQuery.leadingAnchor.constraint(equalTo: searchIcon.trailingAnchor, constant: 6),
            searchQuery.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            searchCount.leadingAnchor.constraint(equalTo: searchQuery.trailingAnchor, constant: 6),
            countTrailing,
            searchCount.centerYAnchor.constraint(equalTo: searchIcon.centerYAnchor),
            commandsHint.centerXAnchor.constraint(equalTo: effect.centerXAnchor),
            commandsHint.centerYAnchor.constraint(equalTo: effect.topAnchor, constant: 12),
            emptyLabel.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            emptyLabel.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            emptyLabel.widthAnchor.constraint(equalTo: scroll.widthAnchor, multiplier: 0.92)
        ])
        configurePosition()
        layoutPanel()
        layoutDocumentView()
        startHoverPolling()
    }

    @objc private func accessibilityDisplayChanged(_ notification: Notification) {
        sidebarRows.forEach { $0.updateAppearance() }
    }

    override var canBecomeKey: Bool { keyboardActive }
    override var canBecomeMain: Bool { false }

    private var keyboardItems: [(target: SidebarTarget, view: NSView)] {
        stack.arrangedSubviews.compactMap { view -> (target: SidebarTarget, view: NSView)? in
            if view === createButton { return (.create, view) }
            guard let row = view as? SidebarItemView else { return nil }
            switch row.style {
            case let .window(id, _): return (.window(id), row)
            case let .group(id):
                if row.showsOnlyCreateButton { return (.create, row) }
                return (.group(id), row)
            case let .app(pid): return (.app(pid), row)
            case .appHeader: return nil
            }
        }
    }

    var keyboardRows: [SidebarTarget] { keyboardItems.map(\.target) }

    /// Values may arrive before the shortcut opens. Never move the ordinary
    /// sidebar until one of the two keyboard sessions is actually on screen.
    func setKeyboardPresentation(centered: Bool, scale: CGFloat, query: String, matches: Int,
                                 searchActive: Bool = false, showCommandsHint: Bool = false) {
        let next = KeyboardPresentation(centered: centered, scale: min(1.5, max(1, scale)),
                                        query: query, matches: matches, searchActive: searchActive,
                                        showCommandsHint: showCommandsHint)
        guard next != keyboardPresentation else { return }
        let previous = keyboardPresentation
        let wasSearching = searching
        let wasEmpty = showingEmptyState
        keyboardPresentation = next
        guard presenting else { return }
        if previous.centered != centered || previous.scale != next.scale
            || wasSearching != searching || wasEmpty != showingEmptyState
            || previous.showCommandsHint != showCommandsHint {
            configurePresentation()
            layoutPanel()
            layoutDocumentView()
        } else {
            updateSearchLabels()
        }
    }

    private func updateSearchLabels() {
        searchIcon.isHidden = !searching
        searchQuery.isHidden = !searching
        searchCount.isHidden = !searching
        let prompt = L10n.text("Search windows", language: language)
        let query = keyboardPresentation.query
        searchQuery.stringValue = searching ? (query.isEmpty ? prompt : query) : ""
        searchQuery.textColor = query.isEmpty ? .secondaryLabelColor : .labelColor
        searchCount.stringValue = searching ? String(keyboardPresentation.matches) : ""
        searchQuery.setAccessibilityLabel(prompt)
        emptyLabel.stringValue = L10n.text("No matching windows", language: language)
        emptyLabel.isHidden = !showingEmptyState
        scroll.isHidden = showingEmptyState
    }

    // Measure after the bottom bar has sized its tiles. Hints never widen the
    // switcher or take space from the screen edge, even with longer translations.
    private func updateHeaderLayout() {
        commandsHint.isHidden = true
        if isSwitching, keyboardPresentation.showCommandsHint, !searching, !showingEmptyState {
            let width = position == .bottom ? (switcherWidth ?? naturalContentWidth) : columnWidth
            let available = min(width, displayArea.width / keyboardZoom) - 16
            for hint in [L10n.text("S  Search   ·   ?  Commands   ·   ↩  Keep open", language: language),
                         L10n.text("S  Search   ·   ?  Commands", language: language)] {
                commandsHint.stringValue = hint
                if commandsHint.intrinsicContentSize.width <= available {
                    commandsHint.isHidden = false
                    break
                }
            }
        }
        scrollTop.constant = headerHeight
        bottomBarHeight.constant = 44 + headerHeight
    }

    private func configurePresentation() {
        if !presenting {
            keyboardPresentation = KeyboardPresentation()
            setKeyboardSelection(nil)
        }
        updateSearchLabels()
        configurePosition()
        configureBottomItemWidths()
    }

    /// Cmd-Tab receives its input from the event tap. Only explicit sidebar
    /// navigation makes this nonactivating panel key.
    func setSwitching(_ active: Bool) {
        guard active != isSwitching else { return }
        let refreshSnapshots = active && isVisible && previewMode == .snapshot
        isSwitching = active
        lastSwitchingPointer = active ? NSEvent.mouseLocation : nil
        configurePresentation()
        setShortcutExpanded(presenting)
        layoutDocumentView()
        // An always-visible sidebar can enter a new switch without ordering front.
        if refreshSnapshots { WindowPreviewView.beginReveal(in: self) }
    }

    /// Keep pointer-only use nonactivating. The panel receives keys only during
    /// explicit navigation, without activating Switchrail over the user's app.
    func beginKeyboardFocus() -> Bool {
        guard !dragging, !contextMenuOpen,
              !keyboardRows.isEmpty || !keyboardPresentation.query.isEmpty else { return false }
        if keyboardActive { return isKeyWindow }
        keyboardActive = true
        configurePresentation()
        setShortcutExpanded(true)
        layoutDocumentView()
        makeKeyAndOrderFront(nil)
        guard isVisible, isKeyWindow, makeFirstResponder(nil) else {
            endKeyboardFocus()
            return false
        }
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: clicks, handler: { [weak self] _ in
            MainActor.assumeIsolated { self?.dismissKeyboardFocus() }
        }) { keyboardMonitors.append(monitor) }
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: clicks, handler: { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return }
                if event.window === self {
                    // Keep rows in place until mouseUp, including clicks tracked by AppKit.
                    self.keyboardClickPending = true
                } else {
                    self.dismissKeyboardFocus()
                }
            }
            return event
        }) { keyboardMonitors.append(monitor) }
        return true
    }

    func endKeyboardFocus() {
        guard keyboardActive else { return }
        keyboardActive = false
        keyboardClickPending = false
        keyboardMonitors.forEach(NSEvent.removeMonitor)
        keyboardMonitors = []
        configurePresentation()
        // Ordering out lets AppKit hand keyboard focus back to the previous app.
        // setShortcutExpanded restores an always-visible panel in the same turn.
        if isKeyWindow { orderOut(nil) }
        setShortcutExpanded(presenting)
        layoutDocumentView()
    }

    private func dismissKeyboardFocus() {
        guard keyboardActive else { return }
        endKeyboardFocus()
        onKeyboardDismiss?()
    }

    override func resignKey() {
        super.resignKey()
        if !keyboardClickPending { dismissKeyboardFocus() }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard keyboardActive, event.type == .keyDown else { return super.performKeyEquivalent(with: event) }
        _ = onKeyboardEvent?(event)
        return true
    }

    override func sendEvent(_ event: NSEvent) {
        // Handle Tab and arrows before AppKit tries to move focus between controls.
        // Never forward an unrecognized command to the previous application.
        if keyboardActive, event.type == .keyDown {
            _ = onKeyboardEvent?(event)
            return
        }
        super.sendEvent(event)
    }

    func setKeyboardSelection(_ target: SidebarTarget?) {
        let changed = target != keyboardSelection
        keyboardSelection = target
        let next = target.flatMap { target in keyboardItems.first(where: { $0.target == target })?.view }
        if keyboardView !== next {
            setKeyboardHighlight(false, on: keyboardView)
            keyboardView = next
            setKeyboardHighlight(true, on: next)
        }
        guard let view = next else { return }
        view.scrollToVisible(view.bounds)
        scroll.reflectScrolledClipView(scroll.contentView)
        if changed, keyboardActive, isKeyWindow {
            NSAccessibility.post(element: view, notification: .focusedUIElementChanged)
        }
    }

    private func setKeyboardHighlight(_ active: Bool, on view: NSView?) {
        if let row = view as? SidebarItemView {
            row.setKeyboardTarget(active)
        } else if let button = view as? CallbackButton {
            // The stand-alone create button remains a native button with a full-size target.
            button.wantsLayer = true
            button.layer?.cornerCurve = .continuous
            button.layer?.cornerRadius = SidebarPaint.selectionRadius(height: button.bounds.height)
            button.layer?.borderWidth = active ? 2 : 0
            button.layer?.borderColor = appAccentColor.cgColor
        }
    }

    var isShortcutExpanded: Bool { hoverState.isShortcutExpanded }
    var canDismissShortcut: Bool { isShortcutExpanded && !isSwitching && !contextMenuOpen && !dragging }

    func setShortcutExpanded(_ expanded: Bool) {
        if !expanded && isSwitching { return }
        if !expanded && keyboardActive { dismissKeyboardFocus(); return }
        hoverState.setShortcutExpanded(expanded)
        layoutPanel()
        if isShortcutExpanded {
            startHoverPolling()
        } else if !enabled {
            hoverTimer?.invalidate()
            hoverTimer = nil
        }
    }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }

    override func close() {
        setSwitching(false)
        dismissKeyboardFocus()
        hoverTimer?.invalidate()
        hoverTimer = nil
        cancelIconRetries()
        WindowPreviewView.endReveal(in: self)
        super.close()
    }

    func update(groups: [WindowGroup], windowsByGroup: [String: [WindowInfo]],
                windowlessApps: [RunningApp] = [],
                alwaysVisible: Bool, fullscreen: Bool, enabled: Bool = true,
                showUngrouped: Bool = true, showCreateGroup: Bool = true,
                verticalAlignment: SidebarVerticalAlignment = .center,
                sidebarWidth: CGFloat = CGFloat(AppSettings.defaultSidebarWidth),
                switcherWidthPercent: CGFloat? = nil,
                position: SidebarPosition = .right,
                itemDisplayMode: SidebarItemDisplayMode = .iconAndTitle,
                language: AppLanguage = .system, previewMode: WindowPreviewMode = .off,
                showsAppNames: Bool = false, showsHeaders: Bool = true, pins: Set<String> = []) {
        let presentationChanged = self.alwaysVisible != alwaysVisible || self.fullscreen != fullscreen
            || self.enabled != enabled || self.verticalAlignment != verticalAlignment
            || self.sidebarWidth != sidebarWidth || self.switcherWidthPercent != switcherWidthPercent
        if self.enabled != enabled {
            hoverState = SidebarHoverState()
            if presenting { hoverState.setShortcutExpanded(true) }
            if enabled || presenting {
                startHoverPolling()
            } else {
                hoverTimer?.invalidate()
                hoverTimer = nil
            }
        }
        self.enabled = enabled
        self.alwaysVisible = alwaysVisible
        self.fullscreen = fullscreen
        guard !dragging else {
            pendingUpdate = PendingSidebarUpdate(groups: groups, windowlessApps: windowlessApps,
                                                 windowsByGroup: windowsByGroup,
                                                 alwaysVisible: alwaysVisible, fullscreen: fullscreen,
                                                 enabled: enabled, showUngrouped: showUngrouped,
                                                 showCreateGroup: showCreateGroup,
                                                 verticalAlignment: verticalAlignment,
                                                 sidebarWidth: sidebarWidth, switcherWidthPercent: switcherWidthPercent,
                                                 position: position, itemDisplayMode: itemDisplayMode,
                                                 language: language, previewMode: previewMode,
                                                 showsAppNames: showsAppNames, showsHeaders: showsHeaders, pins: pins)
            layoutPanel()
            return
        }
        let wasStacked = stacksAppNames
        let namesChanged = self.showsAppNames != showsAppNames
        self.showsAppNames = showsAppNames
        self.position = position
        let widthChanged = self.sidebarWidth != sidebarWidth || self.switcherWidthPercent != switcherWidthPercent
        let compactPreviewsChanged = (self.switcherWidthPercent == nil) != (switcherWidthPercent == nil)
        self.sidebarWidth = sidebarWidth
        self.switcherWidthPercent = switcherWidthPercent
        self.verticalAlignment = verticalAlignment
        let groupVisibilityChanged = self.showUngrouped != showUngrouped
            || self.showCreateGroup != showCreateGroup || self.showsHeaders != showsHeaders || self.pins != pins
        self.showsHeaders = showsHeaders
        self.pins = pins
        self.showUngrouped = showUngrouped
        self.showCreateGroup = showCreateGroup
        self.itemDisplayMode = itemDisplayMode
        self.language = language
        let positionChanged = renderedPosition != position
        let displayModeChanged = renderedItemDisplayMode != itemDisplayMode || self.previewMode != previewMode
            || (previewMode != .off && compactPreviewsChanged)
        if self.previewMode != previewMode { WindowPreviewView.endReveal(in: self) }
        self.previewMode = previewMode
        let languageChanged = renderedLanguage != language
        if positionChanged || displayModeChanged || widthChanged {
            renderedPosition = position
            configurePosition()
        }
        if displayModeChanged { renderedItemDisplayMode = itemDisplayMode }
        if languageChanged { renderedLanguage = language }
        guard groups != renderedGroups || windowsByGroup != renderedWindows || windowlessApps != renderedApps
                || positionChanged || displayModeChanged || languageChanged || groupVisibilityChanged
                || namesChanged || wasStacked != stacksAppNames else {
            if presentationChanged {
                if position == .bottom { configureBottomItemWidths() }
                layoutPanel()
                layoutDocumentView()
            }
            return
        }
        renderedApps = windowlessApps
        renderedGroups = groups
        renderedWindows = windowsByGroup
        let activeIconKeys = Set(windowsByGroup.values.flatMap { $0 }.map(applicationIconKey))
        for key in iconRetryTasks.keys.filter({ !activeIconKeys.contains($0) }) {
            iconRetryTasks.removeValue(forKey: key)?.cancel()
        }
        iconRetrySchedules = iconRetrySchedules.filter { activeIconKeys.contains($0.key) }
        iconCache = iconCache.filter { activeIconKeys.contains($0.key) }
        NSLayoutConstraint.deactivate(bottomItemWidthConstraints)
        bottomItemWidthConstraints = []
        createButton = nil
        stack.arrangedSubviews.forEach {
            stack.removeArrangedSubview($0)
            $0.removeFromSuperview()
        }

        let visibleGroups = groups.filter {
            $0.id != GroupStore.ungroupedID
                || (showUngrouped && !windowsByGroup[$0.id, default: []].isEmpty)
        }
        let hadVisibleContent = hasVisibleContent
        hasVisibleContent = !visibleGroups.isEmpty || !windowlessApps.isEmpty || showCreateGroup
        if presenting && (hadVisibleContent != hasVisibleContent || languageChanged) {
            updateSearchLabels()
            configurePosition()
        }
        let standaloneCreate = showCreateGroup && !visibleGroups.contains { $0.id == GroupStore.ungroupedID }
        if standaloneCreate {
            let button = makeCreateButton(compact: position == .bottom || itemDisplayMode == .icon)
            stack.addArrangedSubview(button)
            constrainSidebarItem(button)
        }
        for group in visibleGroups {
            if showsHeaders {
                let header = SidebarItemView(
                    title: group.id == GroupStore.ungroupedID
                        ? L10n.text("Ungrouped", language: language) : group.name,
                    bottom: position == .bottom,
                    style: .group(id: group.id),
                    onClick: nil,
                    onDraggingChanged: { [weak self] in self?.sourceDraggingChanged($0) }
                )
                if group.id == GroupStore.ungroupedID, showCreateGroup {
                    header.installCreateButton(makeCreateButton(compact: true), on: position,
                                               iconOnly: itemDisplayMode == .icon)
                } else if group.id != GroupStore.ungroupedID {
                    let menu = NSMenu()
                    let rename = NSMenuItem(title: L10n.text("Rename", language: language), action: #selector(renameGroup(_:)), keyEquivalent: "")
                    rename.target = self
                    rename.representedObject = group.id
                    let delete = NSMenuItem(title: L10n.text("Delete Group", language: language), action: #selector(deleteGroup(_:)), keyEquivalent: "")
                    delete.target = self
                    delete.representedObject = group.id
                    menu.items = [rename, delete]
                    menu.delegate = self
                    header.menu = menu
                }
                stack.addArrangedSubview(header)
                constrainSidebarItem(header)
            }

            for window in windowsByGroup[group.id, default: []] {
                let iconKey = applicationIconKey(for: window)
                let icon = iconCache[iconKey]
                    ?? (iconRetrySchedules[iconKey] == nil ? resolvedApplicationIcon(for: window) : nil)
                if let icon { iconCache[iconKey] = icon }
                let titles = window.listTitles
                let row = SidebarItemView(
                    title: titles.window,
                    icon: icon ?? fallbackApplicationIcon(for: window),
                    iconKey: iconKey,
                    badgeKey: window.appID,
                    badge: renderedBadges[window.appID],
                    showsTitle: itemDisplayMode == .iconAndTitle,
                    bottom: position == .bottom, appName: titles.app,
                    showsAppName: showsAppNames, stacksAppName: stacksAppNames,
                    previewWindow: window, previewMode: previewMode, compactPreview: switcherWidthPercent != nil,
                    pinned: pins.contains(window.id),
                    style: .window(id: window.id, groupID: group.id),
                    onClick: { [weak self] in self?.onActivate(window.id) },
                    onDraggingChanged: { [weak self] in self?.sourceDraggingChanged($0) }
                )
                row.setSelected(window.id == focusedWindowID)
                let menu = NSMenu(title: window.id)
                menu.autoenablesItems = false
                menu.delegate = self
                row.setContextMenu(menu)
                stack.addArrangedSubview(row)
                constrainSidebarItem(row)
                if icon == nil, iconRetrySchedules[iconKey] == nil {
                    iconRetrySchedules[iconKey] = IconRetrySchedule()
                    retryApplicationIcon(for: window, iconKey: iconKey)
                }
            }
        }
        if !windowlessApps.isEmpty {
            let header = SidebarItemView(title: L10n.text("Apps Without Windows", language: language),
                                         bottom: position == .bottom, style: .appHeader, onClick: nil)
            stack.addArrangedSubview(header)
            constrainSidebarItem(header)
            for app in windowlessApps {
                let icon = NSRunningApplication(processIdentifier: app.processID)?.icon
                    ?? NSImage(systemSymbolName: "app", accessibilityDescription: app.name)
                let row = SidebarItemView(title: app.name, icon: icon, badgeKey: app.appID,
                                          badge: renderedBadges[app.appID], showsTitle: itemDisplayMode == .iconAndTitle,
                                          bottom: position == .bottom, style: .app(app.processID), onClick: { [weak self] in self?.onReopen(app) })
                stack.addArrangedSubview(row)
                constrainSidebarItem(row)
            }
        }
        // The last row already handles drops after its midpoint. Do not reserve a dead footer.
        if position == .bottom {
            naturalContentHeight = 44
            configureBottomItemWidths()
        } else {
            naturalContentHeight = stack.arrangedSubviews.reduce(CGFloat.zero) { height, view in
                height + ((view as? SidebarItemView)?.rowHeight ?? 32)
            }
        }
        layoutPanel()
        layoutDocumentView()
    }

    private func makeCreateButton(compact: Bool) -> CallbackButton {
        let label = L10n.text("New Group", language: language)
        let height: CGFloat = position == .bottom ? 44 : 32
        let button = CallbackButton(title: compact ? "" : label, height: height) { [weak self] in
            self?.createGroup()
        }
        button.image = NSImage(systemSymbolName: "plus", accessibilityDescription: nil)
        button.imagePosition = compact ? .imageOnly : .imageLeading
        button.alignment = .center
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        button.setAccessibilityLabel(label)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        createButton = button
        return button
    }

    func menuWillOpen(_ menu: NSMenu) {
        contextMenuOpen = true
        onBeginEditing?()
        updateHover(pointer: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
    }

    func menuDidClose(_ menu: NSMenu) {
        contextMenuOpen = false
        updateHover(pointer: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        // Only window menus use their title as an ID; group menus keep their static items.
        guard !menu.title.isEmpty else { return }
        menu.removeAllItems()
        guard let target = renderedWindows.values.joined().first(where: { $0.id == menu.title }) else { return }
        let processID = target.processID
        let pin = NSMenuItem(title: L10n.text("Pin", language: language), action: #selector(togglePinMenuWindow(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = target.id
        pin.state = windowPinPosition(target.id) != nil ? .on : .off
        menu.addItem(pin)
        let close = NSMenuItem(title: L10n.text("Close Window", language: language),
                               action: #selector(closeMenuWindow(_:)), keyEquivalent: "")
        close.target = self
        close.representedObject = target.id
        close.isEnabled = false
        menu.addItem(close)
        canCloseWindow(target.id) { [weak close] enabled in
            // A rebuilt menu owns new items. Ignore late answers for discarded ones.
            guard let close, close.menu != nil else { return }
            close.isEnabled = enabled
        }
        if let groups = windowGroupMenu?(target.id) {
            let move = menu.addItem(withTitle: L10n.text("Move to Group", language: language),
                                    action: nil, keyEquivalent: "")
            move.submenu = groups
        }
        menu.addItem(.separator())
        let windows = renderedGroups.flatMap { renderedWindows[$0.id, default: []] }
            .filter { $0.processID == processID }
        for window in windows {
            let item = NSMenuItem(title: window.displayTitle, action: #selector(activateMenuWindow(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = window.id
            menu.addItem(item)
        }
        guard NSRunningApplication(processIdentifier: processID) != nil else { return }
        if !windows.isEmpty { menu.addItem(.separator()) }
        for (title, action) in [(L10n.text("Hide App", language: language), #selector(hideMenuApplication(_:))),
                                (L10n.text("Quit App", language: language), #selector(terminateMenuApplication(_:)))] {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = processID
            menu.addItem(item)
        }
    }

    @objc private func togglePinMenuWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              renderedWindows.values.joined().contains(where: { $0.id == id }) else { return }
        onTogglePin(id)
    }

    @objc private func closeMenuWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              renderedWindows.values.joined().contains(where: { $0.id == id }),
              sender.isEnabled else { return }
        onCloseWindow(id)
    }

    @objc private func activateMenuWindow(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              renderedWindows.values.joined().contains(where: { $0.id == id }) else { return }
        onActivate(id)
    }

    @objc private func hideMenuApplication(_ sender: NSMenuItem) {
        guard let processID = sender.representedObject as? Int32 else { return }
        NSRunningApplication(processIdentifier: processID)?.hide()
    }

    @objc private func terminateMenuApplication(_ sender: NSMenuItem) {
        guard let processID = sender.representedObject as? Int32 else { return }
        NSRunningApplication(processIdentifier: processID)?.terminate()
    }

    func updateBadges(_ badges: [String: String]) {
        guard badges != renderedBadges else { return }
        renderedBadges = badges
        sidebarRows.forEach { $0.setBadge($0.badgeKey.flatMap { badges[$0] }) }
    }

    func updateFocusedWindow(_ id: String?) {
        guard focusedWindowID != id else { return }
        focusedWindowID = id
        for row in sidebarRows {
            if case let .window(rowID, _) = row.style {
                row.setSelected(rowID == id)
                if position == .bottom, rowID == id, !dragging, !presenting { row.scrollToVisible(row.bounds) }
            }
        }
    }

    private func retryApplicationIcon(for window: WindowInfo, iconKey: String) {
        iconRetryTasks[iconKey] = Task { [weak self] in
            while var schedule = self?.iconRetrySchedules[iconKey],
                  let delay = schedule.nextDelay() {
                self?.iconRetrySchedules[iconKey] = schedule
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, let self else { return }
                if let icon = resolvedApplicationIcon(for: window) {
                    self.iconCache[iconKey] = icon
                    self.iconRetrySchedules[iconKey]?.stop()
                    self.sidebarRows
                        .filter { $0.iconKey == iconKey }
                        .forEach { $0.setIcon(icon) }
                    self.iconRetryTasks[iconKey] = nil
                    return
                }
            }
            self?.iconRetryTasks[iconKey] = nil
        }
    }

    private func cancelIconRetries() {
        iconRetryTasks.values.forEach { $0.cancel() }
        iconRetryTasks.removeAll()
    }

    private func restartExhaustedIconRetries() {
        for window in renderedWindows.values.flatMap({ $0 }) {
            let iconKey = applicationIconKey(for: window)
            guard iconCache[iconKey] == nil, iconRetryTasks[iconKey] == nil,
                  iconRetrySchedules[iconKey]?.isExhausted == true else { continue }
            iconRetrySchedules[iconKey] = IconRetrySchedule()
            retryApplicationIcon(for: window, iconKey: iconKey)
        }
    }

    private func layoutPanel() {
        updateHeaderLayout()
        guard enabled || isShortcutExpanded, hasVisibleContent || presenting else {
            hoverState = SidebarHoverState()
            if !enabled {
                hoverTimer?.invalidate()
                hoverTimer = nil
            }
            if isVisible {
                orderOut(nil)
                WindowPreviewView.endReveal(in: self)
            }
            return
        }
        let frames = sidebarFrames()
        let expanded = hoverState.isExpanded || dragging || contextMenuOpen || (alwaysVisible && !fullscreen)
        let target = expanded ? frames.expanded : frames.edge
        if expanded {
            if !frame.approximatelyEquals(target) { setFrame(target, display: true) }
            if !isVisible {
                restartExhaustedIconRetries()
                orderFrontRegardless()
                if previewMode != .off { WindowPreviewView.beginReveal(in: self) }
            }
        } else {
            if isVisible {
                orderOut(nil)
                WindowPreviewView.endReveal(in: self)
            }
            if !frame.approximatelyEquals(target) { setFrame(target, display: false) }
        }
        // Scale the coordinate space of the native controls, including their
        // hit tests and the scroll view, without transforming the window itself.
        let logical = NSRect(x: 0, y: 0, width: rootView.bounds.width / keyboardZoom,
                             height: rootView.bounds.height / keyboardZoom)
        if canvas.frame != rootView.bounds || canvas.bounds != logical {
            canvas.frame = rootView.bounds
            canvas.bounds = logical
            layoutHost.frame = logical
            canvas.needsLayout = true
            stack.needsLayout = true
            scroll.needsLayout = true
        }
    }

    // The Dock can leave a thin activation strip even when hidden. Include that
    // strip in the target, while leaving a visible Dock and the menu bar alone.
    static func usableArea(frame: NSRect, visible: NSRect) -> NSRect {
        let left = visible.minX - frame.minX <= 4 ? frame.minX : visible.minX
        let right = frame.maxX - visible.maxX <= 4 ? frame.maxX : visible.maxX
        let bottom = visible.minY - frame.minY <= 4 ? frame.minY : visible.minY
        return NSRect(x: left, y: bottom, width: right - left, height: visible.maxY - bottom)
    }

    private var displayArea: NSRect {
        let screen = displayScreen.frame
        if fullscreen && !presenting { return screen }
        let usable = Self.usableArea(frame: screen, visible: displayScreen.visibleFrame)
        guard presenting else { return usable }
        let safe = displayScreen.safeAreaInsets
        return usable.intersection(NSRect(x: screen.minX + safe.left, y: screen.minY + safe.bottom,
                                          width: screen.width - safe.left - safe.right,
                                          height: screen.height - safe.top - safe.bottom))
    }

    // The slider sets a fraction of each display. Zoom changes the contents,
    // keeping enough room for the search field even on a narrow screen.
    private var switcherWidth: CGFloat? {
        guard presenting, let percent = switcherWidthPercent else { return nil }
        let available = displayArea.width
        return min(available, max(224 * keyboardZoom, (available * percent / 100).rounded())) / keyboardZoom
    }

    private var columnWidth: CGFloat {
        switcherWidth ?? max(searchWidth, itemDisplayMode == .icon ? 44 : sidebarWidth)
    }

    private func sidebarFrames() -> (edge: NSRect, expanded: NSRect) {
        let area = displayArea
        let contentHeight: CGFloat = showingEmptyState ? 44 : naturalContentHeight
        let height = min(((contentHeight + headerHeight) * keyboardZoom).rounded(.up), area.height)
        let y: CGFloat = switch centered ? .center : verticalAlignment {
        case .top: area.maxY - height
        case .center: area.midY - height / 2
        case .bottom: area.minY
        }
        let logicalWidth = position == .bottom ? (switcherWidth ?? max(searchWidth, naturalContentWidth)) : columnWidth
        let width = min(area.width, logicalWidth * keyboardZoom)
        let centerX = area.midX - width / 2
        switch position {
        case .left:
            return (
                NSRect(x: area.minX, y: y, width: edgeWidth, height: height),
                NSRect(x: centered ? centerX : area.minX, y: y, width: width, height: height)
            )
        case .right:
            return (
                NSRect(x: area.maxX - edgeWidth, y: y, width: edgeWidth, height: height),
                NSRect(x: centered ? centerX : area.maxX - width, y: y, width: width, height: height)
            )
        case .bottom:
            return (
                NSRect(x: centerX, y: area.minY, width: width, height: edgeWidth),
                NSRect(x: centerX, y: centered ? y : area.minY, width: width, height: height)
            )
        }
    }

    private func startHoverPolling() {
        guard hoverTimer == nil else { return }
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.keyboardClickPending, !self.contextMenuOpen, !self.dragging,
                   NSEvent.pressedMouseButtons == 0 {
                    self.dismissKeyboardFocus()
                } else {
                    self.updateHover(pointer: NSEvent.mouseLocation,
                                     now: ProcessInfo.processInfo.systemUptime)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        hoverTimer = timer
    }

    private func updateHover(pointer: CGPoint, now: TimeInterval) {
        if isSwitching {
            defer { lastSwitchingPointer = pointer }
            guard pointer != lastSwitchingPointer, !contextMenuOpen, !dragging,
                  frame.contains(pointer), NSEvent.pressedMouseButtons == 0,
                  let parent = rootView.superview,
                  let row = rootView.hitTest(parent.convert(convertPoint(fromScreen: pointer), from: nil)) as? SidebarItemView,
                  case let .window(id, _) = row.style,
                  keyboardSelection != .window(id) else { return }
            onSwitchingHover?(id)
            return
        }
        guard !keyboardActive, enabled || isShortcutExpanded, hasVisibleContent else { return }
        let frames = sidebarFrames()
        if hoverState.update(pointer: pointer, edgeFrame: frames.edge, expandedFrame: frames.expanded,
                             dragging: dragging, menuOpen: contextMenuOpen, now: now) {
            layoutPanel()
        }
    }

    private func sourceDraggingChanged(_ active: Bool) {
        sourceDragging = active
        if !active { destinationDragging = false }
        updateDraggingState()
    }

    private func destinationDraggingChanged(_ active: Bool, restorePreview: Bool) {
        guard !active || !isSwitching || allowsSwitchingDrag else { return }
        destinationDragging = active
        if restorePreview { restorePreviewOrder() }
        updateDraggingState()
    }

    private func updateDraggingState() {
        let active = sourceDragging || destinationDragging
        guard dragging != active else { return }
        dragging = active
        if active { onBeginEditing?() }
        if active && keyboardActive { keyboardClickPending = true }
        updateHover(pointer: NSEvent.mouseLocation, now: ProcessInfo.processInfo.systemUptime)
        guard !active else {
            originalRowOrder = groupRows
            previewDrop = nil
            return
        }
        let next = pendingUpdate ?? PendingSidebarUpdate(
            groups: renderedGroups, windowlessApps: renderedApps, windowsByGroup: renderedWindows,
            alwaysVisible: alwaysVisible, fullscreen: fullscreen,
            enabled: enabled, showUngrouped: showUngrouped, showCreateGroup: showCreateGroup,
            verticalAlignment: verticalAlignment, sidebarWidth: sidebarWidth,
            switcherWidthPercent: switcherWidthPercent, position: position,
            itemDisplayMode: itemDisplayMode, language: language, previewMode: previewMode,
            showsAppNames: showsAppNames, showsHeaders: showsHeaders, pins: pins
        )
        self.pendingUpdate = nil
        previewDrop = nil
        originalRowOrder = nil
        renderedGroups = []
        renderedWindows = [:]
        update(groups: next.groups, windowsByGroup: next.windowsByGroup, windowlessApps: next.windowlessApps,
               alwaysVisible: next.alwaysVisible, fullscreen: next.fullscreen,
               enabled: next.enabled, showUngrouped: next.showUngrouped,
               showCreateGroup: next.showCreateGroup, verticalAlignment: next.verticalAlignment,
               sidebarWidth: next.sidebarWidth, switcherWidthPercent: next.switcherWidthPercent,
               position: next.position, itemDisplayMode: next.itemDisplayMode,
               language: next.language, previewMode: next.previewMode,
               showsAppNames: next.showsAppNames, showsHeaders: next.showsHeaders, pins: next.pins)
    }

    private func restorePreviewOrder() {
        guard previewDrop != nil, let originalRowOrder,
              Set(originalRowOrder.map(ObjectIdentifier.init)) == Set(groupRows.map(ObjectIdentifier.init)) else {
            previewDrop = nil
            return
        }
        groupRows.forEach { stack.removeArrangedSubview($0) }
        insertGroupRows(originalRowOrder)
        previewDrop = nil
        stack.needsLayout = true
        layoutDocumentView()
    }

    private func updateDragPreview(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let drop = proposedDrop(sender) else { return [] }
        preview(drop)
        return .move
    }

    private func preview(_ drop: SidebarDrop) {
        if previewDrop != drop {
            previewDrop = drop
            applyPreview(drop)
        }
    }

    private func performDrop(_ sender: NSDraggingInfo) -> Bool {
        guard let drop = proposedDrop(sender) else { return false }
        preview(drop)
        commit(drop)
        return true
    }

    private func commit(_ drop: SidebarDrop) {
        switch drop {
        case let .window(id, groupID, beforeWindowID):
            let order = Dictionary(uniqueKeysWithValues: renderedGroups.map { group in
                (group.id, visibleWindowIDs(in: group.id))
            })
            onMoveWindow(id, groupID, beforeWindowID, order)
        case let .group(id, beforeGroupID):
            if id != beforeGroupID { onMoveGroup(id, beforeGroupID) }
        }
    }

    private func visibleWindowIDs(in groupID: String) -> [String] {
        let rows = groupRows
        if !showsHeaders {
            return rows.compactMap { if case .window(let id, _) = $0.style { return id }; return nil }
        }
        guard let header = rows.firstIndex(where: {
            if case .group(let id) = $0.style { return id == groupID }
            return false
        }) else { return [] }
        return rows.dropFirst(header + 1).prefix {
            if case .window = $0.style { return true }
            return false
        }.compactMap { row in
            if case .window(let id, _) = row.style { return id }
            return nil
        }
    }

    private func proposedDrop(_ sender: NSDraggingInfo) -> SidebarDrop? {
        guard !isSwitching || allowsSwitchingDrag else { return nil }
        let pasteboard = sender.draggingPasteboard
        let point = stack.convert(sender.draggingLocation, from: nil)
        let coordinate = position == .bottom ? point.x : point.y
        if let id = pasteboard.string(forType: .openContextsWindow),
           let destination = windowDestination(at: coordinate) {
            return normalizedWindowDrop(id: id, destination: destination)
        }
        if let id = pasteboard.string(forType: .openContextsGroup) {
            guard id != GroupStore.ungroupedID else { return nil }
            let beforeGroupID = groupDestination(at: coordinate)
            guard beforeGroupID != GroupStore.ungroupedID else { return nil }
            if beforeGroupID == id {
                guard case .group(let previewID, _)? = previewDrop, previewID == id else { return nil }
                return previewDrop
            }
            return .group(id: id, beforeGroupID: beforeGroupID)
        }
        return nil
    }

    private func normalizedWindowDrop(
        id: String, destination: (groupID: String, beforeWindowID: String?)
    ) -> SidebarDrop? {
        if destination.beforeWindowID == id {
            guard case .window(let previewID, _, _)? = previewDrop, previewID == id else { return nil }
            return previewDrop
        }
        return .window(id: id, groupID: destination.groupID,
                       beforeWindowID: destination.beforeWindowID)
    }

    private func windowDestination(at coordinate: CGFloat) -> (groupID: String, beforeWindowID: String?)? {
        let rows = groupRows
        var currentGroup: String? = showsHeaders ? nil : GroupStore.ungroupedID
        for (index, row) in rows.enumerated() {
            let nextID = rows.dropFirst(index + 1).first.flatMap { row -> String? in
                if case .window(let id, _) = row.style { return id }
                return nil
            }
            switch row.style {
            case .appHeader, .app: continue
            case .group(let id):
                currentGroup = id
                if coordinate <= primaryMax(row.frame) { return (id, nextID) }
            case .window(let id, _):
                guard let currentGroup else { continue }
                if coordinate <= primaryMid(row.frame) { return (currentGroup, id) }
                if coordinate <= primaryMax(row.frame) {
                    return (currentGroup, nextID)
                }
            }
        }
        return currentGroup.map { ($0, nil) }
    }

    private func groupDestination(at coordinate: CGFloat) -> String? {
        for row in groupRows {
            if case .group(let id) = row.style, coordinate <= primaryMid(row.frame) { return id }
        }
        return nil
    }

    private func primaryMid(_ frame: NSRect) -> CGFloat {
        position == .bottom ? frame.midX : frame.midY
    }

    private func primaryMax(_ frame: NSRect) -> CGFloat {
        position == .bottom ? frame.maxX : frame.maxY
    }

    private var sidebarRows: [SidebarItemView] {
        stack.arrangedSubviews.compactMap { $0 as? SidebarItemView }
    }

    private var windowRows: [SidebarItemView] {
        sidebarRows.filter {
            if case .window = $0.style { return true }
            return false
        }
    }

    private var groupRows: [SidebarItemView] {
        sidebarRows.filter { $0.style.belongsToGroup }
    }

    private func applyPreview(_ drop: SidebarDrop) {
        var rows = groupRows
        switch drop {
        case let .window(id, groupID, beforeWindowID):
            guard beforeWindowID != id else { return }
            guard let source = rows.first(where: {
                if case .window(let rowID, _) = $0.style { return rowID == id }
                return false
            }) else { return }
            rows.removeAll { $0 === source }
            let groupIndex = rows.firstIndex(where: {
                if case .group(let rowID) = $0.style { return rowID == groupID }
                return false
            })
            guard !showsHeaders || groupIndex != nil else { return }
            let insertionIndex: Int
            if let beforeWindowID,
               let index = rows.firstIndex(where: {
                   if case .window(let rowID, _) = $0.style { return rowID == beforeWindowID }
                   return false
               }) {
                insertionIndex = index
            } else {
                insertionIndex = rows.dropFirst((groupIndex ?? -1) + 1).firstIndex(where: {
                    if case .group = $0.style { return true }
                    return false
                }) ?? rows.endIndex
            }
            rows.insert(source, at: insertionIndex)
        case let .group(id, beforeGroupID):
            guard id != GroupStore.ungroupedID, beforeGroupID != GroupStore.ungroupedID,
                  id != beforeGroupID else { return }
            guard let start = rows.firstIndex(where: {
                if case .group(let rowID) = $0.style { return rowID == id }
                return false
            }) else { return }
            let end = rows[(start + 1)...].firstIndex(where: {
                if case .group = $0.style { return true }
                return false
            }) ?? rows.endIndex
            let block = Array(rows[start..<end])
            rows.removeSubrange(start..<end)
            let insertionIndex = beforeGroupID.flatMap { target in
                rows.firstIndex(where: {
                    if case .group(let rowID) = $0.style { return rowID == target }
                    return false
                })
            } ?? rows.endIndex
            rows.insert(contentsOf: block, at: insertionIndex)
        }
        groupRows.forEach { stack.removeArrangedSubview($0) }
        insertGroupRows(rows)
        stack.needsLayout = true
        layoutDocumentView()
    }

    private func insertGroupRows(_ rows: [SidebarItemView]) {
        let offset = stack.arrangedSubviews.first is CallbackButton ? 1 : 0
        for (index, row) in rows.enumerated() {
            stack.insertArrangedSubview(row, at: index + offset)
        }
    }

    private func configurePosition() {
        NSLayoutConstraint.deactivate(positionConstraints)
        stackCrossAxisConstraint?.isActive = false
        let bottom = position == .bottom
        stack.orientation = bottom ? .horizontal : .vertical
        stack.alignment = bottom ? .centerY : .leading
        stack.spacing = 0
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        // Extend only the material past the attached edge. Its rounded ends must never
        // clip a target or leave a transparent hole at a physical screen corner.
        NSLayoutConstraint.deactivate(materialConstraints)
        let overhang: CGFloat = centered ? 0 : SidebarPaint.panelRadius
        materialConstraints = [
            material.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: position == .left ? -overhang : 0),
            material.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: position == .right ? overhang : 0),
            material.topAnchor.constraint(equalTo: effect.topAnchor),
            material.bottomAnchor.constraint(equalTo: effect.bottomAnchor, constant: bottom ? overhang : 0)
        ]
        NSLayoutConstraint.activate(materialConstraints)
        switch position {
        case .left:
            effect.layer?.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case .right:
            effect.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case .bottom:
            effect.layer?.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        if centered {
            effect.layer?.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner,
                                           .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        }
        scroll.horizontalBar = bottom
        scroll.hasVerticalScroller = !bottom
        scroll.hasHorizontalScroller = false
        scroll.horizontalScrollElasticity = .none
        scroll.verticalScrollElasticity = bottom ? .none : .automatic
        stackCrossAxisConstraint = bottom
            ? stack.heightAnchor.constraint(equalTo: scroll.contentView.heightAnchor)
            : stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        if bottom {
            positionConstraints = [
                effect.leadingAnchor.constraint(equalTo: layoutHost.leadingAnchor),
                effect.trailingAnchor.constraint(equalTo: layoutHost.trailingAnchor),
                // The hidden reveal strip is only 8 pt high. Keep the rows at their expanded height.
                bottomBarHeight,
                effect.bottomAnchor.constraint(equalTo: layoutHost.bottomAnchor)
            ]
        } else {
            positionConstraints = [
                effect.widthAnchor.constraint(equalToConstant: min(displayArea.width / keyboardZoom, columnWidth)),
                effect.topAnchor.constraint(equalTo: layoutHost.topAnchor),
                effect.bottomAnchor.constraint(equalTo: layoutHost.bottomAnchor),
                position == .left
                    ? effect.leadingAnchor.constraint(equalTo: layoutHost.leadingAnchor)
                    : effect.trailingAnchor.constraint(equalTo: layoutHost.trailingAnchor)
            ]
        }
        NSLayoutConstraint.activate(positionConstraints)
        stackCrossAxisConstraint?.isActive = true
    }

    private func constrainSidebarItem(_ view: NSView) {
        if position != .bottom {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
    }

    private func configureBottomItemWidths() {
        guard position == .bottom else { return }
        NSLayoutConstraint.deactivate(bottomItemWidthConstraints)
        let area = displayArea
        let items = sidebarRows.filter { $0.style.isItem }
        let headers = stack.arrangedSubviews.filter { ($0 as? SidebarItemView)?.style.isItem != true }
        let layout = BottomBarLayout(available: switcherWidth ?? area.width / keyboardZoom,
                                     preferredWidths: items.map(\.preferredWidth),
                                     headerWidths: headers.map { view in
                                         guard let row = view as? SidebarItemView else { return 44 }
                                         return itemDisplayMode == .icon ? 44 : row.preferredWidth
                                     },
                                     showsTitles: itemDisplayMode == .iconAndTitle,
                                     scrollTitles: switcherWidth != nil,
                                     inlineCreateHeader: headers.firstIndex { ($0 as? SidebarItemView)?.hasInlineCreate == true })
        bottomItemWidthConstraints = zip(headers, layout.headerWidths).map { view, width in
            (view as? SidebarItemView)?.setCompactHeader(width <= 44)
            return view.widthAnchor.constraint(equalToConstant: width)
        } + zip(items, layout.itemWidths).map { row, width in
            row.showItemTitle(layout.showsTitles)
            return row.widthAnchor.constraint(equalToConstant: width)
        }
        NSLayoutConstraint.activate(bottomItemWidthConstraints)
        naturalContentWidth = layout.totalWidth
    }

    private func layoutDocumentView() {
        rootView.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        if position == .bottom {
            stack.setFrameSize(NSSize(width: naturalContentWidth,
                                      height: max(scroll.contentSize.height, 1)))
        } else {
            stack.setFrameSize(NSSize(width: max(scroll.contentSize.width, 1),
                                      height: max(naturalContentHeight, scroll.contentSize.height)))
        }
        stack.layoutSubtreeIfNeeded()
        let clip = scroll.contentView
        if position == .bottom {
            let maxX = max(0, naturalContentWidth - clip.bounds.width)
            clip.scroll(to: NSPoint(x: min(max(0, clip.bounds.minX), maxX), y: 0))
        } else if clip.bounds.minX != 0 {
            clip.scroll(to: NSPoint(x: 0, y: clip.bounds.minY))
        }
        scroll.reflectScrolledClipView(clip)
        if presenting { setKeyboardSelection(keyboardSelection) }
    }

    private func createGroup() {
        requestName(title: L10n.text("New Group", language: language), value: "") { [weak self] name in self?.onCreateGroup(name) }
    }

    @objc private func renameGroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        let name = renderedGroups.first(where: { $0.id == id })?.name ?? ""
        requestName(title: L10n.text("Rename Group", language: language), value: name) { [weak self] name in self?.onRenameGroup(id, name) }
    }

    @objc private func deleteGroup(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String else { return }
        onDeleteGroup(id)
    }

    func requestName(title: String, value: String, completion: (String) -> Void) {
        let field = NSTextField(string: value)
        field.frame.size = NSSize(width: 240, height: 24)
        let alert = NSAlert()
        alert.messageText = title
        alert.accessoryView = field
        alert.addButton(withTitle: L10n.text("OK", language: language))
        alert.addButton(withTitle: L10n.text("Cancel", language: language))
        alert.window.initialFirstResponder = field
        field.selectText(nil)
        // The sidebar never activates the app, so the alert would otherwise not receive typing.
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        completion(field.stringValue)
    }

    var smokeRowsAreCompact: Bool {
        let rows = sidebarRows
        return !rows.isEmpty && rows.allSatisfy(\.smokeHeightIsValid)
    }

    func smokeSwitcherSelectionFits(_ mode: WindowPreviewMode) -> Bool {
        guard let row = windowRows.last, keyboardView === row, row.smokeShowsAppName,
              rootView.bounds.insetBy(dx: -2, dy: -2).contains(row.convert(row.bounds, to: rootView)) else { return false }
        guard mode != .off else { return row.preview == nil }
        guard let preview = row.preview else { return false }
        return abs(preview.bounds.width - 44) < 1 && abs(preview.bounds.height - 28) < 1
    }

    func smokeSwitcherWidthIs(_ percent: CGFloat) -> Bool {
        let area = displayArea
        let expected = min(area.width, max(224 * keyboardZoom, (area.width * percent / 100).rounded()))
        return isSwitching && isVisible && abs(frame.width - expected) <= 1
            && area.insetBy(dx: -1, dy: -1).contains(frame)
            && windowRows.allSatisfy { $0.smokeShowsTitle }
    }

    func smokeKeyboardPresentationIsValid() -> Bool {
        guard !presenting, isVisible, let row = windowRows.last,
              case let .window(id, _) = row.style else { return false }
        let originalFrame = frame
        let originalHover = hoverState
        let originalScroll = scroll.contentView.bounds.origin
        let polling = hoverTimer != nil
        defer {
            setSwitching(false)
            hoverState = originalHover
            if !polling { smokeStopHoverPolling() }
            scroll.contentView.scroll(to: originalScroll)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        setKeyboardPresentation(centered: true, scale: 1.5, query: "smoke", matches: windowRows.count)
        guard frame == originalFrame else { return false }
        setSwitching(true)
        setKeyboardSelection(.window(id))
        let rect = row.convert(row.bounds, to: rootView)
        let point = rootView.convert(NSPoint(x: rect.midX, y: rect.midY), to: rootView.superview)
        let area = displayArea
        guard isVisible, !canBecomeKey, isShortcutExpanded, keyboardView === row,
              abs(frame.midX - area.midX) <= 1, abs(frame.midY - area.midY) <= 1,
              area.insetBy(dx: -1, dy: -1).contains(frame), !searchQuery.isHidden,
              rootView.bounds.insetBy(dx: -1, dy: -1).contains(rect),
              rootView.bounds.insetBy(dx: -1, dy: -1).contains(searchIcon.convert(searchIcon.bounds, to: rootView)),
              searchQuery.stringValue == "smoke", searchCount.stringValue == String(windowRows.count),
              abs(rect.height - row.rowHeight * 1.5) <= 1,
              rootView.hitTest(point) === row else {
            print("Centered zoom mismatch frame=\(frame) screen=\(area) canvas=\(canvas.frame) host=\(layoutHost.frame) queryRect=\(searchIcon.convert(searchIcon.bounds, to: rootView)) rect=\(rect) target=\(row.rowHeight * 1.5) hit=\(String(describing: rootView.hitTest(point))) selected=\(keyboardView === row) query=\(searchQuery.stringValue) count=\(searchCount.stringValue)")
            print(smokeLayoutDescription)
            return false
        }
        setKeyboardPresentation(centered: true, scale: 1.5, query: "", matches: windowRows.count,
                                searchActive: true, showCommandsHint: true)
        guard !searchQuery.isHidden, !scroll.isHidden, emptyLabel.isHidden, commandsHint.isHidden,
              searchQuery.stringValue == L10n.text("Search windows", language: language),
              searchCount.stringValue == String(windowRows.count) else { return false }
        setKeyboardPresentation(centered: false, scale: 1.25, query: "", matches: windowRows.count,
                                showCommandsHint: true)
        if !commandsHint.isHidden {
            guard commandsHint.frame.width <= effect.bounds.width - 15, scrollTop.constant == 24 else { return false }
        } else if scrollTop.constant != 0 { return false }
        setKeyboardPresentation(centered: false, scale: 1.25, query: "", matches: 0)
        guard keyboardView === row, searchQuery.isHidden, commandsHint.isHidden,
              abs(row.convert(row.bounds, to: rootView).height - row.rowHeight * 1.25) <= 1 else {
            print("Edge zoom mismatch target=\(row.rowHeight * 1.25) actual=\(row.convert(row.bounds, to: rootView)) selected=\(keyboardView === row) hidden=\(searchQuery.isHidden)")
            print(smokeLayoutDescription)
            return false
        }
        setSwitching(false)
        guard frame.approximatelyEquals(originalFrame), keyboardView == nil,
              smokeRoundedCornersAreValid, !isSwitching, keyboardZoom == 1 else {
            print("Restoration mismatch expected=\(originalFrame) actual=\(frame) corners=\(smokeRoundedCornersAreValid)")
            return false
        }
        return true
    }

    func smokeEmptySearchIsValid() -> Bool {
        guard !presenting, !isVisible, !hasVisibleContent else { return false }
        let polling = hoverTimer != nil
        defer {
            setSwitching(false)
            if !polling { smokeStopHoverPolling() }
        }
        setKeyboardPresentation(centered: true, scale: 1.5, query: "absent", matches: 0)
        setSwitching(true)
        guard isVisible, keyboardRows.isEmpty, !emptyLabel.isHidden, !searchQuery.isHidden,
              searchCount.stringValue == "0", scroll.isHidden, frame.height > headerHeight else { return false }
        setKeyboardPresentation(centered: true, scale: 1.5, query: "", matches: 0, searchActive: true)
        guard !emptyLabel.isHidden, !searchQuery.isHidden, scroll.isHidden else { return false }
        setSwitching(false)
        return !isVisible && !isShortcutExpanded && searchQuery.isHidden && emptyLabel.isHidden
    }

    func smokeKeyboardFocusIsValid() -> Bool {
        guard !keyboardActive, !canBecomeKey, isVisible else { return false }
        layoutDocumentView()
        let rows = keyboardRows
        let expected = sidebarRows.compactMap { row -> SidebarTarget? in
            switch row.style {
            case .appHeader: nil
            case let .group(id): row.showsOnlyCreateButton ? .create : .group(id)
            case let .window(id, _): .window(id)
            case let .app(pid): .app(pid)
            }
        }
        let standalone: [SidebarTarget] = stack.arrangedSubviews.contains { $0 === createButton } ? [.create] : []
        guard rows == standalone + expected, let first = rows.first, let last = rows.last else { return false }
        let originalOrigin = scroll.contentView.bounds.origin
        let focused = smokeSelectedWindowIDs
        defer {
            setKeyboardSelection(nil)
            scroll.contentView.scroll(to: originalOrigin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        for target in [last, first] {
            setKeyboardSelection(target)
            guard let view = keyboardView,
                  view === keyboardItems.first(where: { $0.target == target })?.view,
                  !view.bounds.isEmpty,
                  (view as? SidebarItemView)?.smokeKeyboardPaintIsValid ?? (view.layer?.borderWidth == 2),
                  scroll.contentView.bounds.insetBy(dx: -0.5, dy: -0.5)
                    .contains(view.convert(view.bounds, to: scroll.contentView)) else { return false }
        }
        setKeyboardSelection(nil)
        guard keyboardView == nil, smokeSelectedWindowIDs == focused,
              !sidebarRows.contains(where: { $0.isKeyboardTarget }) else { return false }

        // Exercise both AppKit delivery paths without taking key status from the test host.
        let savedHandler = onKeyboardEvent
        var delivered: [UInt16] = []
        keyboardActive = true
        defer { keyboardActive = false; onKeyboardEvent = savedHandler }
        onKeyboardEvent = { delivered.append($0.keyCode); return $0.keyCode != 0 }
        func key(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags) -> NSEvent? {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                             windowNumber: windowNumber, context: nil, characters: text,
                             charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)
        }
        guard canBecomeKey, let tab = key(48, "\t", .shift),
              let close = key(13, "w", .command), let other = key(0, "a", []) else { return false }
        sendEvent(tab)
        return performKeyEquivalent(with: close) && performKeyEquivalent(with: other) && delivered == [48, 13, 0]
    }

    func smokeWindowMenusAreValid(windowIDs: [String], disabledID: String? = nil) -> Bool {
        let rows = windowRows
        return rows.count == windowIDs.count && rows.allSatisfy { row in
            guard let menu = row.menu, row.subviews.allSatisfy({ $0.menu === menu }) else { return false }
            menuNeedsUpdate(menu)
            return menu.items.first?.title == L10n.text("Pin", language: language)
                && menu.items.first?.representedObject as? String == menu.title
                && menu.items.first?.state == (windowPinPosition(menu.title) != nil ? .on : .off)
                && !menu.autoenablesItems
                && menu.items[1].title == L10n.text("Close Window", language: language)
                && menu.items[1].action == #selector(closeMenuWindow(_:))
                && menu.items[1].representedObject as? String == menu.title
                && menu.items[1].isEnabled == (menu.title != disabledID)
                && Array(menu.items.dropFirst(3).prefix(windowIDs.count))
                    .compactMap { $0.representedObject as? String } == windowIDs
                && menu.items.suffix(2).map(\.title) == [L10n.text("Hide App", language: language),
                                                        L10n.text("Quit App", language: language)]
        }
    }

    @discardableResult
    func smokeCloseMenuWindow(_ id: String) -> NSMenuItem? {
        guard let menu = sidebarRows.first(where: {
            if case .window(let rowID, _) = $0.style { return rowID == id }
            return false
        })?.menu else { return nil }
        menuNeedsUpdate(menu)
        let item = menu.items[1]
        closeMenuWindow(item)
        return item
    }

    func smokeContextMenuKeepsExpanded(group: Bool) -> Bool {
        guard let rowIndex = sidebarRows.lastIndex(where: {
            if case .group = $0.style { return group }
            return !group
        }) else { return false }
        let row = sidebarRows[rowIndex]
        guard let menu = row.menu, menu.delegate === self else { return false }
        let frames = sidebarFrames()
        updateHover(pointer: CGPoint(x: frames.edge.midX, y: frames.edge.midY), now: 0)
        let outside = CGPoint(x: frames.expanded.midX, y: frames.expanded.maxY + 40)
        var stayedVisible = false
        let timer = Timer(timeInterval: 0.25, repeats: false) { _ in
            MainActor.assumeIsolated {
                self.updateHover(pointer: outside, now: 1)
                self.updateHover(pointer: outside, now: 1.25)
                stayedVisible = self.isVisible
                self.sidebarRows[rowIndex].menu?.cancelTrackingWithoutAnimation()
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        menu.popUp(positioning: nil, at: CGPoint(x: row.bounds.midX, y: row.bounds.midY), in: row)
        timer.invalidate()
        updateHover(pointer: outside, now: 2)
        updateHover(pointer: outside, now: 2.25)
        return stayedVisible && !isVisible && menu.items.count >= 2
    }

    var smokeRowHoverAppearanceIsValid: Bool {
        sidebarRows
            .allSatisfy(\.smokeHoverAppearanceIsValid)
    }

    var smokeSelectedWindowIDs: [String] {
        sidebarRows.compactMap { row in
            guard case let .window(id, _) = row.style, row.isAccessibilitySelected() else { return nil }
            return id
        }
    }

    var smokePositionLayoutIsValid: Bool {
        positionConstraints.count == 4 && positionConstraints.allSatisfy(\.isActive)
            && stackCrossAxisConstraint?.isActive == true
            && stack.orientation == (position == .bottom ? .horizontal : .vertical)
            && stack.spacing == 0
    }

    var smokeTitleVisibilityIsValid: Bool {
        let windows = windowRows
        return !windows.isEmpty && windows.allSatisfy(\.smokeTitleVisibilityIsValid)
    }

    func smokeWindowItemsAreValid(showsTitle: Bool, maximumWidth: CGFloat) -> Bool {
        let windows = windowRows
        return !windows.isEmpty && windows.allSatisfy {
            $0.smokeShowsTitle == showsTitle && $0.frame.width <= maximumWidth + 0.5
        }
    }

    func smokeWindowWidthIs(_ expected: CGFloat) -> Bool {
        let windows = windowRows
        return !windows.isEmpty && windows.allSatisfy { abs($0.frame.width - expected) <= 0.5 }
    }

    func smokeBottomItemsFit(windowCount: Int, maximumWindowWidth: CGFloat) -> Bool {
        guard position == .bottom else { return false }
        let windows = sidebarRows.filter { $0.style.isItem }
        guard windows.count == windowCount, !windows.isEmpty,
              windows.allSatisfy({ $0.frame.width >= 36 && $0.frame.width <= maximumWindowWidth + 0.5
                  && abs($0.frame.height - 44) < 0.5 }) else { return false }
        return !scroll.hasHorizontalScroller && !scroll.hasVerticalScroller
            && abs(stack.frame.width - naturalContentWidth) < 0.5
            && stack.arrangedSubviews.allSatisfy {
                $0.frame.minX >= -0.5 && $0.frame.maxX <= stack.bounds.maxX + 0.5
            }
    }

    var smokeShowsAppNames: Bool {
        !windowRows.isEmpty && windowRows.allSatisfy(\.smokeShowsAppName)
    }

    var smokeAppNamesFit: Bool {
        smokeShowsAppNames && windowRows.allSatisfy { $0.smokeAppNameFits }
    }

    func smokeSetPreviews(_ images: [NSImage]) {
        for (row, image) in zip(windowRows, images) { row.preview?.displayPreview(image) }
    }

    // Smoke windows belong to this process, so exercise the real fallback without
    // requiring Screen Recording or capturing another app during a test.
    func smokePreviewLayoutIsValid() -> Bool {
        guard !presenting, isVisible, let row = windowRows.first,
              case let .window(id, _) = row.style, let preview = row.preview,
              let image = preview.subviews.compactMap({ $0 as? NSImageView }).first else { return false }
        let polling = hoverTimer != nil
        defer {
            setSwitching(false)
            if !polling { smokeStopHoverPolling() }
        }
        func visible() -> Bool {
            layoutDocumentView()
            let rect = preview.convert(preview.bounds, to: rootView)
            let point = rootView.convert(NSPoint(x: rect.midX, y: rect.midY), to: rootView.superview)
            return preview.window === self && !image.isHiddenOrHasHiddenAncestor && image.image != nil
                && preview.visibleRect.width >= 29 && preview.visibleRect.height >= 25
                && preview.smokeImageLayoutIsValid
                && row.bounds.insetBy(dx: -0.5, dy: -0.5).contains(preview.frame)
                && rootView.hitTest(point) === row
        }
        guard visible(), !preview.isPrioritized, let fallback = image.image else { return false }
        setKeyboardPresentation(centered: true, scale: 1.25, query: "", matches: windowRows.count)
        setSwitching(true)
        setKeyboardSelection(.window(id))
        let sample = NSImage(size: NSSize(width: 260, height: 160))
        preview.displayPreview(sample)
        guard visible(), preview.isPrioritized, image.image === sample, preview.smokeIconRefreshIsValid(),
              image.imageScaling == .scaleProportionallyUpOrDown else { return false }
        preview.displayPreview(nil)
        setSwitching(false)
        return !preview.isPrioritized && visible() && image.image === fallback
            && image.imageScaling == .scaleProportionallyDown
    }

    var smokeEdgeTargetsAreValid: Bool {
        layoutDocumentView()
        let panel = rootView.bounds
        let inset: CGFloat = 0.5
        func hits(_ view: NSView, _ point: NSPoint) -> Bool {
            rootView.hitTest(rootView.convert(point, to: rootView.superview)) === view
        }
        if let button = createButton {
            let rect = button.convert(button.bounds, to: rootView)
            guard let first = stack.arrangedSubviews.first,
                  first === button || button.isDescendant(of: first),
                  hits(button, NSPoint(x: rect.midX, y: rect.midY)) else { return false }
            switch position {
            case .left: guard hits(button, NSPoint(x: inset, y: rect.midY)) else { return false }
            case .right: guard hits(button, NSPoint(x: panel.maxX - inset, y: rect.midY)) else { return false }
            case .bottom: guard hits(button, NSPoint(x: rect.midX, y: inset)) else { return false }
            }
        }
        let items = sidebarRows.filter { $0.style.isItem }
        guard let last = items.last else { return createButton != nil }
        for row in items {
            let rect = row.convert(row.bounds, to: rootView)
            guard hits(row, NSPoint(x: rect.midX, y: rect.midY)) else { return false }
            if position == .bottom {
                guard hits(row, NSPoint(x: rect.midX, y: inset)),
                      hits(row, NSPoint(x: rect.midX, y: panel.maxY - inset)) else { return false }
            } else {
                guard hits(row, NSPoint(x: inset, y: rect.midY)),
                      hits(row, NSPoint(x: panel.maxX - inset, y: rect.midY)) else { return false }
            }
        }
        let x = position == .left ? inset : panel.maxX - inset
        return hits(last, NSPoint(x: x, y: inset))
    }

    var smokeNaturalContentHeight: CGFloat { naturalContentHeight }
    var smokeHasCreateGroupButton: Bool {
        createButton != nil
    }
    var smokeRowOrder: [String] {
        sidebarRows.map {
            switch $0.style {
            case .appHeader: "apps"
            case .app(let pid): "app:\(pid)"
            case .group(let id): "g:\(id)"
            case .window(let id, _): "w:\(id)"
            }
        }
    }
    func smokePressApplication() -> Bool {
        guard let row = sidebarRows.first(where: {
            if case .app = $0.style { return true }
            return false
        }) else { return false }
        return row.menu == nil && row.accessibilityPerformPress()
    }

    func smokeWindowIdentity(_ id: String) -> ObjectIdentifier? {
        sidebarRows.first {
            if case .window(let rowID, _) = $0.style { return rowID == id }
            return false
        }.map(ObjectIdentifier.init)
    }
    func smokeBeginDrag() { sourceDraggingChanged(true) }
    func smokePreviewWindow(_ id: String, groupID: String, beforeWindowID: String?) {
        preview(.window(id: id, groupID: groupID, beforeWindowID: beforeWindowID))
    }
    var smokeRowCoordinates: [CGFloat] {
        sidebarRows.flatMap { row in
            [primaryMid(row.frame) - 1, primaryMid(row.frame) + 1, primaryMax(row.frame) - 1]
        }
    }
    func smokePreviewWindow(_ id: String, at coordinate: CGFloat) {
        guard let destination = windowDestination(at: coordinate),
              let drop = normalizedWindowDrop(id: id, destination: destination) else { return }
        preview(drop)
    }
    func smokeWindowSelfHitKeepsPreview(_ id: String, groupID: String) -> Bool {
        let before = smokeRowOrder
        guard let drop = normalizedWindowDrop(
            id: id, destination: (groupID: groupID, beforeWindowID: id)
        ) else { return false }
        preview(drop)
        return smokeRowOrder == before
    }
    func smokePreviewGroup(_ id: String, beforeGroupID: String?) {
        preview(.group(id: id, beforeGroupID: beforeGroupID))
    }
    func smokeDestinationExited() {
        destinationDraggingChanged(false, restorePreview: true)
    }
    func smokeDestinationEntered() {
        destinationDraggingChanged(true, restorePreview: false)
    }
    var smokeIsDragging: Bool { dragging }
    func smokeCommitPreview() {
        if let previewDrop { commit(previewDrop) }
    }
    func smokeEndDrag() { sourceDraggingChanged(false) }
    var smokeHasOverflow: Bool {
        position == .bottom
            ? naturalContentWidth > scroll.contentSize.width && stack.frame.width > scroll.contentSize.width
            : naturalContentHeight > scroll.contentSize.height && stack.frame.height > scroll.contentSize.height
    }
    var smokeVerticalScrollerIsEnabled: Bool {
        position != .bottom && scroll.hasVerticalScroller
    }

    func smokeScrollLastWindowIntoView() -> Bool {
        guard let row = sidebarRows.last else { return false }
        row.scrollToVisible(row.bounds)
        scroll.reflectScrolledClipView(scroll.contentView)
        let frame = row.convert(row.bounds, to: scroll.contentView)
        return scroll.contentView.bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame)
    }

    func smokeStopHoverPolling() {
        hoverTimer?.invalidate()
        hoverTimer = nil
    }

    func smokeBadgesAreValid(text: String, diameter: CGFloat) -> Bool {
        let rows = windowRows
        return !rows.isEmpty && rows.allSatisfy { $0.smokeBadgeIsValid(text: text, diameter: diameter) }
    }
    var smokeDotBadgesAreValid: Bool {
        let rows = windowRows
        return !rows.isEmpty && rows.allSatisfy(\.smokeDotBadgeIsValid)
    }

    var smokeBadgesAreHidden: Bool {
        let rows = windowRows
        return !rows.isEmpty && rows.allSatisfy(\.smokeBadgeIsHidden)
    }

    var smokeBadgeLayoutDescription: String {
        sidebarRows.compactMap { $0.smokeBadgeLayoutDescription }.joined(separator: ", ")
    }

    var smokeSidebarFrames: (edge: NSRect, expanded: NSRect) { sidebarFrames() }
    var smokeRoundedCornersAreValid: Bool {
        let expected: CACornerMask = switch position {
        case .left: [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        case .right: [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        case .bottom: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
        }
        return effect.layer?.maskedCorners == expected
    }

    func smokeUpdateHover(pointer: CGPoint, now: TimeInterval, dragging: Bool? = nil) {
        if let dragging { self.dragging = dragging }
        updateHover(pointer: pointer, now: now)
        layoutDocumentView()
    }

    var smokeLayoutDescription: String {
        let heights = sidebarRows.map { $0.frame.height }
        let windowWidths = sidebarRows.compactMap { row -> CGFloat? in
            if case .window = row.style { return row.frame.width }
            return nil
        }
        let itemBounds = stack.arrangedSubviews.reduce(CGRect.null) { $0.union($1.frame) }
        return "position=\(position.rawValue) frame=\(frame) natural=\(naturalContentWidth)x\(naturalContentHeight) clip=\(scroll.contentView.bounds) stack=\(stack.frame) items=\(itemBounds) windows=\(windowWidths.min() ?? -1)...\(windowWidths.max() ?? -1) scrollers=\(scroll.hasHorizontalScroller)/\(scroll.hasVerticalScroller) rows=\(heights) constraints=\(positionConstraints.map(\.isActive)) cross=\(stackCrossAxisConstraint?.isActive == true)"
    }
}

@MainActor
private final class BadgeLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0) }
}

@MainActor
private final class SidebarItemView: NSView, NSDraggingSource {
    enum Style {
        case group(id: String)
        case window(id: String, groupID: String)
        case appHeader
        case app(Int32)

        var belongsToGroup: Bool {
            switch self {
            case .group, .window: true
            case .appHeader, .app: false
            }
        }

        var isItem: Bool {
            switch self {
            case .window, .app: true
            case .group, .appHeader: false
            }
        }
    }

    fileprivate let style: Style
    fileprivate let iconKey: String?
    fileprivate let badgeKey: String?
    private let titleLabel: NSTextField
    private weak var iconView: NSImageView?
    private weak var badgeLabel: NSTextField?
    let rowHeight: CGFloat
    private let bottom: Bool
    private(set) weak var preview: WindowPreviewView?
    private var bottomPreviewWidth: NSLayoutConstraint?
    private let titledBottomPreviewWidth: CGFloat
    private let highlight = NSView()
    private let activityMark = NSView()
    private(set) var isKeyboardTarget = false
    private let fullTitle: String
    private var appLabel: NSTextField?
    private var iconLeading: NSLayoutConstraint?
    private var iconCenter: NSLayoutConstraint?
    private var titleLeading: NSLayoutConstraint?
    private var titleTrailing: NSLayoutConstraint?
    private weak var plus: CallbackButton?
    var hasInlineCreate: Bool { plus != nil }
    var showsOnlyCreateButton: Bool { hasInlineCreate && titleLabel.isHidden }
    private var showsTitle: Bool
    private var badgeWidthConstraint: NSLayoutConstraint?
    private var badgeHeightConstraint: NSLayoutConstraint?
    private var badgeTrailingConstraint: NSLayoutConstraint?
    private var badgeTopConstraint: NSLayoutConstraint?
    private let onClick: (() -> Void)?
    private let onDraggingChanged: (Bool) -> Void
    private var mouseDownPoint: NSPoint?
    private var dragging = false
    private var trackingArea: NSTrackingArea?
    private var selected = false
    private var hovered = false

    init(title: String, icon: NSImage? = nil, iconKey: String? = nil,
         badgeKey: String? = nil, badge: String? = nil,
         showsTitle: Bool = true, bottom: Bool = false, appName: String? = nil,
         showsAppName: Bool = false, stacksAppName: Bool = false,
         previewWindow: WindowInfo? = nil, previewMode: WindowPreviewMode = .off, compactPreview: Bool = false, pinned: Bool = false,
         style: Style, onClick: (() -> Void)?,
         onDraggingChanged: @escaping (Bool) -> Void = { _ in }) {
        let hasPreview = previewMode != .off && previewWindow != nil
        titledBottomPreviewWidth = compactPreview ? 44 : 48
        if bottom { rowHeight = 44 }
        else if hasPreview && compactPreview { rowHeight = stacksAppName ? 40 : 36 }
        else if hasPreview { rowHeight = showsTitle ? 50 : 36 }
        else if showsTitle && stacksAppName { rowHeight = 40 }
        else { rowHeight = style.isItem ? 25 : 32 }
        self.style = style
        self.iconKey = iconKey
        self.badgeKey = badgeKey
        self.showsTitle = showsTitle
        self.bottom = bottom
        let visibleTitle = showsAppName ? title : (previewWindow?.displayTitle ?? title)
        self.fullTitle = visibleTitle
        self.onClick = onClick
        self.onDraggingChanged = onDraggingChanged
        titleLabel = NSTextField(labelWithString: visibleTitle)
        super.init(frame: .zero)

        wantsLayer = true
        layer?.masksToBounds = true
        setAccessibilityRole(onClick == nil ? .group : .button)
        let description = appName.map { "\(title) — \($0)" } ?? title
        setAccessibilityLabel(description)
        toolTip = description

        // All row states share one continuous shape behind the content. Its
        // edges stay fixed when focus, selection and pointer hover overlap.
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = SidebarPaint.selectionRadius(height: rowHeight)
        highlight.layer?.cornerCurve = .continuous
        highlight.setAccessibilityElement(false)
        addSubview(highlight)
        if case .window = style {
            activityMark.wantsLayer = true
            activityMark.layer?.cornerRadius = 1.25
            activityMark.setAccessibilityElement(false)
            addSubview(activityMark)
        }
        titleLabel.font = switch style {
        case .group, .appHeader: .systemFont(ofSize: 12, weight: .semibold)
        case .window, .app: .systemFont(ofSize: 13, weight: .regular)
        }
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.maximumNumberOfLines = 1
        titleLabel.textColor = style.isItem ? .labelColor : .secondaryLabelColor
        addSubview(titleLabel)
        let leading: CGFloat = bottom ? 9 : 11
        var constraints: [NSLayoutConstraint] = []
        let detail = showsAppName && showsTitle ? appName : nil
        if detail == nil || stacksAppName {
            let trailing = titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -leading)
            trailing.priority = .defaultHigh
            titleTrailing = trailing
            constraints.append(trailing)
        }
        if let appName = detail {
            let label = NSTextField(labelWithString: stacksAppName ? appName : "·  " + appName)
            label.font = .systemFont(ofSize: 11)
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.translatesAutoresizingMaskIntoConstraints = false
            appLabel = label
            addSubview(label)
            if stacksAppName {
                constraints += [
                    titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -7),
                    label.centerYAnchor.constraint(equalTo: centerYAnchor, constant: 8),
                    label.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
                    label.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor)
                ]
            } else {
                // Follow a short title immediately. For long pairs reserve most of
                // the available text width for the title and truncate independently.
                let titleShare = titleLabel.widthAnchor.constraint(greaterThanOrEqualTo: widthAnchor,
                                                                   multiplier: 0.58, constant: -32)
                titleLabel.setContentHuggingPriority(.init(rawValue: 752), for: .horizontal)
                titleShare.priority = .init(rawValue: 751)
                label.setContentCompressionResistancePriority(.defaultHigh, for: .horizontal)
                constraints += [
                    titleShare,
                    titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),
                    label.firstBaselineAnchor.constraint(equalTo: titleLabel.firstBaselineAnchor),
                    label.leadingAnchor.constraint(equalTo: titleLabel.trailingAnchor, constant: 5),
                    label.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -leading)
                ]
            }
        } else {
            constraints.append(titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor))
        }
        if let icon {
            // Anchor the actual thumbnail, including its fallback, to the row.
            // Badges and pins use this same frame in either display mode.
            let imageView: NSView
            if let previewWindow, hasPreview {
                let thumbnail = WindowPreviewView(window: previewWindow, mode: previewMode, fallback: icon)
                imageView = thumbnail
                preview = thumbnail
                let width = thumbnail.widthAnchor.constraint(equalToConstant: compactPreview ? 44 : (showsTitle ? 64 : 34))
                if bottom {
                    bottomPreviewWidth = width
                } else if showsTitle {
                    // Leave space for the title even at the narrowest sidebar setting.
                    width.priority = .defaultHigh
                    constraints.append(thumbnail.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor, multiplier: 0.4))
                }
                let height: CGFloat = compactPreview ? 28 : (bottom ? 32 : (showsTitle ? 38 : 26))
                constraints += [width, thumbnail.heightAnchor.constraint(equalToConstant: height)]
            } else {
                let appIcon = NSImageView(image: icon)
                imageView = appIcon
                iconView = appIcon
                let iconHeight: CGFloat = bottom ? 24 : 18
                constraints += [appIcon.widthAnchor.constraint(equalToConstant: iconHeight),
                                appIcon.heightAnchor.constraint(equalToConstant: iconHeight)]
            }
            imageView.translatesAutoresizingMaskIntoConstraints = false
            addSubview(imageView)
            if pinned {
                let pin = NSImageView()
                pin.image = NSImage(systemSymbolName: "pin.circle.fill", accessibilityDescription: nil)
                pin.symbolConfiguration = .init(paletteColors: [.white, appAccentColor])
                pin.translatesAutoresizingMaskIntoConstraints = false
                addSubview(pin)
                constraints += [
                    pin.widthAnchor.constraint(equalToConstant: 12),
                    pin.heightAnchor.constraint(equalToConstant: 12),
                    pin.centerXAnchor.constraint(equalTo: imageView.leadingAnchor, constant: 3),
                    pin.bottomAnchor.constraint(equalTo: imageView.bottomAnchor, constant: 2)
                ]
            }
            let badgeLabel = BadgeLabel(labelWithString: "")
            self.badgeLabel = badgeLabel
            badgeLabel.alignment = .center
            badgeLabel.font = .monospacedDigitSystemFont(ofSize: 8, weight: .bold)
            badgeLabel.textColor = .white
            badgeLabel.wantsLayer = true
            badgeLabel.layer?.backgroundColor = NSColor.systemRed.cgColor
            badgeLabel.translatesAutoresizingMaskIntoConstraints = false
            addSubview(badgeLabel)
            let width = badgeLabel.widthAnchor.constraint(equalToConstant: 7)
            let height = badgeLabel.heightAnchor.constraint(equalToConstant: 7)
            let trailing = badgeLabel.trailingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 3)
            let top = badgeLabel.topAnchor.constraint(equalTo: imageView.topAnchor, constant: -3)
            badgeWidthConstraint = width
            badgeHeightConstraint = height
            badgeTrailingConstraint = trailing
            badgeTopConstraint = top
            constraints += [
                imageView.centerYAnchor.constraint(equalTo: centerYAnchor),
                trailing,
                top,
                width,
                height,
            ]
            iconLeading = imageView.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading)
            iconCenter = imageView.centerXAnchor.constraint(equalTo: centerXAnchor)
            constraints.append(titleLabel.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 7))
        } else {
            let start = titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leading)
            titleLeading = start
            constraints.append(start)
        }
        constraints.append(heightAnchor.constraint(equalToConstant: rowHeight))
        NSLayoutConstraint.activate(constraints)
        if style.isItem { showItemTitle(showsTitle) }
        setBadge(badge)
        updateAppearance()
    }

    override func layout() {
        super.layout()
        // Pad the paint, never the hit area.
        if bounds.width > 8, bounds.height > 8 {
            highlight.frame = SidebarPaint.selectionRect(in: bounds, bottom: bottom)
            if activityMark.superview != nil {
                activityMark.frame = bottom
                    ? NSRect(x: floor(bounds.midX) - 7, y: 2, width: 14, height: 2.5)
                    : NSRect(x: !showsTitle && preview != nil ? 2 : 6,
                             y: floor(bounds.midY) - 5, width: 2.5, height: 10)
            }
        }
    }

    func installCreateButton(_ button: CallbackButton, on edge: SidebarPosition, iconOnly: Bool) {
        plus = button
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        let width = button.widthAnchor.constraint(equalToConstant: bottom || iconOnly ? 44 : 32)
        NSLayoutConstraint.activate([
            width, button.centerYAnchor.constraint(equalTo: centerYAnchor),
            edge == .left ? button.leadingAnchor.constraint(equalTo: leadingAnchor)
                          : button.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        if edge == .left { titleLeading?.constant = 34 }
        else { titleTrailing?.constant = bottom ? -44 : -34 }
        titleLabel.isHidden = iconOnly
        titleTrailing?.isActive = !iconOnly
    }

    var preferredWidth: CGFloat {
        if !style.isItem {
            let font = titleLabel.font ?? NSFont.systemFont(ofSize: 12)
            let size = (fullTitle as NSString).size(withAttributes: [.font: font]).width
            return size + (hasInlineCreate ? 57 : 18)
        }
        let imageWidth = preview == nil ? 24 : titledBottomPreviewWidth
        // A highlighted title uses medium weight. Reserve that width up front
        // so stepping through the same windows cannot truncate or resize a tile.
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let titleWidth = (fullTitle as NSString).size(withAttributes: [.font: font]).width + 4
        return 25 + imageWidth + max(titleWidth, appLabel?.intrinsicContentSize.width ?? 0)
    }

    func setCompactHeader(_ compact: Bool) {
        if plus != nil {
            titleLabel.isHidden = compact
            titleTrailing?.isActive = !compact
        } else {
            titleLabel.stringValue = compact ? String(fullTitle.prefix(2)) : fullTitle
            titleLabel.alignment = compact ? .center : .natural
        }
    }

    func showItemTitle(_ show: Bool) {
        showsTitle = show
        titleLabel.isHidden = !show
        titleTrailing?.isActive = show
        appLabel?.isHidden = !show
        // Compact bottom tiles can shrink to 36 pt. Reserve 3 pt for the badge on either side.
        bottomPreviewWidth?.constant = show ? titledBottomPreviewWidth : 30
        if show {
            iconCenter?.isActive = false
            iconLeading?.isActive = true
        } else {
            iconLeading?.isActive = false
            iconCenter?.isActive = true
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if let plus, hit === plus || hit.isDescendant(of: plus) { return plus }
        return self
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func setKeyboardTarget(_ active: Bool) {
        guard isKeyboardTarget != active else { return }
        isKeyboardTarget = active
        preview?.setPriority(active)
        updateAppearance()
    }

    func setSelected(_ selected: Bool) {
        guard self.selected != selected else { return }
        self.selected = selected
        updateAppearance()
    }

    func setIcon(_ icon: NSImage) {
        iconView?.image = icon
        preview?.setFallback(icon)
    }

    func setContextMenu(_ menu: NSMenu) {
        self.menu = menu
        subviews.forEach { $0.menu = menu }
    }

    func setBadge(_ value: String?) {
        guard let badgeLabel else { return }
        guard let value else {
            badgeLabel.isHidden = true
            preview?.notificationDiameter = 0
            return
        }
        let isDot = value == "•"
        badgeLabel.stringValue = isDot ? "" : value
        let diameter: CGFloat = isDot ? 7 : max(12, min(20, CGFloat(value.count * 5 + 5)))
        preview?.notificationDiameter = diameter
        badgeWidthConstraint?.constant = diameter
        badgeHeightConstraint?.constant = diameter
        badgeTrailingConstraint?.constant = isDot ? 1 : 3
        badgeTopConstraint?.constant = isDot ? -1 : -3
        badgeLabel.layer?.cornerRadius = diameter / 2
        badgeLabel.isHidden = false
        layoutSubtreeIfNeeded()
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let trackingArea = NSTrackingArea(rect: .zero,
                                          options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
                                          owner: self)
        addTrackingArea(trackingArea)
        self.trackingArea = trackingArea
        let pointer = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        setHovered(pointer.map { visibleRect.contains($0) } ?? false)
    }

    override func mouseEntered(with event: NSEvent) { setHovered(true) }
    override func mouseExited(with event: NSEvent) { setHovered(false) }

    fileprivate var smokeHeightIsValid: Bool {
        let expected: CGFloat = bottom ? 44 : (style.isItem ? 25 : 32)
        return abs(frame.height - expected) < 0.5
    }

    fileprivate var smokeTitleVisibilityIsValid: Bool {
        showsTitle == !titleLabel.isHidden && toolTip?.isEmpty == false
            && (appLabel == nil || appLabel?.isHidden == !showsTitle)
    }
    fileprivate var smokeShowsTitle: Bool { showsTitle }
    fileprivate var smokeAppNameFits: Bool {
        guard let label = appLabel else { return false }
        return label.frame.width + 1 >= label.intrinsicContentSize.width
    }

    fileprivate var smokeShowsAppName: Bool {
        guard let label = appLabel, !label.isHidden, !titleLabel.isHidden else { return false }
        layoutSubtreeIfNeeded()
        guard bounds.contains(label.frame), label.frame.width > 0, titleLabel.frame.width > 0 else { return false }
        if label.stringValue.hasPrefix("·") {
            return label.frame.minX >= titleLabel.frame.maxX && abs(label.frame.midY - titleLabel.frame.midY) <= 3
        }
        return abs(label.frame.minX - titleLabel.frame.minX) <= 1 && label.frame.midY < titleLabel.frame.midY
    }

    fileprivate var smokeKeyboardPaintIsValid: Bool {
        guard isKeyboardTarget, let layer = highlight.layer else { return false }
        layoutSubtreeIfNeeded()
        let expected = SidebarPaint.selectionRect(in: bounds, bottom: bottom)
        guard (layer.backgroundColor?.alpha ?? 0) >= 0.95,
              layer.cornerCurve == .continuous, layer.cornerRadius == SidebarPaint.selectionRadius(height: rowHeight),
              titleLabel.textColor == .white, activityMark.isHidden,
              highlight.frame.approximatelyEquals(expected) else {
            print("Selection paint mismatch: frame=\(highlight.frame), expected=\(expected), radius=\(layer.cornerRadius), alpha=\(String(describing: layer.backgroundColor?.alpha))")
            return false
        }
        return true
    }

    fileprivate var smokeHoverAppearanceIsValid: Bool {
        guard style.isItem else { return titleLabel.textColor == .secondaryLabelColor }
        let wasHovered = hovered
        defer { setHovered(wasHovered) }
        setHovered(true)
        guard let layer = highlight.layer, let hoverAlpha = layer.backgroundColor?.alpha, hoverAlpha > 0 else { return false }
        setHovered(false)
        guard let idleAlpha = layer.backgroundColor?.alpha else { return false }
        return (selected ? idleAlpha > 0 : idleAlpha == 0)
            && activityMark.isHidden == !selected
            && titleLabel.textColor == .labelColor
            && titleLabel.font == .systemFont(ofSize: 13, weight: selected ? .medium : .regular)
            && layer.cornerCurve == .continuous && layer.cornerRadius == SidebarPaint.selectionRadius(height: rowHeight)
            && isAccessibilitySelected() == selected
    }

    fileprivate func smokeBadgeIsValid(text: String, diameter: CGFloat) -> Bool {
        guard let badgeLabel, !badgeLabel.isHidden else { return false }
        layoutSubtreeIfNeeded()
        // AppKit can give a material-backed row a vibrant appearance distinct from NSApp.
        var matchesRed = false
        effectiveAppearance.performAsCurrentDrawingAppearance {
            matchesRed = badgeLabel.layer?.backgroundColor == NSColor.systemRed.cgColor
        }
        return badgeLabel.stringValue == text && matchesRed
            && badgeWidthConstraint?.constant == diameter
            && badgeHeightConstraint?.constant == diameter
            && badgeTrailingConstraint?.constant == 3
            && badgeTopConstraint?.constant == -3
            && abs(badgeLabel.frame.width - diameter) < 0.01
            && abs(badgeLabel.frame.height - diameter) < 0.01
            && abs((badgeLabel.layer?.bounds.width ?? 0) - diameter) < 0.01
            && abs((badgeLabel.layer?.bounds.height ?? 0) - diameter) < 0.01
            && badgeLabel.layer?.cornerRadius == diameter / 2
            && iconView?.image != nil
    }

    fileprivate var smokeDotBadgeIsValid: Bool {
        guard let badgeLabel, !badgeLabel.isHidden else { return false }
        layoutSubtreeIfNeeded()
        return badgeLabel.stringValue.isEmpty
            && badgeWidthConstraint?.constant == 7
            && badgeHeightConstraint?.constant == 7
            && badgeTrailingConstraint?.constant == 1
            && badgeTopConstraint?.constant == -1
            && abs(badgeLabel.frame.width - 7) < 0.01
            && abs(badgeLabel.frame.height - 7) < 0.01
            && abs((badgeLabel.layer?.bounds.width ?? 0) - 7) < 0.01
            && abs((badgeLabel.layer?.bounds.height ?? 0) - 7) < 0.01
            && badgeLabel.layer?.cornerRadius == 3.5
            && iconView?.image != nil
    }

    fileprivate var smokeBadgeIsHidden: Bool { badgeLabel?.isHidden == true }

    fileprivate var smokeBadgeLayoutDescription: String? {
        badgeLabel.map { "text=\($0.stringValue) shown=\(!$0.isHidden) radius=\($0.layer?.cornerRadius ?? -1) icon=\(iconView?.image != nil) color=\(String(describing: $0.layer?.backgroundColor)) frame=\($0.frame) bounds=\($0.layer?.bounds ?? .zero) constraints=\(badgeWidthConstraint?.constant ?? -1)x\(badgeHeightConstraint?.constant ?? -1)" }
    }

    override func accessibilityPerformPress() -> Bool {
        guard let onClick else { return false }
        onClick()
        return true
    }

    override func mouseDown(with event: NSEvent) {
        mouseDownPoint = convert(event.locationInWindow, from: nil)
        dragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard !dragging, let origin = mouseDownPoint else { return }
        if case .group(let id) = style, id == GroupStore.ungroupedID { return }
        let point = convert(event.locationInWindow, from: nil)
        guard hypot(point.x - origin.x, point.y - origin.y) > 3 else { return }
        if let panel = window as? SidebarPanel, panel.isSwitching && !panel.allowsSwitchingDrag {
            mouseDownPoint = nil
            return
        }
        let item = NSPasteboardItem()
        switch style {
        case .app, .appHeader:
            mouseDownPoint = nil
            return
        case .group(let id): item.setString(id, forType: .openContextsGroup)
        case .window(let id, _): item.setString(id, forType: .openContextsWindow)
        }
        dragging = true
        let draggingItem = NSDraggingItem(pasteboardWriter: item)
        draggingItem.setDraggingFrame(bounds, contents: draggingImage())
        onDraggingChanged(true)
        beginDraggingSession(with: [draggingItem], event: event, source: self)
    }

    override func mouseUp(with event: NSEvent) {
        if !dragging, mouseDownPoint != nil, visibleRect.contains(convert(event.locationInWindow, from: nil)) {
            onClick?()
        }
        mouseDownPoint = nil
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation { .move }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint,
                         operation: NSDragOperation) {
        onDraggingChanged(false)
    }

    private func draggingImage() -> NSImage {
        guard let representation = bitmapImageRepForCachingDisplay(in: bounds) else {
            return NSImage(size: bounds.size)
        }
        cacheDisplay(in: bounds, to: representation)
        let image = NSImage(size: bounds.size)
        image.addRepresentation(representation)
        return image
    }

    private func setHovered(_ hovered: Bool) {
        guard style.isItem, self.hovered != hovered else { return }
        self.hovered = hovered
        updateAppearance()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    fileprivate func updateAppearance() {
        // Resolve dynamic colors against this row, which may be vibrant even
        // when the app's effective appearance is not.
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let paint = SidebarPaint(appearance: effectiveAppearance, keyboard: isKeyboardTarget,
                                     active: selected, hover: hovered)
            highlight.layer?.backgroundColor = paint.fill.cgColor
            highlight.layer?.borderColor = paint.stroke.cgColor
            highlight.layer?.borderWidth = paint.strokeWidth
            activityMark.layer?.backgroundColor = paint.marker.cgColor
            badgeLabel?.layer?.backgroundColor = NSColor.systemRed.cgColor
        }
        activityMark.isHidden = !selected || isKeyboardTarget
        titleLabel.textColor = isKeyboardTarget ? .white : (style.isItem ? .labelColor : .secondaryLabelColor)
        appLabel?.textColor = isKeyboardTarget ? .white : .secondaryLabelColor
        plus?.contentTintColor = isKeyboardTarget ? .white : .secondaryLabelColor
        if style.isItem {
            titleLabel.font = .systemFont(ofSize: 13, weight: (selected || isKeyboardTarget) ? .medium : .regular)
            setAccessibilitySelected(selected)
        }
    }
}

@MainActor
private final class SidebarStackView: NSStackView {
    var onDraggingUpdated: ((NSDraggingInfo) -> NSDragOperation)?
    var onPerformDrag: ((NSDraggingInfo) -> Bool)?
    var onDraggingChanged: ((_ active: Bool, _ restorePreview: Bool) -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.openContextsWindow, .openContextsGroup])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.openContextsWindow, .openContextsGroup])
    }

    override var isFlipped: Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDraggingChanged?(true, false)
        return onDraggingUpdated?(sender) ?? []
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        onDraggingUpdated?(sender) ?? []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        onPerformDrag?(sender) ?? false
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        onDraggingChanged?(false, true)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        onDraggingChanged?(false, false)
    }
}

@MainActor
private final class SidebarScrollView: NSScrollView {
    var horizontalBar = false

    override func scrollWheel(with event: NSEvent) {
        guard horizontalBar, let documentView, documentView.frame.width > contentSize.width else {
            super.scrollWheel(with: event)
            return
        }
        // A conventional vertical mouse wheel should also reach the end of a crowded bar.
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let delta = abs(dx) > abs(dy) ? dx : dy
        var bounds = contentView.bounds
        bounds.origin.x -= delta * (event.hasPreciseScrollingDeltas ? 1 : 40)
        contentView.scroll(to: contentView.constrainBoundsRect(bounds).origin)
        reflectScrolledClipView(contentView)
    }
}

private extension NSPasteboard.PasteboardType {
    static let openContextsWindow = Self("com.opencontexts.window")
    static let openContextsGroup = Self("com.opencontexts.group")
}

private func applicationIconKey(for window: WindowInfo) -> String {
    "\(window.processID):\(window.appID)"
}
