import AppKit

@MainActor
enum SwitchrailIcon {
    /// Use a template for automatic contrast in both appearances and during menu tracking.
    static let menuBar: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let arrows = NSBezierPath()
            arrows.lineWidth = 1.8
            arrows.lineCapStyle = .round
            arrows.lineJoinStyle = .round
            for turn in [false, true] {
                func point(_ x: CGFloat, _ y: CGFloat) -> NSPoint {
                    turn ? NSPoint(x: 18 - x, y: 18 - y) : NSPoint(x: x, y: y)
                }
                arrows.move(to: point(3, 7))
                arrows.line(to: point(3, 5))
                arrows.line(to: point(15.5, 5))
                arrows.move(to: point(12.5, 2))
                arrows.line(to: point(15.5, 5))
                arrows.line(to: point(12.5, 8))
            }
            NSColor.black.setStroke()
            arrows.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Switchrail"
        return image
    }()

    static func selfCheck() -> Bool {
        guard menuBar.isTemplate, menuBar.size == NSSize(width: 18, height: 18),
              menuBar.tiffRepresentation != nil else { return false }
        // A plain SwiftPM executable has no .app resources.
        guard Bundle.main.bundleURL.pathExtension == "app" else { return true }
        guard Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String == "Switchrail",
              Bundle.main.object(forInfoDictionaryKey: "CFBundleIconFile") as? String == "Switchrail",
              let url = Bundle.main.url(forResource: "Switchrail", withExtension: "icns"),
              let icon = NSImage(contentsOf: url), icon.isValid else { return false }
        return true
    }
}
