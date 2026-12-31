import Foundation

public struct WindowSpace: Equatable, Sendable {
    public let id: UInt64
    public let index: Int
    public let isCurrent: Bool
    public let isFullscreen: Bool

    public init(id: UInt64, index: Int, isCurrent: Bool, isFullscreen: Bool = false) {
        self.id = id
        self.index = index
        self.isCurrent = isCurrent
        self.isFullscreen = isFullscreen
    }
}

public enum WindowSwitcher {
    public static func filter(_ windows: [WindowInfo], query: String, allSpaces: Bool) -> [WindowSearch.Match] {
        sections(windows, allSpaces: allSpaces).flatMap { WindowSearch.filter($0, query: query) }
    }

    static func sections(_ windows: [WindowInfo], allSpaces: Bool) -> [[WindowInfo]] {
        // Each display can have its own current Space. Keep all visible windows
        // together in recent order, just as when other desktops are hidden.
        let current = windows.filter(\.isOnCurrentSpace)
        guard allSpaces, current.count < windows.count else { return [current] }
        let other = windows.filter { !$0.isOnCurrentSpace }.sorted { a, b in
            if a.space?.id != b.space?.id {
                return (a.space?.index ?? 0) < (b.space?.index ?? 0)
            }
            let appOrder = a.appName.localizedStandardCompare(b.appName)
            if appOrder != .orderedSame { return appOrder == .orderedAscending }
            let titleOrder = a.displayTitle.localizedStandardCompare(b.displayTitle)
            return titleOrder == .orderedSame ? a.id < b.id : titleOrder == .orderedAscending
        }
        var sections = current.isEmpty ? [] : [current]
        for window in other {
            if sections.isEmpty || sections.last?.last?.space?.id != window.space?.id {
                sections.append([])
            }
            sections[sections.count - 1].append(window)
        }
        return sections
    }
}
