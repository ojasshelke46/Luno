//
//  AcceptanceHarness.swift
//  Prompt 12E Part F: the user's list, through the real CompanionManager,
//  router, scheduler, engines and cards, with a stub brain, a throwaway
//  Chrome for Testing profile (headless, never the user's Chrome), fixture
//  pages (no real Google or WhatsApp) and a temporary home folder:
//
//    • "search whisper flow on Google": a background tab and a summary card
//    • "make a PDF about black holes": the file and its card
//    • two WhatsApp sends in a row, the second to "him"
//    • WhatsApp, a search and a Finder folder at the same time: three
//      ghosts in three colours; cursor, focus, typing and clipboard untouched
//    • real input and Escape don't stop tasks; Stop and "stop everything" do
//
//  Writes results as JSON for docs/ojt-report-data.md.
//
//    scripts/test-12e.sh
//

import AppKit
import PDFKit

@MainActor
final class StubBrain: LLMProvider {
    let displayName = "Stub brain"
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        let reply: String
        if request.plannerInstructions == WebSearchRequest.summaryInstructions {
            reply = "Wispr Flow is an AI dictation app that turns speech into polished text in any app.\n\n- **Wispr Flow**: voice dictation, 4x faster than typing (wisprflow.ai)\n- **Pricing**: free plan, Pro for unlimited dictation"
        } else if request.plannerInstructions?.contains("one JSON object") == true {
            reply = #"{"title": "Black holes", "sections": [{"heading": "What they are", "paragraphs": ["Regions where gravity stops even light."], "bullets": ["Event horizon", "Singularity"]}]}"#
        } else {
            reply = "[POINT:none] Okay."
        }
        return AsyncThrowingStream { continuation in
            continuation.yield(reply)
            continuation.finish()
        }
    }
}

/// Luno-tagged input reaching the shared session stream (only that can move the real cursor or type).
final class InputWatcher {
    nonisolated(unsafe) static var tagged = 0
    nonisolated(unsafe) static var tap: CFMachPort?
    static func start() {
        let types: [CGEventType] = [.mouseMoved, .leftMouseDown, .leftMouseUp, .rightMouseDown, .scrollWheel, .keyDown, .keyUp, .leftMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly, eventsOfInterest: mask,
                                callback: { _, _, event, _ in
                                    if event.getIntegerValueField(.eventSourceUserData) == ComputerController.eventTag { InputWatcher.tagged += 1 }
                                    return Unmanaged.passUnretained(event)
                                }, userInfo: nil)
        if let tap { CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, tap, 0), .commonModes) }
    }
}

@main
struct AcceptanceHarness {
    static var failures = 0
    static var results: [[String: Any]] = []

    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func record(_ test: String, passed: Bool, seconds: Double?, detail: String) {
        var entry: [String: Any] = ["test": test, "passed": passed, "detail": detail]
        if let seconds { entry["seconds"] = (seconds * 10).rounded() / 10 }
        results.append(entry)
    }

