import Combine
import Foundation

public struct WindowGroup: Identifiable, Codable, Equatable {
    public let id: String
    public var name: String

    public init(id: String, name: String) {
        self.id = id
        self.name = name
    }
}

public final class GroupStore: ObservableObject {
    public static let ungroupedID = "ungrouped"
    public enum PersistenceErrorOperation { case read, write }

    @Published public private(set) var groups: [WindowGroup]
    @Published public private(set) var revision = 0
    public private(set) var persistenceError: String?
    public private(set) var persistenceErrorOperation: PersistenceErrorOperation?
    @Published public private(set) var persistenceErrorDetail: String?
    public var isReadOnly: Bool { persistenceErrorOperation == .read }

    private struct SavedWindow: Codable, Equatable {
        let id: String
        var appID: String
        var title: String
        var documentURL: String?
        var pinnedPosition: Int? = nil

        init(_ window: WindowInfo) {
            id = UUID().uuidString
            appID = window.appID
            title = window.title
            documentURL = window.documentURL
        }

        /// Accessibility can temporarily omit either attribute during a scan or a manual edit.
        mutating func refreshIdentity(from window: WindowInfo) {
            if appID != window.appID {
                appID = window.appID
                title = window.title
                documentURL = window.documentURL
                return
            }
            if !window.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                title = window.title
            }
            if let url = window.documentURL, !url.isEmpty { documentURL = url }
        }
    }

    private struct State: Codable {
        var groups: [WindowGroup]
        var windowsByGroup: [String: [SavedWindow]]
    }

    private struct WindowKey: Hashable {
        let appID: String
        let title: String
    }

    private let fileURL: URL
    private let legacyURL: URL?
    private var readSource: URL?
    private var windowsByGroup: [String: [SavedWindow]]
    private var activeWindows: [String: WindowInfo] = [:]
    private var activeWindowOrder: [String] = []
    private var savedIDByWindowID: [String: String] = [:]
    // Only newly discovered, unedited rows may be rebound when AX supplies a late identity.
    private var provisionalIDs = Set<String>()
    // A unique app pin matched before AX supplied this window's first document.
    private var pendingPinWindowIDs = Set<String>()
    private var pendingSave: DispatchWorkItem?

    public convenience init(fileURL: URL? = nil) {
        self.init(fileURL: fileURL, applicationSupport: FileManager.default.urls(
            for: .applicationSupportDirectory, in: .userDomainMask)[0])
    }

    init(fileURL: URL? = nil, applicationSupport: URL) {
        self.fileURL = fileURL ?? applicationSupport.appendingPathComponent("Switchrail/groups.json")
        // Explicit URLs belong to isolated stores and must never import a user's layout.
        self.legacyURL = fileURL == nil ? applicationSupport.appendingPathComponent("OpenContexts/groups.json") : nil
        self.groups = [WindowGroup(id: Self.ungroupedID, name: "未分组")]
        self.windowsByGroup = [Self.ungroupedID: []]
        load()
    }

    public func reconcile(_ windows: [WindowInfo]) {
        guard !isReadOnly else { updateLiveWindows(windows); return }
        let (incoming, uniqueWindows) = Self.deduplicated(windows)
        guard incoming != activeWindows else { return }
        updateActiveWindowOrder(uniqueWindows)

        savedIDByWindowID = savedIDByWindowID.filter { incoming[$0.key] != nil }

        // Match the prior identities before changing metadata on provisional rows.
        restoreBindings(for: uniqueWindows)
        for id in activeWindowOrder {
            guard let window = incoming[id] else { continue }
            if let savedID = savedIDByWindowID[window.id] {
                updateSavedWindow(id: savedID, from: window)
            } else {
                appendProvisionalWindow(window)
            }
        }

        activeWindows = incoming
        changed(preferredSavedIDs: uniqueWindows.compactMap { savedIDByWindowID[$0.id] })
    }

    public func updateLiveWindows(_ windows: [WindowInfo]) {
        let (incoming, uniqueWindows) = Self.deduplicated(windows)
        // Recency-only updates never affect our saved order.
        guard incoming != activeWindows else { return }
        restoreBindings(for: uniqueWindows)
        if !isReadOnly { refreshIdentities(uniqueWindows) }
        activeWindows = incoming
        updateActiveWindowOrder(uniqueWindows)
    }

    /// Keep a useful identity for grouped windows without writing every title, badge or clock tick.
    private func refreshIdentities(_ windows: [WindowInfo]) {
        var updates: [String: WindowInfo] = [:]
        for window in windows {
            guard let old = activeWindows[window.id], let savedID = savedIDByWindowID[window.id],
                  old.title != window.title || old.documentURL != window.documentURL else { continue }
            updates[savedID] = window
        }
        guard !updates.isEmpty else { return }
        var needsSave = false
        for group in groups {
            guard let records = windowsByGroup[group.id] else { continue }
            for (index, saved) in records.enumerated() {
                guard let window = updates[saved.id], saved.appID == window.appID,
                      group.id != Self.ungroupedID || saved.pinnedPosition != nil else { continue }
                let hasDocument = window.documentURL?.isEmpty == false
                // Never replace a known document with an empty attribute during a transient AX failure.
                if hasDocument {
                    guard saved.documentURL != window.documentURL else { continue }
                } else {
                    guard saved.documentURL?.isEmpty != false, saved.title != window.title,
                          !window.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                }
                windowsByGroup[group.id]?[index].refreshIdentity(from: window)
                needsSave = true
            }
        }
        if needsSave { scheduleSave() }
    }

    private func scheduleSave() {
        pendingSave?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.save() }
        pendingSave = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: task)
    }

    public func flushPendingChanges() {
        if pendingSave != nil { save() }
    }

    private static func deduplicated(_ windows: [WindowInfo]) -> ([String: WindowInfo], [WindowInfo]) {
        var incoming: [String: WindowInfo] = [:]
        let unique = windows.filter { window in
            guard incoming[window.id] == nil else { return false }
            incoming[window.id] = window
            return true
        }
        return (incoming, unique)
    }

    private func updateActiveWindowOrder(_ windows: [WindowInfo]) {
        let liveIDs = Set(windows.map(\.id))
        activeWindowOrder = activeWindowOrder.filter(liveIDs.contains)
        let known = Set(activeWindowOrder)
        activeWindowOrder += windows.map(\.id).filter { !known.contains($0) }
    }

    public var groupIDsByWindowID: [String: String] {
        let groupBySavedID = Dictionary(uniqueKeysWithValues: windowsByGroup.flatMap { groupID, windows in
            windows.map { ($0.id, groupID) }
        })
        return activeWindows.keys.reduce(into: [:]) { result, id in
            result[id] = savedIDByWindowID[id].flatMap { groupBySavedID[$0] }
        }
    }

    /// The same live rows as the sidebar, including pinned positions and newly opened windows.
    public var orderedWindowIDs: [String] { orderedWindows.map(\.id) }

    private var windowIDBySavedID: [String: String] {
        Dictionary(uniqueKeysWithValues: savedIDByWindowID.map { ($0.value, $0.key) })
    }

    private var orderedWindows: [WindowInfo] {
        let lookup = windowIDBySavedID
        return groups.flatMap { windows(in: $0.id, liveIDs: lookup) }
    }

    public var pinnedWindowIDs: Set<String> {
        let pinned = Set(windowsByGroup.values.joined().filter { $0.pinnedPosition != nil }.map(\.id))
        return Set(savedIDByWindowID.compactMap { pinned.contains($0.value) ? $0.key : nil })
    }

    /// Group headings and order are presentation choices. Turning either off never edits the store.
    public func sidebarWindows(recent: [WindowInfo], grouped: Bool, savedOrder: Bool) -> [String: [WindowInfo]] {
        let ordered = savedOrder ? orderedWindows : recent
        let current = ordered.filter(\.isOnCurrentSpace)
        guard grouped else { return [Self.ungroupedID: current] }
        let membership = groupIDsByWindowID
        return Dictionary(grouping: current) { membership[$0.id] ?? Self.ungroupedID }
    }

    /// A flat view has no group drop zones. Keep the original membership and use
    /// the next visible sibling as the anchor, ignoring neighbors in other groups.
    public func reorderInGroup(id: String, flatOrder: [String]) {
        guard let index = flatOrder.firstIndex(of: id), activeWindows[id] != nil else { return }
        let membership = groupIDsByWindowID
        let group = membership[id] ?? Self.ungroupedID
        let before = flatOrder.dropFirst(index + 1).first {
            (membership[$0] ?? Self.ungroupedID) == group && activeWindows[$0] != nil
        }
        moveWindow(id: id, to: group, before: before)
    }

    public func windows(in groupID: String) -> [WindowInfo] {
        guard groups.contains(where: { $0.id == groupID }) else { return [] }
        return windows(in: groupID, liveIDs: windowIDBySavedID)
    }

    private func windows(in groupID: String, liveIDs windowIDBySavedID: [String: String]) -> [WindowInfo] {
        let savedWindows = windowsByGroup[groupID, default: []].compactMap { saved in
            windowIDBySavedID[saved.id].flatMap { activeWindows[$0] }
        }
        let unsavedWindows = groupID == Self.ungroupedID ? activeWindowOrder.compactMap { id in
            savedIDByWindowID[id] == nil ? activeWindows[id] : nil
        } : []
        let visible = savedWindows + unsavedWindows
        let pinned = windowsByGroup[groupID, default: []].compactMap { saved -> (String, Int)? in
            guard let position = saved.pinnedPosition, let liveID = windowIDBySavedID[saved.id] else {
                return nil
            }
            return (liveID, position)
        }
        guard !pinned.isEmpty else { return visible }
        let byID = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, $0) })
        return Self.arrangedWindowIDs(visible.map(\.id), pinned: pinned).compactMap { byID[$0] }
    }

    public func pinPosition(id: String) -> Int? {
        guard let savedID = savedIDByWindowID[id], let (groupID, index) = location(of: savedID) else { return nil }
        return windowsByGroup[groupID]?[index].pinnedPosition
    }

    public static func availablePinnedPosition(_ requested: Int, occupied: Set<Int>, count: Int) -> Int {
        guard count > 0 else { return 0 }
        var position = max(0, min(requested, count - 1))
        while occupied.contains(position) && position < count - 1 { position += 1 }
        while occupied.contains(position) && position > 0 { position -= 1 }
        if occupied.contains(position) {
            position = count
            while occupied.contains(position) { position += 1 }
        }
        return position
    }

    public static func arrangedWindowIDs(_ ids: [String], pinned: [(String, Int)]) -> [String] {
        guard !ids.isEmpty, !pinned.isEmpty else { return ids }
        var slots = [String?](repeating: nil, count: ids.count)
        let visibleIDs = Set(ids)
        var occupied = Set<Int>()
        var pinnedIDs = Set<String>()
        for (id, requested) in pinned where visibleIDs.contains(id) && pinnedIDs.insert(id).inserted {
            let position = availablePinnedPosition(requested, occupied: occupied, count: slots.count)
            slots[position] = id
            occupied.insert(position)
        }
        let unpinned = ids.filter { !pinnedIDs.contains($0) }
        var next = 0
        for index in slots.indices where slots[index] == nil {
            slots[index] = unpinned[next]
            next += 1
        }
        return slots.compactMap { $0 }
    }

    public func createGroup(name: String) {
        guard !isReadOnly else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let group = WindowGroup(id: UUID().uuidString, name: name)
        groups.append(group)
        windowsByGroup[group.id] = []
        changed()
    }

    public func renameGroup(id: String, name: String) {
        guard !isReadOnly else { return }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard id != Self.ungroupedID, !name.isEmpty,
              let index = groups.firstIndex(where: { $0.id == id }), groups[index].name != name else { return }
        groups[index].name = name
        changed()
    }

    public func deleteGroup(id: String) {
        guard !isReadOnly else { return }
        guard id != Self.ungroupedID,
              let index = groups.firstIndex(where: { $0.id == id }) else { return }
        let pinnedSlots = [Self.ungroupedID: pinnedPositions(in: Self.ungroupedID)]
        groups.remove(at: index)
        let offset = windowsByGroup[Self.ungroupedID, default: []].count
        let transferred = (windowsByGroup.removeValue(forKey: id) ?? []).enumerated().map { index, saved in
            var saved = saved
            if saved.pinnedPosition != nil { saved.pinnedPosition = offset + index }
            return saved
        }
        windowsByGroup[Self.ungroupedID, default: []].append(contentsOf: transferred)
        changed(pinnedSlots: pinnedSlots)
    }

    public func isPinned(id: String) -> Bool {
        pinPosition(id: id) != nil
    }

    public func togglePin(id: String) {
        guard !isReadOnly else { return }
        guard let window = activeWindows[id] else { return }
        let groupID = savedIDByWindowID[id].flatMap(location(of:))?.groupID ?? Self.ungroupedID
        let position = windows(in: groupID).firstIndex(where: { $0.id == id })
        if savedIDByWindowID[id] == nil {
            // Unsaved windows appear after saved ones. Persist the prefix so pinning keeps this row in place.
            for liveID in activeWindowOrder {
                guard savedIDByWindowID[liveID] == nil, let live = activeWindows[liveID] else {
                    if liveID == id { break }
                    continue
                }
                appendProvisionalWindow(live)
                if liveID == id { break }
            }
        }
        guard let savedID = savedIDByWindowID[id], let (savedGroupID, index) = location(of: savedID) else { return }
        provisionalIDs.remove(savedID)
        pendingPinWindowIDs.remove(id)
        updateSavedWindow(id: savedID, from: window)
        let wasPinned = windowsByGroup[savedGroupID]?[index].pinnedPosition != nil
        windowsByGroup[savedGroupID]?[index].pinnedPosition = wasPinned ? nil : position
        changed(preferredSavedIDs: [savedID])
    }

    public func moveWindow(id: String, to groupID: String, before windowID: String? = nil,
                           visibleOrderByGroup: [String: [String]]? = nil) {
        guard !isReadOnly else { return }
        guard id != windowID, groups.contains(where: { $0.id == groupID }) else { return }
        // A drop among recently opened windows needs saved IDs for its neighbors, too.
        if visibleOrderByGroup != nil || (groupID == Self.ungroupedID && activeWindows[id] != nil) {
            persistUnsavedLiveWindows()
        }
        // Other groups can temporarily have fewer rows than their stored pin positions.
        // A drag must not save those clamped positions as permanent edits.
        let source = savedIDByWindowID[id].flatMap(location(of:))?.groupID ?? Self.ungroupedID
        let affected = groups.filter { $0.id == groupID || $0.id == source }
        var order = visibleOrderByGroup?.filter { $0.key == groupID || $0.key == source }
            ?? Dictionary(uniqueKeysWithValues: affected.map {
                ($0.id, windows(in: $0.id).map(\.id).filter { $0 != id })
            })
        if visibleOrderByGroup == nil {
            let index = windowID.flatMap { order[groupID]?.firstIndex(of: $0) }
                ?? order[groupID, default: []].count
            order[groupID, default: []].insert(id, at: index)
        }
        let destination = windows(in: groupID).map(\.id).filter { $0 != id }
        let requestedPosition = windowID.flatMap { destination.firstIndex(of: $0) } ?? destination.count
        let movedKey = activeWindows[id].map { WindowKey(appID: $0.appID, title: $0.title) }
        let pinnedSlots = Dictionary(uniqueKeysWithValues: affected.map {
            ($0.id, pinnedPositions(in: $0.id).filter { $0.0 != movedKey })
        })
        if savedIDByWindowID[id] == nil {
            guard let window = activeWindows[id] else { return }
            let saved = SavedWindow(window)
            savedIDByWindowID[id] = saved.id
            let beforeSavedID = windowID.flatMap { savedIDByWindowID[$0] }
            let index = beforeSavedID.flatMap { id in
                windowsByGroup[groupID, default: []].firstIndex(where: { $0.id == id })
            } ?? windowsByGroup[groupID, default: []].endIndex
            windowsByGroup[groupID, default: []].insert(saved, at: index)
            positionDraggedWindow(savedID: saved.id, in: groupID, requested: requestedPosition)
            changed(preferredSavedIDs: [saved.id], pinnedSlots: pinnedSlots,
                    visibleOrderByGroup: order)
            return
        }
        guard let savedID = savedIDByWindowID[id] else { return }
        let beforeSavedID = windowID.flatMap { savedIDByWindowID[$0] }
        if beforeSavedID == savedID { return }
        provisionalIDs.remove(savedID)
        pendingPinWindowIDs.remove(id)
        if let window = activeWindows[id] { updateSavedWindow(id: savedID, from: window) }

        guard let (sourceGroupID, sourceIndex) = location(of: savedID),
              let moved = windowsByGroup[sourceGroupID]?.remove(at: sourceIndex) else { return }
        let index = beforeSavedID.flatMap { id in
            windowsByGroup[groupID, default: []].firstIndex(where: { $0.id == id })
        } ?? windowsByGroup[groupID, default: []].endIndex
        windowsByGroup[groupID, default: []].insert(moved, at: index)
        positionDraggedWindow(savedID: moved.id, in: groupID, requested: requestedPosition)
        changed(preferredSavedIDs: [moved.id], pinnedSlots: pinnedSlots,
                visibleOrderByGroup: order)
    }

    public func moveGroup(id: String, before groupID: String?) {
        guard !isReadOnly else { return }
        guard id != Self.ungroupedID,
              let source = groups.firstIndex(where: { $0.id == id }),
              groupID != Self.ungroupedID, groupID != id else { return }
        let group = groups.remove(at: source)
        let destination = groupID.flatMap { target in groups.firstIndex(where: { $0.id == target }) }
            ?? groups.endIndex
        groups.insert(group, at: destination)
        changed()
    }

    /// Title (or app, when untitled) key used to group same-looking windows.
    private static func titleKey(appID: String, title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "application\u{0}\(appID)"
            : "title\u{0}\(appID)\u{0}\(title)"
    }

    private static func documentKey(appID: String, documentURL: String?) -> String? {
        guard let documentURL, !documentURL.isEmpty else { return nil }
        return "document\u{0}\(appID)\u{0}\(documentURL)"
    }

    private static func matchKeys(appID: String, title: String, documentURL: String?) -> [String] {
        let title = titleKey(appID: appID, title: title)
        guard let document = documentKey(appID: appID, documentURL: documentURL) else { return [title] }
        return title.hasPrefix("title") ? [title, document] : [document]
    }

    private func restoreBindings(for windows: [WindowInfo]) {
        let liveIDs = Set(windows.map(\.id))
        let late = Set(windows.compactMap { window -> String? in
            if pendingPinWindowIDs.contains(window.id), window.documentURL?.isEmpty == false { return window.id }
            guard let old = activeWindows[window.id], old.appID == window.appID,
                  savedIDByWindowID[window.id].map(provisionalIDs.contains) ?? true else { return nil }
            let receivedDocument = old.documentURL?.isEmpty != false && window.documentURL?.isEmpty == false
            let receivedTitle = old.title != window.title
                && old.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !window.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return receivedDocument || receivedTitle ? window.id : nil
        })
        guard !late.isEmpty || liveIDs != Set(activeWindows.keys) else { return }
        var savedByKey: [String: [String]] = [:]
        var savedByID: [String: SavedWindow] = [:]
        for group in groups {
            for saved in windowsByGroup[group.id, default: []] {
                savedByID[saved.id] = saved
                for key in Self.matchKeys(appID: saved.appID, title: saved.title, documentURL: saved.documentURL) {
                    savedByKey[key, default: []].append(saved.id)
                }
            }
        }

        let ungroupedIDs = Set(windowsByGroup[Self.ungroupedID, default: []].map(\.id))
        func groupedDocument(for window: WindowInfo) -> String? {
            guard let key = Self.documentKey(appID: window.appID, documentURL: window.documentURL),
                  let matches = savedByKey[key], matches.count == 1, !ungroupedIDs.contains(matches[0])
            else { return nil }
            return matches[0]
        }

        var usedSavedIDs = Set(savedIDByWindowID.filter { liveIDs.contains($0.key) }.values)
        // Resolve late URLs before reserving exact matches, so another window in
        // this same scan can reclaim the pin regardless of scan order.
        if !pendingPinWindowIDs.isEmpty {
            for window in windows where late.contains(window.id) {
                guard pendingPinWindowIDs.remove(window.id) != nil,
                      let exact = groupedDocument(for: window), !usedSavedIDs.contains(exact),
                      let pin = savedIDByWindowID.removeValue(forKey: window.id) else { continue }
                usedSavedIDs.remove(pin)
            }
        }
        // Reverse once per scan. Rebuilding the dictionary for every match is quadratic at startup.
        let previousBindings = windowIDBySavedID
        let liveByApp = Dictionary(grouping: windows, by: \.appID)
        let pinnedByApp = Dictionary(grouping: savedByID.values.filter { $0.pinnedPosition != nil },
                                     by: \.appID)
        for (appID, live) in liveByApp where live.count == 1 {
            guard let window = live.first, let pinned = pinnedByApp[appID], pinned.count == 1,
                  let saved = pinned.first, savedIDByWindowID[window.id] == nil,
                  !usedSavedIDs.contains(saved.id) else { continue }
            // A unique app pin outranks ungrouped history, but must not take a document
            // that the user explicitly placed in a different custom group.
            if groupedDocument(for: window) != nil { continue }
            if window.documentURL?.isEmpty != false { pendingPinWindowIDs.insert(window.id) }
            if let previous = previousBindings[saved.id] { savedIDByWindowID.removeValue(forKey: previous) }
            savedIDByWindowID[window.id] = saved.id
            usedSavedIDs.insert(saved.id)
        }
        var replaced = Set<String>()
        // Reserve all exact documents before a title-only row can claim one. Reverse
        // order preserves the established tiebreak between identical live titles.
        for documentsFirst in [true, false] {
            for window in windows.reversed() {
                if let bound = savedIDByWindowID[window.id] {
                    guard late.contains(window.id), provisionalIDs.contains(bound) else { continue }
                }
                let document = Self.documentKey(appID: window.appID, documentURL: window.documentURL)
                guard (document != nil) == documentsFirst else { continue }
                let key = document ?? Self.titleKey(appID: window.appID, title: window.title)
                guard let candidates = savedByKey[key], candidates.count == 1,
                      let savedID = candidates.first, !usedSavedIDs.contains(savedID) else { continue }
                if let previous = previousBindings[savedID] { savedIDByWindowID.removeValue(forKey: previous) }
                if let temporary = savedIDByWindowID[window.id], provisionalIDs.remove(temporary) != nil {
                    replaced.insert(temporary)
                }
                savedIDByWindowID[window.id] = savedID
                usedSavedIDs.insert(savedID)
            }
        }
        if !pendingPinWindowIDs.isEmpty {
            pendingPinWindowIDs.formIntersection(savedIDByWindowID.keys)
        }
        if !replaced.isEmpty {
            windowsByGroup[Self.ungroupedID]?.removeAll { replaced.contains($0.id) }
            scheduleSave()
        }
    }

    private func location(of savedID: String) -> (groupID: String, index: Int)? {
        for group in groups {
            if let index = windowsByGroup[group.id]?.firstIndex(where: { $0.id == savedID }) {
                return (group.id, index)
            }
        }
        return nil
    }

    private func updateSavedWindow(id: String, from window: WindowInfo) {
        guard let (groupID, index) = location(of: id) else { return }
        windowsByGroup[groupID]?[index].refreshIdentity(from: window)
    }

    private func changed(preferredSavedIDs: [String] = [],
                         pinnedSlots: [String: [(WindowKey, Int)]] = [:],
                         visibleOrderByGroup: [String: [String]]? = nil) {
        normalizeDuplicateRecords(preferredSavedIDs: preferredSavedIDs, pinnedSlots: pinnedSlots)
        if let visibleOrderByGroup {
            let liveIDs = Set(activeWindows.keys.compactMap { savedIDByWindowID[$0] })
            for (groupID, visibleIDs) in visibleOrderByGroup where groups.contains(where: { $0.id == groupID }) {
                alignSavedOrder(in: groupID, with: visibleIDs)
                let records = windowsByGroup[groupID, default: []]
                // Pin slots count all live windows. A sidebar preview omits other
                // Spaces, so reserve their pins before numbering the edited rows.
                let edited = Set(visibleIDs.compactMap { savedIDByWindowID[$0] })
                let live = records.filter { liveIDs.contains($0.id) }
                let otherPins = live.compactMap { record -> (String, Int)? in
                    guard !edited.contains(record.id), let slot = record.pinnedPosition else { return nil }
                    return (record.id, slot)
                }
                let ordered = Self.arrangedWindowIDs(live.map(\.id), pinned: otherPins)
                let positions = Dictionary(uniqueKeysWithValues: ordered.enumerated().map { ($0.element, $0.offset) })
                for index in records.indices where records[index].pinnedPosition != nil {
                    let id = records[index].id
                    if edited.contains(id), let position = positions[id] {
                        windowsByGroup[groupID]?[index].pinnedPosition = position
                    }
                }
            }
        }
        save()
        revision += 1
    }

    private func appendProvisionalWindow(_ window: WindowInfo) {
        let saved = SavedWindow(window)
        windowsByGroup[Self.ungroupedID, default: []].append(saved)
        savedIDByWindowID[window.id] = saved.id
        provisionalIDs.insert(saved.id)
    }

    private func persistUnsavedLiveWindows() {
        for id in activeWindowOrder where savedIDByWindowID[id] == nil {
            guard let window = activeWindows[id] else { continue }
            appendProvisionalWindow(window)
        }
    }

    private func alignSavedOrder(in groupID: String, with visibleIDs: [String]) {
        guard var records = windowsByGroup[groupID] else { return }
        let ranks = Dictionary(uniqueKeysWithValues: visibleIDs.enumerated().compactMap { offset, id
            -> (String, Int)? in
            savedIDByWindowID[id].map { ($0, offset) }
        })
        let activeIndices = records.indices.filter { ranks[records[$0].id] != nil }
        let ordered = activeIndices.map { records[$0] }.sorted {
            ranks[$0.id, default: .max] < ranks[$1.id, default: .max]
        }
        for (index, record) in zip(activeIndices, ordered) { records[index] = record }
        windowsByGroup[groupID] = records
    }

    private func pinnedPositions(in groupID: String) -> [(WindowKey, Int)] {
        windowsByGroup[groupID, default: []].compactMap { saved in
            saved.pinnedPosition.map { (WindowKey(appID: saved.appID, title: saved.title), $0) }
        }
    }

    private func positionDraggedWindow(savedID: String, in groupID: String, requested: Int) {
        guard let index = windowsByGroup[groupID]?.firstIndex(where: { $0.id == savedID }) else { return }
        let moved = windowsByGroup[groupID]![index]
        let key = WindowKey(appID: moved.appID, title: moved.title)
        guard moved.pinnedPosition != nil || windowsByGroup[groupID, default: []].contains(where: {
            $0.id != savedID && $0.appID == key.appID && $0.title == key.title && $0.pinnedPosition != nil
        }) else { return }
        windowsByGroup[groupID]?[index].pinnedPosition = requested
    }

    private func normalizeDuplicateRecords(preferredSavedIDs: [String] = [],
                                           pinnedSlots: [String: [(WindowKey, Int)]] = [:]) {
        let priority = Dictionary(uniqueKeysWithValues: preferredSavedIDs.enumerated().map { ($0.element, $0.offset) })
        let liveSavedIDs = Set(savedIDByWindowID.compactMap { liveID, savedID in
            activeWindows[liveID] == nil ? nil : savedID
        })
        for group in groups {
            let oldWindows = windowsByGroup[group.id, default: []]
            let slots = pinnedSlots[group.id] ?? pinnedPositions(in: group.id)
            let protectedIDs = Set(oldWindows.filter {
                liveSavedIDs.contains($0.id) || $0.pinnedPosition != nil
            }.map(\.id))
            let protectedKeys = Set(oldWindows.filter { protectedIDs.contains($0.id) }
                .map { WindowKey(appID: $0.appID, title: $0.title) })
            var winnerByKey: [WindowKey: Int] = [:]
            for (index, saved) in oldWindows.enumerated() {
                let key = WindowKey(appID: saved.appID, title: saved.title)
                if let previous = winnerByKey[key],
                   priority[oldWindows[previous].id, default: -1] > priority[saved.id, default: -1] {
                    continue
                }
                winnerByKey[key] = index
            }
            let pinnedKeys = Set(oldWindows.filter { $0.pinnedPosition != nil }
                .map { WindowKey(appID: $0.appID, title: $0.title) })
            var keptWindows = oldWindows.enumerated().compactMap { index, saved -> SavedWindow? in
                let key = WindowKey(appID: saved.appID, title: saved.title)
                guard protectedIDs.contains(saved.id)
                    || (!protectedKeys.contains(key) && winnerByKey[key] == index) else { return nil }
                var winner = saved
                if winner.pinnedPosition == nil, pinnedKeys.contains(key), !protectedKeys.contains(key) {
                    winner.pinnedPosition = oldWindows.first(where: {
                        $0.appID == key.appID && $0.title == key.title && $0.pinnedPosition != nil
                    })?.pinnedPosition
                }
                return winner
            }
            var seenPinnedKeys = Set<WindowKey>()
            let distinctSlots = slots.filter { seenPinnedKeys.insert($0.0).inserted }
            var nextSlot = 0
            for (key, index) in distinctSlots.sorted(by: { $0.1 < $1.1 }) {
                guard let current = keptWindows.firstIndex(where: {
                    $0.appID == key.appID && $0.title == key.title && $0.pinnedPosition != nil
                }) else { continue }
                var pinned = keptWindows.remove(at: current)
                pinned.pinnedPosition = index
                // Repeated insertion at the same slot would flip tied pins on every save.
                let insertion = min(max(index, nextSlot), keptWindows.count)
                keptWindows.insert(pinned, at: insertion)
                nextSlot = insertion + 1
            }
            if keptWindows != oldWindows { windowsByGroup[group.id] = keptWindows }
        }
        let retainedIDs = Set(windowsByGroup.values.flatMap { $0.map(\.id) })
        savedIDByWindowID = savedIDByWindowID.filter { retainedIDs.contains($0.value) }
        provisionalIDs.formIntersection(retainedIDs)
    }

    /// A read failure protects the original file. A write failure retains the edited layout.
    @discardableResult
    public func retryPersistence() -> Bool {
        switch persistenceErrorOperation {
        case .read:
            load()
            guard !isReadOnly else { return false }
            let windows = activeWindowOrder.compactMap { activeWindows[$0] }
            activeWindows = [:]
            savedIDByWindowID = [:]
            provisionalIDs = []
            pendingPinWindowIDs = []
            updateLiveWindows(windows)
            revision += 1
        case .write:
            save()
        case nil:
            break
        }
        return persistenceErrorOperation == nil
    }

    private func clearError() {
        guard persistenceErrorOperation != nil else { return }
        persistenceError = nil
        persistenceErrorOperation = nil
        persistenceErrorDetail = nil
    }

    private func readIfPresent(_ url: URL) throws -> Data? {
        readSource = url
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    private func load() {
        do {
            // Never fall back to the old layout if the new file is damaged or inaccessible.
            let data: Data
            if let current = try readIfPresent(fileURL) {
                data = current
            } else if let legacyURL, let original = try readIfPresent(legacyURL) {
                data = original
            } else {
                clearError()
                return
            }
            let state = try JSONDecoder().decode(State.self, from: data)
            let ids = state.groups.map(\.id)
            let savedCount = state.windowsByGroup.values.reduce(0) { $0 + $1.count }
            guard ids.first == Self.ungroupedID, state.groups.first?.name == "未分组",
                  Set(ids).count == ids.count,
                  Set(state.windowsByGroup.keys).isSubset(of: Set(ids)),
                  state.windowsByGroup.values.flatMap({ $0 }).allSatisfy({
                      $0.pinnedPosition.map { $0 >= 0 } ?? true
                  }),
                  Set(state.windowsByGroup.values.flatMap { $0.map(\.id) }).count == savedCount else {
                throw CocoaError(.fileReadCorruptFile)
            }
            if readSource != fileURL {
                // Validate before importing. A concurrent first launch must not lose its edits.
                try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                        withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .withoutOverwriting)
            }
            groups = state.groups
            windowsByGroup = state.windowsByGroup
            for id in ids where windowsByGroup[id] == nil { windowsByGroup[id] = [] }
            clearError()
        } catch {
            persistenceError = "无法读取分组数据：\(error.localizedDescription)"
            persistenceErrorOperation = .read
            persistenceErrorDetail = error.localizedDescription
            return
        }
    }

    /// Retry a previous write failure on normal quit, including changes still waiting for the timer.
    /// A read-only store cannot contain edits and should never overwrite the damaged file.
    public func prepareToQuit() -> Bool {
        if pendingSave != nil || persistenceErrorOperation == .write { save() }
        return persistenceErrorOperation != .write
    }

    private func encodedLayout() throws -> Data {
        let records = Dictionary(uniqueKeysWithValues: groups.map { group in
            (group.id, windowsByGroup[group.id, default: []])
        })
        return try JSONEncoder().encode(State(groups: groups, windowsByGroup: records))
    }

    /// Preserve the original bytes on a failed read, or the latest in-memory edits on a failed write.
    /// Saving a copy never clears the warning or redirects subsequent saves.
    public func saveRecoveryCopy(to destination: URL) throws {
        let data = try isReadOnly ? Data(contentsOf: readSource ?? fileURL) : encodedLayout()
        try data.write(to: destination, options: .withoutOverwriting)
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        guard !isReadOnly else { return }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try encodedLayout().write(to: fileURL, options: .atomic)
            clearError()
        } catch {
            persistenceError = "无法保存分组数据：\(error.localizedDescription)"
            persistenceErrorOperation = .write
            persistenceErrorDetail = error.localizedDescription
        }
    }
}
