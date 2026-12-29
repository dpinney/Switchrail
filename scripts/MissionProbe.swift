// Disposable GitHub-hosted Mac only. No permission changes or user documents.
import AppKit
import ApplicationServices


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
    for child in children.prefix(36) { list(child,depth:depth+1) }
}

func missionStatus(_ pid: pid_t) async -> Bool? {
    await Task.detached(priority:.userInitiated) { () -> Bool? in
        let dock=AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(dock,0.12)
        guard let elements:[AXUIElement]=get(kAXChildrenAttribute,dock) else {return nil}
        for e in elements {
            let id:String?=get(kAXIdentifierAttribute,e)
            if id=="mc" {return true}
        }
        return false
    }.value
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
    let labels = MissionControlLabels()
    var errors = [String]()
    var observedClose = 0
    var currentGroup:AXUIElement?
    @objc func received(_ event: Notification) {
        guard let currentGroup, let element = event.object, CFEqual(currentGroup,element as CFTypeRef) else {return}
        observedClose+=1
        note("Production observer matched native Mission Control exit "+String(observedClose))
    }
    var variant:String { CommandLine.arguments[2] }
    var badges:[NSWindow] { NSApp.windows.filter { $0 is NSPanel && $0.level == .statusBar && $0.isVisible } }
    func check(_ condition:Bool,_ name:String){
        if condition { note("PASS: "+name) }
        else { note("FAIL: "+name); errors.append(name) }
    }
    func badgeFrame(_ panel:NSWindow) -> CGRect {
        let frame=panel.frame
        return CGRect(x:frame.minX,y:(NSScreen.screens.first?.frame.maxY ?? 1080)-frame.maxY,width:frame.width,height:frame.height)
    }
    func click(_ p:CGPoint) {
        for kind:CGEventType in [.mouseMoved,.leftMouseDown,.leftMouseUp] {
            CGEvent(mouseEventSource:nil,mouseType:kind,mouseCursorPosition:p,mouseButton:.left)?.post(tap:.cghidEventTap)
        }
    }
    func find(_ id:String, in e:AXUIElement, depth:Int=0)->AXUIElement? {
        if depth > 6 {return nil}
        let ident:String = get(kAXIdentifierAttribute,e) ?? ""
        if ident==id {return e}
        if depth>0 && !ident.hasPrefix("mc") {return nil}
        let children:[AXUIElement] = get(kAXChildrenAttribute,e) ?? []
        for c in children {if let result=find(id,in:c,depth:depth+1){return result}}
        return nil
    }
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
        for (i,title) in ["North report.txt","Duplicate","Duplicate","Draft 4"].enumerated() {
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
        note("BEGIN \(variant)-\(name) active=\(NSWorkspace.shared.frontmostApplication?.localizedName ?? "?")")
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
        if sc, CGPreflightScreenCaptureAccess() { run("/usr/sbin/screencapture", ["-x",dir+"/"+variant+"-"+name+".png"]) }
        note("END \(variant)-\(name)")
    }

    func run(_ path:String,_ args:[String]) {
        let p=Process()
        p.executableURL=URL(fileURLWithPath:path)
        p.arguments=args
        do { try p.run(); p.waitUntilExit(); note("Tool \(path) exited \(p.terminationStatus)") }
        catch { note("Tool failed \(error)") }
    }
    func pause(_ ms:UInt64) async { try? await Task.sleep(nanoseconds: ms*1_000_000) }
    func waitForLabels() async {
        let start=ProcessInfo.processInfo.systemUptime
        var high=0
        while ProcessInfo.processInfo.systemUptime-start < 3.5 {
            let count=badges.count
            high=max(count,high)
            if count==4 {
                await pause(160)
                high=max(badges.count,high)
                if badges.count==4 {break}
            }
            await pause(30)
        }
        note("Readiness elapsed=\(ProcessInfo.processInfo.systemUptime-start) high=\(high) final=\(badges.count)")
        check(high<=4,"There were no duplicate labels while loading")
    }
    func go() async {
        guard let viewer=ProcessInfo.processInfo.environment["VIEWER"],let root=dock() else { exit(1) }
        let folder=URL(fileURLWithPath:dir)
        func state() -> String {
            (try? String(contentsOf:folder.appendingPathComponent("state"),encoding:.utf8)) ?? "absent"
        }
        run("/usr/bin/open",["-n",viewer,"--args",dir])
        for _ in 0..<80 {
            if state() != "absent" {break}
            await pause(100)
        }
        note("Before entry "+state())
        check(state() != "absent","Launch Services probe is ready")
        await pause(500)
        run("/usr/bin/open",["-a","Mission Control"])
        await pause(1250)
        let during=state()
        note("Inside Mission Control "+during)
        check(find("mc.windows",in:root) != nil,"Mission Control is genuinely active")
        if during.contains("trusted=false") {
            check(during.contains("high=0"),"No labels without a real Accessibility grant")
        } else {
            check(during.contains("trusted=true") && during.contains("current=4"),"Labels with existing Launch Services grant")
        }
        try? Data().write(to:folder.appendingPathComponent("exit"))
        await pause(700)
        labels.setEnabled(true)
        await waitForLabels()
        check(badges.count==4,"All windows after enabling")
        let center=NSWorkspace.shared.notificationCenter
        center.post(name:NSWorkspace.screensDidSleepNotification,object:nil)
        await pause(500)
        check(badges.isEmpty,"Screen sleep clears labels")
        center.post(name:NSWorkspace.sessionDidResignActiveNotification,object:nil)
        center.post(name:NSWorkspace.screensDidWakeNotification,object:nil)
        await pause(500)
        check(badges.isEmpty,"No labels in an inactive session")
        center.post(name:NSWorkspace.sessionDidBecomeActiveNotification,object:nil)
        await waitForLabels()
        check(badges.count==4,"Active session resumes labeling")
        NotificationCenter.default.post(name:NSApplication.didChangeScreenParametersNotification,object:nil)
        check(badges.isEmpty,"Display change invalidates old frames immediately")
        await waitForLabels()
        check(badges.count==4,"Fresh geometry after display change")
        for _ in 0..<4 {
            labels.setEnabled(false)
            labels.setEnabled(true)
        }
        labels.setEnabled(false)
        await pause(650)
        check(badges.isEmpty,"Late reads after disable cannot restore stale labels")
        labels.setEnabled(true)
        await waitForLabels()
        check(badges.count==4,"No duplicate windows after re-enable")
        NotificationCenter.default.addObserver(self,selector:#selector(received(_:)),name: Notification.Name("Switchrail.DockElementDestroyed"),object:nil)
        for index in 0..<5 {
            if index>0 {
                if find("mc",in:root)==nil {
                    if index % 2 == 1 { key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad]) }
                    else {run("/usr/bin/open",["-a","Mission Control"])}
                }
                await waitForLabels()
                check(find("mc",in:root) != nil && badges.count==4,"Correct labels on native re-entry \(index)")
            }
            // The Dock ignores Escape while the entry animation is still under way.
            // Wait for the view and its controls to settle before timing the exit.
            await pause(550)
            check(find("mc",in:root) != nil, "Native view live before Escape \(index)")
            var owner:pid_t=0
            AXUIElementGetPid(root,&owner)
            currentGroup = find("mc",in:root)
            let previous = observedClose
            let start = ProcessInfo.processInfo.systemUptime
            note("Escape start up=\(start)")
            key(53)
            var state=""
            var nativeEnded:Double?
            var cleared:Double?
            var worst:Double=0
            while ProcessInfo.processInfo.systemUptime - start < 1.75 {
                await pause(15)
                guard let opened = await missionStatus(owner) else { note("No response from Dock"); continue }
                let now = ProcessInfo.processInfo.systemUptime - start
                let count=badges.count
                let next="native=\(opened) labels=\(count)"
                if next != state {
                    note("Exit \(index) ms=\(Int(now*1000)) "+next)
                    state=next
                }
                if !opened {
                    if nativeEnded==nil {nativeEnded=now}
                    if count==0 && cleared==nil {cleared=now}
                    if count>0 {worst=max(worst,now-(nativeEnded ?? now))}
                }
                if let cleared, now-cleared>0.45 {break}
            }
            note("Exit totals \(index) native=\(nativeEnded ?? -1) cleared=\(cleared ?? -1) worst=\(worst)")
            check(observedClose>previous,"Received the native close event for this view")
            if nativeEnded==nil || !badges.isEmpty { await snapshot("still-open-"+String(index),sc:true) }
            check(nativeEnded != nil && cleared != nil && badges.isEmpty,"The Dock exited Mission Control and all labels cleared \(index)")
            check(worst < 0.30 && ((cleared ?? 9)-(nativeEnded ?? 0)) < 0.35,"No stale panels after the Dock closed \(index)")
        }
        labels.setEnabled(false)
        exit(errors.isEmpty ? 0 : 1)
    }
}
