import AppKit
import Darwin

let entry = DispatchTime.now().uptimeNanoseconds
func elapsed() -> UInt64 { DispatchTime.now().uptimeNanoseconds - entry }
func emit(_ line: String) {
    print(line)
    fflush(stdout)
}
func fail(_ reason: String) -> Never {
    fputs("NoteBench: " + reason + "\n", stderr)
    exit(2)
}

@MainActor
final class Controller: NSObject, NSApplicationDelegate {
    let mode = CommandLine.arguments.dropFirst().first ?? "demo"
    let count = CommandLine.arguments.count > 2 ? Int(CommandLine.arguments[2]) ?? 0 : 0
    var window: NSWindow!
    var initialized: UInt64 = 0
    var shown: UInt64 = 0
    var samples: [UInt64] = []
    #if Editor
    var editor: NSTextView!
    #endif

    func applicationDidFinishLaunching(_ notification: Notification) {
        initialized = elapsed()
        let rect = NSRect(x: 0, y: 0, width: 840, height: 560)
        window = NSWindow(contentRect: rect, styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.title = "NoteBench"
        window.center()
        #if Editor
        let scroll = NSScrollView(frame: rect)
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.autoresizingMask = [.width, .height]
        let size = scroll.contentSize
        editor = NSTextView(frame: NSRect(origin: .zero, size: size))
        editor.isRichText = false
        editor.allowsUndo = true
        editor.isVerticallyResizable = true
        editor.isHorizontallyResizable = false
        editor.minSize = NSSize(width: 0, height: size.height)
        editor.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.autoresizingMask = [.width]
        editor.textContainer?.containerSize = NSSize(width: size.width, height: CGFloat.greatestFiniteMagnitude)
        editor.textContainer?.widthTracksTextView = true
        editor.font = .systemFont(ofSize: 17)
        editor.textContainerInset = NSSize(width: 60, height: 48)
        scroll.documentView = editor
        window.contentView = scroll
        window.initialFirstResponder = editor
        #endif
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        #if Editor
        guard window.makeFirstResponder(editor) else { fail("Cannot focus the editor") }
        #endif
        window.displayIfNeeded()
        shown = elapsed()
        if mode != "demo" { DispatchQueue.main.async { self.checkReady() } }
    }

    func checkReady() {
        guard window.isVisible && window.isKeyWindow else {
            if elapsed() > 8_000_000_000 { fail("Keep the Mac unlocked and allow the window to focus") }
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(1)) { self.checkReady() }
            return
        }
        #if Editor
        guard window.firstResponder === editor else { fail("Unexpected first responder") }
        #endif
        emit("READY \(initialized) \(shown) \(elapsed())")
        switch mode {
        case "launch":
            #if Editor
            let duration = typeOne()
            guard editor.string == "a" else { fail("Key probe failed. Try the ABC keyboard layout.") }
            emit("PROBE \(duration)")
            #endif
            exit(0)
        case "idle":
            DispatchQueue.main.asyncAfter(deadline: .now() + .seconds(count)) { self.sampleMemory() }
        #if Editor
        case "typing":
            // Synthetic keys go directly to the window, bypassing the app event queue.
            NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { _ in nil }
            samples.reserveCapacity(count)
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(250)) { self.nextKey() }
        #endif
        default: fail("Unknown mode")
        }
    }

    func sampleMemory() {
        let bytes = bench_footprint()
        guard bytes > 0 else { fail("task_info failed") }
        samples.append(bytes)
        if samples.count == 10 { finish() }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(500)) { self.sampleMemory() }
    }

    #if Editor
    func typeOne() -> UInt64 {
        guard window.isKeyWindow, window.firstResponder === editor,
              let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                  context: nil, characters: "a", charactersIgnoringModifiers: "a",
                  isARepeat: false, keyCode: 0) else { fail("Keyboard focus lost or event creation failed") }
        let start = DispatchTime.now().uptimeNanoseconds
        window.sendEvent(event)
        return DispatchTime.now().uptimeNanoseconds - start
    }
    func nextKey() {
        samples.append(typeOne())
        guard editor.textStorage?.length == samples.count else { fail("Unexpected text length at key \(samples.count)") }
        if samples.count == count {
            guard editor.string == String(repeating: "a", count: count) else { fail("Incorrect text") }
            finish()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(5)) { self.nextKey() }
    }
    #endif

    func finish() -> Never {
        emit("SAMPLES " + samples.map { String($0) }.joined(separator: " "))
        exit(0)
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let application = NSApplication.shared
let controller = Controller()
application.delegate = controller
application.setActivationPolicy(.regular)
application.run()
