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
    func go() async {
        note("Variant "+variant)
        labels.setEnabled(true)
        await pause(1000)
        await snapshot("desktop")
        check(badges.isEmpty,"Ordinary desktop clear")
        run("/usr/bin/open",["-a","Mission Control"])
        await pause(1100)
        await snapshot("mission",sc:true)
        check(badges.count>=4,"Each test window has a badge")
        for badge in badges {
            note("Badge at "+desc(badgeFrame(badge)))
            check(badge.ignoresMouseEvents && !badge.canBecomeKey && !badge.canBecomeMain,"Click-through, nonactivating")
        }
        await pause(250)
        let frames=badges.map(badgeFrame)
        let stop = DispatchSemaphore(value:0)
        let dir = self.dir
        let name = self.variant
        DispatchQueue.global(qos:.userInitiated).async {
            // The disposable fixture's main thread remains busy through the exit.
            key(53)
            usleep(1050000)
            let camera=Process()
            camera.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
            camera.arguments=["-x",dir+"/"+name+"-busy.png"]
            try? camera.run()
            camera.waitUntilExit()
            stop.signal()
        }
        func delayFixture() { _ = stop.wait(timeout:.now()+5) }
        delayFixture()
        await pause(1150)
        check(badges.isEmpty,"Clear panels after the main thread resumes")
        await snapshot("normal",sc:true)
        func image(_ suffix:String) -> NSBitmapImageRep? {
            let url=URL(fileURLWithPath:dir+"/"+name+"-"+suffix+".png")
            guard let data = try? Data(contentsOf:url) else {return nil}
            return NSBitmapImageRep(data:data)
        }
        guard let busy=image("busy"), let normal=image("normal") else {exit(1)}
        let scale = Double(normal.pixelsWide) / (NSScreen.main?.frame.width ?? 1)
        for frame in frames {
            var changed=0
            var total=0
            for i in Int((frame.minX+8)*scale)..<Int((frame.maxX-8)*scale) {
                for j in Int((frame.minY+3)*scale)..<Int((frame.maxY-3)*scale) {
                    guard let a=busy.colorAt(x:i,y:j)?.usingColorSpace(NSColorSpace.deviceRGB),let b=normal.colorAt(x:i,y:j)?.usingColorSpace(NSColorSpace.deviceRGB)
                      else {continue}
                    let red = abs(a.redComponent - b.redComponent)
                    let green = abs(a.greenComponent - b.greenComponent)
                    let blue = abs(a.blueComponent - b.blueComponent)
                    if red + green + blue > CGFloat(0.09) {changed+=1}
                    total+=1
                }
            }
            note("Busy exit label changed pixels "+String(changed)+" of "+String(total))
            if variant=="guarded" {check(total>0 && changed*100<total*5, "No visible label on the desktop during a main-thread delay")}
        }
        labels.setEnabled(false)
        exit(errors.isEmpty ? 0 : 1)
    }
}
