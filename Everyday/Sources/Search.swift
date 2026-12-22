import AppKit

final class FinderPanel: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 510, height: 352),
                        styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
    let field = NSSearchField(frame: NSRect(x: 18, y: 302, width: 474, height: 32))
    let table = NSTableView()
    let queue = OperationQueue()
    var rows: [(URL,String)] = []
    var library: Notes!
    var choose: ((URL) -> Void)?
    var generation = 0
    override init() {
        super.init()
        queue.maxConcurrentOperationCount = 1
        panel.isReleasedWhenClosed = false
        panel.titlebarAppearsTransparent = true
        panel.standardWindowButton(.closeButton)?.isHidden = true
        field.placeholderString = "Search notes"
        field.font = .systemFont(ofSize: 17)
        field.delegate = self
        panel.contentView!.addSubview(field)
        let scroll = NSScrollView(frame: NSRect(x: 12, y: 10, width: 486, height: 282))
        let col = NSTableColumn(identifier: .init("notes"))
        col.width = 478
        table.addTableColumn(col)
        table.headerView = nil
        table.rowHeight = 52
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.hasVerticalScroller = true
        panel.contentView!.addSubview(scroll)
    }
    func show(_ parent: NSWindow, _ notes: Notes, _ callback: @escaping (URL) -> Void) {
        library = notes
        choose = callback
        field.stringValue = ""
        parent.beginSheet(panel) { _ in }
        panel.makeFirstResponder(field)
        refresh()
    }
    func close() {
        generation += 1
        queue.cancelAllOperations()
        panel.sheetParent?.endSheet(panel)
    }
    func controlTextDidChange(_ obj: Notification) { refresh() }
    func refresh() {
        queue.cancelAllOperations()
        generation += 1
        let ticket = generation
        rows = []
        table.reloadData()
        let notes = library!
        let query = notes.searchQuery(field.stringValue)
        let op = BlockOperation()
        op.addExecutionBlock { [weak op] in
            let keys: Set<URLResourceKey> = [.contentModificationDateKey, .isRegularFileKey, .isSymbolicLinkKey]
            let files = (try? notes.fm.contentsOfDirectory(at: notes.root, includingPropertiesForKeys: Array(keys), options: .skipsHiddenFiles)) ?? []
            var dated: [(URL, Date)] = []
            for u in files where u.pathExtension == "md" {
                guard op?.isCancelled == false else { return }
                if let v = try? u.resourceValues(forKeys: keys), v.isRegularFile == true, v.isSymbolicLink != true {
                    dated.append((u, v.contentModificationDate ?? .distantPast))
                }
            }
            var hits: [(URL,String)] = []
            for (u,_) in dated.sorted(by: { $0.1 > $1.1 }) {
                guard op?.isCancelled == false else { return }
                guard let body = try? notes.read(u) else { continue }
                guard let snippet = query.snippet(for: u, body: body) else { continue }
                hits.append((u, snippet))
                if hits.count == 60 { break }
            }
            let output = hits
            DispatchQueue.main.async {
                guard self.generation == ticket else { return }
                self.rows = output
                self.table.reloadData()
                self.select(0)
            }
        }
        queue.addOperation(op)
    }
    func select(_ i: Int) {
        if rows.indices.contains(i) {
            table.selectRowIndexes(IndexSet(integer: i), byExtendingSelection: false)
            table.scrollRowToVisible(i)
        }
    }
    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch NSStringFromSelector(commandSelector) {
        case "moveDown:": select(table.selectedRow + 1)
        case "moveUp:": select(table.selectedRow - 1)
        case "cancelOperation:": close()
        case "insertNewline:": accept(table.selectedRow)
        default: return false
        }
        return true
    }
    @objc func clicked() { accept(table.clickedRow) }
    func accept(_ i: Int) {
        guard rows.indices.contains(i) else { return }
        let url = rows[i].0
        close()
        choose?(url)
    }
    func numberOfRows(in tableView: NSTableView) -> Int { rows.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let pair = rows[row]
        let cell = NSView(frame: NSRect(x: 0, y: 0, width: 450, height: 52))
        for (label,y) in [(library.title(pair.0),27),(pair.1,6)] {
            let t = NSTextField(labelWithString: label)
            t.frame = NSRect(x: 8,y: y,width: 442,height: 19)
            t.lineBreakMode = .byTruncatingTail
            t.font = y == 27 ? .systemFont(ofSize: 15, weight: .medium) : .systemFont(ofSize: 13)
            t.textColor = y == 27 ? .labelColor : .secondaryLabelColor
            cell.addSubview(t)
        }
        return cell
    }
}
