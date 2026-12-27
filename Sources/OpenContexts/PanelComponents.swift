import AppKit
import OpenContextsCore
import QuartzCore

// The same vermilion as the arrow tile. Use a brighter tint for the small
// marker on dark material, but keep a deep ground behind white type.
let appAccentColor = NSColor(srgbRed: 181 / 255, green: 68 / 255, blue: 38 / 255, alpha: 1)

@MainActor
struct SidebarPaint {
    static let panelRadius: CGFloat = 14

    static func selectionRadius(height: CGFloat) -> CGFloat {
        height >= 40 ? 11 : height >= 30 ? 10 : 9
    }

    static func selectionRect(in bounds: CGRect, bottom: Bool) -> CGRect {
        bounds.insetBy(dx: bottom ? 2 : 4, dy: bottom ? 4 : (bounds.height >= 30 ? 2 : 1))
    }

    let fill: NSColor
    let stroke: NSColor
    let strokeWidth: CGFloat
    let marker: NSColor

    init(appearance: NSAppearance, keyboard: Bool, active: Bool, hover: Bool) {
        let workspace = NSWorkspace.shared
        let contrast = workspace.accessibilityDisplayShouldIncreaseContrast
        let solid = contrast || workspace.accessibilityDisplayShouldReduceTransparency
        let dark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let tint = dark ? NSColor(srgbRed: 1, green: 0.52, blue: 0.37, alpha: 1) : appAccentColor
        marker = tint
        if keyboard {
            fill = appAccentColor.withAlphaComponent(solid ? 1 : 0.96)
            stroke = contrast ? .labelColor : NSColor.white.withAlphaComponent(dark ? 0.26 : 0.14)
            strokeWidth = contrast ? 1.5 : 0.5
        } else if active || hover {
            let base = active ? tint : NSColor.labelColor
            let opacity: CGFloat = active ? (hover ? 0.22 : (dark ? 0.16 : 0.13)) : (dark ? 0.11 : 0.075)
            fill = solid ? (NSColor.windowBackgroundColor.blended(withFraction: opacity, of: base)
                ?? .windowBackgroundColor) : base.withAlphaComponent(opacity)
            stroke = contrast ? .labelColor : (active ? tint.withAlphaComponent(dark ? 0.30 : 0.18) : .clear)
            strokeWidth = contrast ? 1 : (active ? 0.5 : 0)
        } else {
            fill = .clear
            stroke = .clear
            strokeWidth = 0
        }
    }
}

/// Keep the scroll view and the clickable controls inside the native material.
@MainActor
func panelSurface(content: NSView, fallback: NSVisualEffectView.Material, radius: CGFloat) -> NSView {
    content.autoresizingMask = [.width, .height]
    #if compiler(>=6.2)
    if #available(macOS 26, *) {
        let glass = NSGlassEffectView()
        glass.style = .regular
        glass.cornerRadius = radius
        glass.contentView = content
        return glass
    }
    #endif
    let blur = NSVisualEffectView()
    blur.material = fallback
    blur.blendingMode = .behindWindow
    blur.state = .active
    blur.wantsLayer = true
    blur.layer?.cornerRadius = radius
    blur.layer?.cornerCurve = .continuous
    blur.layer?.masksToBounds = true
    content.frame = blur.bounds
    blur.addSubview(content)
    return blur
}

@MainActor
final class CallbackButton: NSButton {
    private let callback: () -> Void
    private let horizontalPadding: CGFloat

    init(title: String, height: CGFloat = 30, horizontalPadding: CGFloat = 0, callback: @escaping () -> Void) {
        self.callback = callback
        self.horizontalPadding = horizontalPadding
        super.init(frame: .zero)
        self.title = title
        bezelStyle = .recessed
        isBordered = false
        alignment = .left
        target = self
        action = #selector(invoke)
        heightAnchor.constraint(equalToConstant: height).isActive = true
        setAccessibilityLabel(title)
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override var intrinsicContentSize: NSSize {
        var size = super.intrinsicContentSize
        size.width += horizontalPadding
        return size
    }

    @objc private func invoke() { callback() }
}

@MainActor
func resolvedApplicationIcon(for window: WindowInfo) -> NSImage? {
    let source = NSRunningApplication(processIdentifier: window.processID)?.icon
        ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: window.appID)
            .map { NSWorkspace.shared.icon(forFile: $0.path) }
    guard let source else { return nil }
    let icon = (source.copy() as? NSImage) ?? source
    icon.size = NSSize(width: 24, height: 24)
    return icon
}

@MainActor
func fallbackApplicationIcon(for window: WindowInfo) -> NSImage {
    let source = NSImage(systemSymbolName: "macwindow", accessibilityDescription: window.displayTitle)
        ?? NSImage(size: NSSize(width: 24, height: 24))
    let icon = (source.copy() as? NSImage) ?? source
    icon.size = NSSize(width: 24, height: 24)
    return icon
}

extension CGRect {
    func approximatelyEquals(_ other: CGRect) -> Bool {
        abs(minX - other.minX) < 0.5 && abs(minY - other.minY) < 0.5
            && abs(width - other.width) < 0.5 && abs(height - other.height) < 0.5
    }
}
