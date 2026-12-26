import AppKit
import ApplicationServices
import OpenContextsCore

@MainActor
enum NewWindowCommand {
    private static let queue = DispatchQueue(label: "Switchrail.NewWindow", qos: .userInitiated)

    /// Invoke the selected application's own command. Sending ⌘N to the front app could
    /// create a document or compose a message in an entirely different application.
    static func perform(for window: WindowInfo, completion: @escaping (Bool) -> Void) {
        let pid = window.processID
        guard pid > 0, pid != ProcessInfo.processInfo.processIdentifier, AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              (app.bundleIdentifier ?? app.bundleURL?.path) == window.appID else {
            completion(false)
            return
        }
        let initialPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let probe = WindowMenuProbe(pid: pid, appID: window.appID)
        queue.async {
            let pressed = probe.press(in: app)
            DispatchQueue.main.async {
                if pressed, !app.isTerminated, !app.isActive,
                   NSWorkspace.shared.frontmostApplication?.processIdentifier == initialPID {
                    if app.isHidden { app.unhide() }
                    _ = app.activate(options: [])
                }
                completion(pressed)
            }
        }
    }

    static func selfCheck() -> Bool {
        let finder = WindowMenuProbe(pid: 1, appID: "com.apple.finder")
        let browser = WindowMenuProbe(pid: 2, appID: "com.apple.Safari")
        let terminal = WindowMenuProbe(pid: 3, appID: "com.apple.Terminal")
        return finder.matches("New Finder Window") && finder.matches("新規Finderウインドウ")
            && !browser.matches("New Finder Window") && browser.matches("New Window")
            && browser.matches("Nueva ventana") && browser.matches("Nouvelle fenêtre")
            && browser.matches("新建窗口") && browser.matches("新規ウインドウ")
            && !browser.matches("New Private Window") && !browser.matches("New Window…")
            && !browser.matches("New Document") && !browser.matches("New Tab")
            && browser.acceptsMenu("File") && !browser.acceptsMenu("Window")
            && !browser.acceptsMenu("Shell") && terminal.acceptsMenu("Shell")
            && terminal.isDefaultProfile("New Window with Profile – Basic", key: "N", modifiers: 0)
            && !terminal.isDefaultProfile("Basic", key: "N", modifiers: 0)
            && !terminal.isDefaultProfile("New Window with Profile – Basic", key: "N", modifiers: 1)
    }
}

private struct WindowMenuProbe {
    let pid: pid_t
    let appID: String
    private let deadline = ProcessInfo.processInfo.systemUptime + 1
    private var terminal: Bool { appID == "com.apple.Terminal" }
    private var current: Bool { ProcessInfo.processInfo.systemUptime < deadline }

    init(pid: pid_t, appID: String) {
        self.pid = pid
        self.appID = appID
    }

    func acceptsMenu(_ name: String) -> Bool {
        if terminal { return ["Shell", "シェル"].contains(name) }
        // The Window menu can include arbitrary document titles, even "New Window".
        return ["File", "Archivo", "Fichier", "ファイル", "文件", "檔案"].contains(name)
    }

    func matches(_ name: String) -> Bool {
        let title = name.lowercased()
        if ["new window", "nueva ventana", "nouvelle fenêtre", "新規ウインドウ", "新規ウィンドウ",
            "新建窗口", "新增視窗", "開新視窗"].contains(title) { return true }
        guard appID == "com.apple.finder" else { return false }
        return ["new finder window", "nueva ventana del finder", "nueva ventana de finder",
                "nouvelle fenêtre finder", "nouvelle fenêtre du finder", "新規finderウインドウ",
                "新建访达窗口", "新建“访达”窗口", "新建finder窗口", "新增finder視窗"].contains(title)
    }

    // Terminal appends the user's profile name. Only use the ordinary Command-N
    // entry in Shell > New Window, never an arbitrary profile in that submenu.
    func isDefaultProfile(_ name: String, key: String?, modifiers: Int?) -> Bool {
        guard terminal, key?.lowercased() == "n", modifiers == 0 else { return false }
        return ["New Window with Profile", "Nueva ventana con perfil", "Nouvelle fenêtre avec le profil",
                "新規ウインドウ（プロファイル）", "使用描述文件新建窗口"].contains { name.hasPrefix($0) }
    }

    private func read<T>(_ element: AXUIElement, _ key: String) -> T? {
        guard current else { return nil }
        AXUIElementSetMessagingTimeout(element, 0.15)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success,
              let value else { return nil }
        return value as? T
    }

    private func enabledItem(_ item: AXUIElement) -> Bool {
        let role: String? = read(item, kAXRoleAttribute)
        let enabled: NSNumber? = read(item, kAXEnabledAttribute)
        return role == kAXMenuItemRole && enabled?.boolValue == true
    }

    private func isLeaf(_ item: AXUIElement) -> Bool {
        // Command items may omit AXChildren entirely. Never press a submenu.
        var count: CFIndex = 0
        let result = AXUIElementGetAttributeValueCount(item, kAXChildrenAttribute as CFString, &count)
        return result == .attributeUnsupported || result == .noValue || (result == .success && count == 0)
    }

    private func entries(under parent: AXUIElement) -> [AXUIElement]? {
        guard let children: [AXUIElement] = read(parent, kAXChildrenAttribute),
              children.count == 1, let menu = children.first,
              let role: String = read(menu, kAXRoleAttribute), role == kAXMenuRole else { return nil }
        return read(menu, kAXChildrenAttribute)
    }

    private func defaultProfile(_ item: AXUIElement) -> Bool {
        guard let title: String = read(item, kAXTitleAttribute) else { return false }
        let flags: NSNumber? = read(item, kAXMenuItemCmdModifiersAttribute)
        return isDefaultProfile(title, key: read(item, kAXMenuItemCmdCharAttribute), modifiers: flags?.intValue)
    }

    func press(in app: NSRunningApplication) -> Bool {
        guard !app.isTerminated, let bar: AXUIElement = read(AXUIElementCreateApplication(pid), kAXMenuBarAttribute),
              let menus: [AXUIElement] = read(bar, kAXChildrenAttribute) else { return false }
        for menu in menus where current {
            guard let title: String = read(menu, kAXTitleAttribute), acceptsMenu(title),
                  let role: String = read(menu, kAXRoleAttribute), role == kAXMenuBarItemRole,
                  let items = entries(under: menu) else { continue }
            for item in items where current {
                guard let name: String = read(item, kAXTitleAttribute), matches(name),
                      enabledItem(item) else { continue }
                let target: AXUIElement
                if terminal {
                    guard let profiles = entries(under: item),
                          let profile = profiles.first(where: defaultProfile) else { return false }
                    target = profile
                } else {
                    target = item
                }
                var owner: pid_t = 0
                guard AXUIElementGetPid(target, &owner) == .success, owner == pid,
                      enabledItem(target), isLeaf(target),
                      let finalTitle: String = read(target, kAXTitleAttribute),
                      (terminal ? defaultProfile(target) : finalTitle == name),
                      !app.isTerminated, current else { return false }
                // Never retry on timeout. The application may already have created a window.
                return AXUIElementPerformAction(target, kAXPressAction as CFString) == .success
            }
        }
        return false
    }
}