    static func seconds(since start: ContinuousClock.Instant) -> Double {
        let duration = start.duration(to: .now)
        return Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    static func main() async {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let code = await run()
        exit(code)
    }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func run() async -> Int32 {
        let jsonOut = ProcessInfo.processInfo.environment["LUNO_12E_JSON"]
        // Demo mode (scripts/record-ghost-demo.sh): a visible test browser and human pacing.
        let demo = ProcessInfo.processInfo.environment["LUNO_DEMO"] == "1"
        // The newest Chrome for Testing Playwright installed (chromium-NNNN; the number changes with every Playwright update).
        let playwrightCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/ms-playwright")
        let newestChromium = ((try? FileManager.default.contentsOfDirectory(atPath: playwrightCache.path)) ?? [])
            .filter { $0.hasPrefix("chromium-") }
            .max { (Int($0.dropFirst("chromium-".count)) ?? 0) < (Int($1.dropFirst("chromium-".count)) ?? 0) } ?? "chromium-missing"
        let chrome = playwrightCache.appendingPathComponent("\(newestChromium)/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        guard FileManager.default.isExecutableFile(atPath: chrome.path) else { print("SKIP  Chrome for Testing isn't installed"); return 0 }
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-12e-\(UUID().uuidString.prefix(6))")
        let home = root.appendingPathComponent("home")
        for folder in ["Desktop", "Documents", "Downloads"] { try? FileManager.default.createDirectory(at: home.appendingPathComponent(folder), withIntermediateDirectories: true) }
        let profile = root.appendingPathComponent("profile"), extensionFolder = root.appendingPathComponent("extension")
        try? FileManager.default.createDirectory(at: profile.appendingPathComponent("NativeMessagingHosts"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all { try? file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8) }
        let host = BrowserExtensionSetup.hostManifest(executablePath: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
        try? JSONSerialization.data(withJSONObject: host).write(to: profile.appendingPathComponent("NativeMessagingHosts/in.luno.browser.json"))
        let socket = "/tmp/luno-12e-\(getpid()).sock"
        setenv("LUNO_BROWSER_SOCKET", socket, 1)

        let port = 19_000 + Int(getpid() % 1000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory",
                            URL(fileURLWithPath: "scripts/browser-engine-e2e/fixtures").standardizedFileURL.path]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try? server.run()
        let base = "http://127.0.0.1:\(port)"
        WebSearchRequest.searchBase = "\(base)/google.html"
        ComputerTaskRunner.WhatsAppTarget.webAddress = "\(base)/whatsapp.html"

        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [StubBrain()], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        manager.capabilities.sources.brains = { [("Stub brain", true)] }
        manager.capabilities.sources.accessibility = { true }
        manager.fileMaker.home = home
        manager.computerTasks.home = home
        manager.computerTasks.whatsAppInstalled = { false }
        var runners: [ComputerTaskRunner] = []
        manager.computerTasks.configureRunner = { runner, _ in
            runner.settleDelay = .milliseconds(demo ? 900 : 60)
            runners.append(runner)
        }
        manager.fileCards.visibleFor = .seconds(3)
        var spoken: [String] = []
        manager.spokenLineObserver = { spoken.append($0) }
        manager.browserBridge.start()

        let browser = Process()
        browser.executableURL = chrome
        browser.arguments = (demo ? [] : ["--headless=new"]) + ["--user-data-dir=\(profile.path)", "--load-extension=\(extensionFolder.path)",
                             "--disable-extensions-except=\(extensionFolder.path)", "--no-first-run", "--no-default-browser-check",
                             "--window-size=1280,800", "\(base)/user.html"]
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = FileHandle.nullDevice
        defer {
            browser.terminate()
            server.terminate()
            manager.browserBridge.stop()
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(atPath: socket)
        }
        try? await Task.sleep(for: .milliseconds(1200))
        try? browser.run()
        guard await waitFor(25, { manager.browserBridge.isConnected }) else { print("FAIL  the extension didn't connect"); return 1 }
        _ = await waitFor(3) { false }
        func activeTab() async -> Int? {
            let tabs = (try? await manager.browserBridge.send("tabs.list", [:])["tabs"] as? [[String: Any]]) ?? []
            return tabs.first { $0["active"] as? Bool == true }?["id"] as? Int
        }
        let userTab = await activeTab()

        // Approve confirm cards as the user would (the WhatsApp sends).
        let approver = Task { @MainActor in
            while !Task.isCancelled {
                if manager.computerTasks.pendingCard?.kind == .send { manager.computerTasks.decide(true) }
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        defer { approver.cancel() }

        InputWatcher.start()
        let clipboard = NSPasteboard.general.changeCount
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        var reports: [String: ComputerTaskRunner.Report] = [:]
        let onFinish = manager.computerTasks.onFinish
        manager.computerTasks.onFinish = { id, report, item in
            reports[report.goal] = report
            onFinish(id, report, item)
        }

        // 1. Search.
        var started = ContinuousClock.now
        check(manager.routeIntent("search whisper flow on Google", source: .voice), "\"search whisper flow on Google\" goes to the browser engine")
        _ = await waitFor(20) { manager.chatStore?.currentChatID.map { manager.chatStore!.exchanges(in: $0) }?.contains { $0.answer.contains("dictation app") } == true }
        let searchTime = seconds(since: started)
        let searchExchange = manager.chatStore?.currentChatID.map { manager.chatStore!.exchanges(in: $0) }?.last
        let searchPassed = searchExchange?.answer.contains("## whisper flow") == true && spoken.contains { $0.contains("AI dictation app") }
        check(searchPassed, "searched in a background tab; the summary card was shown, spoken and saved (\(String(format: "%.1f", searchTime)) s)")
        let notInterrupted = await activeTab() == userTab
        check(notInterrupted, "the user's tab stayed in front")
        record("Search whisper flow on Google", passed: searchPassed && notInterrupted, seconds: searchTime, detail: "background tab, summary card, user's tab untouched")

        // 2. PDF.
        started = ContinuousClock.now
        _ = manager.routeIntent("make a PDF about black holes", source: .voice)
        let pdfURL = home.appendingPathComponent("Desktop/Black holes.pdf")
        _ = await waitFor(15) { FileManager.default.fileExists(atPath: pdfURL.path) && manager.fileCards.isVisible }
        let pdfTime = seconds(since: started)
        let pdfPassed = PDFDocument(url: pdfURL)?.string?.contains("Event horizon") == true && manager.fileCards.isVisible
        check(pdfPassed, "the PDF is on the Desktop and its card is open (\(String(format: "%.1f", pdfTime)) s)")
        record("Make a PDF about black holes", passed: pdfPassed, seconds: pdfTime, detail: "file maker, no app GUI, file card")

        // 3. WhatsApp twice, the second to "him".
        started = ContinuousClock.now
        let firstGoal = "send Rahul Sharma 'reaching in 10 mins' on WhatsApp"
        _ = manager.routeIntent(firstGoal, source: .voice)
        // Goals are built by the router (MessageIntent.goal: double quotes, plus notes): match on the words.
        func report(for text: String) -> ComputerTaskRunner.Report? { reports.first { $0.key.contains(text) && $0.key.contains("Rahul Sharma") }?.value }
        _ = await waitFor(30) { report(for: "reaching in 10 mins") != nil }
        let firstTime = seconds(since: started)
        started = ContinuousClock.now
        _ = manager.routeIntent("send him 'start without me'", source: .voice)
        let secondGoal = "send Rahul Sharma 'start without me' on WhatsApp"
        _ = await waitFor(30) { report(for: "start without me") != nil }
        let secondTime = seconds(since: started)
        let first = report(for: "reaching in 10 mins"), second = report(for: "start without me")
        let both = first?.spoken.hasPrefix("Sent to Rahul Sharma") == true && second?.spoken.hasPrefix("Sent to Rahul Sharma") == true
        check(both, "two sends in a row, the second to \"him\": \"\(first?.spoken ?? "-")\" / \"\(second?.spoken ?? "-")\"" + (both ? "" : " · goals \(Array(reports.keys))"))
        _ = (firstGoal, secondGoal)
        record("WhatsApp send, then \"send him …\"", passed: both, seconds: (firstTime + secondTime) / 2, detail: "WhatsApp Web in a background tab, confirm card, tick checked")

        // 4. Three at once: WhatsApp, a search and a Finder folder.
        reports.removeAll()
        started = ContinuousClock.now
        let goals = ["send Rahul Sharma 'on my way' on WhatsApp", "search wispr flow pricing on Google", "create a folder called OJT Demo on the Desktop"]
        for goal in goals { _ = manager.routeIntent(goal, source: .voice) }
        var peak = 0
        var colours: Set<String> = []
        var sawPreviewGhost = false
        let ghosts = manager.ghostCursors
        let finished = await waitFor(40) {
            peak = max(peak, manager.computerTasks.tasks.count)
            colours.formUnion(manager.computerTasks.tasks.map(\.color.css))
            if ghosts?.model.previews.contains(where: { $0.ghost != nil }) == true { sawPreviewGhost = true }
            return reports.count >= 2 && manager.computerTasks.tasks.isEmpty
        }
        let parallelTime = seconds(since: started)
        var isDirectory: ObjCBool = false
        let folderMade = FileManager.default.fileExists(atPath: home.appendingPathComponent("Desktop/OJT Demo").path, isDirectory: &isDirectory) && isDirectory.boolValue
        check(finished && peak == 3, "three tasks ran at the same time (\(String(format: "%.1f", parallelTime)) s for all three)")
        check(colours.count == 3, "three ghost colours: \(colours.sorted().joined(separator: ", "))")
        check(sawPreviewGhost, "the background tabs showed as previews with their ghosts")
        check(folderMade, "the folder was made directly")
        record("WhatsApp + search + Finder folder at once", passed: finished && peak == 3 && colours.count == 3 && folderMade, seconds: parallelTime,
               detail: "3 engines in parallel, 3 ghost colours")

        // Interference: nothing of the user's changed.
        let tagged = InputWatcher.tagged
        check(InputWatcher.tap != nil && tagged == 0, "none of Luno's input reached the shared input stream (cursor and keyboard untouched)")
        check(NSPasteboard.general.changeCount == clipboard, "the clipboard never changed")
        _ = front
        check(NSWorkspace.shared.frontmostApplication?.processIdentifier != getpid() && !NSRunningApplication.current.isActive, "Luno never took the front")
        let userTabStill = await activeTab() == userTab
        check(userTabStill, "the user's Chrome tab is still the active one")
        print("SKIP  typing in Notes during the run: macOS won't let a test bring its own window in front, and Luno never types into the user's real apps; the input-stream check covers it")

        // 5. Real input doesn't stop tasks; Stop and "stop everything" do. Escape twice only clears overlays (12I bug 4).
        reports.removeAll()
        _ = manager.routeIntent("send Mom 'call me' on WhatsApp", source: .voice)
        _ = await waitFor(5) { !manager.computerTasks.tasks.isEmpty }
        // Real mouse and keyboard input can't stop a background task: its kill switch is never armed.
        let armed = runners.contains { $0.killSwitch.isRunning }
        manager.handleEscape()
        let stillRunning = !manager.computerTasks.tasks.isEmpty
        manager.handleEscape(at: Date().addingTimeInterval(0.2))
        let survivesEscapeTwice = !manager.computerTasks.tasks.isEmpty
        _ = manager.routeIntent("stop everything", source: .voice)
        _ = await waitFor(5) { manager.computerTasks.tasks.isEmpty }
        let escapeStopped = survivesEscapeTwice && manager.computerTasks.tasks.isEmpty && reports.values.contains { if case .stopped = $0.outcome { true } else { false } }
        check(!armed, "the mouse and keyboard kill switch is not armed for background tasks, so moving the mouse stops nothing")
        check(stillRunning && escapeStopped, "Escape and Escape twice leave tasks running (overlays clear); \"stop everything\" stops them")
        let stopID = manager.computerTasks.start(goal: "search ipl schedule on Google")
        _ = await waitFor(2) { false }
        if let stopID { manager.computerTasks.stop(stopID) }
        _ = await waitFor(5) { manager.computerTasks.tasks.isEmpty }
        check(manager.computerTasks.tasks.isEmpty, "the HUD's Stop ends one task")
        record("Mouse and Escape don't stop; Stop and \"stop everything\" do", passed: !armed && stillRunning && escapeStopped && manager.computerTasks.tasks.isEmpty, seconds: nil,
               detail: "kill switch only armed in borrow mode")

        results.append(["test": "interference", "taggedEvents": tagged, "clipboardChanged": NSPasteboard.general.changeCount != clipboard])
        if let jsonOut, let data = try? JSONSerialization.data(withJSONObject: ["results": results, "failures": failures], options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: jsonOut))
        }
        print(failures == 0 ? "All acceptance checks passed" : "\(failures) acceptance check(s) failed")
        return failures == 0 ? 0 : 1
    }
}
