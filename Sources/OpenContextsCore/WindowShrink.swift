import CoreGraphics

/// One press uses the current window frame, in the same coordinate system as the usable screen.
public struct WindowShrink {
    private let original: CGRect
    private let visible: CGRect

    public init?(frame: CGRect, visible: CGRect) {
        for rect in [frame, visible] {
            guard !rect.isNull, !rect.isInfinite, rect.size.width > 0, rect.size.height > 0,
                  rect.minX.isFinite, rect.minY.isFinite, rect.maxX.isFinite, rect.maxY.isFinite else { return nil }
        }
        self.original = frame
        self.visible = visible
    }

    public func destination(minimum: CGSize = .zero) -> CGRect {
        func reduced(_ length: CGFloat, minimum: CGFloat, available: CGFloat) -> CGFloat {
            // Never enlarge a window. A minimum larger than the screen takes precedence.
            min(length, max(1, minimum, min(available, (length * 0.9).rounded())))
        }
        return centered(size: CGSize(
            width: reduced(original.width, minimum: minimum.width, available: visible.width),
            height: reduced(original.height, minimum: minimum.height, available: visible.height)
        ))
    }

    private func centered(size: CGSize) -> CGRect {
        // Keep the title bar reachable if the application cannot fit on this display.
        CGRect(x: max(visible.minX, min(original.midX - size.width / 2, visible.maxX - size.width)),
               y: max(visible.minY, min(original.midY - size.height / 2, visible.maxY - size.height)),
               width: size.width, height: size.height)
    }

    /// Accessibility has separate size and position writes. Read back the actual frame so
    /// an app's minimum size or text-cell increments cannot nudge the window on each press.
    public func apply(resize: (CGSize) -> Bool, readFrame: () -> CGRect?, move: (CGPoint) -> Bool) -> Bool {
        let requested = destination()
        guard requested.size != original.size else {
            return requested.origin == original.origin || move(requested.origin)
        }
        guard resize(requested.size) else { return false }
        guard let actual = readFrame(), actual.size.width > 0, actual.size.height > 0,
              actual.size.width <= original.width, actual.size.height <= original.height else {
            _ = resize(original.size)
            return false
        }
        // An app at its minimum can accept the write without shrinking. Still
        // bring its title bar back onto the usable display if it overhangs.
        let origin = centered(size: actual.size).origin
        guard actual.origin != origin else { return true }
        guard move(origin) else {
            if actual.size != original.size { _ = resize(original.size) }
            return false
        }
        return true
    }
}
