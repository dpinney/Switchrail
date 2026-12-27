import AppKit
import CoreServices
import ServiceManagement

@main
struct LoginFixture {
    @MainActor static func main() {
        setbuf(stdout, nil)
        _ = NSApplication.shared
        let item = MainAppLoginItem()
        print("before:", item.status)
        guard item.status != .enabled && item.status != .requiresApproval else { exit(1) }
        for attempt in 1...1 {
            do { try item.register(); print("register ok", attempt) }
            catch { print("register failed", error as NSError) }
            for delay in [0.0, 0.3, 1.0] {
                if delay > 0 { RunLoop.current.run(until: Date().addingTimeInterval(delay)) }
                print("after register", delay, item.status)
            }
            do { try item.unregister(); print("unregister ok") }
            catch { print("unregister failed", error as NSError) }
            print("after unregister", item.status)
            RunLoop.current.run(until: Date().addingTimeInterval(1))
            print("after 1 second", item.status)
        }

        guard let list = LSSharedFileListCreate(nil, kLSSharedFileListSessionLoginItems.takeUnretainedValue(), nil)?.takeRetainedValue() else { print("cannot get list"); return }
        print("retrieved list")
        let url = Bundle.main.bundleURL
        let bottom = kLSSharedFileListItemLast?.takeUnretainedValue()
        func readList() {
            guard let entries = LSSharedFileListCopySnapshot(list, nil)?.takeRetainedValue() as? [LSSharedFileListItem] else { print("cannot read list"); return }
            print("read entries", entries.count)
            for entry in entries {
                if let entryURL = LSSharedFileListItemCopyResolvedURL(entry, 3, nil)?.takeRetainedValue() as URL?, entryURL.standardizedFileURL.path == url.path { print("list entry found") }
            }
            print("read list count", entries.count, item.status)
        }
        readList()
        guard let entry = LSSharedFileListInsertItemURL(list, bottom, nil, nil, url as CFURL, nil, nil) else { print("could not add"); return }
        print("added session item")
        readList()
        RunLoop.current.run(until: Date().addingTimeInterval(1))
        readList()
        print("remove",LSSharedFileListItemRemove(list,entry))
        readList()
        print("finished")
    }
}
