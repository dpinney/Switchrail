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
    let app = Process()
    var errors = [String]()
    var variant:String { CommandLine.arguments[2] }
    var badges:[CGRect] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
        return raw.compactMap { row -> CGRect? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                  let box=row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:box as CFDictionary),
                  (rect.height==20 || rect.height==44) else {return nil}
            return rect
        }
    }
    func currentBars() -> [CGRect] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
        return raw.compactMap { row -> CGRect? in
            guard row[kCGWindowOwnerPID as String] as? pid_t == app.processIdentifier,
                  row[kCGWindowLayer as String] as? Int == NSWindow.Level.floating.rawValue,
                  let box=row[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation:box as CFDictionary) else {return nil}
            return rect
        }
    }
    func wait(_ seconds:Double = 3, check: () -> Bool) async -> Bool {
        let start=ProcessInfo.processInfo.systemUptime
        repeat {
            if check() { return true }
            await pause(35)
        } while ProcessInfo.processInfo.systemUptime - start < seconds
        return check()
    }
    func testExit(_ index: Int, root:AXUIElement) async {
        guard find("mc",in:root) != nil else {check(false,"Native MC view before Escape");return}
        check(!badges.isEmpty,"Labels before Escape \(index)")
            var observer: AXObserver?
            var owner:pid_t = 0
            AXUIElementGetPid(root,&owner)
            guard let mission = find("mc",in:root) else {exit(1)}
            let context = Unmanaged.passRetained(mission).toOpaque()
            if AXObserverCreate(owner,{ _,target,name,raw in
                let matches = raw.map { CFEqual(target,Unmanaged<AXUIElement>.fromOpaque($0).takeUnretainedValue()) } ?? false
                note("Notification "+(name as String)+" matching=\(matches) up=\(ProcessInfo.processInfo.systemUptime)")
            },&observer) == .success, let observer {
                CFRunLoopAddSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
                note("Observation status \(AXObserverAddNotification(observer,root,kAXUIElementDestroyedNotification as CFString,context).rawValue)")
            }
            let start = ProcessInfo.processInfo.systemUptime
            note("Escape start up=\(start)")
            key(53)
            var state=""
            var nativeEnded:Double?
            var cleared:Double?
            var worst:Double=0
            var sampled = false
            while ProcessInfo.processInfo.systemUptime - start < 4 {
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
                    if count>0 {
                        worst=max(worst,now-(nativeEnded ?? now))
                        if !sampled && worst > 0.20 {
                            sampled = true
                            let report = dir+"/"+variant+"-slow-\(index).sample"
                            let sample = Process()
                            sample.executableURL = URL(fileURLWithPath:"/usr/bin/sample")
                            sample.arguments = [String(app.processIdentifier),"1","5","-file",report]
                            try? sample.run()
                            let capture = Process()
                            capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
                            capture.arguments=["-x",dir+"/"+variant+"-stale-\(index).png"]
                            try? capture.run()
                        }
                    }
                }
                if let cleared, now-cleared>0.40 && count==0 {break}
            }
            if let observer {
                CFRunLoopRemoveSource(CFRunLoopGetMain(),AXObserverGetRunLoopSource(observer),.commonModes)
            }
            Unmanaged<AXUIElement>.fromOpaque(context).release()
            note("Exit totals \(index) native=\(nativeEnded ?? -1) cleared=\(cleared ?? -1) worst=\(worst)")
            if nativeEnded==nil || !badges.isEmpty { await snapshot("still-open-"+String(index),sc:true) }
            check(nativeEnded != nil && cleared != nil && badges.isEmpty,"The Dock exited Mission Control and all labels cleared \(index)")
            check(worst < 0.30 && ((cleared ?? 9)-(nativeEnded ?? 0)) < 0.35,"No stale panels after the Dock closed \(index)")

    }
    func checkBounds() {
        let active = badges
        let bars = currentBars()
        note("Switch Bar geometry "+bars.map{desc($0)}.joined(separator:" | "))
        check(!bars.isEmpty && !active.isEmpty && active.allSatisfy { badge in !bars.contains { $0.intersects(badge) } },"Every label avoids the stationary Switch Bar")
    }
    func chooseOtherApp() async {
        key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad])
        _ = await wait {self.badges.count==5}
        await pause(450)
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
        guard let text=NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.TextEdit").first,
              let window=raw.first(where:{ $0[kCGWindowOwnerPID as String] as? pid_t == text.processIdentifier && $0[kCGWindowLayer as String] as? Int == 0 }),
              let box=window[kCGWindowBounds as String] as? NSDictionary,
              let frame=CGRect(dictionaryRepresentation:box as CFDictionary),
              let target=badges.first(where:{frame.contains($0)}) else {check(false,"TextEdit label visible");key(53);return}
        click(CGPoint(x:target.midX,y:target.midY))
        await pause(1100)
        check(NSWorkspace.shared.frontmostApplication?.bundleIdentifier=="com.apple.TextEdit" && badges.isEmpty,"Clicking the external duplicate opens TextEdit and removes the label")
    }
    func testRail() async {
        let previous=currentBars()
        func command(_ down:Bool) {
            let event=CGEvent(keyboardEventSource:nil,virtualKey:55,keyDown:down)
            event?.type = .flagsChanged
            event?.flags=down ? .maskCommand : []
            event?.post(tap:.cghidEventTap)
        }
        command(true)
        key(48,.maskCommand)
        let ready = await wait {let bars = currentBars(); return !bars.isEmpty && bars != previous}
        check(ready, "Switch Rail is visible")
        let rail=currentBars()
        note("Switch Rail geometry "+rail.map{desc($0)}.joined(separator:" | "))
        await snapshot("rail",sc:true)
        check(!rail.isEmpty && rail != previous && badges.isEmpty,"Command-Tab opens Switch Rail without Mission Control labels")
        key(53,.maskCommand)
        command(false)
        _ = await wait {currentBars()==previous}
        check(currentBars()==previous && badges.isEmpty,"Escape restores Switch Bar after Command-Tab")
    }
    func check(_ condition:Bool,_ name:String){
        if condition { note("PASS: "+name) }
        else { note("FAIL: "+name); errors.append(name) }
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
            let text=NSTextField(labelWithString:"Window \(i+1)")
            text.font = .boldSystemFont(ofSize:44)
            text.textColor = .white
            text.sizeToFit()
            text.setFrameOrigin(NSPoint(x:40,y:320))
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
        guard let binary=ProcessInfo.processInfo.environment["PROBE_EXE"] else {exit(1)}
        app.executableURL=URL(fileURLWithPath:binary)
        app.arguments=["-SwitchrailAutomaticUpdates","NO","-sidebarMode","always"] + (variant=="disabled" ? [] : ["-missionControlLabels","YES"])
        do {try app.run()} catch {note("Failed to run app \(error)");exit(1)}
        await pause(2600)
        NSApp.activate(ignoringOtherApps:true)
        windows[0].makeKeyAndOrderFront(nil)
        await pause(500)
        check(app.isRunning,"Real Switchrail started pid=\(app.processIdentifier)")
        await snapshot("desktop")
        check(badges.isEmpty,"Ordinary desktop clear")
        run("/usr/bin/open",["-a","Mission Control"])
        guard let root=dock() else {exit(1)}
        await pause(650)
        let native = await wait {self.find("mc",in:root) != nil}
        check(native,"The Dock opened native Mission Control")
        if variant != "disabled" {
            let visible = await wait { self.variant=="off" ? self.badges.count==5 : !self.badges.isEmpty }
            check(visible,"Labels present after native entry")
        }
        await pause(250)
        await snapshot("mission",sc:true)
        if variant=="disabled" {
            check(app.isRunning && badges.isEmpty, "The installed default leaves native Mission Control alone")
            key(53)
            await pause(800)
            app.terminate()
            await pause(950)
            exit(errors.isEmpty ? 0 : 1)
        }
        if variant=="off" { check(badges.count==5,"Four fixture windows and TextEdit have five separate labels") }
        else { check(!badges.isEmpty,"Visible grouped badges") }
        for badge in badges { note("Badge at "+desc(badge)) }
        checkBounds()
        await testExit(0, root:root)
        await snapshot("cancel")
        if variant == "off" {
            for i in 1...4 {
                if i%2==1 { key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad]) }
                else {run("/usr/bin/open",["-a","Mission Control"])}
                let ready=await wait {self.find("mc",in:root) != nil && self.badges.count==5}
                check(ready,"Correct labels on native re-entry \(i)")
                await pause(550)
                await testExit(i,root:root)
            }
        }
        check(badges.isEmpty,"Escape clears badges")
        key(125,[.maskControl,.maskSecondaryFn,.maskNumericPad])
        let expose=await wait {self.find("appexpose",in:root) != nil}
        check(expose,"Dock actually entered App Expose")
        await pause(500)
        await snapshot("expose",sc:true)
        check(badges.isEmpty,"App Expose clear")
        key(53)
        _ = await wait {self.find("appexpose",in:root)==nil}
        await pause(500)
        await snapshot("expose-cancel")
        key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad])
        await pause(900)
        if variant == "off" {
            let addReady = await wait {self.find("mc.spaces.add",in:root) != nil}
            check(addReady,"Dock is ready for Spaces test")
        }
        var switched=false
        if variant == "off", let add=find("mc.spaces.add",in:root) {
            note("Adding a disposable Space \(AXUIElementPerformAction(add,kAXPressAction as CFString).rawValue)")
            await pause(1000)
            await snapshot("added")
            if let list = find("mc.spaces.list",in:root),let desktops:[AXUIElement]=get(kAXChildrenAttribute,list),desktops.count>1 {
                note("Moving to second desktop \(AXUIElementPerformAction(desktops[1],kAXPressAction as CFString).rawValue)")
                await pause(1200)
                await snapshot("desktop-two",sc:true)
                if find("mc",in:root)==nil { key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad]);await pause(1000) }
                await snapshot("two",sc:true)
                check(badges.isEmpty,"No stale badges on empty second Space")
                switched=true
                if let list = find("mc.spaces.list",in:root),let desktops:[AXUIElement]=get(kAXChildrenAttribute,list),desktops.count>1 {
                    note("Back to first \(AXUIElementPerformAction(desktops[0],kAXPressAction as CFString).rawValue)")
                    await pause(1000)
                }
            }
        }
        if variant=="off" { check(switched,"Test switched to second Space") }
        key(53)
        await pause(900)
        await snapshot("end")
        if variant=="off" {
            key(126,[.maskControl,.maskSecondaryFn,.maskNumericPad])
            _ = await wait { self.badges.count==5 }
            await pause(550)
            await snapshot("select",sc:true)
            let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String:Any]] ?? []
            let id = windows[2].windowNumber
            if let window=raw.first(where:{ $0[kCGWindowNumber as String] as? Int == id }),
               let box = window[kCGWindowBounds as String] as? NSDictionary,
               let frame = CGRect(dictionaryRepresentation:box as CFDictionary),
               let badge = badges.first(where: { frame.contains($0) }) {
                let rect=badge
                click(CGPoint(x:rect.midX,y:rect.midY))
                await pause(1100)
                await snapshot("selected",sc:true)
                check(NSApp.keyWindow === windows[2],"Click through duplicate label selects the right native window")
                check(badges.isEmpty,"Selection clears badges")
                let before=windows[2].frame
                key(27,[.maskControl,.maskAlternate,.maskCommand])
                await pause(950)
                let after=windows[2].frame
                note("Focused geometry "+desc(before)+" -> "+desc(after))
                check(abs(after.width - before.width*0.90)<2 && abs(after.height - before.height*0.90)<2,"Shrink shortcut works after native selection")
                check(badges.isEmpty,"Resize on desktop is free of labels")
                await testRail()
                await chooseOtherApp()
            } else { check(false,"Hit target for duplicate label") }
        }
        check(app.isRunning,"Switchrail still running after test")
        app.terminate()
        await pause(1000)
        exit(errors.isEmpty ? 0 : 1)
    }
}
