import AppKit
import OpenContextsCore

/// One edit session covers every copy of the switcher, including secondary displays.
@MainActor
final class SwitcherEditor: NSObject {
    private let store: GroupStore
    private let settings: AppSettings
    private let onBegin: (String) -> Void
    private let onEnd: () -> Void
    private let allowEdit: () -> Bool
    let switchingWithControl: () -> Bool
    private(set) var sourceID: String?
    private(set) var isShowingMenu = false
    var visiblePins: Set<String> { settings.switcherShowsPins ? store.pinnedWindowIDs : [] }

    init(store: GroupStore, settings: AppSettings, onBegin: @escaping (String) -> Void,
         onEnd: @escaping () -> Void, switchingWithControl: @escaping () -> Bool = { false },
         allowEdit: @escaping () -> Bool = { true }) {
        self.allowEdit = allowEdit
        self.switchingWithControl = switchingWithControl
        self.store = store
        self.settings = settings
        self.onBegin = onBegin
        self.onEnd = onEnd
    }

    func isPinned(_ id: String) -> Bool { store.isPinned(id: id) }

    func begin(_ id: String, menu: Bool = false) {
        guard sourceID == nil else { return }
        sourceID = id
        isShowingMenu = menu
        onBegin(id)
    }

    func finish() {
        guard sourceID != nil else { return }
        sourceID = nil
        isShowingMenu = false
        onEnd()
    }

    // Never infer a change of membership from neighboring rows in a filtered or flat list.
    func canDrop(on target: String) -> Bool {
        guard let sourceID, sourceID != target else { return false }
        let groups = store.groupIDsByWindowID
        return (groups[sourceID] ?? GroupStore.ungroupedID) == (groups[target] ?? GroupStore.ungroupedID)
    }

    func drop(on target: String, after: Bool) {
        guard let sourceID, canDrop(on: target), allowEdit() else { return }
        let group = store.groupIDsByWindowID[sourceID] ?? GroupStore.ungroupedID
        let windows = store.windows(in: group)
        guard let source = windows.first(where: { $0.id == sourceID }),
              let dest = windows.first(where: { $0.id == target }),
              source.space?.id == dest.space?.id else { return }
        let others = windows.filter { $0.id != sourceID }
        guard let index = others.firstIndex(where: { $0.id == target }) else { return }
        let next = index + (after ? 1 : 0)
        let before = next < others.count ? others[next].id : nil
        settings.setSwitcherUsesSidebarOrder(true)
        store.moveWindow(id: sourceID, to: group, before: before)
    }

    func menu(for id: String) -> NSMenu {
        let menu = NSMenu()
        let language = settings.language
        let pin = menu.addItem(withTitle: L10n.text(isPinned(id) ? "Unpin" : "Pin", language: language),
                               action: #selector(togglePin(_:)), keyEquivalent: "")
        pin.target = self
        pin.representedObject = id
        if settings.switcherGroupsEnabled, store.groups.count > 1 {
            let move = menu.addItem(withTitle: L10n.text("Move to Group", language: language),
                                    action: nil, keyEquivalent: "")
            let groups = NSMenu()
            let current = store.groupIDsByWindowID[id] ?? GroupStore.ungroupedID
            for group in store.groups {
                let name = group.id == GroupStore.ungroupedID
                    ? L10n.text("Ungrouped", language: language) : group.name
                let item = groups.addItem(withTitle: name, action: #selector(moveToGroup(_:)), keyEquivalent: "")
                item.representedObject = [id, group.id]
                item.target = self
                item.state = group.id == current ? .on : .off
            }
            move.submenu = groups
        }
        menu.addItem(.separator())
        let order = menu.addItem(withTitle: L10n.text("Use Saved Order", language: language),
                                 action: #selector(toggleOrder(_:)), keyEquivalent: "")
        order.target = self
        order.state = settings.switcherUsesSidebarOrder ? .on : .off
        return menu
    }

    @objc private func togglePin(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String, allowEdit() else { return }
        if !isPinned(id) { settings.setSwitcherUsesSidebarOrder(true) }
        store.togglePin(id: id)
    }

    @objc private func moveToGroup(_ sender: NSMenuItem) {
        guard let pair = sender.representedObject as? [String], pair.count == 2, allowEdit(),
              (store.groupIDsByWindowID[pair[0]] ?? GroupStore.ungroupedID) != pair[1] else { return }
        store.moveWindow(id: pair[0], to: pair[1])
    }

    @objc private func toggleOrder(_ sender: NSMenuItem) {
        settings.setSwitcherUsesSidebarOrder(!settings.switcherUsesSidebarOrder)
    }
}
