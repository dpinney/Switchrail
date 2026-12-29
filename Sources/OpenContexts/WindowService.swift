import AppKit
import ApplicationServices
import Combine
import OpenContextsCore
import OSLog

@MainActor
final class WindowService: ObservableObject {
    @Published private(set) var windows: [WindowInfo] = []
    @Published private(set) var appBadges: [String: String] = [:]
    @Published private(set) var hasAccessibility = false
    @Published private(set) var fullscreenScreenIDs: Set<UInt32> = []

    @Published private(set) var focusedWindowID: String?
    @Published private(set) var hasCompletedInitialScan = false

    private final class WeakWindow {
        weak var value: NSWindow?
        init(_ value: NSWindow) { self.value = value }
    }

    private final class ClosingCheckDelegate: NSObject, NSWindowDelegate {
        func windowShouldClose(_ sender: NSWindow) -> Bool { false }
    }

    private final class WindowRequest: @unchecked Sendable {
        private let lock = NSLock()
        private var cancelled = false
        var isCancelled: Bool { lock.withLock { cancelled } }
        func cancel() { lock.withLock { cancelled = true } }
    }

    private struct TrackedWindow: @unchecked Sendable {
        let id: String
        let element: AXUIElement
        var info: WindowInfo
        var windowID: CGWindowID? = nil
    }

    // AX may return a new reference to the same window on every read.
    private struct ElementKey: Hashable {
        let element: AXUIElement
        init(_ element: AXUIElement) { self.element = element }
        static func == (lhs: Self, rhs: Self) -> Bool { CFEqual(lhs.element, rhs.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    private struct ApplicationSnapshot: Sendable {
        let processID: pid_t
        let appID: String
        let appName: String
        var hiddenWindowIDs: Set<CGWindowID> = []
    }

    private struct ScanResult: @unchecked Sendable {
        let windows: [TrackedWindow]
        let focusedID: String?
        let fullscreenScreenIDs: Set<UInt32>
        let activeAppIDs: Set<String>
        let badgeReads: [String: DockBadgeRead]?
        var discoveries: [pid_t: WindowSpaces.DiscoveryState] = [:]
        var spaceSnapshot: WindowSpaces.Snapshot?
    }

    private enum AttributeRead<Value> {
        case value(Value)
        case noValue
        case failure(AXError)
    }

    private enum CapabilityProbe {
        case value(WindowTaskCapability)
        case invalidElement
    }

    private let logger = Logger(subsystem: "com.dpinney.Switchrail", category: "windows")
    private var tracked: [TrackedWindow] = []
    private var localWindows: [String: WeakWindow] = [:]
    private var externalFocusedID: String?
    private var timer: Timer?
    private var pendingScan: WindowRequest?
    private var activationTask: Task<Void, Never>?
    private var activationRequest: WindowRequest?
    private var includeAllSpaces = false
    private var discoveries: [pid_t: WindowSpaces.DiscoveryState] = [:]
    private var discoveryPass = 0
    private var spaceSnapshot: WindowSpaces.Snapshot?
    private var lastBadgeScanAt = -Double.infinity
    private var badgeState = DockBadgeState()
    private let scanQueue = DispatchQueue(label: "Switchrail.WindowScan", qos: .userInitiated)
    // A slow app in the inventory or a menu probe must not queue ahead of an explicit switch.
    private let activationQueue = DispatchQueue(label: "Switchrail.WindowActivation", qos: .userInteractive)
    private let closeQueue = DispatchQueue(label: "Switchrail.WindowClose", qos: .userInitiated)
    private var closeProbes: [String: [(Bool) -> Void]] = [:]
    private let commandQueue = DispatchQueue(label: "Switchrail.WindowCommand", qos: .userInitiated)
    private var commandRequests: [String: WindowRequest] = [:]

    private static let historyKey = "hiddenWindowHistory"
    private var hiddenHistory = HiddenWindowHistory()

    func restoreHiddenWindowHistory() {
        let defaults = UserDefaults.standard
        guard let data = defaults.data(forKey: Self.historyKey) else { return }
        defaults.removeObject(forKey: Self.historyKey)
        hiddenHistory = (try? PropertyListDecoder().decode(HiddenWindowHistory.self, from: data)) ?? .init()
    }

    func saveHiddenWindowHistory() {
        var history = HiddenWindowHistory()
        for (pid, windows) in Dictionary(grouping: tracked, by: { $0.info.processID }) {
            guard let app = NSRunningApplication(processIdentifier: pid), app.isHidden,
                  let launchDate = app.launchDate else { continue }
            let ids = Set(windows.compactMap(\.windowID))
            if !ids.isEmpty { history.record(processID: pid, launchDate: launchDate, windowIDs: ids) }
        }
        UserDefaults.standard.set(try? PropertyListEncoder().encode(history), forKey: Self.historyKey)
    }

    func start() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        refresh()
    }

    private func invalidateScan(resetBadges: Bool = true) {
        pendingScan?.cancel()
        pendingScan = nil
        if resetBadges { lastBadgeScanAt = -.infinity }
    }

    private func refreshAfterAction(focused id: String? = nil) {
        // Discard scans begun before or during the action. Keep the slower Dock badge cadence.
        invalidateScan(resetBadges: false)
        if let id, tracked.contains(where: { $0.id == id }) {
            // A new shortcut can arrive before the first post-activation inventory.
            externalFocusedID = id
            publishWindows()
        }
        refresh()
    }

    func stop() {
        invalidateScan()
        cancelActivation()
        cancelWindowCommands()
        timer?.invalidate()
        timer = nil
    }

    private func refresh() {
        guard timer != nil, updateTrust(), pendingScan == nil else { return }

        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontmostPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let applications = NSWorkspace.shared.runningApplications.compactMap { application -> ApplicationSnapshot? in
            guard application.activationPolicy == .regular, application.processIdentifier != ownPID else { return nil }
            let appID = application.bundleIdentifier
                ?? application.bundleURL?.path
                ?? "pid:\(application.processIdentifier)"
            return ApplicationSnapshot(
                processID: application.processIdentifier,
                appID: appID,
                appName: application.localizedName ?? appID,
                hiddenWindowIDs: hiddenHistory.candidates(processID: application.processIdentifier,
                                                          launchDate: application.launchDate,
                                                          isHidden: application.isHidden)
            )
        }
        let now = ProcessInfo.processInfo.systemUptime
        let scanBadges = now - lastBadgeScanAt >= 2
        if scanBadges { lastBadgeScanAt = now }
        let dockPID = scanBadges
            ? NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier
            : nil
        let previous = tracked
        let allSpaces = includeAllSpaces
        let discoveryState = discoveries
        let pass = discoveryPass
        discoveryPass &+= 1
        let request = WindowRequest()
        pendingScan = request
        scanQueue.async { [weak self] in
            guard !request.isCancelled else { return }
            let result = Self.scan(applications: applications, previous: previous,
                                   frontmostPID: frontmostPID,
                                   badgeReads: scanBadges ? dockPID.flatMap(Self.scanDockBadges) : nil,
                                   allSpaces: allSpaces, discoveries: discoveryState, discoveryPass: pass,
                                   request: request)
            Task { @MainActor [weak self] in self?.complete(result, for: request) }
        }
    }

    private func complete(_ result: ScanResult, for request: WindowRequest) {
        // A stopped service or a newer preference change can supersede a scan in flight.
        guard pendingScan === request else { return }
        pendingScan = nil
        apply(result)
    }

    func setIncludeAllSpaces(_ enabled: Bool) {
        guard includeAllSpaces != enabled else { return }
        includeAllSpaces = enabled
        invalidateScan()
        if !enabled { discoveries.removeAll() }
        refresh()
    }

    /// Publishes the current trust state and clears external windows when it is missing.
    private func updateTrust() -> Bool {
        let trusted = AXIsProcessTrusted()
        if hasAccessibility != trusted { hasAccessibility = trusted }
        guard !trusted else { return true }
        invalidateScan()
        cancelActivation()
        cancelWindowCommands()
        if hasCompletedInitialScan { hasCompletedInitialScan = false }
        tracked = []
        discoveries.removeAll()
        spaceSnapshot = nil
        externalFocusedID = nil
        if !fullscreenScreenIDs.isEmpty { fullscreenScreenIDs = [] }
        publishWindows()
        return false
    }

    private func apply(_ result: ScanResult) {
        guard updateTrust() else { return }

        let orderedIDs = Self.mergeOrder(previous: tracked.map(\.id), incoming: result.windows.map(\.id),
                                         focused: result.focusedID)

        externalFocusedID = result.focusedID
        discoveries = result.discoveries
        spaceSnapshot = result.spaceSnapshot

        let byID = Dictionary(uniqueKeysWithValues: result.windows.map { ($0.id, $0) })
        tracked = orderedIDs.compactMap { byID[$0] }
        if fullscreenScreenIDs != result.fullscreenScreenIDs { fullscreenScreenIDs = result.fullscreenScreenIDs }
        badgeState.merge(activeAppIDs: result.activeAppIDs, reads: result.badgeReads)
        if appBadges != badgeState.badges { appBadges = badgeState.badges }
        if !hasCompletedInitialScan { hasCompletedInitialScan = true }
        publishWindows()
    }

    func activate(_ id: String) {
        cancelActivation()
        if let window = localWindows[id]?.value {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.unhide(nil)
            NSApp.activate(ignoringOtherApps: true)
            window.makeKeyAndOrderFront(nil)
            publishWindows()
            refreshAfterAction()
            return
        }
        guard hasAccessibility, let window = tracked.first(where: { $0.id == id }) else { return }
        invalidateScan(resetBadges: false)
        let request = WindowRequest()
        activationRequest = request
        activationTask = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled else { return }
            let task = self.activationTask
            let inputMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { _ in
                request.cancel()
                task?.cancel()
            }
            let localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
                request.cancel()
                task?.cancel()
                return event
            }
            defer {
                if let inputMonitor { NSEvent.removeMonitor(inputMonitor) }
                if let localMonitor { NSEvent.removeMonitor(localMonitor) }
            }
            let raised = await self.raise(window, request: request)
            guard !Task.isCancelled, !request.isCancelled,
                  let application = NSRunningApplication(processIdentifier: window.info.processID) else { return }
            if application.isHidden { application.unhide() }
            let activated = application.activate(options: [.activateIgnoringOtherApps])
            self.refreshAfterAction(focused: raised && (activated || application.isActive) ? id : nil)

            // Space transitions can restore their previous front app after the initial activation.
            if window.info.space?.isCurrent == false, let windowID = window.windowID {
                let knownWindowIDs = Set(self.tracked.compactMap(\.windowID))
                let deadline = ProcessInfo.processInfo.systemUptime + 1.5
                var stableSamples = 0
                for _ in 0..<15 {
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                    guard !Task.isCancelled, !application.isTerminated else { return }
                    guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                    let outcome: (current: Bool, focused: Bool) = await withCheckedContinuation { continuation in
                        self.activationQueue.async {
                            guard !request.isCancelled,
                                  WindowSpaces.query(includeOwners: false)?.space(for: windowID)?.isCurrent == true else {
                                continuation.resume(returning: (false, false))
                                return
                            }
                            let app = AXUIElementCreateApplication(window.info.processID)
                            AXUIElementSetMessagingTimeout(app, 0.2)
                            let focused: AXUIElement? = Self.attribute(kAXFocusedWindowAttribute, of: app)
                            let surfaces = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
                            let topWindowID = surfaces.lazy.compactMap {
                                ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value
                            }.first(where: knownWindowIDs.contains)
                            continuation.resume(returning: (true, focused.flatMap(WindowSpaces.windowID) == windowID && topWindowID == windowID))
                        }
                    }
                    guard !Task.isCancelled, !request.isCancelled, !application.isTerminated else { return }
                    guard ProcessInfo.processInfo.systemUptime < deadline else { break }
                    let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
                    if outcome.current && frontPID == window.info.processID && outcome.focused {
                        // Leave enough time for the delayed Space restoration, then stop polling.
                        stableSamples += 1
                        if stableSamples >= 5 { break }
                        continue
                    }
                    stableSamples = 0
                    guard outcome.current else { continue }
                    application.activate(options: [.activateIgnoringOtherApps])
                    _ = await self.raise(window, request: request)
                    guard !Task.isCancelled, !request.isCancelled else { return }
                    self.invalidateScan(resetBadges: false)
                }
                self.refreshAfterAction(focused: stableSamples > 0 ? id : nil)
            }
        }
    }

