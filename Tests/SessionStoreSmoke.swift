import Foundation

@main
struct SessionStoreSmoke {
    static func main() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = SessionStore(directory: root)
        let initial = try store.list()
        precondition(initial.isEmpty)
        let snapshot = BrowserSnapshot(running: true, windows: [
            BrowserWindow(id: 1, activeIndex: 3, tabs: [
                BrowserTab(index: 1, title: "Blank", url: "about:blank"),
                BrowserTab(index: 2, title: "A", url: "https://example.com/a"),
                BrowserTab(index: 3, title: "B", url: "https://example.com/b")]),
            BrowserWindow(id: 2, activeIndex: 1, tabs: [BrowserTab(index: 1, title: "", url: "https://example.org")])
        ])
        let saved = try store.save(name: "  Test  ", snapshot: snapshot)
        precondition(saved.name == "Test" && saved.tabCount == 3 && saved.windows[0].activeIndex == 2)
        let loaded = try store.get(saved.id)
        precondition(loaded.windows == saved.windows)
        precondition(!BrowserURL.allowed("file:///tmp/test") && !BrowserURL.allowed("javascript:alert(1)") && !BrowserURL.allowed("https://a:b@example.com"))
        try store.delete(saved.id)
        let empty = try store.list()
        precondition(empty.isEmpty)
        let file = root.appendingPathComponent("sessions.json")
        try Data("broken".utf8).write(to: file)
        do {
            _ = try store.save(name: "New", snapshot: snapshot)
            fatalError("Corrupt store was overwritten")
        } catch {
            let raw = try String(contentsOf: file, encoding: .utf8)
            precondition(raw == "broken")
        }
        print("PASS: session save/read/delete, window grouping, active index, URL policy, corrupt-store preservation")
    }
}
