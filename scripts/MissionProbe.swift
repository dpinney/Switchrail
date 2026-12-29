// Disposable GitHub-hosted Mac only. No permission changes or user documents.
import AppKit
import ApplicationServices
import ScreenCaptureKit

func note(_ line: String) {
    FileHandle.standardOutput.write(Data((line + "\n").utf8))
}

func get<T>(_ key: String, _ e: AXUIElement) -> T? {
    var raw: CFTypeRef?
    guard AXUIElementCopyAttributeValue(e, key as CFString, &raw) == .success else { return nil }
    return raw as? T
}

func bounds(_ e: AXUIElement) -> CGRect? {
    var point = CGPoint.zero
    var size = CGSize.zero
    guard let axp: AXValue = get(kAXPositionAttribute,e), let axs: AXValue = get(kAXSizeAttribute,e),
          AXValueGetValue(axp,.cgPoint,&point), AXValueGetValue(axs,.cgSize,&size) else { return nil }
    return CGRect(origin:point,size:size)
}

func desc(_ rect: CGRect?) -> String {
    guard let r = rect else { return "?" }
    return [r.minX, r.minY, r.width, r.height].map { String(format:"%.1f",Double($0)) }.joined(separator:",")
}

func list(_ element: AXUIElement, depth: Int=0) {
    if depth>8 { return }
    let role: String = get(kAXRoleAttribute,element) ?? "?"
    let subrole: String = get(kAXSubroleAttribute,element) ?? ""
    let title: String = get(kAXTitleAttribute,element) ?? ""
    let ident: String = get(kAXIdentifierAttribute,element) ?? ""
    let detail: String = get(kAXDescriptionAttribute,element) ?? ""
    let children: [AXUIElement] = get(kAXChildrenAttribute,element) ?? []
    var owner: pid_t = 0
    AXUIElementGetPid(element,&owner)
    let frame = bounds(element)
    note("AX\(depth) \(owner) \(ident) \(role) \(subrole) t=\(title.prefix(90)) d=\(detail.prefix(90)) b=\(desc(frame)) n=\(children.count)")
    if role == kAXListRole && depth == 1 && ident.isEmpty { return }
    if depth >= 2 && (role == kAXButtonRole || ident.contains("mc.window")) {
        var keys: CFArray?
        AXUIElementCopyAttributeNames(element,&keys)
        let names = (keys as? [String]) ?? []
        note("Attributes \(names)")
        for key in names where !["AXChildren","AXParent","AXPosition","AXSize","AXTitle","AXIdentifier","AXRole","AXSubrole","AXDescription"].contains(key) {
            var value: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element,key as CFString,&value) == .success, let value else { continue }
            if CFGetTypeID(value) == AXUIElementGetTypeID() {
                let related = value as! AXUIElement
                var p: pid_t = 0
                AXUIElementGetPid(related,&p)
                note("Link \(key) pid=\(p) \(desc(bounds(related)))")
            } else if !(value is [Any]) {
                note("Info \(key) \(String(describing:value).prefix(90))")
            }
        }
    }
    for child in children.prefix(36) { list(child,depth:depth+1) }
}

func key(_ code: CGKeyCode, _ flags: CGEventFlags = []) {
    for down in [true,false] {
        let event = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down)
        event?.flags=flags
        event?.post(tap:.cghidEventTap)
    }
}

