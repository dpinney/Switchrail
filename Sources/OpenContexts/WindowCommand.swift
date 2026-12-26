import AppKit

enum WindowCommand: Hashable, Sendable {
    case minimize, restore, zoom, fullscreen, leftHalf, rightHalf, center

    /// Capture the screen layout on the main thread. Both AX and our calculations use
    /// point coordinates with the origin at the upper left of the primary display.
    struct Display: Sendable {
        let frame: CGRect
        let visible: CGRect

        init(frame: CGRect, visible: CGRect, primaryTop: CGFloat) {
            self.frame = Self.flip(frame, around: primaryTop)
            self.visible = Self.flip(visible, around: primaryTop)
        }

        static func flip(_ rect: CGRect, around top: CGFloat) -> CGRect {
            CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }

        @MainActor
        static func current() -> [Display] {
            let screens = NSScreen.screens
            guard let top = screens.first?.frame.maxY else { return [] }
            return screens.map { Display(frame: $0.frame, visible: $0.visibleFrame, primaryTop: top) }
        }
    }

    var changesFrame: Bool { self == .leftHalf || self == .rightHalf || self == .center }

    /// A window straddling two displays belongs to the one it overlaps most.
    /// If the display was disconnected, recover the window onto the primary screen.
    func destination(for frame: CGRect, displays: [Display], constrainedSize: CGSize? = nil) -> CGRect? {
        guard changesFrame, !frame.isEmpty, !frame.isNull, !frame.isInfinite,
              frame.origin.x.isFinite, frame.origin.y.isFinite,
              frame.width.isFinite, frame.height.isFinite else { return nil }
        var bestArea: CGFloat = 0
        var screen = displays.first
        for display in displays {
            let overlap = display.frame.intersection(frame)
            guard !overlap.isNull else { continue }
            let area = overlap.width * overlap.height
            if area > bestArea { screen = display; bestArea = area }
        }
        guard let visible = screen?.visible, visible.width >= 2, visible.height >= 1 else { return nil }
        if self == .center {
            // Keep the title bar reachable even when an oversized window can't shrink.
            return CGRect(x: max(visible.minX, floor(visible.midX - frame.width / 2)),
                          y: max(visible.minY, floor(visible.midY - frame.height / 2)),
                          width: frame.width, height: frame.height)
        }
        let left = floor(visible.width / 2)
        let size = constrainedSize ?? CGSize(width: self == .leftHalf ? left : visible.width - left,
                                              height: visible.height)
        // Apps with minimum widths or integral text cells may accept a different size.
        let x = self == .leftHalf ? visible.minX : max(visible.minX, visible.maxX - size.width)
        return CGRect(origin: CGPoint(x: x, y: visible.minY), size: size)
    }

    @MainActor
    func perform(on window: NSWindow) -> Bool {
        let full = window.styleMask.contains(.fullScreen)
        switch self {
        case .minimize:
            guard !full, window.styleMask.contains(.miniaturizable) else { return false }
            if !window.isMiniaturized { window.miniaturize(nil) }
        case .restore:
            if window.isMiniaturized { window.deminiaturize(nil) }
        case .zoom:
            guard !full, !window.isMiniaturized, window.standardWindowButton(.zoomButton)?.isEnabled == true
                else { return false }
            window.zoom(nil)
        case .fullscreen:
            guard !window.isMiniaturized, full || (window.styleMask.contains(.resizable)
                && !window.collectionBehavior.contains(.fullScreenNone)
                && !window.collectionBehavior.contains(.fullScreenAuxiliary)) else { return false }
            window.toggleFullScreen(nil)
        case .leftHalf, .rightHalf, .center:
            guard !full, !window.isMiniaturized, window.isMovable,
                  self == .center || window.styleMask.contains(.resizable),
                  let top = NSScreen.screens.first?.frame.maxY else { return false }
            let frame = Display.flip(window.frame, around: top)
            guard let result = destination(for: frame, displays: Display.current()) else { return false }
            window.setFrame(Display.flip(result, around: top), display: true)
        }
        return true
    }

    static func selfCheck() -> Bool {
        let laptop = Display(frame: CGRect(x: 0, y: 0, width: 1440, height: 900),
                             visible: CGRect(x: 55, y: 0, width: 1385, height: 866), primaryTop: 900)
        let left = Display(frame: CGRect(x: -1920, y: -180, width: 1920, height: 1080),
                           visible: CGRect(x: -1920, y: -120, width: 1920, height: 995), primaryTop: 900)
        let above = Display(frame: CGRect(x: 0, y: 900, width: 1600, height: 1000),
                            visible: CGRect(x: 0, y: 900, width: 1600, height: 976), primaryTop: 900)
        let screens = [laptop, left, above]
        let a = CGRect(x: 400, y: 80, width: 620, height: 420)
        let b = CGRect(x: -600, y: 100, width: 750, height: 500)
        let c = CGRect(x: 300, y: -700, width: 1200, height: 450)
        guard let first = Self.leftHalf.destination(for: a, displays: screens),
              let second = Self.rightHalf.destination(for: a, displays: screens),
              first.maxX == second.minX, first.union(second) == laptop.visible,
              first == CGRect(x: 55, y: 34, width: 692, height: 866),
              Self.rightHalf.destination(for: b, displays: screens) == CGRect(x: -960, y: 25, width: 960, height: 995),
              Self.center.destination(for: c, displays: screens) == CGRect(x: 200, y: -713, width: 1200, height: 450),
              Self.rightHalf.destination(for: a, displays: screens, constrainedSize: CGSize(width: 760, height: 800))?.maxX == 1440,
              Display.flip(Display.flip(c, around: 900), around: 900) == c,
              Self.center.destination(for: a, displays: []) == nil,
              Self.center.destination(for: .zero, displays: screens) == nil,
              Self.minimize.destination(for: a, displays: screens) == nil else { return false }
        let offscreen = CGRect(x: 4000, y: 2000, width: 1650, height: 1200)
        return Self.center.destination(for: offscreen, displays: screens)?.origin == laptop.visible.origin
    }
}
