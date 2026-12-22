import AppKit

final class Everyday: NSObject, NSApplicationDelegate, NSTextViewDelegate, NSWindowDelegate {
    let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 910, height: 670),
                       styleMask: [.titled,.closable,.resizable,.miniaturizable,.fullSizeContentView],
                       backing: .buffered, defer: false)
    let scroll = NSScrollView()
    let paper = Paper(frame: NSRect(x: 0,y: 0,width: 750,height: 500))
    lazy var finder = FinderPanel()
    let writer = DispatchQueue(label: "everyday.save", qos: .userInitiated)
    var timer: Timer?
    var doc: Document?
    var dirty = false
    var loading = false
    var revision = 0
    var warning = false
    var notes: Notes = {
        let fallback = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Daily Notes")
        return Notes(root: UserDefaults.standard.url(forKey: "folder") ?? fallback)
    }()
    func applicationDidFinishLaunching(_ notification: Notification) {
        menus()
        win.delegate = self
        win.isReleasedWhenClosed = false
        win.isRestorable = false
        win.titlebarAppearsTransparent = true
        win.minSize = NSSize(width: 390,height: 260)
        win.backgroundColor = .textBackgroundColor
        win.center()
        win.setFrameAutosaveName("Daily.main")
        let view = win.contentView!
        scroll.frame = NSRect(x: 0, y: 0, width: view.bounds.width, height: view.bounds.height - 38)
        scroll.autoresizingMask = [.width,.height]
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        view.addSubview(scroll)
        let title = NSClickGestureRecognizer(target: self, action: #selector(renameNote))
        let hotspot = NSView(frame: NSRect(x: view.bounds.midX - 117,y: view.bounds.height - 29,width: 234,height: 29))
        hotspot.autoresizingMask = [.minXMargin,.maxXMargin,.minYMargin]
        hotspot.addGestureRecognizer(title)
        view.addSubview(hotspot)
        paper.frame = NSRect(origin: .zero, size: scroll.contentSize)
        paper.minSize = NSSize(width: 0,height: 1)
        paper.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude,height: CGFloat.greatestFiniteMagnitude)
        paper.isVerticallyResizable = true
        paper.isHorizontallyResizable = false
        paper.autoresizingMask = [.width]
        paper.textContainer?.containerSize = NSSize(width: scroll.contentSize.width,height: CGFloat.greatestFiniteMagnitude)
        paper.textContainer?.widthTracksTextView = true
        paper.isRichText = false
        paper.isAutomaticQuoteSubstitutionEnabled = false
        paper.isAutomaticDashSubstitutionEnabled = false
        paper.isAutomaticTextReplacementEnabled = false
        paper.isAutomaticSpellingCorrectionEnabled = false
        paper.allowsUndo = true
        paper.isEditable = false
        paper.font = Paper.body
        paper.insertionPointColor = .systemOrange
        paper.drawsBackground = false
        paper.usesFindBar = true
        paper.delegate = self
        scroll.documentView = paper
        resize()
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        attempt {
            try notes.fm.createDirectory(at: notes.root, withIntermediateDirectories: true)
            try load(notes.today())
        }
    }
    func resize() { paper.textContainerInset = NSSize(width: max(22,(scroll.contentSize.width-680)/2),height: 48) }
    func windowDidResize(_ notification: Notification) { resize() }
    func attempt(_ work: () throws -> Void) {
        do { try work() } catch { alert(error) }
    }
    func alert(_ error: Error) {
        if warning { return }
        warning = true
        NSAlert(error: error).runModal()
        warning = false
    }
    func remember() {
        if let u = doc?.url { UserDefaults.standard.set(paper.selectedRange().location, forKey: "cursor." + u.path) }
    }
    func flush() throws {
        timer?.invalidate()
        remember()
        guard let current = doc else { return }
        let body = paper.string
        try writer.sync { try current.save(body, checkpoint: true) }
        revision += 1
        dirty = false
        win.isDocumentEdited = false
    }
    func load(_ url: URL, using other: Notes? = nil) throws {
        let library = other ?? notes
        let body = try library.read(url)
        notes = library
        revision += 1
        loading = true
        doc = Document(url, body, library)
        paper.isEditable = true
        paper.string = body
        win.title = library.title(url)
        if library.fm.fileExists(atPath: library.history(url).conflict.path) {
            win.title += " · Sync conflict"
        }
        let cursor = UserDefaults.standard.integer(forKey: "cursor." + url.path)
        let range = NSRange(location: min(max(0,cursor),(body as NSString).length),length: 0)
        paper.setSelectedRange(range)
        paper.render(force: true)
        paper.scrollRangeToVisible(range)
        paper.undoManager?.removeAllActions()
        win.isDocumentEdited = false
        dirty = false
        loading = false
        win.makeFirstResponder(paper)
    }
    func textDidChange(_ notification: Notification) {
        guard !loading, !paper.formatting, doc != nil else { return }
        dirty = true
        win.isDocumentEdited = true
        revision += 1
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.32, repeats: false) { [weak self] _ in self?.saveSoon() }
        let changed = paper.pendingEdit
        paper.pendingEdit = nil
        paper.render(force: changed == nil, edit: changed)
    }
    func textViewDidChangeSelection(_ notification: Notification) {
        if !loading && !paper.formatting && doc != nil { paper.render() }
    }
    func saveSoon() {
        guard dirty, let current = doc else { return }
        let text = paper.string
        let version = revision
        writer.async {
            let result = Result { try current.save(text) }
            DispatchQueue.main.async {
                guard self.revision == version else { return }
                switch result {
                case .success: self.dirty = false; self.win.isDocumentEdited = false
                case .failure(let e): self.alert(e)
                }
            }
        }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        do { try flush(); return true } catch { alert(error); return false }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        do { try flush(); return .terminateNow } catch { alert(error); return .terminateCancel }
    }
    func applicationDidResignActive(_ notification: Notification) { remember(); saveSoon() }
    func applicationDidBecomeActive(_ notification: Notification) {
        guard let u = doc?.url, !dirty, !loading, !warning else { return }
        if let updated = try? notes.read(u), !updated.utf8.elementsEqual(paper.string.utf8) {
            remember()
            attempt { try load(u) }
        }
    }
    @objc func save() { attempt { try flush() } }
    @objc func today() { attempt { try flush(); try load(notes.today()) } }
    @objc func newNote() { attempt { try flush(); try load(notes.new()) } }
    @objc func copyNote() {
        attempt {
            timer?.invalidate()
            writer.sync {}
            let u = try notes.new()
            try Data(paper.string.utf8).write(to: u, options: .atomic)
            try load(u)
        }
    }
    @objc func renameNote() {
        guard let current = doc else { return }
        let a = NSAlert()
        a.messageText = "Rename note"
        let field = NSTextField(frame: NSRect(x: 0,y: 0,width: 310,height: 25))
        field.stringValue = current.url.deletingPathExtension().lastPathComponent
        a.accessoryView = field
        a.addButton(withTitle: "Rename")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = field
        guard a.runModal() == .alertFirstButtonReturn else { return }
        attempt {
            try flush()
            let u = try notes.rename(current.url, to: field.stringValue)
            doc = Document(u, paper.string, notes)
            win.title = notes.title(u)
            remember()
        }
    }
    @objc func folder() {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = "Use Folder"
        guard p.runModal() == .OK, let u = p.url else { return }
        attempt {
            try flush()
            let library = Notes(root: u)
            try load(library.today(), using: library)
            UserDefaults.standard.set(u, forKey: "folder")
        }
    }
    @objc func reveal() { NSWorkspace.shared.open(notes.root) }
    @objc func search() {
        attempt {
            try flush()
            finder.show(win, notes) { [weak self] url in
                guard let self = self else { return }
                self.attempt { try self.flush(); try self.load(url) }
            }
        }
    }
    @objc func toggle(_ item: NSMenuItem) {
        paper.raw.toggle()
        item.state = paper.raw ? .on : .off
        paper.render(force: true)
    }
    @objc func findText() {
        let item = NSMenuItem()
        item.tag = NSTextFinder.Action.showFindInterface.rawValue
        paper.performTextFinderAction(item)
    }
    func menus() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let parent = main.addItem(withTitle: title, action: nil, keyEquivalent: "")
            let menu = NSMenu(title: title)
            parent.submenu = menu
            return menu
        }
        func add(_ menu: NSMenu,_ title: String,_ key: String,_ action: Selector,_ target: AnyObject? = nil) {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key.lowercased())
            item.target = target
            if key != key.lowercased() { item.keyEquivalentModifierMask = [.command,.shift] }
        }
        let app = submenu("Everyday")
        add(app,"Hide Everyday","h",#selector(NSApplication.hide(_:)))
        add(app,"Quit Everyday","q",#selector(NSApplication.terminate(_:)))
        let file = submenu("File")
        add(file,"New Note","n",#selector(newNote),self)
        add(file,"Today","t",#selector(today),self)
        add(file,"Search Notes…","k",#selector(search),self)
        add(file,"Version History…","H",#selector(historyMenu),self)
        add(file,"Resolve Sync Conflict…","",#selector(resolveMenu),self)
        add(file,"Rename…","r",#selector(renameNote),self)
        add(file,"Save","s",#selector(save),self)
        add(file,"Save as New Note","S",#selector(copyNote),self)
        file.addItem(.separator())
        add(file,"Choose Notes Folder…","O",#selector(folder),self)
        add(file,"Show Notes Folder","",#selector(reveal),self)
        add(file,"Close","w",#selector(NSWindow.performClose(_:)))
        let edit = submenu("Edit")
        for (title,key,action) in [("Undo","z","undo:"),("Redo","Z","redo:"),("Cut","x","cut:"),("Copy","c","copy:"),("Paste","v","paste:"),("Select All","a","selectAll:")] {
            add(edit,title,key,NSSelectorFromString(action))
        }
        add(edit,"Find…","f",#selector(findText),self)
        let view = submenu("View")
        add(view,"Raw Markdown","M",#selector(toggle(_:)),self)
        NSApp.mainMenu = main
    }
}

@MainActor func smokeTest() {
    let p = Paper(frame: NSRect(x: 0,y: 0,width: 640,height: 480))
    p.isRichText = false
    let source = "# Morning\nA **bold** thought 📝\n- [ ] Walk\n"
    p.string = source
    p.setSelectedRange(NSRange(location: (source as NSString).length, length: 0))
    p.render(force: true)
    precondition(p.string == source)
    let font = p.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
    precondition((font?.pointSize ?? 0) > 18)
    p.raw = true
    p.render(force: true)
    precondition(p.string == source)
    let rawFont = p.textStorage?.attribute(.font, at: 2, effectiveRange: nil) as? NSFont
    precondition(rawFont?.pointSize == 18)
    print("AppKit Markdown smoke test passed")
}

let app = NSApplication.shared
if CommandLine.arguments.contains("--smoke-test") {
    MainActor.assumeIsolated { smokeTest() }
    exit(0)
}
app.setActivationPolicy(.regular)
let everyday = Everyday()
app.delegate = everyday
app.run()
