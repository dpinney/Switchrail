import Foundation

/// A single presentation, shared by every display. Only window and settings
/// changes rebuild the ordered sections and group membership.
public struct SwitcherSession {
    public let processID: Int32?
    public private(set) var results: [WindowSearch.Match] = []
    public private(set) var selectedIndex = 0
    public private(set) var query = ""
    public private(set) var windowCount = 0
    public private(set) var groupID: String?
    public private(set) var groupIDs: [String: String] = [:]
    public private(set) var groupCounts: [String: Int] = [:]
    public private(set) var followsSavedOrder = false

    private var sections: [[WindowInfo]] = []
    private var scopedSections: [[WindowInfo]] = []
    private var selectionBeforeSearch: String?

    public var selectedWindowID: String? {
        results.indices.contains(selectedIndex) ? results[selectedIndex].window.id : nil
    }

    public init?(windows: [WindowInfo], processID: Int32?, allSpaces: Bool,
                 assignments: [String: String]?, startsInGroupMode: Bool,
                 focusedID: String?, reverse: Bool, savedOrder: [String]? = nil) {
        self.processID = processID
        guard load(windows, allSpaces: allSpaces, assignments: assignments, savedOrder: savedOrder) else { return nil }
        if startsInGroupMode {
            groupID = focusedID.flatMap { groupIDs[$0] }
                ?? sections.joined().first.flatMap { groupIDs[$0.id] }
        }
        updateScope()
        if followsSavedOrder, let focusedIndex = index(of: focusedID) {
            selectedIndex = focusedIndex
            step(reverse ? -1 : 1)
        } else if reverse {
            selectedIndex = results.count - 1
        } else if selectedWindowID == focusedID, results.count > 1 {
            selectedIndex = 1
        }
    }

    /// Returns false when no eligible windows remain, even outside the current group.
    public mutating func refresh(windows: [WindowInfo], allSpaces: Bool,
                                 assignments: [String: String]?, savedOrder: [String]? = nil) -> Bool {
        let selected = selectedWindowID
        let hasWindows = load(windows, allSpaces: allSpaces, assignments: assignments, savedOrder: savedOrder)
        if groupID != nil, let selected, let destination = groupIDs[selected] {
            groupID = destination
        } else if let groupID, groupCounts[groupID] == nil {
            self.groupID = nil
        }
        updateScope()
        selectedIndex = index(of: selected) ?? min(selectedIndex, max(0, results.count - 1))
        return hasWindows
    }

    public mutating func changeGroup(to id: String?) -> Bool {
        guard id != groupID else { return false }
        if let id, groupCounts[id] == nil { return false }
        let selected = selectedWindowID
        groupID = id
        if let id, let previous = selectionBeforeSearch, groupIDs[previous] != id {
            selectionBeforeSearch = nil
        }
        updateScope()
        selectedIndex = index(of: selected) ?? 0
        return true
    }

    public mutating func search(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != query else { return }
        if query.isEmpty { selectionBeforeSearch = selectedWindowID }
        query = trimmed
        filter()
        selectedIndex = query.isEmpty ? index(of: selectionBeforeSearch) ?? 0 : 0
    }

    public mutating func step(_ amount: Int) {
        guard !results.isEmpty else { return }
        let count = results.count
        selectedIndex = (selectedIndex + amount % count + count) % count
    }

    public mutating func select(id: String) -> Bool {
        guard let index = index(of: id), index != selectedIndex else { return false }
        selectedIndex = index
        return true
    }

    private func index(of id: String?) -> Int? {
        guard let id else { return nil }
        return results.firstIndex { $0.window.id == id }
    }

    private mutating func load(_ windows: [WindowInfo], allSpaces: Bool,
                               assignments: [String: String]?, savedOrder: [String]?) -> Bool {
        let candidates = processID.map { pid in windows.filter { $0.processID == pid } } ?? windows
        sections = WindowSwitcher.sections(candidates, allSpaces: allSpaces)
        followsSavedOrder = savedOrder != nil
        if let savedOrder {
            // Keep desktop headings intact. Unranked windows retain their relative order at the end.
            let ranks = Dictionary(savedOrder.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: min)
            var seen = Set<String>()
            sections = sections.map { section in
                section.filter { seen.insert($0.id).inserted }.sorted {
                    ranks[$0.id, default: .max] < ranks[$1.id, default: .max]
                }
            }
        }
        groupIDs = [:]
        groupCounts = [:]
        if let assignments {
            for window in sections.joined() {
                let id = assignments[window.id] ?? GroupStore.ungroupedID
                groupIDs[window.id] = id
                groupCounts[id, default: 0] += 1
            }
        }
        return sections.contains { !$0.isEmpty }
    }

    private mutating func updateScope() {
        if let groupID {
            scopedSections = sections.map { section in section.filter { groupIDs[$0.id] == groupID } }
        } else {
            scopedSections = sections
        }
        windowCount = scopedSections.reduce(0) { $0 + $1.count }
        filter()
    }

    private mutating func filter() {
        results = scopedSections.flatMap { WindowSearch.filter($0, query: query) }
    }
}
