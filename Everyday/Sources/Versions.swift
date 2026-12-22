import AppKit

final class Versions: NSObject {
    let alert = NSAlert()
    let picker = NSPopUpButton()
    let preview = NSTextView()
    let draft = NSTextView()
    let history: History
    var files: [URL] = []

    init(_ history: History, current: String) {
        self.history = history
        super.init()
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 680, height: 350))
        picker.frame = NSRect(x: 0, y: 318, width: 330, height: 28)
        picker.target = self
        picker.action = #selector(selectVersion)
        view.addSubview(picker)
        let label = NSTextField(labelWithString: "Current note")
        label.frame = NSRect(x: 350, y: 318, width: 330, height: 22)
        view.addSubview(label)
        for (index, text) in [preview, draft].enumerated() {
            let scroll = NSScrollView(frame: NSRect(x: index * 350, y: 0, width: 330, height: 310))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            text.frame.size = scroll.contentSize
            text.isRichText = false
            text.isEditable = false
            text.isVerticallyResizable = true
            text.autoresizingMask = [.width]
            text.textContainer?.widthTracksTextView = true
            text.font = .systemFont(ofSize: 14)
            text.textContainerInset = NSSize(width: 6, height: 8)
            text.setAccessibilityLabel(index == 0 ? "Other version" : "Current note")
            scroll.documentView = text
            view.addSubview(scroll)
        }
        draft.string = current
        alert.accessoryView = view
    }

    func highlightChanges() {
        let changes = History.changedLines(preview.string, draft.string)
        for (view, ranges, color) in [(preview, changes.removed, NSColor.systemRed), (draft, changes.added, NSColor.systemGreen)] {
            view.textStorage?.removeAttribute(.backgroundColor, range: NSRange(location: 0, length: (view.string as NSString).length))
            for range in ranges {
                view.textStorage?.addAttribute(.backgroundColor, value: color.withAlphaComponent(0.18), range: range)
            }
        }
    }

    @objc func selectVersion() {
        do {
            preview.string = try history.read(files[picker.indexOfSelectedItem])
            highlightChanges()
            preview.scrollToBeginningOfDocument(nil)
            alert.buttons[0].isEnabled = true
        } catch {
            preview.string = error.localizedDescription
            alert.buttons[0].isEnabled = false
        }
    }

    func choose() throws -> String? {
        files = try history.versions()
        guard !files.isEmpty else { throw Problem("No earlier versions are available yet.") }
        alert.messageText = "Version history"
        alert.informativeText = "Compare an earlier version with the current note. Restoring keeps a copy of the current text."
        for (i, file) in files.enumerated() {
            let date = history.timestamp(file)!
            picker.addItem(withTitle: "\(files.count - i) · \(date.formatted(date: .abbreviated, time: .standard))")
        }
        alert.addButton(withTitle: "Restore")
        alert.addButton(withTitle: "Cancel")
        let newest = try history.read(files[0])
        picker.selectItem(at: files.count > 1 && newest.utf8.elementsEqual(draft.string.utf8) ? 1 : 0)
        selectVersion()
        return alert.runModal() == .alertFirstButtonReturn ? preview.string : nil
    }

    func resolve(_ remote: String) -> String? {
        picker.addItem(withTitle: "Other Mac")
        picker.isEnabled = false
        preview.string = remote
        highlightChanges()
        draft.isEditable = true
        draft.allowsUndo = true
        alert.messageText = "Resolve sync conflict"
        alert.informativeText = "Edit the right side to combine changes, or choose the other copy. Both originals remain in history. Sync again to publish."
        alert.addButton(withTitle: "Use Right")
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Use Left")
        alert.addButton(withTitle: "Keep Both")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return draft.string
        case .alertThirdButtonReturn: return remote
        case NSApplication.ModalResponse(rawValue: 1003): return draft.string + "\n\n" + remote
        default: return nil
        }
    }
}

extension Everyday {
    @objc func historyMenu() { reviewVersions(conflict: false) }
    @objc func resolveMenu() { reviewVersions(conflict: true) }

    func reviewVersions(conflict: Bool) {
        guard let current = doc else { return }
        attempt {
            try flush()
            let history = notes.history(current.url)
            let panel = Versions(history, current: paper.string)
            let selection: String?
            var original: Data?
            if conflict {
                guard notes.fm.fileExists(atPath: history.conflict.path) else { throw Problem("No pending conflict for this note.") }
                let data = try Data(contentsOf: history.conflict)
                let record = try JSONDecoder().decode([String:String].self, from: data)
                guard let other = record["remote"] else { throw Problem("Invalid conflict record.") }
                original = data
                selection = panel.resolve(other)
            } else {
                selection = try panel.choose()
            }
            guard let text = selection else { return }
            try writer.sync {
                try current.restore(text, conflict: original)
            }
            try load(current.url)
        }
    }
}