    func cancelActivation() {
        activationRequest?.cancel()
        activationTask?.cancel()
    }

    private func raise(_ window: TrackedWindow, request: WindowRequest) async -> Bool {
        let logger = logger
        return await withCheckedContinuation { continuation in
            activationQueue.async {
                var raised = false
                defer { continuation.resume(returning: raised) }
                guard !request.isCancelled else { return }
                let app = AXUIElementCreateApplication(window.info.processID)
                AXUIElementSetMessagingTimeout(app, 0.2)
                AXUIElementSetMessagingTimeout(window.element, 0.2)
                if Self.boolAttribute(kAXMinimizedAttribute, of: window.element) {
                    guard !request.isCancelled else { return }
                    AXUIElementSetAttributeValue(window.element, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                }
                guard !request.isCancelled else { return }
                AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
                guard !request.isCancelled else { return }
                AXUIElementSetAttributeValue(app, kAXFocusedWindowAttribute as CFString, window.element)
                guard !request.isCancelled else { return }
                let result = AXUIElementPerformAction(window.element, kAXRaiseAction as CFString)
                raised = result == .success
                if !raised {
                    logger.error("Failed to raise window \(window.id, privacy: .public): AX error \(result.rawValue)")
                }
            }
        }
    }

    private func cancelWindowCommands() {
        commandRequests.values.forEach { $0.cancel() }
        commandRequests.removeAll()
    }

    /// Unlike a command on a Switch Rail row, this targets the frontmost window directly.
    /// The last inventory can be a fraction of a second behind a click or an app switch.
    func shrinkActiveWindow(owner: pid_t) {
        if owner == ProcessInfo.processInfo.processIdentifier {
            guard let key = NSApp.keyWindow, localWindows.values.contains(where: { $0.value === key }) else { return }
            _ = WindowCommand.shrink(key)
            return
        }
        guard hasAccessibility, NSWorkspace.shared.frontmostApplication?.processIdentifier == owner,
              let expected = Self.onScreenWindowFrames(only: owner)[owner]?.first?.id else { return }
        let displays = WindowCommand.Display.current()
        // A request per press, serialized with other AX commands. Read the new size only
        // after the previous press finishes, and never retarget a pending press.
        let id = UUID().uuidString
        let request = WindowRequest()
        commandRequests[id] = request
        commandQueue.async { [weak self] in
            Self.shrinkFocusedWindow(owner: owner, expected: expected, displays: displays, request: request)
            DispatchQueue.main.async { [weak self] in self?.commandRequests.removeValue(forKey: id) }
        }
    }

    nonisolated private static func shrinkFocusedWindow(owner: pid_t, expected: CGWindowID,
                                                       displays: [WindowCommand.Display], request: WindowRequest) {
        NSLog("AX step 0")
        guard !request.isCancelled, AXIsProcessTrusted() else { return }
        NSLog("AX step 1")
        let app = AXUIElementCreateApplication(owner)
        AXUIElementSetMessagingTimeout(app, 0.2)
        NSLog("AX step 2")
        guard let window: AXUIElement = attribute(kAXFocusedWindowAttribute, of: app) else { return }
        NSLog("AX step 3")
        AXUIElementSetMessagingTimeout(window, 0.2)
        var pid: pid_t = 0
        // The window-number API is optional. Always check the live AX focus again before writing.
        NSLog("AX step 4")
        if let actual = WindowSpaces.windowID(of: window), actual != expected { return }
        NSLog("AX step 5")
        guard AXUIElementGetPid(window, &pid) == .success, pid == owner,
              let role: String = attribute(kAXRoleAttribute, of: window), role == kAXWindowRole,
              !boolAttribute(kAXModalAttribute, of: window),
              !boolAttribute("AXFullScreen", of: window),
              !boolAttribute(kAXMinimizedAttribute, of: window) else { return }
        NSLog("AX step 6")
        if let subrole: String = attribute(kAXSubroleAttribute, of: window),
           subrole != kAXStandardWindowSubrole && subrole != kAXUnknownSubrole { return }
        NSLog("AX step 7")
        guard writable(kAXPositionAttribute, on: window), writable(kAXSizeAttribute, on: window),
              let original = frame(of: window),
              let visible = WindowCommand.Display.visibleFrame(for: original, in: displays),
              let plan = WindowShrink(frame: original, visible: visible),
              boolAttribute(kAXFrontmostAttribute, of: app),
              let focused: AXUIElement = attribute(kAXFocusedWindowAttribute, of: app),
              CFEqual(window, focused) else { return }

        NSLog("AX step 8")
        func write(_ key: String, _ value: AXValue?) -> Bool {
            guard let value, !request.isCancelled else { return false }
            return AXUIElementSetAttributeValue(window, key as CFString, value) == .success
        }
        NSLog("AX step 9")
        _ = plan.apply(resize: { size in
            var size = size
            return write(kAXSizeAttribute, AXValueCreate(.cgSize, &size))
        }, readFrame: { frame(of: window) }, move: { origin in
            var origin = origin
            return write(kAXPositionAttribute, AXValueCreate(.cgPoint, &origin))
        })
    }

    nonisolated private static func writable(_ key: String, on element: AXUIElement) -> Bool {
        var flag = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, key as CFString, &flag) == .success && flag.boolValue
    }

