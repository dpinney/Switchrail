import Foundation
import OpenContextsCore

/// A quick switch is a temporary projection of the same sidebar. Keep the session
/// order and window IDs intact, even when search ranking interleaves groups.
struct SwitchingRows {
    var groups: [WindowGroup]
    var windows: [String: [WindowInfo]]
    let query: String
    let count: Int
    let mayReorder: Bool

    init(session: SwitcherSession, groups all: [WindowGroup], grouped: Bool,
         showDesktops: Bool, language: AppLanguage) {
        query = session.query
        count = session.results.count
        mayReorder = query.isEmpty && session.processID == nil
            && session.results.allSatisfy { $0.window.isOnCurrentSpace }
        let headings = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0.name) })
        let rows = session.results.map { result -> WindowInfo in
            var window = result.window
            var context: [String] = []
            if showDesktops, let space = window.space, !space.isCurrent {
                context.append(L10n.format(space.isFullscreen ? "Full screen %@" : "Desktop %@",
                                           String(space.index), language: language))
            }
            if !grouped, let id = session.groupIDs[window.id], id != GroupStore.ungroupedID,
               let name = headings[id] { context.append(name) }
            if !context.isEmpty { window.title = ([window.displayTitle] + context).joined(separator: " · ") }
            return window
        }
        if grouped {
            let byGroup = Dictionary(grouping: rows) { session.groupIDs[$0.id] ?? GroupStore.ungroupedID }
            windows = byGroup
            groups = all.filter { byGroup[$0.id] != nil }
        } else {
            groups = rows.isEmpty ? [] : all.filter { $0.id == GroupStore.ungroupedID }
            windows = rows.isEmpty ? [:] : [GroupStore.ungroupedID: rows]
        }
    }
}
