//
//  BackgroundHarness.swift
//  Prompt 12E Part D3: the native background engine against a real app that
//  sits behind the user's window, while the "user" types in front.
//
//    background-harness                 the test
//    background-harness --bench <file>  the app Luno drives (reports its state)
//    background-harness --user <file>   the user's app (stays in front)
//
//  Proves: AX clicks and typing, per-process clicks, keys and scrolls reach
//  the background window; the real cursor, the front app, the user's focus
//  and typing, and the clipboard are untouched; the window is captured even
//  while covered. Needs Accessibility and Screen Recording for the terminal.
//

import AppKit

final class CanvasView: NSView {
    var clicks = 0
    var scrolls: CGFloat = 0
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { clicks += 1; needsDisplay = true }
    override func scrollWheel(with event: NSEvent) { scrolls += event.scrollingDeltaY; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.setFill()
        bounds.fill()
        NSString(string: "Canvas · \(clicks) clicks").draw(at: CGPoint(x: 10, y: 10), withAttributes: [.font: NSFont.systemFont(ofSize: 16)])
    }
}

@MainActor
final class BenchApp: NSObject {
    let window = NSWindow(contentRect: CGRect(x: 300, y: 300, width: 520, height: 420), styleMask: [.titled], backing: .buffered, defer: false)
    let name = NSTextField()
    let notes = NSTextView()
    let status = NSTextField(labelWithString: "idle")
    let canvas = CanvasView()
    var submitted = ""
    var saves = 0
    /// Mouse events that reached the app at all (whatever view they hit).
    var appMouseEvents = 0
    var lastEvent = ""
    let reportURL: URL

    init(reportURL: URL) {
        self.reportURL = reportURL
        super.init()
        window.title = "Background Bench"
        name.placeholderString = "Name"
        name.setAccessibilityLabel("Name")
        name.target = self
        name.action = #selector(submit)
        let save = NSButton(title: "Save", target: self, action: #selector(saveTapped))
        notes.isRichText = false
        notes.setAccessibilityLabel("Notes")
        let notesScroll = NSScrollView()
        notesScroll.documentView = notes
        notes.autoresizingMask = [.width]
        notesScroll.hasVerticalScroller = true
        canvas.setAccessibilityElement(false)
        let stack = NSStackView(views: [name, save, notesScroll, canvas, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.edgeInsets = NSEdgeInsets(top: 12, left: 12, bottom: 12, right: 12)
        name.widthAnchor.constraint(equalToConstant: 300).isActive = true
        notesScroll.widthAnchor.constraint(equalToConstant: 480).isActive = true
        notesScroll.heightAnchor.constraint(equalToConstant: 100).isActive = true
        canvas.widthAnchor.constraint(equalToConstant: 480).isActive = true
        canvas.heightAnchor.constraint(equalToConstant: 120).isActive = true
        window.contentView = stack
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { self.report() } }
        NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .scrollWheel]) { [weak self] event in
            self?.appMouseEvents += 1
            self?.lastEvent = "win \(event.windowNumber) \(event.window != nil) loc \(Int(event.locationInWindow.x)),\(Int(event.locationInWindow.y))"
            return event
        }
    }

    /// The canvas on screen, top-left origin (CG coordinates).
    func canvasFrameCG() -> [Double] {
        let inWindow = canvas.convert(canvas.bounds, to: nil)
        let onScreen = window.convertToScreen(inWindow)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return [onScreen.midX, primaryHeight - onScreen.midY]
    }

    @objc func saveTapped() { saves += 1; status.stringValue = "saved \(saves)" }
    @objc func submit() { submitted = name.stringValue; status.stringValue = "submitted" }

    func report() {
        let state: [String: Any] = ["name": name.stringValue, "notes": notes.string, "saves": saves, "submitted": submitted,
                                    "canvasClicks": canvas.clicks, "canvasScroll": canvas.scrolls, "appMouseEvents": appMouseEvents, "lastEvent": lastEvent, "canvasFrame": canvasFrameCG(), "active": NSApp.isActive,
                                    "windowID": window.windowNumber]
        try? JSONSerialization.data(withJSONObject: state).write(to: reportURL)
    }
}

@MainActor
final class UserApp: NSObject {
    let window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 760, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
    let text = NSTextView()
    let reportURL: URL

    init(reportURL: URL) {
        self.reportURL = reportURL
        super.init()
        window.title = "User's Notes"
        let scroll = NSScrollView(frame: window.contentLayoutRect)
        scroll.documentView = text
        text.frame = scroll.bounds
        text.autoresizingMask = [.width, .height]
        window.contentView = scroll
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { self.report() } }
    }

    func report() {
        let state: [String: Any] = ["text": text.string, "active": NSApp.isActive, "focused": window.firstResponder === text, "key": window.isKeyWindow]
        try? JSONSerialization.data(withJSONObject: state).write(to: reportURL)
    }
}

