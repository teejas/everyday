import Foundation
import CryptoKit

struct History {
    let directory: URL
    private let fm = FileManager.default

    init(_ url: URL, support: URL) {
        let path = url.deletingLastPathComponent().resolvingSymlinksInPath()
            .appendingPathComponent(url.lastPathComponent).path.precomposedStringWithCanonicalMapping
        let id = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        directory = support.appendingPathComponent(id)
    }

    func versions() throws -> [URL] {
        guard fm.fileExists(atPath: directory.path) else { return [] }
        let info = try directory.resourceValues(forKeys: [.isDirectoryKey,.isSymbolicLinkKey])
        guard info.isDirectory == true, info.isSymbolicLink != true else { throw Problem("Unsafe history directory.") }
        return try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "deflate" && timestamp($0) != nil }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    func timestamp(_ file: URL) -> Date? {
        guard let ms = Int64(file.lastPathComponent.prefix(13)) else { return nil }
        return Date(timeIntervalSince1970: Double(ms) / 1000)
    }

    func read(_ file: URL) throws -> String {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey,.isSymbolicLinkKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let text = String(data: try NSData(contentsOf: file, options: []).decompressed(using: .zlib) as Data, encoding: .utf8)
        else { throw Problem("Cannot read this version.") }
        return text
    }

    func checkpoint(_ text: String, now: Date = Date()) throws {
        let existing = try versions()
        var ms = Int64(now.timeIntervalSince1970 * 1000)
        if let last = existing.first {
            if try read(last).utf8.elementsEqual(text.utf8) { return }
            ms = max(ms, Int64(last.lastPathComponent.prefix(13))! + 1)
        }
        try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let file = directory.appendingPathComponent("\(ms)-\(UUID().uuidString).deflate")
        let data = try (Data(text.utf8) as NSData).compressed(using: .zlib) as Data
        try data.write(to: file, options: .atomic)
        // Only thin complete time buckets. Never prune the newest recovery point.
        var kept = Set<Int>()
        for item in existing {
            guard let date = timestamp(item) else { continue }
            let age = now.timeIntervalSince(date)
            if age < 86400 { continue }
            let unit: Calendar.Component = age < 30*86400 ? .hour : age < 365*86400 ? .day : .month
            guard let start = Calendar.current.dateInterval(of: unit, for: date)?.start else { continue }
            let bucket = Int(start.timeIntervalSince1970)
            if !kept.insert(bucket).inserted { try? fm.removeItem(at: item) }
        }
    }

    static func changedLines(_ old: String, _ new: String) -> (removed: [NSRange], added: [NSRange]) {
        func lines(_ text: String) -> [NSRange] {
            let source = text as NSString
            var result: [NSRange] = []
            var i = 0
            while i < source.length {
                let range = source.lineRange(for: NSRange(location: i, length: 0))
                result.append(range)
                i = NSMaxRange(range)
            }
            return result
        }
        let left = lines(old), right = lines(new)
        // shortcut: show large drafts side by side, use a streaming diff for longer notes.
        guard left.count + right.count <= 2000 else { return ([], []) }
        let changes = right.map((new as NSString).substring(with:)).difference(from: left.map((old as NSString).substring(with:)))
        var removed = [NSRange](), added = [NSRange]()
        for change in changes {
            switch change {
            case .remove(let i, _, _): removed.append(left[i])
            case .insert(let i, _, _): added.append(right[i])
            }
        }
        return (removed, added)
    }

    var conflict: URL { directory.appendingPathComponent("conflict.json") }
    var resolution: URL { directory.appendingPathComponent("resolved.json") }
}
