//
//  ActionLayerHarness.swift
//  Drives ComputerSession against a test bench app (this same binary run
//  with --bench, a separate process like any real app): Accessibility
//  reads and actions, real mouse and keyboard events (click, double click,
//  right click, drag, scroll, shortcuts, Hindi typing), waits, password
//  refusal, and links. The bench floats above other windows and every
//  event lands inside it; the harness stops if the bench loses focus.
//

import AppKit
import SwiftUI

@MainActor
final class Bench {
    let window: NSWindow
    let helloButton = NSButton(title: "Say hello", target: nil, action: nil)
    let readyButton = NSButton(title: "Ready", target: nil, action: nil)
    let startTimer = NSButton(title: "Start timer", target: nil, action: nil)
    let nameField = NSTextField()
    let messageField = NSTextField()
    let passwordField = NSSecureTextField()
    let status = NSTextField(labelWithString: "Nothing yet")
    let pad = ClickPad()
    let scrollView = NSScrollView()
    var helloCount = 0 { didSet { report() } }

    /// One JSON line with everything the harness checks.
    func report() {
        let state: [String: Any] = [
            "hello": helloCount, "name": nameField.stringValue, "message": messageField.stringValue,
            "password": passwordField.stringValue, "pad": pad.log,
            "drag": (pad.dragEnd?.x ?? 0) - (pad.dragStart?.x ?? 0), "scroll": scrollView.contentView.bounds.minY,
            "padCenter": [globalCenter(of: pad).x, globalCenter(of: pad).y],
            "helloCenter": [globalCenter(of: helloButton).x, globalCenter(of: helloButton).y],
            "listCenter": [globalCenter(of: scrollView).x, globalCenter(of: scrollView).y],
            "active": NSApp.isActive && window.isKeyWindow,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state), let line = String(data: data, encoding: .utf8) {
            print(line)
            fflush(stdout)
        }
    }

