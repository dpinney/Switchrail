import Foundation

/// Row IDs, never indices, carry the keyboard cursor across inventory and title updates.
public enum SidebarTarget: Equatable {
    case window(String)
    case group(String)
    case app(Int32)
    case create
}

public struct SidebarCursor {
    public private(set) var selected: SidebarTarget?
    private var rows: [SidebarTarget] = []

    public init() {}

    public mutating func refresh(_ newRows: [SidebarTarget], preferred: SidebarTarget? = nil) {
        let index = selected.flatMap { rows.firstIndex(of: $0) }
        rows = newRows
        if let preferred, rows.contains(preferred) {
            selected = preferred
        } else if let selected, rows.contains(selected) {
            return
        } else if let index, !rows.isEmpty {
            selected = rows[min(index, rows.count - 1)]
        } else {
            selected = rows.first {
                if case .window = $0 { return true }
                return false
            } ?? rows.first
        }
    }

    public mutating func step(_ direction: Int, groupsOnly: Bool = false) {
        guard let selected, let index = rows.firstIndex(of: selected), direction != 0 else { return }
        let delta = direction > 0 ? 1 : -1
        for distance in 1...rows.count {
            let candidate = rows[(index + rows.count + distance * delta) % rows.count]
            if groupsOnly {
                guard case .group = candidate else { continue }
            }
            self.selected = candidate
            return
        }
    }

    public mutating func jump(toEnd: Bool) {
        selected = toEnd ? rows.last : rows.first
    }
}

extension GroupStore {
    /// Use the same visible-order contract as drag and drop. Hidden Spaces and
    /// unrelated groups keep their own order and pin positions.
    @discardableResult
    public func moveSidebarTarget(_ target: SidebarTarget, direction: Int, acrossGroups: Bool,
                                  visible: [String: [String]]) -> Bool {
        guard !isReadOnly, direction == 1 || direction == -1 else { return false }
        let groupIDs = groups.map(\.id)
        switch target {
        case .group(let id):
            guard !acrossGroups, let index = groupIDs.firstIndex(of: id),
                  id != Self.ungroupedID, groupIDs.indices.contains(index + direction),
                  groupIDs[index + direction] != Self.ungroupedID else { return false }
            let before = direction < 0 ? index - 1 : index + 2
            moveGroup(id: id, before: groupIDs.indices.contains(before) ? groupIDs[before] : nil)
        case .window(let id):
            let source = groupIDsByWindowID[id] ?? Self.ungroupedID
            guard var order = visible[source], let index = order.firstIndex(of: id),
                  let groupIndex = groupIDs.firstIndex(of: source),
                  windows(in: source).contains(where: { $0.id == id && $0.isOnCurrentSpace }) else { return false }
            var next = visible
            order.remove(at: index)
            next[source] = order
            let destination: String
            let slot: Int
            if acrossGroups {
                guard groupIDs.indices.contains(groupIndex + direction) else { return false }
                destination = groupIDs[groupIndex + direction]
                slot = next[destination, default: []].count
            } else {
                destination = source
                slot = index + direction
                guard (0...order.count).contains(slot) else { return false }
            }
            let before = next[destination, default: []].dropFirst(slot).first
            next[destination, default: []].insert(id, at: slot)
            moveWindow(id: id, to: destination, before: before, visibleOrderByGroup: next)
        case .create, .app: return false
        }
        return true
    }
}
