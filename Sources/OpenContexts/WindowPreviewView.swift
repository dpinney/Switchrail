import AppKit
import OpenContextsCore
import QuartzCore
import ScreenCaptureKit

/// The tracked UUID distinguishes a new window even if the system recycles a window number.
private struct PreviewSource: Hashable {
    let id: String
    let pid: Int32
    let number: CGWindowID
}

private struct PreviewKey: Hashable {
    let panel: ObjectIdentifier
    let source: PreviewSource
    let live: Bool
}

@MainActor
final class WindowPreviewView: NSView {
    fileprivate let source: PreviewSource?
    private(set) var isPrioritized = false
    private let live: Bool
    private var fallback: NSImage
    private let imageView = NSImageView()
    private let appIcon = NSImageView()
    var notificationDiameter: CGFloat = 0 {
        didSet { if oldValue != notificationDiameter { needsLayout = true } }
    }

    init(window: WindowInfo, mode: WindowPreviewMode, fallback: NSImage) {
        if mode != .off, let number = window.windowID, number != 0, window.processID > 0,
           window.processID != ProcessInfo.processInfo.processIdentifier {
            source = PreviewSource(id: window.id, pid: window.processID, number: number)
        } else {
            source = nil
        }
        self.fallback = fallback
        live = mode == .live
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityElement(false)
        imageView.setAccessibilityElement(false)
        imageView.wantsLayer = true
        imageView.layer?.cornerCurve = .continuous
        imageView.layer?.masksToBounds = true
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = fallback
        addSubview(imageView)
        updateRim()

        appIcon.setAccessibilityElement(false)
        appIcon.wantsLayer = true
        appIcon.layer?.shadowOpacity = 0.32
        appIcon.layer?.shadowRadius = 1
        appIcon.layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        appIcon.imageScaling = .scaleProportionallyDown
        appIcon.image = fallback
        appIcon.isHidden = true
        addSubview(appIcon)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateRim()
    }

    private func updateRim() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            imageView.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        let slotWidth = floor(bounds.width), slotHeight = floor(bounds.height)
        guard !appIcon.isHidden, let size = imageView.image?.size,
              size.width > 0, size.height > 0, slotWidth >= 1, slotHeight > 3 else {
            imageView.frame = bounds
            return
        }

        // The row reserves a fixed slot. Fit the rim to the actual capture,
        // leaving room for the app icon to peek out below its trailing corner.
        let overhang = round(min(slotWidth * 0.2, slotHeight * 0.24))
        let scale = min((slotWidth - overhang) / size.width, (slotHeight - 3) / size.height)
        let width = max(1, round(size.width * scale))
        let height = max(1, round(size.height * scale))
        let rect = NSRect(x: floor((slotWidth - width - overhang) / 2),
                          y: floor((slotHeight - height + 3) / 2), width: width, height: height)
        imageView.frame = rect
        imageView.layer?.cornerRadius = min(5, min(width, height) * 0.16)

