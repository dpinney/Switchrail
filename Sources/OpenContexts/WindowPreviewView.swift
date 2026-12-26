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
    private let live: Bool
    private var fallback: NSImage
    private let imageView = NSImageView()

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
        layer?.cornerRadius = 5
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        setAccessibilityElement(false)
        imageView.setAccessibilityElement(false)
        imageView.imageScaling = .scaleProportionallyDown
        imageView.image = fallback
        imageView.frame = bounds
        imageView.autoresizingMask = [.width, .height]
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard #available(macOS 14, *), source != nil else { return }
        PreviewCoordinator.shared.updateRegistration(self)
    }

    static func endReveal(in panel: NSWindow) {
        if #available(macOS 14, *) { PreviewCoordinator.shared.forget(panel) }
    }

    func setFallback(_ icon: NSImage) {
        if imageView.image === fallback { imageView.image = icon }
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

    fileprivate func displayPreview(_ image: NSImage?) {
        let next = image ?? fallback
        guard imageView.image !== next else { return }
        imageView.imageScaling = image == nil ? .scaleProportionallyDown : .scaleProportionallyUpOrDown
        imageView.image = next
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

        func complete(_ result: NSImage?, started: TimeInterval) {
            image = result
            lastAttempt = started
            if result != nil {
                nextAttempt = started + 0.24
                failureDelay = 1
            } else {
                // Minimized windows and unavailable sources must not monopolize either slot.
                nextAttempt = ProcessInfo.processInfo.systemUptime + failureDelay
                failureDelay = min(16, failureDelay * 2)
            }
        }
    }

    private let clients = NSHashTable<WindowPreviewView>.weakObjects()
    private var frames: [PreviewKey: Frame] = [:]
    private var windows: [CGWindowID: SCWindow] = [:]
    private var catalogExpiry: TimeInterval = 0
    private var enumerating = false
    private var capturing: Set<PreviewSource> = []
    private var timer: Timer?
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
            timer?.invalidate()
            timer = nil
            frames.removeAll()
            windows.removeAll()
            catalogExpiry = 0
            for view in clients.allObjects { view.displayPreview(nil) }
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

    func forget(_ panel: NSWindow) {
        frames = frames.filter { $0.key.panel != ObjectIdentifier(panel) }
        for view in clients.allObjects where view.window === panel { view.displayPreview(nil) }
    }

    @objc private func visibilityChanged(_ notification: Notification) {
        guard let panel = notification.object as? NSWindow,
              clients.allObjects.contains(where: { $0.window === panel }) else { return }
        if panel.isVisible && panel.occlusionState.contains(.visible) { start() }
        else { forget(panel) }
    }

    private func start() {
        guard !suspended else { return }
        if let timer {
            if timer.fireDate.timeIntervalSinceNow > 0.08 { timer.fireDate = Date() }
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
        let views = clients.allObjects
        let now = ProcessInfo.processInfo.systemUptime
        let allowed = !views.isEmpty && CGPreflightScreenCaptureAccess()
        var visible = Set<PreviewKey>()
        for view in views {
            guard allowed, let key = view.visibleKey else {
                view.displayPreview(nil)
                continue
            }
            visible.insert(key)
            if frames[key] == nil {
                frames[key] = Frame()
                // Refresh a stale catalog before treating a newly opened window as unavailable.
                if windows[key.source.number]?.owningApplication?.processID != key.source.pid {
                    catalogExpiry = 0
                }
            }
            frames[key]?.lastVisible = now
            view.displayPreview(frames[key]?.image)
        }
        guard !visible.isEmpty else {
            frames.removeAll()
            windows.removeAll()
            catalogExpiry = 0
            for view in views { view.displayPreview(nil) }
            if !views.contains(where: { $0.window?.occlusionState.contains(.visible) == true && $0.window?.isVisible == true }) {
                timer.invalidate()
                self.timer = nil
            } else {
                timer.fireDate = Date(timeIntervalSinceNow: 1)
            }
            return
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
                  key.live || frame.image == nil else { continue }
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
            Task { await refreshWindows() }
            return
        }

        // Oldest first keeps every visible row moving when many windows compete for two slots.
        let ordered = due.map { (source: $0.key, requests: $0.value,
                                 last: $0.value.values.map(\.lastAttempt).min() ?? 0) }
            .sorted { $0.last < $1.last }
        for (source, requests, _) in ordered {
            if capturing.count >= 2 { break }
            guard let target = windows[source.number], target.owningApplication?.processID == source.pid,
                  target.frame.width.isFinite, target.frame.height.isFinite,
                  target.frame.width >= 1, target.frame.height >= 1 else {
                for frame in requests.values { frame.complete(nil, started: now) }
                continue
            }
            capturing.insert(source)
            Task { await capture(target, source: source, requests: requests) }
        }
    }

    private func refreshWindows() async {
        defer { enumerating = false }
        guard !suspended, clients.allObjects.contains(where: { $0.visibleKey != nil }),
              CGPreflightScreenCaptureAccess() else { return }
        let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        windows.removeAll()
        guard !suspended, clients.allObjects.contains(where: { $0.visibleKey != nil }),
              CGPreflightScreenCaptureAccess() else { return }
        for target in content?.windows ?? [] where target.isOnScreen {
            windows[target.windowID] = target
        }
        catalogExpiry = ProcessInfo.processInfo.systemUptime + (content == nil ? 3 : 1)
        timer?.fireDate = Date()
    }

    private func capture(_ target: SCWindow, source: PreviewSource, requests: [PreviewKey: Frame]) async {
        defer { capturing.remove(source) }
        func currentClients() -> [(WindowPreviewView, Frame)] {
            clients.allObjects.compactMap { view in
                guard view.source == source, let key = view.visibleKey, let frame = requests[key],
                      frames[key] === frame else { return nil }
                return (view, frame)
            }
        }
        guard !suspended, !currentClients().isEmpty, CGPreflightScreenCaptureAccess() else { return }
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
        let started = ProcessInfo.processInfo.systemUptime
        let result = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        guard CGPreflightScreenCaptureAccess() else { return }
        let image = result.map { NSImage(cgImage: $0, size: .zero) }
        // Never deliver an old frame after hide/reveal, switching modes, or scrolling away.
        for (view, frame) in currentClients() {
            frame.complete(image, started: started)
            view.displayPreview(image)
        }
    }
}
