import AppKit
import ApplicationServices
import OpenContextsCore

/// The Dock's Accessibility tree distinguishes Mission Control from App Exposé.
/// These identifiers are observed UI details, not an API contract. If macOS
/// stops providing them, there is no fallback overlay on the ordinary desktop.
private enum MissionControlReader {
    private static let queue = DispatchQueue(label: "Switchrail.MissionControl", qos: .utility)
    typealias Layout = MissionControlLayout

    static func read(dock: pid_t) async -> [Layout.Label] {
        await withCheckedContinuation { result in
            queue.async {
                let labels = autoreleasepool { snapshot(dock: dock) }
                result.resume(returning: labels)
            }
        }
    }

    private static func attribute<T>(_ name: String, on element: AXUIElement) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    private static func children(_ parent: AXUIElement) -> [AXUIElement] {
        attribute(kAXChildrenAttribute, on: parent) ?? []
    }

    private static func identifier(_ element: AXUIElement) -> String? {
        AXUIElementSetMessagingTimeout(element, 0.08)
        return attribute(kAXIdentifierAttribute, on: element)
    }

    private static func thumbnail(_ element: AXUIElement) -> Layout.Thumbnail? {
        let names = [kAXRoleAttribute, kAXTitleAttribute, kAXPositionAttribute, kAXSizeAttribute]
        var values: CFArray?
        AXUIElementSetMessagingTimeout(element, 0.08)
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, [], &values) == .success,
              let data = values as? [AnyObject], data.count == names.count,
              data[0] as? String == kAXButtonRole,
              CFGetTypeID(data[2]) == AXValueGetTypeID(), CFGetTypeID(data[3]) == AXValueGetTypeID() else { return nil }
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(data[2] as! AXValue, .cgPoint, &origin),
              AXValueGetValue(data[3] as! AXValue, .cgSize, &size) else { return nil }
        return Layout.Thumbnail(frame: CGRect(origin: origin, size: size), title: (data[1] as? String) ?? "")
    }

    private static func snapshot(dock: pid_t) -> [Layout.Label] {
        guard AXIsProcessTrusted() else { return [] }
        let root = AXUIElementCreateApplication(dock)
        AXUIElementSetMessagingTimeout(root, 0.08)
        guard let mission = children(root).first(where: { identifier($0) == "mc" }) else { return [] }
        var tiles: [Layout.Thumbnail] = []
        for display in children(mission) where identifier(display) == "mc.display" {
            for group in children(display) where identifier(group) == "mc.windows" {
                tiles += children(group).compactMap(thumbnail)
            }
        }
        // Window titles come from AX. Read only the current geometry and identifiers
        // from Quartz, which are available without capturing the screen.
        guard !tiles.isEmpty,
              let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                   kCGNullWindowID) as? [[String: Any]] else { return [] }
        var switchBars: [CGRect] = []
        let floating = Int(CGWindowLevelForKey(.floatingWindow))
        let windows = raw.compactMap { item -> Layout.Window? in
            guard let layer = item[kCGWindowLayer as String] as? Int,
                  let pid = item[kCGWindowOwnerPID as String] as? pid_t,
                  layer == 0 || (pid == getpid() && layer == floating),
                  let bounds = item[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary) else { return nil }
            // A stationary Switch Bar can cover part of a thumbnail on a small
            // display. A click through a label must still land on the window.
            if layer == floating {
                switchBars.append(frame)
                return nil
            }
            guard let id = item[kCGWindowNumber as String] as? CGWindowID else { return nil }
            return Layout.Window(id: id, pid: pid, frame: frame)
        }
        guard identifier(mission) == "mc" else { return [] }
        return Layout.labels(thumbnails: tiles, windows: windows, obstacles: switchBars)
    }
}

@MainActor
final class MissionControlLabels: NSObject {
    private var polling: Task<Void, Never>?
    private var expiration: Task<Void, Never>?
    private var panels: [CGWindowID: MissionLabelPanel] = [:]
    private var current: [MissionControlLayout.Label] = []
    private var enabled = false
    private var sleeping = false
    private var inactive = false

    override init() {
        super.init()
        for name in [NSWorkspace.activeSpaceDidChangeNotification, NSWorkspace.screensDidSleepNotification,
                     NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidResignActiveNotification,
                     NSWorkspace.sessionDidBecomeActiveNotification] {
            NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(environmentChanged(_:)),
                                                            name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(environmentChanged(_:)),
                                               name: NSApplication.didChangeScreenParametersNotification, object: nil)
    }

    @objc private func environmentChanged(_ notification: Notification) {
        switch notification.name {
        case NSWorkspace.screensDidSleepNotification: sleeping = true
        case NSWorkspace.screensDidWakeNotification: sleeping = false
        case NSWorkspace.sessionDidResignActiveNotification: inactive = true
        case NSWorkspace.sessionDidBecomeActiveNotification: inactive = false
        default: break
        }
        if enabled { restart() }
    }