/// Counts Luno-tagged input that reaches the shared session stream: only
/// events there can move the real cursor or type into the user's app.
final class SessionInputWatcher {
    nonisolated(unsafe) static var taggedEvents = 0
    nonisolated(unsafe) static var tap: CFMachPort?

    static func start() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown, .keyUp, .leftMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                callback: { _, _, event, _ in
                                    if event.getIntegerValueField(.eventSourceUserData) == ComputerController.eventTag { SessionInputWatcher.taggedEvents += 1 }
                                    return Unmanaged.passUnretained(event)
                                }, userInfo: nil)
        if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
    }
}

@main
struct BackgroundHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        let arguments = CommandLine.arguments
        if arguments.count > 2, arguments[1] == "--bench" || arguments[1] == "--user" {
            let app = NSApplication.shared
            app.setActivationPolicy(.regular)
            let url = URL(fileURLWithPath: arguments[2])
            if arguments[1] == "--bench" {
                let bench = BenchApp(reportURL: url)
                bench.window.orderFront(nil)
                objc_setAssociatedObject(app, "bench", bench, .OBJC_ASSOCIATION_RETAIN)
            } else {
                let user = UserApp(reportURL: url)
                user.window.makeKeyAndOrderFront(nil)
                user.window.makeFirstResponder(user.text)
                app.activate(ignoringOtherApps: true)
                objc_setAssociatedObject(app, "user", user, .OBJC_ASSOCIATION_RETAIN)
            }
            app.run()
        }
        await runTest()
    }

    static func state(_ url: URL) -> [String: Any] {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
    }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// The "user" typing in front, through the real keyboard path.
    static func userTypes(_ text: String) async {
        let source = CGEventSource(stateID: .hidSystemState)
        for character in text {
            let units = Array(String(character).utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                units.withUnsafeBufferPointer { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                event?.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: .milliseconds(25))
        }
    }

    static func runTest() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        guard AXIsProcessTrusted() else { print("FAIL  the terminal needs Accessibility"); exit(1) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-bg-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let benchReport = folder.appendingPathComponent("bench.json"), userReport = folder.appendingPathComponent("user.json")
        let me = URL(fileURLWithPath: CommandLine.arguments[0])
        func launch(_ mode: String, _ report: URL) -> Process {
            let process = Process()
            process.executableURL = me
            process.arguments = [mode, report.path]
            // The apps' output would keep the test's pipe open after it exits.
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try? process.run()
            return process
        }
        let benchProcess = launch("--bench", benchReport)
        _ = await waitFor(5) { state(benchReport)["windowID"] != nil }
        let userProcess = launch("--user", userReport)
        defer { benchProcess.terminate(); userProcess.terminate(); try? FileManager.default.removeItem(at: folder) }
        _ = await waitFor(5) { state(userReport)["active"] as? Bool == true }
        try? await Task.sleep(for: .milliseconds(500))
        guard let bench = NSRunningApplication(processIdentifier: benchProcess.processIdentifier) else { print("FAIL  bench didn't start"); exit(1) }
        if state(userReport)["active"] as? Bool != true { print("INFO  the user's app isn't in front (the Mac is in use); typing checks may skip") }
        check(state(benchReport)["active"] as? Bool == false, "the bench starts behind other windows")

        // What must not change.
        SessionInputWatcher.start()
        let cursorBefore = CGEvent(source: nil)?.location ?? .zero
        let clipboardBefore = NSPasteboard.general.changeCount
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier

        let surface = BackgroundAppSurface()
        let table = AppCapabilityTable(url: nil)
        surface.capabilities = table
        await surface.attach(bench)
        check(surface.windowID != nil, "targets the bench's window (\(surface.windowID ?? 0)\(surface.isHidden ? ", covered by other windows" : ""))")

        let started = ContinuousClock.now
        // The "user" types only when their window really is in front (macOS may
        // refuse to activate a background-launched app); never into another app.
        let userIsInFront = NSWorkspace.shared.frontmostApplication?.processIdentifier == userProcess.processIdentifier
        async let typing: Void = userIsInFront ? userTypes("the user keeps typing ") : ()
        guard var screen = try? await surface.readScreen(includeText: false) else { print("FAIL  couldn't read the bench"); exit(1) }
        check(screen.appName.contains("background-harness") || screen.windowTitle == "Background Bench", "reads the background window's elements (\(screen.elements.count))")
        func id(_ label: String) -> String? { screen.elements.first { $0.label == label || $0.label.hasPrefix(label) }?.id }

        _ = await surface.perform(.click(.element(id("Save") ?? "")), screenshot: false)
        check(await waitFor(2) { state(benchReport)["saves"] as? Int == 1 }, "AXPress clicks Save in the background")

        let name = await surface.perform(.typeText("Rahul नमस्ते", into: id("Name")), screenshot: false)
        check(await waitFor(2) { state(benchReport)["name"] as? String == "Rahul नमस्ते" }, "types into a background text field (\(name.result.route))")
        _ = await surface.perform(.key("cmd+a"), screenshot: false)
        _ = await surface.perform(.typeText("Priya", into: nil), screenshot: false)
        check(await waitFor(2) { state(benchReport)["name"] as? String == "Priya" }, "select-all then type replaces the text, without the keyboard")
        _ = await surface.perform(.key("enter"), screenshot: false)
        check(await waitFor(2) { state(benchReport)["submitted"] as? String == "Priya" }, "Enter submits the background field")

        screen = (try? await surface.readScreen(includeText: false)) ?? screen
        let notesID = screen.elements.first { $0.label == "Notes" || $0.role == "AXTextArea" }?.id
        _ = await surface.perform(.typeText("line one", into: notesID), screenshot: false)
        check(await waitFor(2) { (state(benchReport)["notes"] as? String)?.contains("line one") == true }, "types into a background text view")

        // The canvas has no Accessibility actions: per-process mouse events.
        if let center = state(benchReport)["canvasFrame"] as? [Double], center.count == 2 {
            let canvasPoint = CGPoint(x: center[0], y: center[1])
            let click = await surface.perform(.click(.point(canvasPoint, label: nil)), screenshot: false)
            check(await waitFor(2) { (state(benchReport)["canvasClicks"] as? Int ?? 0) >= 1 }, "a per-process click reaches a control with no AX action (\(click.result.route))")
            print("INFO  bench saw \(state(benchReport)["appMouseEvents"] ?? 0) mouse events, last: \(state(benchReport)["lastEvent"] ?? "") · aimed at \(Int(canvasPoint.x)),\(Int(canvasPoint.y)) · \(click.result.summary)")
            _ = await surface.perform(.scroll(dx: 0, dy: 200, at: canvasPoint), screenshot: false)
            check(await waitFor(2) { abs(state(benchReport)["canvasScroll"] as? Double ?? 0) > 0 }, "a per-process scroll reaches the background window")
        }

        if CGPreflightScreenCaptureAccess() {
            let capture = try? await surface.captureScreens().first
            check(capture.map { $0.screenshotWidthInPixels > 300 } == true, "captures the covered window on its own (\(capture?.screenshotWidthInPixels ?? 0)×\(capture?.screenshotHeightInPixels ?? 0))")
        } else {
            print("SKIP  window capture: this terminal doesn't have Screen Recording (Luno does)")
        }
        let thumbnail = await surface.thumbnail()
        if let thumbnail, let tiff = thumbnail.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/dev/null"))
        }
        let benchID = bench.bundleIdentifier ?? bench.localizedName ?? ""
        check(table.entries[benchID]?["click.accessibility"]?.worked ?? 0 >= 1 && table.entries[benchID]?["click.events"]?.worked ?? 0 >= 1
              && table.entries[benchID]?["type.accessibility"]?.worked ?? 0 >= 1,
              "the app capability table learned what works here (\(table.entries[benchID]?.keys.sorted() ?? []))")
        let drag = await surface.perform(.drag(from: .zero, to: CGPoint(x: 10, y: 10)), screenshot: false)
        check(!drag.result.succeeded && (drag.result.detail ?? drag.result.summary).contains("borrow"), "drag asks for borrow mode instead of taking the cursor")
        await typing
        let elapsed = started.duration(to: .now)

        // Nothing of the user's changed.
        try? await Task.sleep(for: .milliseconds(400))
        let cursorAfter = CGEvent(source: nil)?.location ?? .zero
        check(SessionInputWatcher.tap != nil && SessionInputWatcher.taggedEvents == 0,
              "none of Luno's input reached the shared input stream, so it can't have moved the cursor or typed into the user's app (\(SessionInputWatcher.taggedEvents) events)")
        let quiet = hypot(cursorAfter.x - cursorBefore.x, cursorAfter.y - cursorBefore.y) < 1
        print("INFO  real cursor \(quiet ? "stayed at" : "was moved by someone using the Mac, from") \(Int(cursorBefore.x)),\(Int(cursorBefore.y))")
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        check(front != bench.processIdentifier, "the bench never took the front")
        if front == frontBefore, userIsInFront {
            let user = state(userReport)
            check(user["active"] as? Bool == true && user["focused"] as? Bool == true, "the user's text view kept keyboard focus")
            check(user["text"] as? String == "the user keeps typing ", "the user's typing landed only in the user's app: \"\(user["text"] as? String ?? "")\"")
        } else {
            print("SKIP  the user's typing: the test app couldn't come to the front, so nothing was typed (Luno never activates anything)")
        }
        check(NSPasteboard.general.changeCount == clipboardBefore, "the clipboard was never touched")
        check(state(benchReport)["active"] as? Bool == false, "the bench never came to the front")
        print("INFO  background actions took \(elapsed)")
        print(failures == 0 ? "All background engine checks passed" : "\(failures) background check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