        // The notification badge extends 3 pt above the slot. Keep both
        // marks distinct even in the 26 pt high compact sidebar.
        let clearance = max(0, notificationDiameter - 3)
        let side = max(1, min(round(slotHeight * 0.54), floor(slotWidth / 2), slotHeight - clearance))
        // Leave the first 9 pt free for a pin, even on very tall windows.
        let x = min(slotWidth - side, max(9, rect.maxX + overhang - side))
        appIcon.frame = NSRect(x: x, y: 0, width: side, height: side)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard #available(macOS 14, *), source != nil else { return }
        PreviewCoordinator.shared.updateRegistration(self)
    }

    static func beginReveal(in panel: NSWindow) {
        // Reopening an existing panel does not reattach its rows.
        if #available(macOS 14, *), panel.isVisible { PreviewCoordinator.shared.reveal(panel) }
    }

    static func endReveal(in panel: NSWindow) {
        if #available(macOS 14, *) { PreviewCoordinator.shared.forget(panel) }
    }

    func setPriority(_ prioritized: Bool) {
        guard isPrioritized != prioritized else { return }
        isPrioritized = prioritized
        if #available(macOS 14, *), prioritized, source != nil, window?.isVisible == true {
            PreviewCoordinator.shared.start()
        }
    }

    static func selfCheck() -> Bool {
        if #available(macOS 14, *) { return PreviewCoordinator.selfCheck() }
        return true
    }

    func setFallback(_ icon: NSImage) {
        if appIcon.isHidden { imageView.image = icon }
        appIcon.image = icon
        fallback = icon
    }

    fileprivate var key: PreviewKey? {
        guard let panel = window, let source else { return nil }
        return PreviewKey(panel: ObjectIdentifier(panel), source: source, live: live)
    }

    fileprivate var visibleKey: PreviewKey? {
        guard let panel = window, panel.isVisible, panel.occlusionState.contains(.visible),
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else { return nil }
        return key
    }

    func displayPreview(_ image: NSImage?) {
        let next = image ?? fallback
        let showingFallback = image == nil
        if appIcon.isHidden != showingFallback {
            appIcon.isHidden = showingFallback
            imageView.layer?.borderWidth = showingFallback ? 0 : 0.75
            if showingFallback { imageView.layer?.cornerRadius = 0 }
            imageView.imageScaling = showingFallback ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
            needsLayout = true
        } else {
            guard imageView.image !== next else { return }
            if imageView.image?.size != next.size { needsLayout = true }
        }
        imageView.image = next
    }

    var smokeImageLayoutIsValid: Bool {
        layoutSubtreeIfNeeded()
        guard let layer = imageView.layer, imageView.image != nil else { return false }
        if appIcon.isHidden {
            return imageView.image === fallback && imageView.frame == bounds && layer.borderWidth == 0
        }
        return appIcon.image === fallback && appIcon.frame.width >= 9
            && bounds.contains(appIcon.frame) && bounds.contains(imageView.frame)
            && appIcon.frame.maxY <= bounds.height - max(0, notificationDiameter - 3)
            && layer.borderWidth > 0 && layer.cornerRadius > 0 && layer.cornerCurve == .continuous
    }

    func smokeIconRefreshIsValid() -> Bool {
        let original = fallback, diameter = notificationDiameter
        defer {
            notificationDiameter = diameter
            setFallback(original)
        }
        guard !appIcon.isHidden, let capture = imageView.image else { return false }
        notificationDiameter = 20
        let replacement = NSImage(size: NSSize(width: 24, height: 24))
        setFallback(replacement)
        return smokeImageLayoutIsValid && imageView.image === capture && appIcon.image === replacement
    }
}

/// A single scheduler serves all panels. Share one small capture across displays, but keep
/// frozen snapshots separate from any live views of the same window.
@available(macOS 14, *)
@MainActor
private final class PreviewCoordinator: NSObject {
    static let shared = PreviewCoordinator()

    private final class Frame {
        var image: NSImage?
        var lastAttempt: TimeInterval = -.infinity
        var lastVisible: TimeInterval = 0
        var nextAttempt: TimeInterval = 0
        private var failureDelay: TimeInterval = 1

        func needsCapture(live: Bool) -> Bool { live || image == nil }

        func complete(_ result: NSImage?, started: TimeInterval, finished: TimeInterval) {
            lastAttempt = started
            if let result {
                image = result
                nextAttempt = started + 0.24
                failureDelay = 1
            } else {
                // Minimized windows and unavailable sources must not monopolize either slot.
                // Keep the last good live frame through one transient capture error.
                if failureDelay > 1 { image = nil }
                nextAttempt = finished + failureDelay
                failureDelay = min(16, failureDelay * 2)
            }
        }
    }

    private let clients = NSHashTable<WindowPreviewView>.weakObjects()
    private var frames: [PreviewKey: Frame] = [:]
    private var windows: [CGWindowID: (pid: Int32, window: SCWindow)] = [:]
    private var catalogExpiry: TimeInterval = 0
    private var enumerating = false
    private var capturing: Set<PreviewSource> = []
    private var timer: Timer?
    private var checkingAccess: Task<Void, Never>?
    private var accessGranted = false
    private var nextAccessCheck: TimeInterval = 0
    private var sleeping = false
    private var inactiveSession = false
    private var suspended: Bool { sleeping || inactiveSession }