@main @MainActor
final class Probe: NSObject, NSApplicationDelegate {
    var windows:[NSWindow]=[]
    let dir = CommandLine.arguments[1]
    let colors: [NSColor] = [.systemTeal,.systemOrange,.systemPurple,.systemPink]
    static func main() {
        let app=NSApplication.shared
        let delegate=Probe()
        app.setActivationPolicy(.regular)
        app.delegate=delegate
        withExtendedLifetime(delegate){app.run()}
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard ProcessInfo.processInfo.environment["RUNNER_ENVIRONMENT"]=="github-hosted" else { exit(1) }
        note("Host AX=\(AXIsProcessTrusted()) capture=\(CGPreflightScreenCaptureAccess()) post=\(CGPreflightPostEventAccess()) pid=\(getpid())")
        for s in NSScreen.screens { note("Display \(desc(s.frame)) \(desc(s.visibleFrame)) scale=\(s.backingScaleFactor)") }
        for (i,title) in ["North report","Duplicate","Duplicate","Draft 4"].enumerated() {
            let w = NSWindow(contentRect:.zero,styleMask:[.titled,.closable,.miniaturizable,.resizable],backing:.buffered,defer:false)
            w.title=title
            w.isReleasedWhenClosed=false
            w.backgroundColor=colors[i]
            let rect = CGRect(x:135+i*70, y:112+i*70, width: 790+i*20, height: 580-i*20)
            w.setFrame(rect,display:true)
            let text=NSTextField(labelWithString:"\(i+1) \(title)")
            text.font = .boldSystemFont(ofSize:44)
            text.textColor = .white
            text.sizeToFit()
            text.setFrameOrigin(NSPoint(x:40,y:120))
            w.contentView?.addSubview(text)
            w.orderFront(nil)
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps:true)
        windows[0].makeKeyAndOrderFront(nil)
        Task { await go() }
    }

    func dock() -> AXUIElement? {
        guard let pid=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.dock").first?.processIdentifier else { return nil }
        let root=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(root,0.3)
        return root
    }

    func snapshot(_ name: String, sc: Bool=false) async {
        note("BEGIN \(name) active=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
        for item in raw {
            let pid = item[kCGWindowOwnerPID as String] as? pid_t ?? 0
            let owner = item[kCGWindowOwnerName as String] as? String ?? "?"
            let number = item[kCGWindowNumber as String] as? Int ?? -1
            let level = item[kCGWindowLayer as String] as? Int ?? -100
            let title = item[kCGWindowName as String] as? String ?? ""
            guard let box = item[kCGWindowBounds as String] as? NSDictionary, let frame=CGRect(dictionaryRepresentation:box as CFDictionary) else { continue }
            guard owner == "Dock" || pid == getpid() || level == 0 || (frame.width>140 && frame.height>100) else { continue }
            note("CG \(number) pid=\(pid) \(owner) level=\(level) t=\(owner == "Dock" || pid == getpid() ? title : "-") b=\(desc(frame))")
        }
        if AXIsProcessTrusted(), let root=dock() { list(root) }
        if sc, CGPreflightScreenCaptureAccess(), let content=try? await SCShareableContent.excludingDesktopWindows(false,onScreenWindowsOnly:true) {
            for window in content.windows {
                let owner = window.owningApplication
                guard owner?.processID == getpid() || owner?.bundleIdentifier == "com.apple.dock" else { continue }
                note("SC \(window.windowID) \(owner?.applicationName ?? "-") t=\(window.title ?? "-") b=\(desc(window.frame))")
            }
        }
        if sc, CGPreflightScreenCaptureAccess() { run("/usr/sbin/screencapture", ["-x",dir+"/"+name+".png"]) }
        note("END \(name)")
    }

    func run(_ path:String,_ args:[String]) {
        let p=Process()
        p.executableURL=URL(fileURLWithPath:path)
        p.arguments=args
        do { try p.run(); p.waitUntilExit(); note("Tool \(path) exited \(p.terminationStatus)") }
        catch { note("Tool failed \(error)") }
    }
    func pause(_ ms:UInt64) async { try? await Task.sleep(nanoseconds: ms*1_000_000) }
    func go() async {
        await pause(1100)
        await snapshot("desktop",sc:true)
        run("/usr/bin/open",["-a","Mission Control"])
        await pause(1150)
        await snapshot("mission",sc:true)
        await pause(550)
        key(53)
        await pause(950)
        await snapshot("cancel")
        key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad])
        await pause(1000)
        await snapshot("keyboard",sc:true)
        key(53)
        await pause(800)
        await snapshot("end")
        exit(0)
    }
}