    init() {
        window = NSWindow(contentRect: CGRect(x: 200, y: 200, width: 640, height: 560), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = "Luno Test Bench"
        window.level = .floating
        window.isReleasedWhenClosed = false
        nameField.placeholderString = "Name"
        nameField.setAccessibilityLabel("Name")
        messageField.placeholderString = "Message"
        messageField.setAccessibilityLabel("Message")
        passwordField.placeholderString = "Password"
        passwordField.setAccessibilityLabel("Password")
        readyButton.isEnabled = false
        helloButton.target = self; helloButton.action = #selector(sayHello)
        startTimer.target = self; startTimer.action = #selector(startReadyTimer)
        let rows = NSStackView(views: (1...60).map { NSTextField(labelWithString: "Row \($0)") })
        rows.orientation = .vertical
        rows.alignment = .leading
        let document = FlippedView(frame: CGRect(x: 0, y: 0, width: 200, height: 60 * 22))
        rows.frame = document.bounds
        document.addSubview(rows)
        scrollView.documentView = document
        scrollView.hasVerticalScroller = true
        scrollView.setAccessibilityLabel("Rows")
        let left = NSStackView(views: [helloButton, startTimer, readyButton, nameField, messageField, passwordField, status, pad])
        left.orientation = .vertical
        left.alignment = .leading
        left.spacing = 10
        for field in [nameField, messageField, passwordField] { field.widthAnchor.constraint(equalToConstant: 300).isActive = true }
        pad.widthAnchor.constraint(equalToConstant: 300).isActive = true
        pad.heightAnchor.constraint(equalToConstant: 160).isActive = true
        let root = NSStackView(views: [left, scrollView])
        root.alignment = .top
        root.edgeInsets = NSEdgeInsets(top: 16, left: 16, bottom: 16, right: 16)
        scrollView.widthAnchor.constraint(equalToConstant: 240).isActive = true
        scrollView.heightAnchor.constraint(equalToConstant: 500).isActive = true
        window.contentView = root
    }

    @objc func sayHello() { helloCount += 1; status.stringValue = "Hello pressed \(helloCount)" }
    @objc func startReadyTimer() {
        Task { try? await Task.sleep(for: .seconds(1)); readyButton.isEnabled = true }
    }

    /// A view's centre in global Core Graphics coordinates (top-left origin).
    func globalCenter(of view: NSView) -> CGPoint {
        let rectInWindow = view.convert(view.bounds, to: nil)
        let rect = window.convertToScreen(rectInWindow)
        let mainHeight = NSScreen.screens[0].frame.height
        return CGPoint(x: rect.midX, y: mainHeight - rect.midY)
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Records what the mouse did to it.
final class ClickPad: NSView {
    var log: [String] = []
    var dragStart: CGPoint?
    var dragEnd: CGPoint?
    override func draw(_ dirtyRect: NSRect) { NSColor.controlAccentColor.withAlphaComponent(0.2).setFill(); dirtyRect.fill() }
    override func mouseDown(with event: NSEvent) { log.append("down\(event.clickCount)"); dragStart = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) { dragEnd = convert(event.locationInWindow, from: nil) }
    override func rightMouseDown(with event: NSEvent) { log.append("right") }
    override func accessibilityLabel() -> String? { "Click pad" }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
}

@main
struct ActionLayerHarness {
    static func main() {
        _ = NSApplication.shared
        if CommandLine.arguments.contains("--bench") { runBench() }
        guard AXIsProcessTrusted() else { print("SKIP  Accessibility access isn't granted to this terminal; can't drive the Mac."); exit(2) }
        NSApp.setActivationPolicy(.accessory)
        Task { @MainActor in
            let bench = BenchProcess()
            do {
                try bench.launch()
                try await run(bench)
                bench.stop()
                exit(0)
            } catch {
                bench.stop()
                print("FAIL  \(error)")
                exit(1)
            }
        }
        NSApp.run()
    }

    /// The bench side: a regular app with the bench window, reporting state.
    static func runBench() -> Never {
        NSApp.setActivationPolicy(.regular)
        // Real apps get Cmd+A/C/V from their Edit menu; so does the bench.
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let editMenu = NSMenu(title: "Edit")
        editMenu.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        editMenu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        editMenu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        editItem.submenu = editMenu
        mainMenu.addItem(NSMenuItem())
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
        let bench = Bench()
        bench.window.center()
        bench.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in MainActor.assumeIsolated { bench.report() } }
        NSApp.run()
        exit(0)
    }

    struct Failure: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }
    static func check(_ condition: Bool, _ what: String) throws { if !condition { throw Failure(what) } }

    static func run(_ bench: BenchProcess) async throws {
        let session = ComputerSession()
        session.settleDelay = .milliseconds(150)
        try await bench.waitUntilActive()

        // read_screen
        var screen = try await session.readScreen(includeText: true)
        try check(screen.windowTitle == "Luno Test Bench", "front window should be the bench, got \(screen.windowTitle ?? "nil")")
        func id(_ label: String) throws -> String {
            guard let element = screen.elements(matching: label).first else { throw Failure("no element \u{201C}\(label)\u{201D} in:\n\(screen.text)") }
            return element.id
        }
        try check(screen.elements.contains { $0.isSecure && $0.value == nil }, "password field is marked secure, value hidden")
        try check(screen.elements.contains { $0.roleName == "button" && $0.label == "Say hello" }, "buttons are listed")
        let ocr = screen.recognizedText.joined(separator: " ")
        print("PASS  read_screen: \(screen.elements.count) elements from another app's window (\(screen.windowTitle ?? "")), password field hidden; OCR \(ocr.contains("Say hello") ? "read the window's text" : "unavailable (no Screen Recording for this terminal)")")

        // Accessibility route
        var step = await session.perform(.click(.element(try id("Say hello"))), screenshot: false)
        try await bench.expect("AXPress click: \(step.result)") { $0.int("hello") == 1 }
        try check(step.result.route == .accessibility, "click used AXPress")
        step = await session.perform(.setValue(element: try id("Name"), text: "Ojas Shelke"), screenshot: false)
        try await bench.expect("AXSetValue: \(step.result)") { $0.string("name") == "Ojas Shelke" }
        print("PASS  accessibility: clicked \u{201C}Say hello\u{201D} with AXPress, filled Name with AXSetValue")

        // Keyboard events, including Devanagari and emoji
        try await bench.waitUntilActive()
        let hindi = "नमस्ते रिया, मैं 10 मिनट में पहुँच रहा हूँ 👋"
        step = await session.perform(.typeText(hindi, into: try id("Message")), screenshot: false)
        try await bench.expect("typed Hindi should land exactly") { $0.string("message") == hindi }
        try await bench.waitUntilActive()
        _ = await session.perform(.key("cmd+a"), screenshot: false)
        _ = await session.perform(.typeText("reaching in 10 mins", into: nil), screenshot: false)
        try await bench.expect("cmd+a then typing replaces the text") { $0.string("message") == "reaching in 10 mins" }
        print("PASS  keyboard: typed Hindi + emoji exactly (\(hindi.count) characters), cmd+a selected all, typing replaced it")

        // Passwords are refused
        screen = try await session.readScreen(includeText: false)
        let secureID = screen.elements.first(where: \.isSecure)!.id
        step = await session.perform(.typeText("hunter2", into: secureID), screenshot: false)
        try check(!step.result.succeeded, "typing into a password field must be refused")
        let filled = await session.perform(.setValue(element: secureID, text: "hunter2"), screenshot: false)
        try check(!filled.result.succeeded, "filling a password field must be refused")
        try await Task.sleep(for: .milliseconds(300))
        try check(bench.state.string("password")?.isEmpty == true, "the password field stays empty")
        print("PASS  passwords: typing and filling a password field are refused (\u{201C}\(step.result.detail ?? "")\u{201D})")

        // Mouse events on the click pad
        try await bench.waitUntilActive()
        let padCenter = bench.state.point("padCenter")
        _ = await session.perform(.click(.point(padCenter, label: nil)), screenshot: false)
        _ = await session.perform(.doubleClick(.point(padCenter, label: nil)), screenshot: false)
        _ = await session.perform(.rightClick(.point(padCenter, label: nil)), screenshot: false)
        try await bench.expect("click, double click, right click should reach the pad") { ($0["pad"] as? [String]) == ["down1", "down1", "down2", "right"] }
        try await bench.waitUntilActive()
        _ = await session.perform(.drag(from: CGPoint(x: padCenter.x - 100, y: padCenter.y), to: CGPoint(x: padCenter.x + 100, y: padCenter.y)), screenshot: false)
        try await bench.expect("drag should move 200 pt across the pad") { abs(($0["drag"] as? Double ?? 0) - 200) < 6 }
        print("PASS  mouse: click, double click (click count 2), right click and a 200 pt drag all landed")

        // Snapped click
        try await bench.waitUntilActive()
        let helloCenter = bench.state.point("helloCenter")
        _ = await session.perform(.click(.point(CGPoint(x: helloCenter.x + 30, y: helloCenter.y + 14), label: "Say hello")), screenshot: false)
        try await bench.expect("a click 30 pt off with the label should snap onto the button") { $0.int("hello") == 2 }
        print("PASS  snapping: a click 30 pt off target, labelled \u{201C}Say hello\u{201D}, snapped onto the button")

        // Scrolling
        try await bench.waitUntilActive()
        _ = await session.perform(.scroll(dx: 0, dy: 600, at: bench.state.point("listCenter")), screenshot: false)
        try await bench.expect("scrolling down 600 should move the list") { ($0["scroll"] as? Double ?? 0) > 300 }
        print("PASS  scroll: smooth wheel scrolling moved the list \(Int(bench.state["scroll"] as? Double ?? 0)) pt")

        // Waiting
        screen = try await session.readScreen(includeText: false)
        _ = await session.perform(.click(.element(try id("Start timer"))), screenshot: false)
        let started = ContinuousClock.now
        step = await session.perform(.waitFor(.elementEnabled("Ready"), timeout: 4), screenshot: false)
        try check(step.result.succeeded, "wait_for Ready enabled: \(step.result)")
        let waited = ContinuousClock.now - started
        step = await session.perform(.waitFor(.windowTitled("Never shown"), timeout: 0.5), screenshot: false)
        try check(!step.result.succeeded, "wait_for a missing window should time out")
        print("PASS  wait_for: \u{201C}Ready\u{201D} became enabled after \(waited.formatted(.units(allowed: [.milliseconds]))); a missing window timed out")

        // Shortcut parsing in the live layout
        let combo = try KeyCombo.parse("Cmd+Shift+Z")
        try check(combo.text == "shift+cmd+z" && combo.flags.contains(.maskCommand) && combo.flags.contains(.maskShift), "combo parse")
        print("PASS  keys: \u{201C}Cmd+Shift+Z\u{201D} → \(combo.text), key code \(combo.keyCode) in the current layout")

        // Apps and links
        step = await session.perform(.openURL("luno-test-nothing-handles-this://x"), screenshot: false)
        try check(!step.result.succeeded && step.result.summary.contains("nothing opens"), "unknown link schemes are reported")
        step = await session.perform(.openURL("file:///etc/passwd"), screenshot: false)
        try check(!step.result.succeeded, "file: links are refused")
        let calculatorWasRunning = ComputerSession.findApplication("Calculator").running != nil
        step = await session.perform(.openApp("calculator"), screenshot: false)
        try check(step.result.succeeded, "open_app Calculator: \(step.result)")
        step = await session.perform(.waitFor(.appFrontmost("Calculator"), timeout: 5), screenshot: false)
        try check(step.result.succeeded, "Calculator should come to the front")
        if !calculatorWasRunning {
            step = await session.perform(.quitApp("Calculator"), screenshot: false)
            try check(step.result.succeeded, "quit_app Calculator")
        }
        step = await session.perform(.focusApp("Finder"), screenshot: false)
        try check(step.result.succeeded, "focus_app Finder")
        try check(ComputerSession.findApplication("system preferences").url?.lastPathComponent == "System Settings.app", "aliases find System Settings")
        print("PASS  apps and links: opened Calculator, waited for it, quit it, switched to Finder; unknown and file: links refused")

        let withShot = await session.perform(.readScreen, screenshot: true)
        print("PASS  every step can return a fresh screenshot: \(withShot.screenshots.isEmpty ? "none here (no Screen Recording for this terminal)" : "\(withShot.screenshots.count) shielded display image(s)")")
    }
}

/// The bench as a child process, with its latest reported state.
@MainActor
final class BenchProcess {
    private let process = Process()
    private let output = Pipe()
    private var buffer = Data()
    private(set) var state: [String: Any] = [:]

    func launch() throws {
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--bench"]
        process.standardOutput = output
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            Task { @MainActor in self?.receive(data) }
        }
        try process.run()
    }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { state = object }
        }
    }

    var application: NSRunningApplication? { NSRunningApplication(processIdentifier: process.processIdentifier) }

    /// Real input must land in the bench: bring it forward, or stop.
    func waitUntilActive() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while state["active"] as? Bool != true {
            guard ContinuousClock.now < deadline else { throw ActionLayerHarness.Failure("the bench isn't in front (someone else is using the Mac?); stopped before sending input") }
            application?.activate()
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    func expect(_ what: String, _ condition: ([String: Any]) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(state) {
            guard ContinuousClock.now < deadline else { throw ActionLayerHarness.Failure("\(what) (bench state: \(state))") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func stop() { if process.isRunning { process.terminate() } }
}

extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int? { self[key] as? Int }
    func string(_ key: String) -> String? { self[key] as? String }
    func point(_ key: String) -> CGPoint {
        let values = self[key] as? [Double] ?? [0, 0]
        return CGPoint(x: values[0], y: values[1])
    }
}