    func setEnabled(_ enabled: Bool) {
        self.enabled = enabled
        restart()
    }

    private func restart() {
        polling?.cancel()
        polling = nil
        hide()
        guard enabled, !sleeping, !inactive else { return }
        // The Dock doesn't consistently announce entry. The idle probe only checks
        // its immediate children. Never block the switcher on another process.
        polling = Task { [weak self] in
            while !Task.isCancelled {
                let started = ProcessInfo.processInfo.systemUptime
                let labels: [MissionControlLayout.Label]
                if let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first {
                    labels = await MissionControlReader.read(dock: dock.processIdentifier)
                } else {
                    labels = []
                }
                guard !Task.isCancelled, self != nil else { return }
                let age = ProcessInfo.processInfo.systemUptime - started
                self?.present(age < 0.3 ? labels : [])
                try? await Task.sleep(nanoseconds: labels.isEmpty ? 240_000_000 : 70_000_000)
            }
        }
    }

    private func present(_ labels: [MissionControlLayout.Label]) {
        guard !labels.isEmpty, let primary = NSScreen.screens.first else {
            hide()
            return
        }
        // Never leave stale badges on the desktop if the Dock stops responding.
        expiration?.cancel()
        expiration = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled { self?.hide() }
        }
        guard labels != current || panels.count != labels.count else { return }
        current = labels
        var next: [CGWindowID: MissionLabelPanel] = [:]
        for label in labels {
            let id = label.window.id
            guard let app = NSRunningApplication(processIdentifier: label.window.pid), !app.isTerminated,
                  let name = app.localizedName,
                  let icon = app.icon ?? app.bundleURL.map({ NSWorkspace.shared.icon(forFile: $0.path) }) else { continue }
            let panel = panels[id] ?? MissionLabelPanel()
            if panel.show(label, appName: name, icon: icon, primaryTop: primary.frame.maxY) {
                next[id] = panel
            }
        }
        for (id, panel) in panels where next[id] == nil { panel.orderOut(nil) }
        panels = next
    }

    private func hide() {
        expiration?.cancel()
        expiration = nil
        current.removeAll()
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }
}

@MainActor
private final class MissionLabelPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    private let iconView = NSImageView()
    private let titleField = NSTextField(labelWithString: "")
    private let appField = NSTextField(labelWithString: "")

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        collectionBehavior = [.stationary, .ignoresCycle, .canJoinAllSpaces, .fullScreenAuxiliary]
        level = .statusBar
        ignoresMouseEvents = true
        hidesOnDeactivate = false
        isExcludedFromWindowsMenu = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        animationBehavior = .none
        let badge = NSView()
        badge.wantsLayer = true
        badge.layer?.backgroundColor = NSColor(white: 0.085, alpha: 0.93).cgColor
        badge.layer?.borderColor = NSColor(white: 1, alpha: 0.25).cgColor
        badge.layer?.borderWidth = 1
        badge.layer?.cornerRadius = 12
        badge.layer?.cornerCurve = .continuous
        badge.setAccessibilityElement(false)
        iconView.imageScaling = .scaleProportionallyUpOrDown
        badge.addSubview(iconView)
        titleField.textColor = .white
        appField.textColor = NSColor(white: 0.81, alpha: 1)
        appField.font = .systemFont(ofSize: 11, weight: .medium)
        for text in [titleField, appField] {
            text.maximumNumberOfLines = 1
            text.lineBreakMode = .byTruncatingMiddle
            badge.addSubview(text)
        }
        contentView = badge
    }

    func show(_ label: MissionControlLayout.Label, appName: String, icon: NSImage, primaryTop: CGFloat) -> Bool {
        let compact = label.visible.height < 48
        let title = label.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let single = compact || title.isEmpty || title == appName
        titleField.font = .systemFont(ofSize: compact ? 11 : 13, weight: .semibold)
        titleField.stringValue = compact && !title.isEmpty && title != appName
            ? title + " · " + appName : (title.isEmpty ? appName : title)
        appField.stringValue = single ? "" : appName
        appField.isHidden = single
        let left: CGFloat = compact ? 24 : 46
        let textWidth = max(titleField.intrinsicContentSize.width, appField.intrinsicContentSize.width)
        let rect = label.frame(width: min(300, ceil(textWidth) + left + 14), primaryTop: primaryTop)
        guard NSScreen.screens.contains(where: { $0.frame.contains(rect) }) else { return false }
        setFrame(rect, display: false)
        contentView?.layer?.cornerRadius = compact ? 8 : 12
        iconView.image = icon
        iconView.frame = compact ? NSRect(x: 5, y: 2, width: 16, height: 16)
                                 : NSRect(x: 8, y: 6, width: 32, height: 32)
        let width = rect.width - left - 9
        titleField.frame = NSRect(x: left, y: compact ? 3 : (single ? 13 : 21), width: width, height: compact ? 14 : 17)
        appField.frame = NSRect(x: left, y: 6, width: width, height: 14)
        if !isVisible { orderFrontRegardless() }
        return true
    }
}
