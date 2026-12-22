import Foundation

struct Problem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct Notes {
    let root: URL
    let fm = FileManager.default
    var historyRoot = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Everyday/History")
    func history(_ url: URL) -> History { History(url, support: historyRoot) }

    func locked<T>(_ work: () throws -> T) throws -> T {
        let fd = open(root.path, O_RDONLY)
        guard fd >= 0 else { throw Problem("Cannot open the notes directory.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else { throw Problem("Sync is updating notes. Retry in a moment.") }
        return try work()
    }
    var prefs: UserDefaults { .standard }
    func name(_ date: Date = Date(), timed: Bool = false) -> String {
        let c = Calendar(identifier: .gregorian).dateComponents(in: .current, from: date)
        let day = String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
        return timed ? day + String(format: " %02d-%02d-%02d", c.hour!, c.minute!, c.second!) : day
    }
    func file(_ stem: String) throws -> URL {
        let s = stem.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, !s.hasPrefix("."), !s.contains("/"), !s.contains(":"),
              s.rangeOfCharacter(from: .controlCharacters) == nil, s.utf8.count < 250 else {
            throw Problem("Use a short title without slashes, colons, or a leading dot.")
        }
        return root.appendingPathComponent(s + ".md")
    }
    func title(_ u: URL) -> String {
        let s = u.deletingPathExtension().lastPathComponent
        guard s.count == 10 || s.count == 19 else { return s }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = s.count == 10 ? "yyyy-MM-dd" : "yyyy-MM-dd HH-mm-ss"
        guard let d = f.date(from: s), f.string(from: d) == s else { return s }
        f.dateFormat = s.count == 10 ? "MMMM d, yyyy" : "MMMM d, yyyy '·' h:mm:ss a"
        return f.string(from: d)
    }
    func dailyKey(for day: String) -> String { "today." + root.path + "/" + day }
    var dailyKey: String { dailyKey(for: name()) }

    struct SearchQuery {
        let term: String
        let alias: String?

        func snippet(for url: URL, body: String) -> String? {
            let start: String.Index
            if term.isEmpty || url.lastPathComponent.localizedCaseInsensitiveContains(term)
                || url.deletingPathExtension().lastPathComponent == alias {
                start = body.startIndex
            } else if let match = body.range(of: term, options: .caseInsensitive) {
                start = match.lowerBound
            } else { return nil }
            return String(body[start...].prefix(110)).replacingOccurrences(of: "\n", with: " ")
        }
    }

    func searchQuery(_ input: String, now: Date = Date()) -> SearchQuery {
        let term = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let calendar = Calendar.current
        let date: Date?
        switch term.lowercased() {
        case "today": date = now
        case "yesterday": date = calendar.date(byAdding: .day, value: -1, to: now)
        case let query where query.hasPrefix("last "):
            let days = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"]
            date = days.firstIndex(of: String(query.dropFirst(5))).flatMap { index in
                calendar.nextDate(after: calendar.startOfDay(for: now),
                                  matching: DateComponents(weekday: index + 1),
                                  matchingPolicy: .nextTime, direction: .backward)
            }
        default: date = nil
        }
        guard let date else { return SearchQuery(term: term, alias: nil) }
        let day = name(date)
        return SearchQuery(term: day, alias: prefs.string(forKey: dailyKey(for: day)))
    }

    func today() throws -> URL {
        if let alias = prefs.string(forKey: dailyKey), let u = try? file(alias), fm.fileExists(atPath: u.path) { return u }
        let u = try file(name())
        if !fm.fileExists(atPath: u.path) { try Data().write(to: u, options: .withoutOverwriting) }
        return u
    }
    func new(_ date: Date = Date()) throws -> URL {
        for i in 1...999 {
            let u = try file(name(date, timed: true) + (i == 1 ? "" : " (\(i))"))
            if !fm.fileExists(atPath: u.path) {
                try Data().write(to: u, options: .withoutOverwriting)
                return u
            }
        }
        throw Problem("Could not find a free name.")
    }
    func read(_ u: URL) throws -> String {
        let flags = try u.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard flags.isRegularFile == true, flags.isSymbolicLink != true else { throw Problem("Only regular Markdown files are supported.") }
        return try String(contentsOf: u, encoding: .utf8)
    }
    func rename(_ u: URL, to stem: String) throws -> URL {
        let dst = try file(stem)
        if dst.path == u.path { return u }
        let isDaily = u.deletingPathExtension().lastPathComponent == name() ||
            prefs.string(forKey: dailyKey) == u.deletingPathExtension().lastPathComponent
        try locked {
            let old = history(u).directory, new = history(dst).directory
            let moveHistory = fm.fileExists(atPath: old.path)
            if moveHistory { try fm.moveItem(at: old, to: new) }
            do { try fm.moveItem(at: u, to: dst) }
            catch {
                if moveHistory { try fm.moveItem(at: new, to: old) }
                throw error
            }
        }
        if isDaily { prefs.set(dst.deletingPathExtension().lastPathComponent, forKey: dailyKey) }
        return dst
    }
}

// Used only from the serial writer queue. Recheck the last known contents before replacing.
final class Document {
    let url: URL
    private var saved: String
    let notes: Notes
    init(_ u: URL, _ body: String, _ notes: Notes) { url = u; saved = body; self.notes = notes }
    private var nextCheckpoint = Date.distantPast
    func save(_ text: String, checkpoint: Bool = false) throws {
        try notes.locked {
            try write(text)
            if checkpoint && nextCheckpoint != .distantPast {
                try notes.history(url).checkpoint(saved)
                nextCheckpoint = Date().addingTimeInterval(300)
            }
        }
    }
    func restore(_ text: String, conflict: Data? = nil) throws {
        try notes.locked {
            let history = notes.history(url)
            guard try notes.read(url).utf8.elementsEqual(saved.utf8) else {
                throw Problem("This note changed during review. Reopen it before restoring.")
            }
            if let conflict, try Data(contentsOf: history.conflict) != conflict {
                throw Problem("The remote version changed. Review it again.")
            }
            try history.checkpoint(saved)
            try write(text)
            if conflict != nil {
                try notes.fm.moveItem(at: history.conflict, to: history.resolution)
            }
        }
    }
    private func write(_ text: String) throws {
        guard !text.utf8.elementsEqual(saved.utf8) else { return }
        var problem: Error?
        var coordinationError: NSError?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError) { target in
            do {
                guard try self.notes.read(target).utf8.elementsEqual(self.saved.utf8) else {
                    throw Problem("This file changed on disk. Use File → Save as New Note to keep your edits.")
                }
                if Date() >= self.nextCheckpoint {
                    try self.notes.history(self.url).checkpoint(self.saved)
                    self.nextCheckpoint = Date().addingTimeInterval(300)
                }
                try Data(text.utf8).write(to: target, options: .atomic)
                self.saved = text
            } catch { problem = error }
        }
        if let e = coordinationError { throw e }
        if let e = problem { throw e }
    }
}