    private override init() {
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(visibilityChanged(_:)),
                                               name: NSWindow.didChangeOcclusionStateNotification, object: nil)
        for name in [NSWorkspace.screensDidSleepNotification, NSWorkspace.screensDidWakeNotification,
                     NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(sessionChanged(_:)),
                                                            name: name, object: nil)
        }
    }

    @objc private func sessionChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.screensDidSleepNotification: sleeping = true
        case NSWorkspace.screensDidWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: inactiveSession = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactiveSession = false
        default: return
        }
        if suspended {
            stop()
        } else {
            start()
        }
    }

    func updateRegistration(_ view: WindowPreviewView) {
        if view.window == nil {
            clients.remove(view)
            view.displayPreview(nil)
        } else {
            clients.add(view)
            // Apply cached images in one pass after layout, with a single access check.
            start()
        }
    }

    func reveal(_ panel: NSWindow) {
        // A persistent sidebar can enter the switcher without ever ordering out.
        discard(in: panel, snapshotsOnly: true)
        start()
    }

    func forget(_ panel: NSWindow) {
        if clients.allObjects.contains(where: { $0.window !== panel && $0.window?.isVisible == true }) {
            discard(in: panel, snapshotsOnly: false)
        } else {
            stop()
        }
    }

    private func discard(in panel: NSWindow, snapshotsOnly: Bool) {
        let id = ObjectIdentifier(panel)
        frames = frames.filter { key, frame in
            guard key.panel == id, !snapshotsOnly || !key.live else { return true }
            frame.image = nil // In-flight requests may still reference this frame.
            return false
        }
        for view in clients.allObjects where view.window === panel && (!snapshotsOnly || view.key?.live == false) {
            view.displayPreview(nil)
        }
    }

    @objc private func visibilityChanged(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow,
              clients.allObjects.contains(where: { $0.window === panel }) else { return }
        if panel.isVisible && panel.occlusionState.contains(.visible) { start() }
        else { forget(panel) }
    }

    private func clearImages() {
        for frame in frames.values { frame.image = nil }
        frames.removeAll()
        windows.removeAll()
        catalogExpiry = 0
        for view in clients.allObjects { view.displayPreview(nil) }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        checkingAccess?.cancel()
        checkingAccess = nil
        accessGranted = false
        nextAccessCheck = 0
        clearImages()
    }

    func start() {
        guard !suspended else { return }
        if let timer {
            if timer.fireDate.timeIntervalSinceNow > 0 { timer.fireDate = Date() }
            return
        }
        let timer = Timer(timeInterval: 0.08, target: self, selector: #selector(tick(_:)),
                          userInfo: nil, repeats: true)
        timer.fireDate = Date()
        timer.tolerance = 0.01
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @objc private func tick(_ timer: Timer) {
        guard timer === self.timer else { return }
        let views = clients.allObjects
        guard views.contains(where: { $0.window?.isVisible == true }) else {
            stop()
            return
        }
        // A just-ordered panel can still be awaiting layout or an occlusion update.
        guard views.contains(where: { $0.visibleKey != nil }) else {
            clearImages()
            timer.fireDate = Date(timeIntervalSinceNow: 0.2)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        if now >= nextAccessCheck {
            // Share one non-prompting TCC query across every row and capture slot.
            guard checkingAccess == nil else { return }
            checkingAccess = Task {
                let granted = await Task.detached(priority: .userInitiated) {
                    CGPreflightScreenCaptureAccess()
                }.value
                guard !Task.isCancelled else { return }
                checkingAccess = nil
                accessGranted = granted
                nextAccessCheck = ProcessInfo.processInfo.systemUptime + 1
                if !granted { clearImages() }
                timer.fireDate = Date()
            }
            return
        }
        guard accessGranted else {
            timer.fireDate = Date(timeIntervalSinceNow: nextAccessCheck - now)
            return
        }
        var visible = Set<PreviewKey>()
        var preferred = Set<PreviewSource>()
        for view in views {
            guard let key = view.visibleKey else {
                view.displayPreview(nil)
                continue
            }
            visible.insert(key)
            if frames[key] == nil {
                frames[key] = Frame()
                // Refresh a stale catalog before treating a newly opened window as unavailable.
                if windows[key.source.number]?.pid != key.source.pid {
                    catalogExpiry = 0
                }
            }
            frames[key]?.lastVisible = now
            view.displayPreview(frames[key]?.image)
            if view.isPrioritized && frames[key]?.image == nil { preferred.insert(key.source) }
        }

        // Bound retained images for long lists without discarding visible snapshots.
        if frames.count > visible.count {
            let attached = Set(views.compactMap(\.key))
            let panels = Set(visible.map(\.panel))
            let inactive = frames.filter { !visible.contains($0.key) }
            let ordered = inactive.count > 64
                ? inactive.sorted { $0.value.lastVisible > $1.value.lastVisible }
                : Array(inactive)
            for (index, entry) in ordered.enumerated() where index >= 64
                || !panels.contains(entry.key.panel) || !attached.contains(entry.key) {
                frames.removeValue(forKey: entry.key)
            }
        }
        // Sleep until a visible client can use another frame. A new reveal wakes the timer.
        var nextDelay: TimeInterval = 0.2
        var due = [PreviewSource: [PreviewKey: Frame]]()
        for key in visible {
            guard !capturing.contains(key.source), let frame = frames[key],
                  frame.needsCapture(live: key.live) else { continue }
            if frame.nextAttempt > now {
                nextDelay = min(nextDelay, frame.nextAttempt - now)
            } else {
                due[key.source, default: [:]][key] = frame
            }
        }
        if due.isEmpty && capturing.isEmpty && nextDelay > 0.08 {
            timer.fireDate = Date(timeIntervalSinceNow: nextDelay)
        }
        guard !due.isEmpty, !enumerating, capturing.count < 2 else { return }
        if now >= catalogExpiry {
            enumerating = true
            Task { await refreshWindows(for: timer) }
            return
        }

        // Fill the selected row first. Once it has an image, cycle live rows fairly.
        let ordered = due.map { (source: $0.key, requests: $0.value,
                                 last: $0.value.values.map(\.lastAttempt).min() ?? 0) }
            .sorted {
                let lhs = preferred.contains($0.source), rhs = preferred.contains($1.source)
                return lhs != rhs ? lhs : $0.last < $1.last
            }
        for (source, requests, _) in ordered {
            if capturing.count >= 2 { break }
            guard let target = windows[source.number], target.pid == source.pid,
                  target.window.frame.width.isFinite, target.window.frame.height.isFinite,
                  target.window.frame.width >= 1, target.window.frame.height >= 1 else {
                for frame in requests.values {
                    frame.image = nil
                    frame.complete(nil, started: now, finished: now)
                }
                continue
            }
            capturing.insert(source)
            Task { await capture(target.window, source: source, requests: requests) }
        }
    }

    private func refreshWindows(for revealTimer: Timer) async {
        defer { enumerating = false }
        guard timer === revealTimer, accessGranted,
              clients.allObjects.contains(where: { $0.visibleKey != nil }) else { return }
        // Include other Spaces. The per-window filter still requires the exact window ID and PID.
        let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard timer === revealTimer, accessGranted,
              clients.allObjects.contains(where: { $0.visibleKey != nil }) else { return }
        guard let content else {
            // A temporary enumeration error must not poison the entire list's retry schedules.
            revealTimer.fireDate = Date(timeIntervalSinceNow: 0.5)
            return
        }
        let requested = Set(clients.allObjects.compactMap { $0.source?.number })
        windows.removeAll(keepingCapacity: true)
        for target in content.windows where requested.contains(target.windowID) {
            guard let owner = target.owningApplication else { continue }
            windows[target.windowID] = (owner.processID, target)
        }
        catalogExpiry = ProcessInfo.processInfo.systemUptime + 1
        revealTimer.fireDate = Date()
    }

    private func capture(_ target: SCWindow, source: PreviewSource, requests: [PreviewKey: Frame]) async {
        defer {
            capturing.remove(source)
            // Immediately give the slot to the next queued row during a short Cmd-Tab reveal.
            timer?.fireDate = Date()
        }
        func currentClients() -> [(WindowPreviewView, Frame)] {
            clients.allObjects.compactMap { view in
                guard view.source == source, let key = view.visibleKey, let frame = requests[key],
                      frames[key] === frame else { return nil }
                return (view, frame)
            }
        }
        guard accessGranted, !currentClients().isEmpty else { return }
        let started = ProcessInfo.processInfo.systemUptime
        let result = await Self.screenshot(target)
        guard accessGranted else { return }
        let image = result.map { NSImage(cgImage: $0, size: .zero) }
        // Never deliver an old frame after hide/reveal, switching modes, or scrolling away.
        let finished = ProcessInfo.processInfo.systemUptime
        for (view, frame) in currentClients() {
            frame.complete(image, started: started, finished: finished)
            view.displayPreview(frame.image)
        }
    }

    nonisolated private static func screenshot(_ target: SCWindow) async -> CGImage? {
        let size = target.frame.size
        let scale = min(260 / size.width, 160 / size.height)
        let config = SCStreamConfiguration()
        config.width = max(1, Int((size.width * scale).rounded()))
        config.height = max(1, Int((size.height * scale).rounded()))
        config.scalesToFit = true
        config.preservesAspectRatio = true
        config.ignoreShadowsSingleWindow = true
        config.showsCursor = false
        let filter = SCContentFilter(desktopIndependentWindow: target)
        return try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
    }

    /// Exercise the frame policy without a display, recording permission or a running app.
    static func selfCheck() -> Bool {
        let first = NSImage(size: NSSize(width: 8, height: 8))
        let second = NSImage(size: NSSize(width: 8, height: 8))
        let frame = Frame()
        guard frame.needsCapture(live: false) else { return false }
        frame.complete(first, started: 0, finished: 0.1)
        guard !frame.needsCapture(live: false), frame.needsCapture(live: true),
              frame.nextAttempt == 0.24 else { return false }
        frame.complete(nil, started: 1, finished: 2)
        guard frame.image === first, frame.nextAttempt == 3 else { return false }
        frame.complete(nil, started: 3, finished: 4)
        guard frame.image == nil, frame.nextAttempt == 6 else { return false }
        frame.complete(second, started: 6, finished: 6.1)
        guard frame.image === second, frame.nextAttempt < 7 else { return false }
        frame.complete(nil, started: 7, finished: 8)
        return frame.image === second && frame.nextAttempt == 9
    }
}