    /// Bind the request to the selected AX element, never to whichever app has focus when it runs.
    func perform(_ command: WindowCommand, id: String, completion: @escaping (Bool) -> Void) {
        if let window = localWindows[id]?.value {
            cancelActivation()
            let success = command.perform(on: window)
            publishWindows()
            refreshAfterAction()
            completion(success)
            return
        }
        guard hasAccessibility, commandRequests[id] == nil,
              let window = tracked.first(where: { $0.id == id }) else { completion(false); return }
        cancelActivation()
        invalidateScan(resetBadges: false)
        let displays = command.changesFrame ? WindowCommand.Display.current() : []
        let request = WindowRequest()
        commandRequests[id] = request
        commandQueue.async { [weak self] in
            let success = Self.perform(command, on: window, displays: displays, request: request)
            DispatchQueue.main.async { [weak self] in
                guard let self, self.commandRequests[id] === request else { completion(false); return }
                self.commandRequests.removeValue(forKey: id)
                self.refreshAfterAction()
                completion(success)
            }
        }
    }

    nonisolated private static func perform(_ command: WindowCommand, on window: TrackedWindow,
                                           displays: [WindowCommand.Display], request: WindowRequest) -> Bool {
        let element = window.element
        var owner: pid_t = 0
        guard !request.isCancelled, AXIsProcessTrusted(),
              AXUIElementGetPid(element, &owner) == .success, owner == window.info.processID else { return false }
        AXUIElementSetMessagingTimeout(element, 0.2)
        if let expected = window.windowID, let actual = WindowSpaces.windowID(of: element),
           actual != expected { return false }

        func set(_ key: String, _ value: CFTypeRef) -> Bool {
            !request.isCancelled && AXUIElementSetAttributeValue(element, key as CFString, value) == .success
        }

        switch command {
        case .minimize, .restore:
            guard let state: NSNumber = attribute(kAXMinimizedAttribute, of: element) else { return false }
            let minimize = command == .minimize
            if state.boolValue == minimize { return true }
            guard !minimize || !boolAttribute("AXFullScreen", of: element),
                  writable(kAXMinimizedAttribute, on: element) else { return false }
            return set(kAXMinimizedAttribute, NSNumber(value: minimize))
        case .fullscreen:
            guard !boolAttribute(kAXMinimizedAttribute, of: element),
                  let full: NSNumber = attribute("AXFullScreen", of: element),
                  writable("AXFullScreen", on: element) else { return false }
            return set("AXFullScreen", NSNumber(value: !full.boolValue))
        case .zoom:
            guard !boolAttribute("AXFullScreen", of: element),
                  !boolAttribute(kAXMinimizedAttribute, of: element),
                  let button: AXUIElement = attribute(kAXZoomButtonAttribute, of: element)
                    ?? attribute("AXFullScreenButton", of: element) else { return false }
            AXUIElementSetMessagingTimeout(button, 0.2)
            var actions: CFArray?
            var buttonPID: pid_t = 0
            guard AXUIElementGetPid(button, &buttonPID) == .success, buttonPID == owner,
                  boolAttribute(kAXEnabledAttribute, of: button),
                  AXUIElementCopyActionNames(button, &actions) == .success,
                  let names = actions as? [String] else { return false }
            // A modern green button defaults to Full Screen. Invoke Zoom explicitly.
            let role: String? = attribute(kAXSubroleAttribute, of: button)
            let action = names.contains("AXZoomWindow") ? "AXZoomWindow" : kAXPressAction
            guard (action != kAXPressAction || role == kAXZoomButtonSubrole),
                  names.contains(action), !request.isCancelled else { return false }
            return AXUIElementPerformAction(button, action as CFString) == .success
        case .leftHalf, .rightHalf, .center:
            guard !boolAttribute("AXFullScreen", of: element),
                  !boolAttribute(kAXMinimizedAttribute, of: element),
                  let original = frame(of: element),
                  var target = command.destination(for: original, displays: displays),
                  writable(kAXPositionAttribute, on: element) else { return false }
            let resize = target.size != original.size
            func setSize(_ size: CGSize) -> Bool {
                var value = size
                guard let sizeValue = AXValueCreate(.cgSize, &value) else { return false }
                return set(kAXSizeAttribute, sizeValue)
            }
            if resize {
                guard writable(kAXSizeAttribute, on: element), setSize(target.size) else { return false }
                if let accepted = frame(of: element), !accepted.isEmpty, accepted.size != target.size,
                   let adjusted = command.destination(for: original, displays: displays, constrainedSize: accepted.size) {
                    target = adjusted
                }
            }
            var origin = target.origin
            guard let point = AXValueCreate(.cgPoint, &origin), set(kAXPositionAttribute, point) else {
                if resize { _ = setSize(original.size) }
                return false
            }
            return true
        }
    }

