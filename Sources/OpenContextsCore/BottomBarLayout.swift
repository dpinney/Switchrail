import Foundation

/// Widths inside the bar's outer insets. Excess width scrolls when even compact targets won't fit.
public struct BottomBarLayout {
    public let itemWidths: [CGFloat]
    public let headerWidths: [CGFloat]
    public let showsTitles: Bool
    public let totalWidth: CGFloat

    public init(available: CGFloat, preferredWidths: [CGFloat], headerWidths: [CGFloat],
                showsTitles: Bool, scrollTitles: Bool = false, inlineCreateHeader: Int? = nil) {
        let capacity = available.rounded(.down)
        let count = CGFloat(preferredWidths.count)
        let minimumTitle: CGFloat = 100
        let icon: CGFloat = 44
        var headers = headerWidths.map { min(104, max(icon, $0.rounded(.up))) }
        let spare = capacity - headers.reduce(0, +) - count * (showsTitles ? minimumTitle : icon)
        if spare < 0 {
            headers = Array(repeating: icon, count: headers.count)
        } else if showsTitles, let index = inlineCreateHeader, headers.indices.contains(index) {
            // The plus shares a heading, but shouldn't consume the label's
            // allowance when there is room. Never push window titles into icon mode.
            let wanted = headerWidths[index].rounded(.up) - headers[index]
            headers[index] += max(0, min(icon, spare, wanted))
        }
        self.headerWidths = headers

        let fixed = headers.reduce(0, +)
        if scrollTitles && showsTitles {
            // Keyboard selection scrolls into view. Keep the title even when the
            // other windows cannot fit beside it, and fit each tile in the viewport.
            self.showsTitles = true
            let limit = max(icon, min(480, capacity))
            let tiles = preferredWidths.map { min(limit, max(minimumTitle, $0.rounded(.up))) }
            self.itemWidths = tiles
            self.totalWidth = tiles.reduce(fixed, +)
            return
        }
        var remaining = capacity - fixed
        self.showsTitles = showsTitles && remaining >= count * minimumTitle
        var widths = preferredWidths.map { min(240, max(minimumTitle, $0.rounded(.up))) }
        if self.showsTitles {
            // Settle shorter titles first so longer ones can share the unused space.
            let shortestFirst = widths.indices.sorted { widths[$0] < widths[$1] }
            for (offset, index) in shortestFirst.enumerated() {
                let share = (remaining / CGFloat(widths.count - offset)).rounded(.down)
                widths[index] = min(widths[index], share)
                remaining -= widths[index]
            }
        } else if count > 0 {
            let width = min(icon, max(36, (remaining / count).rounded(.down)))
            widths = Array(repeating: width, count: widths.count)
        }
        self.itemWidths = widths
        self.totalWidth = widths.reduce(fixed, +)
    }
}
