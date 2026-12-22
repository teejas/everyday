import Foundation

@main
struct StoreTest {
    static func main() throws {
        let diff = History.changedLines("📝\na\n", "📝\nabc\n")
        precondition(diff.removed == [NSRange(location: 3, length: 2)])
        precondition(diff.added == [NSRange(location: 3, length: 4)])
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let n = Notes(root: root, historyRoot: root.appendingPathComponent(".history"))
        try n.fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? n.fm.removeItem(at: root); n.prefs.removeObject(forKey: n.dailyKey) }
        let archive = n.history(root.appendingPathComponent("old.md"))
        let start = Date(timeIntervalSince1970: 1700000000)
        try archive.checkpoint("one", now: start)
        try archive.checkpoint("two", now: start.addingTimeInterval(10))
        try archive.checkpoint("three", now: start.addingTimeInterval(172800))
        let retained = try archive.versions().map { try archive.read($0) }
        precondition(retained == ["three","two"])
        let a = try n.today()
        let b = try n.today()
        precondition(a == b)
        let now = Date()
        let first = try n.new(now)
        let second = try n.new(now)
        precondition(first != second)
        let doc = Document(a,"",n)
        try doc.save("# Morning 🏔")
        let saved = try n.read(a)
        precondition(saved == "# Morning 🏔")
        let history = n.history(a)
        try doc.save(saved, checkpoint: true)
        try doc.save(saved, checkpoint: true)
        let versions = try history.versions()
        let snapshots = try versions.map { try history.read($0) }
        precondition(snapshots == [saved, ""])
        try doc.restore("")
        let restored = try n.read(a)
        precondition(restored.isEmpty)
        try doc.restore(saved)
        let marker = Data(#"{"remote":"Other","ref":"revision"}"#.utf8)
        try marker.write(to: history.conflict)
        do { try doc.restore("unsafe", conflict: Data()); fatalError("Stale conflict") } catch {}
        try doc.restore("Combined", conflict: marker)
        let combined = try n.read(a)
        precondition(combined == "Combined" && n.fm.fileExists(atPath: history.resolution.path))
        let pythonFile = history.directory.appendingPathComponent("1700000000000-test.deflate")
        try Data(base64Encoded: "c05MO7xS4cP8/ikA")!.write(to: pythonFile)
        let decoded = try history.read(pythonFile)
        precondition(decoded == "Café 🏔")
        try Data("outside".utf8).write(to: a)
        do { try doc.restore(saved); fatalError("Overwrote outside edit") } catch {}
        do { try doc.save("oops"); fatalError("Clobbered an edit") } catch {}
        let untouched = try n.read(a)
        precondition(untouched == "outside")
        let renamed = try n.rename(a, to: "Morning")
        let moved = try n.history(renamed).versions()
        precondition(!moved.isEmpty && !n.fm.fileExists(atPath: history.directory.path))
        let reopened = try n.today()
        precondition(renamed == reopened)
        do { _ = try n.rename(first, to: "Morning"); fatalError("Collision") } catch {}
        do { _ = try n.file("../elsewhere"); fatalError("Unsafe title") } catch {}
        let today = n.searchQuery(" Today ")
        precondition(today.snippet(for: renamed, body: "") == "")
        precondition(today.snippet(for: first, body: "also today") == "also today")
        precondition(today.snippet(for: root.appendingPathComponent("Morning walk.md"), body: "") == nil)
        precondition(n.searchQuery("last week").snippet(for: renamed, body: "the LAST week\nof work") == "LAST week of work")
        precondition(n.searchQuery("").snippet(for: renamed, body: "recent") == "recent")

        let monday = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2024, month: 1, day: 1, hour: 12))!
        let key = n.dailyKey(for: "2023-12-25")
        n.prefs.set("Holiday", forKey: key)
        defer { n.prefs.removeObject(forKey: key) }
        let previous = n.searchQuery("LAST Monday", now: monday)
        precondition(previous.term == "2023-12-25" && previous.alias == "Holiday")
        precondition(previous.snippet(for: renamed, body: "on 2023-12-25") == "2023-12-25")
        precondition(n.searchQuery("yesterday", now: monday).term == "2023-12-31")
        precondition(n.searchQuery("last Sunday", now: monday).term == "2023-12-31")
        precondition(!n.fm.fileExists(atPath: root.appendingPathComponent("Holiday.md").path))
        precondition(!n.fm.fileExists(atPath: root.appendingPathComponent("2023-12-25.md").path))
        print("Note store, history, conflict and search tests passed")
    }
}