    func canClose(_ id: String, completion: @escaping (Bool) -> Void) {
        if let window = localWindows[id]?.value {
            completion(window.standardWindowButton(.closeButton)?.isEnabled == true)
            return
        }
        guard hasAccessibility, let window = tracked.first(where: { $0.id == id }) else {
            completion(false)
            return
        }
        // Coalesce repeated menu validation. Only query windows with an open menu.
        if closeProbes[id] != nil {
            closeProbes[id]?.append(completion)
            return
        }
        closeProbes[id] = [completion]
        closeQueue.async { [weak self] in
            let enabled = Self.closeButton(of: window.element) != nil
            RunLoop.main.perform(inModes: [.common]) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let valid = enabled && self.hasAccessibility && self.tracked.contains { $0.id == id }
                    self.closeProbes.removeValue(forKey: id)?.forEach { $0(valid) }
                }
            }
        }
    }

    func close(_ id: String) {
        if let window = localWindows[id]?.value {
            guard window.standardWindowButton(.closeButton)?.isEnabled == true else { return }
            window.performClose(nil)
            publishWindows()
            refreshAfterAction()
            return
        }
        guard hasAccessibility, let window = tracked.first(where: { $0.id == id }) else { return }
        invalidateScan(resetBadges: false)
        closeQueue.async { [weak self] in
            // Never act on the old menu probe. Revalidate the exact target immediately before pressing.
            guard let button = Self.closeButton(of: window.element) else { return }
            let result = AXUIElementPerformAction(button, kAXPressAction as CFString)
            if result != .success {
                self?.logger.error("Failed to close window \(id, privacy: .public): AX error \(result.rawValue)")
            }
            Task { @MainActor [weak self] in self?.refreshAfterAction() }
        }
    }

    nonisolated private static func closeButton(of element: AXUIElement) -> AXUIElement? {
        AXUIElementSetMessagingTimeout(element, 0.2)
        guard let button: AXUIElement = attribute(kAXCloseButtonAttribute, of: element) else { return nil }
        AXUIElementSetMessagingTimeout(button, 0.2)
        return boolAttribute(kAXEnabledAttribute, of: button) ? button : nil
    }

    func registerLocalWindow(_ window: NSWindow, id: String) {
        localWindows[id] = WeakWindow(window)
        publishWindows()
    }

    func unregisterLocalWindow(id: String) {
        localWindows.removeValue(forKey: id)
        publishWindows()
    }

    static func selfCheck() -> Bool {
        _ = NSApplication.shared
        guard orderingSelfCheck(), closingSelfCheck(), fullscreenSelfCheck() else { return false }
        let service = WindowService()
        let id = "local:self-check"
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Settings"
        service.registerLocalWindow(window, id: id)
        guard service.windows.map(\.id) == [id] else { return false }
        service.registerLocalWindow(window, id: id)
        guard service.windows.filter({ $0.id == id }).count == 1 else { return false }
        service.unregisterLocalWindow(id: id)
        service.apply(ScanResult(windows: [], focusedID: nil, fullscreenScreenIDs: [],
                                 activeAppIDs: [], badgeReads: nil))
        guard !service.windows.contains(where: { $0.id == id }) else { return false }
        service.registerLocalWindow(window, id: id)
        guard service.windows.filter({ $0.id == id }).count == 1,
              AXIsProcessTrusted(),
              let dockPID = NSRunningApplication.runningApplications(
                  withBundleIdentifier: "com.apple.dock"
              ).first?.processIdentifier,
              let reads = scanDockBadges(processID: dockPID), !reads.isEmpty else { return false }
        let readable = reads.values.filter {
            if case .value = $0 { return true }
            return false
        }.count
        let badged = reads.values.filter {
            if case let .value(raw) = $0 { return DockBadgeState.displayValue(raw) != nil }
            return false
        }.count
        FileHandle.standardError.write(Data(
            "Dock badge self-check: mapped=\(reads.count) readable=\(readable) badged=\(badged)\n".utf8
        ))
        return true
    }

    static func closingSelfCheck() -> Bool {
        _ = NSApplication.shared
        let service = WindowService()
        let windows = (0..<2).map { _ in
            NSWindow(contentRect: NSRect(x: 100, y: 100, width: 200, height: 100),
                     styleMask: [.titled, .closable], backing: .buffered, defer: false)
        }
        defer { windows.forEach { $0.close() } }
        for (index, window) in windows.enumerated() {
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            service.registerLocalWindow(window, id: "close-\(index)")
        }
        // Exercise the same ID routing as sidebar commands, with two distinct app-owned windows.
        let neighborFrame = windows[1].frame
        var actions: [Bool] = []
        service.perform(.center, id: "missing") { actions.append($0) }
        service.perform(.leftHalf, id: "close-0") { actions.append($0) } // fixed-size window
        service.perform(.center, id: "close-0") { actions.append($0) }
        guard actions == [false, false, true], windows[1].frame == neighborFrame,
              windows[0].frame.size == neighborFrame.size else { return false }
        var closeEnabled: Bool?
        service.canClose("close-0") { closeEnabled = $0 }
        guard windows.allSatisfy(\.isVisible), closeEnabled == true else { return false }
        service.canClose("missing") { closeEnabled = $0 }
        guard closeEnabled == false else { return false }
        service.close("missing")
        service.close("close-0")
        guard !windows[0].isVisible, windows[1].isVisible else { return false }
        windows[1].standardWindowButton(.closeButton)?.isEnabled = false
        service.close("close-1")
        closeEnabled = nil
        service.canClose("close-1") { closeEnabled = $0 }
        guard closeEnabled == false, windows[1].isVisible else { return false }
        windows[1].standardWindowButton(.closeButton)?.isEnabled = true
        let delegate = ClosingCheckDelegate()
        windows[1].delegate = delegate
        return withExtendedLifetime(delegate) {
            service.close("close-1")
            return windows[1].isVisible
        }
    }

    static func orderingSelfCheck() -> Bool {
        _ = NSApplication.shared
        let service = WindowService()
        var samples = ["A", "B", "C", "D"].map { id in
            TrackedWindow(id: id, element: AXUIElementCreateApplication(0),
                          info: WindowInfo(id: id, appID: "self-check", appName: "Self-check",
                                           title: id, processID: 0))
        }
        for (step, sample) in [
            ([0, 1, 2], "A", ["A", "B", "C"]),
            ([1, 0, 2], "B", ["B", "A", "C"]),
            ([0, 1, 2], "A", ["A", "B", "C"]),
            ([3, 2, 1, 0], "A", ["A", "B", "C", "D"]),
            ([3, 2, 0], "C", ["C", "A", "D"])
        ].enumerated() {
            let (ids, focus, expected) = sample
            if step == 1 {
                samples[1].info = WindowInfo(id: "B", appID: "self-check", appName: "Self-check",
                                            title: "Updated B", documentURL: "file:///B", processID: 0)
            }
            service.apply(ScanResult(windows: ids.map { samples[$0] }, focusedID: focus,
                                     fullscreenScreenIDs: [], activeAppIDs: [], badgeReads: nil))
            guard service.tracked.map(\.id) == expected,
                  service.windows.map(\.id) == expected,
                  service.focusedWindowID == focus,
                  service.windows == expected.compactMap({ id in samples.first { $0.id == id }?.info })
            else { return false }
        }
        return true
    }

    static func focusSelfCheck() -> Bool {
        _ = NSApplication.shared
        guard inventorySelfCheck() else { return false }
        let service = WindowService()
        service.tracked = [TrackedWindow(id: "A", element: AXUIElementCreateApplication(0),
                                        info: WindowInfo(id: "A", appID: "check", appName: "Check",
                                                         title: "A", processID: 0))]
        var updates: [String?] = []
        let subscription = service.$focusedWindowID.sink { updates.append($0) }
        defer { subscription.cancel() }
        for focus in ["A", nil, "A"] {
            service.externalFocusedID = focus
            service.publishWindows()
            guard service.focusedWindowID == focus, service.windows.map(\.id) == ["A"] else { return false }
        }
        return updates == [nil, "A", nil, "A"]
    }

    private static func inventorySelfCheck() -> Bool {
        let service = WindowService()
        let old = WindowRequest()
        let active = WindowRequest()
        let empty = ScanResult(windows: [], focusedID: nil, fullscreenScreenIDs: [], activeAppIDs: [], badgeReads: nil)
        service.pendingScan = old
        service.setIncludeAllSpaces(true)
        guard old.isCancelled, service.pendingScan == nil else { return false }
        service.pendingScan = active
        service.complete(empty, for: old)
        guard service.pendingScan === active else { return false }
        service.stop()
        guard active.isCancelled, service.pendingScan == nil else { return false }

        let first = CGRect(x: 0, y: 0, width: 100, height: 200)
        let second = CGRect(x: 1920, y: 0, width: 600, height: 500)
        let surfaces = [Surface(id: 1, frame: first), Surface(id: 2, frame: second)]
        guard preferredFrame(in: surfaces, focused: 2) == second,
              preferredFrame(in: surfaces, focused: 3) == first else { return false }

        let beforeSwitch = WindowRequest()
        service.pendingScan = beforeSwitch
        service.tracked = ["first", "second"].map { id in
            TrackedWindow(id: id, element: AXUIElementCreateApplication(0),
                          info: WindowInfo(id: id, appID: "check", appName: "Check", title: id, processID: 0),
                          windowID: id == "first" ? 1 : 2)
        }
        service.externalFocusedID = "first"
        service.refreshAfterAction(focused: "second")
        service.complete(empty, for: beforeSwitch)
        guard beforeSwitch.isCancelled, service.focusedWindowID == "second",
              service.windows.first?.id == "second" else { return false }
        let beforeClose = WindowRequest()
        service.pendingScan = beforeClose
        service.refreshAfterAction()
        guard beforeClose.isCancelled else { return false }

        // Check the linear merge against the former reference algorithm, including disappeared IDs.
        let previous = (0..<200).map { "window-\($0)" }
        let incoming = (10..<210).reversed().map { "window-\($0)" }
        func measure(_ merge: (String) -> [String]) -> ([[String]], Double) {
            let start = ProcessInfo.processInfo.systemUptime
            let results = incoming.prefix(50).map(merge)
            return (results, (ProcessInfo.processInfo.systemUptime - start) * 1_000)
        }
        let reference = measure { focused in
            let valid = Set(incoming)
            var order = previous.filter(valid.contains)
            order += incoming.filter { !order.contains($0) }
            if let index = order.firstIndex(of: focused) {
                order.remove(at: index)
                order.insert(focused, at: 0)
            }
            return order
        }
        let updated = measure { mergeOrder(previous: previous, incoming: incoming, focused: $0) }
        print("Window order (50 merges of 200 windows, ms) reference=\(reference.1) indexed=\(updated.1)")
        return reference.0 == updated.0
    }

    static func spacesSelfCheck() -> Bool {
        guard AXIsProcessTrusted(), let topology = WindowSpaces.query() else { return false }
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let applications = NSWorkspace.shared.runningApplications.compactMap { app -> ApplicationSnapshot? in
            guard app.activationPolicy == .regular, app.processIdentifier != ownPID else { return nil }
            let id = app.bundleIdentifier ?? "pid:\(app.processIdentifier)"
            return ApplicationSnapshot(processID: app.processIdentifier, appID: id, appName: app.localizedName ?? id)
        }
        var previous: [TrackedWindow] = []
        var discoveryState: [pid_t: WindowSpaces.DiscoveryState] = [:]
        for pass in 0..<30 {
            let result = scan(applications: applications, previous: previous,
                              frontmostPID: NSWorkspace.shared.frontmostApplication?.processIdentifier,
                              badgeReads: nil, allSpaces: true, discoveries: discoveryState, discoveryPass: pass)
            previous = result.windows
            discoveryState = result.discoveries
        }
        let counts = Dictionary(grouping: previous, by: { $0.info.space?.index ?? 0 }).mapValues(\.count)
        let known = Set(previous.compactMap(\.windowID))
        let missing = topology.owners.filter { id, pid in
            applications.contains { $0.processID == pid } && topology.space(for: id)?.isCurrent == false && !known.contains(id)
        }
        print("Space inventory: spaces=\(topology.spaces.count) windowsByDesktop=\(counts) unresolvedOtherSpaceSurfaces=\(missing.count)")
        if let sample = previous.first(where: { !$0.info.isOnCurrentSpace }), let id = sample.windowID {
            var state = WindowSpaces.DiscoveryState()
            var found = false
            for _ in 0..<30 where !found {
                found = !WindowSpaces.discoverWindows(pid: sample.info.processID, targets: [id], state: &state).isEmpty
            }
            print("Other-space AX lookup: resolved=\(found) cursor=\(state.cursor)")
            guard found else { return false }
            state.cursor = UInt64.max / 2
            guard !WindowSpaces.discoverWindows(pid: sample.info.processID, targets: [id], state: &state).isEmpty,
                  state.cursor == UInt64.max / 2 else { return false }
            state.windows = [:]
            state.unresolved = []
            _ = WindowSpaces.discoverWindows(pid: sample.info.processID, targets: [id], state: &state)
            guard state.cursor < UInt64.max / 2 else { return false }
        }
        return !topology.spaces.filter(\.isCurrent).isEmpty && !previous.isEmpty
    }

    static func activationSelfCheck(appID: String, simulateRestoration: Bool, simulateCancellation: Bool = false) async -> Bool {
        guard AXIsProcessTrusted(), let app = NSRunningApplication.runningApplications(withBundleIdentifier: appID).first else { return false }
        let apps = [ApplicationSnapshot(processID: app.processIdentifier, appID: appID, appName: appID)]
        var result = scan(applications: apps, previous: [], frontmostPID: nil, badgeReads: nil, allSpaces: true)
        for pass in 1..<30 where result.windows.isEmpty {
            result = scan(applications: apps, previous: result.windows, frontmostPID: nil,
                          badgeReads: nil, allSpaces: true, discoveries: result.discoveries, discoveryPass: pass)
        }
        guard (simulateCancellation ? result.windows.count >= 2 : result.windows.count == 1), var target = result.windows.first else {
            print("Activation check requires \(simulateCancellation ? "two or more" : "exactly one") eligible windows; found \(result.windows.count)")
            return false
        }
        let service = WindowService()
        service.hasAccessibility = true
        var restorationWindow: NSWindow?
        var restorationTask: Task<Void, Never>?
        var restorationObserved = false
        defer { restorationTask?.cancel(); restorationWindow?.orderOut(nil); service.stop() }
        if simulateRestoration {
            guard let space = target.info.space, space.isCurrent else { return false }
            target.info.space = WindowSpace(id: space.id, index: space.index, isCurrent: false)
            result = ScanResult(windows: [target], focusedID: nil, fullscreenScreenIDs: [],
                                activeAppIDs: [appID], badgeReads: nil)
            let window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 240, height: 120),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.title = "Activation regression check"
            restorationWindow = window
            restorationTask = Task { @MainActor in
                for _ in 0..<50 {
                    do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
                    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == target.info.processID else { continue }
                    try? await Task.sleep(for: .milliseconds(350))
                    NSApp.activate(ignoringOtherApps: true)
                    window.makeKeyAndOrderFront(nil)
                    for _ in 0..<10 {
                        try? await Task.sleep(for: .milliseconds(5))
                        if NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() {
                            restorationObserved = true
                            return
                        }
                    }
                    return
                }
            }
        }
        service.apply(result)
        if simulateCancellation {
            guard let newer = result.windows.last, newer.id != target.id else { return false }
            service.activate(newer.id)
            await service.activationTask?.value
            let appElement = AXUIElementCreateApplication(newer.info.processID)
            let before: AXUIElement? = attribute(kAXFocusedWindowAttribute, of: appElement)
            guard before.flatMap(WindowSpaces.windowID) == newer.windowID,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == newer.info.processID else { return false }
            let gate = DispatchSemaphore(value: 0)
            service.activationQueue.async { gate.wait() }
            service.activate(target.id)
            try? await Task.sleep(for: .milliseconds(50))
            service.cancelActivation()
            gate.signal()
            await service.activationTask?.value
            let focused: AXUIElement? = attribute(kAXFocusedWindowAttribute, of: appElement)
            let preserved = focused.flatMap(WindowSpaces.windowID) == newer.windowID
                && NSWorkspace.shared.frontmostApplication?.processIdentifier == newer.info.processID
            print("Cancelled queued activation preserved the newer window=\(preserved)")
            return preserved
        }
        print("Activation target: pid=\(target.info.processID) wid=\(target.windowID ?? 0) crossSpace=\(!target.info.isOnCurrentSpace)")
        service.activate(target.id)
        try? await Task.sleep(for: .seconds(2))
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let focused: AXUIElement? = attribute(kAXFocusedWindowAttribute, of: AXUIElementCreateApplication(target.info.processID))
        let focusedID = focused.flatMap(WindowSpaces.windowID)
        let current = WindowSpaces.query()?.space(for: target.windowID)?.isCurrent == true
        let onScreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let frontWindow = onScreen.first { ($0[kCGWindowLayer as String] as? Int) == 0 }
        let frontWindowID = (frontWindow?[kCGWindowNumber as String] as? NSNumber)?.uint32Value
        let frontWindowPID = (frontWindow?[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value
        print("Activation outcome: front=\(front ?? 0) focused=\(focusedID ?? 0) topWindow=\(frontWindowID ?? 0) targetDesktopCurrent=\(current)")
        if simulateRestoration { print("Simulated Space focus restoration observed=\(restorationObserved)") }
        return (!simulateRestoration || restorationObserved) && front == target.info.processID && focusedID == target.windowID && frontWindowPID == target.info.processID && current
    }

    // Preserve MRU order among surviving windows, then append newcomers in scan order.
    private static func mergeOrder(previous: [String], incoming: [String], focused: String?) -> [String] {
        var remaining = Set(incoming)
        var order: [String] = []
        order.reserveCapacity(incoming.count)
        if let focused, remaining.remove(focused) != nil { order.append(focused) }
        for id in previous where remaining.remove(id) != nil { order.append(id) }
        if !remaining.isEmpty {
            for id in incoming where remaining.remove(id) != nil { order.append(id) }
        }
        return order
    }

    private func publishWindows() {
        localWindows = localWindows.filter { $0.value.value != nil }
        let localInfos = localWindows.compactMap { id, reference -> WindowInfo? in
            guard let window = reference.value else { return nil }
            let appID = Bundle.main.bundleIdentifier ?? "Switchrail"
            let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? "Switchrail"
            return WindowInfo(id: id, appID: appID, appName: appName, title: window.title,
                              processID: ProcessInfo.processInfo.processIdentifier,
                              space: spaceSnapshot?.space(for: CGWindowID(exactly: window.windowNumber)))
        }
        let allInfos = tracked.map(\.info) + localInfos
        let byID = Dictionary(uniqueKeysWithValues: allInfos.map { ($0.id, $0) })
        let localFocusedID = NSApp.isActive
            ? localWindows.first { $0.value.value?.isKeyWindow == true }?.key
            : nil
        let focusedID = localFocusedID ?? externalFocusedID
        if focusedWindowID != focusedID { focusedWindowID = focusedID }
        let orderedIDs = Self.mergeOrder(previous: windows.map(\.id), incoming: allInfos.map(\.id), focused: focusedID)
        let published = orderedIDs.compactMap { byID[$0] }
        if windows != published { windows = published }
    }

    nonisolated private static func scan(
        applications: [ApplicationSnapshot],
        previous: [TrackedWindow],
        frontmostPID: pid_t?,
        badgeReads: [String: DockBadgeRead]?,
        allSpaces: Bool = false, discoveries: [pid_t: WindowSpaces.DiscoveryState] = [:], discoveryPass: Int = 0,
        request: WindowRequest? = nil
    ) -> ScanResult {
        var discovered: [TrackedWindow] = []
        var focusedElement: AXUIElement?
        let previousByPID = Dictionary(grouping: previous, by: { $0.info.processID })
        let activePIDs = Set(applications.map(\.processID))
        let topology = WindowSpaces.query()
        var discoveryState = discoveries.filter { pid, _ in activePIDs.contains(pid) }
        for pid in Array(discoveryState.keys) {
            guard var state = discoveryState[pid] else { continue }
            state.windows = state.windows.filter { id, _ in topology?.owners[id] == pid }
            discoveryState[pid] = state
        }
        let knownIDs = Set(previous.compactMap(\.windowID)).union(discoveryState.values.flatMap { $0.windows.keys })
        var missingOwners = Set<pid_t>()
        if let topology {
            for (id, pid) in topology.owners where topology.space(for: id)?.isCurrent == false {
                if !knownIDs.contains(id) { missingOwners.insert(pid) }
            }
        }
        let pendingPIDs = applications.map(\.processID).filter { missingOwners.contains($0) }
        let discoveryPID = allSpaces && !pendingPIDs.isEmpty ? pendingPIDs[discoveryPass % pendingPIDs.count] : nil

        for application in applications {
            if request?.isCancelled == true { break }
            let previousWindows = previousByPID[application.processID] ?? []
            let appElement = AXUIElementCreateApplication(application.processID)
            AXUIElementSetMessagingTimeout(appElement, 0.2)
            let appWindowsRead: AttributeRead<[AXUIElement]> = readAttribute(kAXWindowsAttribute, of: appElement)
            var appWindows: [AXUIElement]
            switch appWindowsRead {
            case let .value(windows):
                appWindows = windows
            case .failure(.invalidUIElement):
                appWindows = []
            case .noValue, .failure:
                discovered.append(contentsOf: previousWindows.map {
                    var cached = $0
                    cached.info.space = topology?.space(for: cached.windowID) ?? cached.info.space
                    return cached
                })
                continue
            }
            let focused: AXUIElement? = attribute(kAXFocusedWindowAttribute, of: appElement)
            if application.processID == frontmostPID { focusedElement = focused }
            if let focused { appWindows.append(focused) }
            if let main: AXUIElement = attribute(kAXMainWindowAttribute, of: appElement) { appWindows.append(main) }
            for window in previousWindows {
                guard let id = window.windowID, topology?.membership[id] != nil else { continue }
                appWindows.append(window.element)
            }
            // Focused, main and previously tracked windows usually overlap the AX window list.
            // Deduplicate before the first IPC call, then reuse the resulting IDs for eligibility.
            var seen = Set<ElementKey>()
            appWindows = appWindows.filter { seen.insert(ElementKey($0)).inserted }
            let known = Dictionary(uniqueKeysWithValues: previousWindows.map { (ElementKey($0.element), $0) })
            var probedIDs = [ElementKey: CGWindowID]()
            let probing = application.processID == discoveryPID && topology != nil
            if probing, let topology {
                for element in appWindows {
                    let key = ElementKey(element)
                    if let id = known[key]?.windowID ?? WindowSpaces.windowID(of: element) {
                        probedIDs[key] = id
                    }
                }
                let publishedIDs = Set(probedIDs.values)
                let targets = Set(topology.owners.compactMap { id, pid in
                    pid == application.processID && !publishedIDs.contains(id)
                        && topology.space(for: id)?.isCurrent == false ? id : nil
                })
                var state = discoveryState[application.processID, default: WindowSpaces.DiscoveryState()]
                _ = WindowSpaces.discoverWindows(pid: application.processID, targets: targets, state: &state)
                discoveryState[application.processID] = state
            }
            if let state = discoveryState[application.processID] {
                for (id, element) in state.windows {
                    let key = ElementKey(element)
                    if seen.insert(key).inserted { appWindows.append(element) }
                    probedIDs[key] = id
                }
            }

            for element in appWindows {
                if request?.isCancelled == true { break }
                let key = ElementKey(element)
                AXUIElementSetMessagingTimeout(element, 0.2)
                let existing = known[key]
                let roleState: WindowCandidateState
                let roleRead: AttributeRead<String> = readAttribute(kAXRoleAttribute, of: element)
                switch roleRead {
                case let .value(role):
                    if role == kAXWindowRole {
                        let subroleRead: AttributeRead<String> = readAttribute(kAXSubroleAttribute, of: element)
                        switch subroleRead {
                        case let .value(subrole): roleState = .attributes(role: role, subrole: subrole)
                        case .noValue: roleState = .attributes(role: role, subrole: nil)
                        case let .failure(error):
                            roleState = error == .invalidUIElement ? .notListed : .attributeReadFailed
                        }
                    } else {
                        roleState = .attributes(role: role, subrole: nil)
                    }
                case .noValue:
                    roleState = .missingRole
                case let .failure(error):
                    roleState = error == .invalidUIElement ? .notListed : .attributeReadFailed
                    if error == .invalidUIElement, var state = discoveryState[application.processID] {
                        state.windows = state.windows.filter { !CFEqual($0.value, element) }
                        discoveryState[application.processID] = state
                    }
                }

                let title: String
                let titleRead: AttributeRead<String> = readAttribute(kAXTitleAttribute, of: element)
                switch titleRead {
                case let .value(value):
                    title = value
                case .noValue:
                    title = ""
                case .failure(.invalidUIElement):
                    continue
                case .failure:
                    guard let existing else { continue }
                    title = existing.info.title
                }

                let document: String?
                let documentRead: AttributeRead<String> = readAttribute(kAXDocumentAttribute, of: element)
                switch documentRead {
                case let .value(value):
                    document = value
                case .failure(.invalidUIElement):
                    continue
                case .failure:
                    guard let existing else { continue }
                    document = existing.info.documentURL
                case .noValue:
                    let urlRead: AttributeRead<URL> = readAttribute(kAXURLAttribute, of: element)
                    switch urlRead {
                    case let .value(value):
                        document = value.absoluteString
                    case .noValue:
                        document = nil
                    case .failure(.invalidUIElement):
                        continue
                    case .failure:
                        guard let existing else { continue }
                        document = existing.info.documentURL
                    }
                }

                let hasTitle = !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let hasDocument = document?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                let isModal: Bool
                let modalStatusUnknown: Bool
                let modalRead: AttributeRead<Bool> = readAttribute(kAXModalAttribute, of: element)
                switch modalRead {
                case let .value(value):
                    isModal = value
                    modalStatusUnknown = false
                case .noValue:
                    isModal = false
                    modalStatusUnknown = roleState == .attributes(role: "AXWindow", subrole: "AXDialog")
                        || roleState == .attributes(role: "AXWindow", subrole: "AXSystemDialog")
                case .failure(.invalidUIElement):
                    continue
                case .failure:
                    isModal = false
                    modalStatusUnknown = true
                }

                let taskCapability: WindowTaskCapability
                switch probeTaskCapability(of: element) {
                case let .value(value):
                    taskCapability = modalStatusUnknown && value == .unsupported ? .readFailed : value
                case .invalidElement:
                    continue
                }

                var windowID = existing?.windowID ?? probedIDs[key]
                if windowID == nil, !probing, !application.hiddenWindowIDs.isEmpty {
                    windowID = WindowSpaces.windowID(of: element)
                }
                guard WindowEligibilityPolicy.shouldInclude(
                    roleState,
                    hasTitle: hasTitle,
                    hasDocument: hasDocument,
                    isModal: isModal,
                    modalStatusUnknown: modalStatusUnknown,
                    taskCapability: taskCapability,
                    previouslyTracked: existing != nil,
                    matchesHiddenWindow: windowID.map(application.hiddenWindowIDs.contains) ?? false
                ) else { continue }

                let id = existing?.id ?? UUID().uuidString
                if windowID == nil, !probing, application.hiddenWindowIDs.isEmpty {
                    windowID = WindowSpaces.windowID(of: element)
                }
                discovered.append(TrackedWindow(
                    id: id,
                    element: element,
                    info: WindowInfo(
                        id: id,
                        appID: application.appID,
                        appName: application.appName,
                        title: title,
                        documentURL: document,
                        processID: application.processID,
                        space: topology?.space(for: windowID),
                        windowID: windowID
                    ),
                    windowID: windowID
                ))
            }
        }

        let focusedID = focusedElement.flatMap { focused in
            discovered.first { CFEqual($0.element, focused) }?.id
        }
        return ScanResult(
            windows: discovered,
            focusedID: focusedID,
            fullscreenScreenIDs: request?.isCancelled == true ? [] : fullscreenDisplays(in: discovered),
            activeAppIDs: Set(applications.map(\.appID)),
            badgeReads: badgeReads,
            discoveries: discoveryState,
            spaceSnapshot: topology
        )
    }

    nonisolated private static func scanDockBadges(processID: pid_t) -> [String: DockBadgeRead]? {
        let dock = AXUIElementCreateApplication(processID)
        AXUIElementSetMessagingTimeout(dock, 0.15)
        let rootChildren: AttributeRead<[AXUIElement]> = readAttribute(kAXChildrenAttribute, of: dock)
        guard case let .value(children) = rootChildren else { return nil }

        var pending = children.map { ($0, 0) }
        var reads: [String: DockBadgeRead] = [:]
        while let (element, depth) = pending.popLast() {
            AXUIElementSetMessagingTimeout(element, 0.15)
            let role: String? = attribute(kAXRoleAttribute, of: element)
            if role == "AXDockItem" {
                let urlRead: AttributeRead<URL> = readAttribute(kAXURLAttribute, of: element)
                guard case let .value(url) = urlRead,
                      let appID = DockBadgeState.appID(for: url) else { continue }
                let statusRead: AttributeRead<String> = readAttribute("AXStatusLabel", of: element)
                switch statusRead {
                case let .value(value): reads[appID] = .value(value)
                case .noValue: reads[appID] = .value(nil)
                case .failure: reads[appID] = .failure
                }
            } else if depth < 7 {
                let childrenRead: AttributeRead<[AXUIElement]> = readAttribute(kAXChildrenAttribute, of: element)
                if case let .value(children) = childrenRead {
                    pending.append(contentsOf: children.map { ($0, depth + 1) })
                }
            }
        }
        return reads
    }

    nonisolated private static func attribute<T>(_ name: String, of element: AXUIElement) -> T? {
        let read: AttributeRead<T> = readAttribute(name, of: element)
        guard case let .value(value) = read else { return nil }
        return value
    }

    nonisolated private static func readAttribute<T>(_ name: String, of element: AXUIElement) -> AttributeRead<T> {
        var value: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(element, name as CFString, &value)
        if result == .attributeUnsupported || result == .noValue { return .noValue }
        guard result == .success else { return .failure(result) }
        guard let value else { return .noValue }
        guard let typed = value as? T else { return .noValue }
        return .value(typed)
    }

    nonisolated private static func boolAttribute(_ name: String, of element: AXUIElement) -> Bool {
        let value: CFTypeRef? = attribute(name, of: element)
        return (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? false
    }

    nonisolated private static func probeTaskCapability(of element: AXUIElement) -> CapabilityProbe {
        var readFailed = false
        for attributeName in [kAXMainAttribute, kAXMinimizedAttribute] {
            var settable = DarwinBoolean(false)
            let result = AXUIElementIsAttributeSettable(element, attributeName as CFString, &settable)
            if result == .success, settable.boolValue { return .value(.supported) }
            if result == .invalidUIElement { return .invalidElement }
            if result != .success, result != .attributeUnsupported, result != .noValue { readFailed = true }
        }

        let mainRead: AttributeRead<Bool> = readAttribute(kAXMainAttribute, of: element)
        switch mainRead {
        case .value(true): return .value(.supported)
        case .failure(.invalidUIElement): return .invalidElement
        case .failure: readFailed = true
        case .value(false), .noValue: break
        }

        return .value(readFailed ? .readFailed : .unsupported)
    }

    private static func fullscreenSelfCheck() -> Bool {
        for app in NSWorkspace.shared.runningApplications where app.processIdentifier != getpid() {
            let application = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(application, 0.05)
            let elements: [AXUIElement] = attribute(kAXWindowsAttribute, of: application) ?? []
            for element in elements {
                AXUIElementSetMessagingTimeout(element, 0.05)
                var candidate = TrackedWindow(id: "fullscreen-check", element: element,
                    info: WindowInfo(id: "fullscreen-check", appID: "check", appName: "Check", title: "Check", processID: app.processIdentifier,
                                     space: WindowSpace(id: 1, index: 1, isCurrent: true)))
                guard !fullscreenDisplays(in: [candidate], isFullscreen: { _ in true }).isEmpty else { continue }
                candidate.info.space = WindowSpace(id: 2, index: 2, isCurrent: false)
                return fullscreenDisplays(in: [candidate], isFullscreen: { _ in true }).isEmpty
            }
        }
        return false
    }

    nonisolated private static func fullscreenDisplays(in windows: [TrackedWindow],
        isFullscreen: (AXUIElement) -> Bool = { boolAttribute("AXFullScreen", of: $0) }) -> Set<UInt32> {
        let fullscreen = windows.filter { $0.info.isOnCurrentSpace && isFullscreen($0.element) }
        guard !fullscreen.isEmpty else { return [] }
        var count: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &count) == .success else { return [] }
        var displays = Array(repeating: CGDirectDisplayID(), count: Int(count))
        guard CGGetActiveDisplayList(count, &displays, &count) == .success else { return [] }

        let visibleFrames = onScreenWindowFrames()
        var result: Set<UInt32> = []
        for window in fullscreen {
            guard let frame = frame(of: window.element),
                  visibleFrames[window.info.processID]?.contains(where: {
                      $0.frame.intersection(frame).area >= frame.area * 0.9
                  }) == true else { continue }
            if let display = displays.max(by: {
                CGDisplayBounds($0).intersection(frame).area < CGDisplayBounds($1).intersection(frame).area
            }), CGDisplayBounds(display).intersection(frame).area > 0 {
                result.insert(display)
            }
        }
        return result
    }

    /// Reads from the window server only, so a hung app cannot delay the switcher.
    func frontmostWindowFrame() -> CGRect? {
        guard let processID = NSWorkspace.shared.frontmostApplication?.processIdentifier else { return nil }
        let preferred = tracked.first { $0.id == externalFocusedID && $0.info.processID == processID }?.windowID
        let frames = Self.onScreenWindowFrames(only: processID)[processID] ?? []
        return Self.preferredFrame(in: frames, focused: preferred)
    }

    private struct Surface {
        let id: CGWindowID?
        let frame: CGRect
    }

    private static func preferredFrame(in frames: [Surface], focused: CGWindowID?) -> CGRect? {
        if let focused, let match = frames.first(where: { $0.id == focused }) { return match.frame }
        return frames.first { $0.frame.width >= 50 && $0.frame.height >= 50 }?.frame
    }

    nonisolated private static func onScreenWindowFrames(only pid: pid_t? = nil) -> [pid_t: [Surface]] {
        guard let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
                as? [[String: Any]] else { return [:] }
        var result: [pid_t: [Surface]] = [:]
        for window in raw where (window[kCGWindowLayer as String] as? Int) == 0 {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, pid == nil || pid == owner,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { continue }
            let number = (window[kCGWindowNumber as String] as? NSNumber)?.uint32Value
            result[owner, default: []].append(Surface(id: number, frame: frame))
        }
        return result
    }

    nonisolated private static func frame(of element: AXUIElement) -> CGRect? {
        guard let position: AXValue = attribute(kAXPositionAttribute, of: element),
              let size: AXValue = attribute(kAXSizeAttribute, of: element),
              AXValueGetType(position) == .cgPoint,
              AXValueGetType(size) == .cgSize else { return nil }
        var origin = CGPoint.zero
        var dimensions = CGSize.zero
        guard AXValueGetValue(position, .cgPoint, &origin),
              AXValueGetValue(size, .cgSize, &dimensions) else { return nil }
        return CGRect(origin: origin, size: dimensions)
    }
}

private extension CGRect {
    var area: CGFloat { width * height }
}

extension WindowService {
    func exerciseOwnAXWindow(_ id: CGWindowID) async {
        let screens = WindowCommand.Display.current()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            commandQueue.async {
                Self.shrinkFocusedWindow(owner: getpid(), expected: id, displays: screens, request: WindowRequest())
                continuation.resume()
            }
        }
    }
}
