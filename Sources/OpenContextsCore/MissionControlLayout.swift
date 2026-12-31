import CoreGraphics
import Foundation

/// Dock Accessibility buttons have titles but belong to the Dock. The current
/// on-screen window list has the owning process and the *tiled* rectangle.
/// All rectangles here are in global Quartz points, with a top-left origin.
public enum MissionControlLayout {
    public struct Thumbnail: Equatable {
        public let frame: CGRect
        public let title: String

        public init(frame: CGRect, title: String) {
            self.frame = frame
            self.title = title
        }
    }

    public struct Window: Equatable {
        public let id: CGWindowID
        public let pid: pid_t
        public let frame: CGRect

        public init(id: CGWindowID, pid: pid_t, frame: CGRect) {
            self.id = id
            self.pid = pid
            self.frame = frame
        }
    }

    public struct Label: Equatable {
        public let window: Window
        public let title: String
        public let visible: CGRect

        /// Translate once, using the primary screen's top even on displays to its left or above it.
        public func frame(width: CGFloat, primaryTop: CGFloat) -> CGRect {
            let height: CGFloat = visible.height >= 48 ? 44 : 20
            // Leave the bottom edge free for the native app icon in a grouped stack.
            let gap = min(28, (visible.height - height) / 2)
            let width = min(width, visible.width - 8)
            return CGRect(x: (visible.midX - width / 2).rounded(),
                          y: (primaryTop - visible.maxY + gap).rounded(),
                          width: width, height: height)
        }
    }

    /// Never use a title, window order or proximity as an identity. A unique
    /// match in both directions is required, including during Space transitions.
    public static func labels(thumbnails: [Thumbnail], windows: [Window], obstacles: [CGRect] = []) -> [Label] {
        func same(_ a: CGRect, _ b: CGRect) -> Bool {
            abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 &&
                abs(a.maxX - b.maxX) <= 1 && abs(a.maxY - b.maxY) <= 1
        }
        var above = obstacles
        var labels: [Label] = []
        for window in windows where window.pid > 0 && window.id != 0 && !window.frame.isEmpty {
            let matches = thumbnails.filter { same($0.frame, window.frame) }
            guard !matches.isEmpty else { continue }
            defer { above.append(window.frame) }
            guard matches.count == 1, let tile = matches.first,
                  windows.filter({ same($0.frame, tile.frame) }).count == 1,
                  let visible = visibleArea(of: tile.frame, behind: above) else { continue }
            labels.append(Label(window: window, title: tile.title, visible: visible))
        }
        return labels
    }

    /// A grouped stack can leave just a strip of a window exposed. Disjoint
    /// pieces keep each badge inside its own native click target.
    private static func visibleArea(of frame: CGRect, behind above: [CGRect]) -> CGRect? {
        var parts = [frame]
        for other in above where other.intersects(frame) {
            parts = parts.flatMap { part -> [CGRect] in
                let cut = part.intersection(other)
                guard !cut.isEmpty else { return [part] }
                return [
                    CGRect(x: part.minX, y: part.minY, width: part.width, height: cut.minY - part.minY),
                    CGRect(x: part.minX, y: cut.maxY, width: part.width, height: part.maxY - cut.maxY),
                    CGRect(x: part.minX, y: cut.minY, width: cut.minX - part.minX, height: cut.height),
                    CGRect(x: cut.maxX, y: cut.minY, width: part.maxX - cut.maxX, height: cut.height)
                ].filter(fits)
            }
            if parts.isEmpty { return nil }
        }
        func score(_ part: CGRect) -> CGFloat {
            min(part.width, 300) * min(part.height, 70)
        }
        return parts.filter(fits).max { score($0) < score($1) }
    }

    private static func fits(_ rect: CGRect) -> Bool {
        rect.width >= 90 && rect.height >= 22
    }
}
