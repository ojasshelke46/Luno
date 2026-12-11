//
//  NotchHubHarness.swift
//  1. Renders every Notch Hub state with sample state (light), recording into
//     or comparing with docs/design/snapshots/notch-*.png.
//  2. Drives the real NotchHubController and window: hover to open after
//     300 ms, idle collapse, pin, needs-you opening, the finished flash, the
//     hotkey peek, pop-out and dock, and resizing.
//
//    notch-hub-harness <repo> record|verify <output dir>
//

import AppKit
import SwiftUI

@main
struct NotchHubHarness {
    static func main() async {
        let arguments = CommandLine.arguments
        let repo = URL(fileURLWithPath: arguments[1])
        let mode = arguments[2]
        let output = URL(fileURLWithPath: arguments[3])
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: repo.appendingPathComponent("Luno/Fonts"))
        do {
            try snapshots(repo: repo, mode: mode, output: output)
            try await behaviour(output: output)
        } catch {
            print("FAIL  \(error)")
            exit(1)
        }
    }

    // MARK: Snapshots

    static func sampleModel(_ configure: (NotchHubModel) -> Void) -> NotchHubModel {
        let model = NotchHubModel()
        model.firstName = "Ojas"
        model.notchSize = CGSize(width: 185, height: 32)
        model.hubSize = CGSize(width: 760, height: 560)
        model.lessons = [("git-basics", "Git basics")]
        var afternoon = DateComponents(); afternoon.year = 2026; afternoon.month = 11; afternoon.day = 29; afternoon.hour = 15
        let fixed = Calendar.current.date(from: afternoon)!
        model.clock = { fixed }
        model.mascotFrozenTime = 0.5
        configure(model)
        return model
    }

    static let sampleJobs: [NotchHubModel.JobSummary] = [
        .init(id: "a", title: "Delete files older than a year", activity: "Waiting for you", isRunning: true, stepsDone: 1, stepsTotal: 4,
              question: .init(title: "Delete 14 files from Downloads?", detail: "They're all older than a year. Nothing else is touched.", isApproval: true, options: []),
              summary: "", failure: nil, finishedAt: nil),
        .init(id: "b", title: "Compare 3 laptops under 80k", activity: "Searching the web: laptop 16GB RAM under 80000", isRunning: true,
              stepsDone: 2, stepsTotal: 5, question: nil, summary: "", failure: nil, finishedAt: nil),
        .init(id: "c", title: "Summarise my unread Gmail", activity: "", isRunning: false, stepsDone: 3, stepsTotal: 3, question: nil,
              summary: "3 unread: an invoice from Acme, standup moved to 10:30, and your PR was approved.", failure: nil, finishedAt: Date()),
        .init(id: "d", title: "One page PDF of laptops", activity: "", isRunning: false, stepsDone: 4, stepsTotal: 4, question: nil,
              summary: "Three laptops under ₹80,000, with cited prices.", failure: nil, finishedAt: Date().addingTimeInterval(-3600)),
    ]

    /// A chat store in a temporary database, with a voice turn, a typed
    /// turn with a table card and a helper's result.
    static let sampleChats: ChatStore = {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-notch-\(UUID().uuidString).db")
        let store = ChatStore(database: try! LunoDatabase(url: url, cipher: DatabaseCipher(key: .init(size: .bits256))))
        var components = DateComponents(); components.year = 2026; components.month = 11; components.day = 29; components.hour = 15
        var clock = Calendar.current.date(from: components)!
        store.now = { clock }
        store.recordTurn(question: "Settings mein jaake dark mode on karo", source: .voice, answer: "Open Appearance, then pick Dark.",
                         card: nil, chips: ["pointed at Appearance"], screenshots: [])
        clock += 60
        store.recordTurn(question: "Compare Light, Dark and Auto", source: .typed, answer: "Here's how they differ.",
                         card: "| Mode | Best for |\n|---|---|\n| Light | Daytime |\n| Dark | Night |\n| Auto | Both |", chips: [], screenshots: [])
        clock += 60
        store.recordJob(title: "Three laptops under 80k", summary: "Acer Aspire Lite, ASUS Vivobook 16 and MacBook Neo, with cited prices.",
                        files: [URL(fileURLWithPath: "/tmp/Laptops under 80k.pdf")], report: URL(fileURLWithPath: "/tmp/report.md"))
        return store
    }()

    /// A CompanionManager for the Settings pages (throwaway database, no network use).
    static let snapshotManager = CompanionManager(codexProvider: CodexProvider())

    static let sampleIdeas = [
        Idea(app: "gmail", kind: "gmail-reply", text: "Draft a reply to Priya about moving standup to 10:30", task: "Draft a reply to Priya"),
        Idea(app: "googlecalendar", kind: "calendar-prep", text: "Prepare notes for your 4 pm OJT review", task: "Prepare notes"),
        Idea(app: "github", kind: "github-review", text: "Summarise the 3 open pull requests on Luno", task: "Summarise PRs"),
    ]

    static func snapshots(repo: URL, mode: String, output: URL) throws {
        let states: [(String, NotchHubModel, CGSize)] = [
            ("notch-collapsed-status", sampleModel { $0.voiceStatus = .listening; $0.jobs = Array(sampleJobs[1...2]) }, CGSize(width: 320, height: 60)),
            ("notch-peek", sampleModel { $0.mode = .peek; $0.voiceStatus = .listening; $0.audioLevel = 0.5
                $0.liveTranscript = "Settings mein jaake dark mode on karo" }, CGSize(width: 520, height: 150)),
            ("notch-home", sampleModel { $0.mode = .expanded; $0.jobs = sampleJobs }, CGSize(width: 800, height: 600)),
            ("notch-home-ideas", sampleModel { $0.mode = .expanded; $0.ideas = sampleIdeas }, CGSize(width: 800, height: 600)),
            ("notch-chat-empty", sampleModel { $0.mode = .expanded; $0.tab = .chat }, CGSize(width: 800, height: 600)),
            ("notch-notice", sampleModel { $0.mode = .notice; $0.notice = .init(jobID: "c", title: "Three laptops under 80k", helper: .research, succeeded: true) },
             CGSize(width: 480, height: 150)),
            ("notch-needs-you", sampleModel { $0.jobs = [sampleJobs[0]] }, CGSize(width: 320, height: 60)),
            ("notch-voice-listening", sampleModel { $0.voiceStatus = .listening; $0.audioLevel = 0.5 }, CGSize(width: 460, height: 60)),
            ("notch-voice-thinking", sampleModel { $0.voiceStatus = .thinking }, CGSize(width: 460, height: 60)),
            ("notch-voice-speaking", sampleModel { $0.voiceStatus = .answering }, CGSize(width: 460, height: 60)),
            ("notch-chips", sampleModel { $0.showsClearChip = true
                $0.followUps = ["गाने का मुखड़ा सुनाओ", "Why two pumps?", "What do the valves do?"] }, CGSize(width: 620, height: 90)),
            ("notch-driving", sampleModel { $0.mode = .driving; $0.driving = .init(step: 3, activity: "typing the message") }, CGSize(width: 480, height: 130)),
            ("notch-picker", sampleModel { $0.mode = .picker; $0.picker = PickerCard(question: "Which Rahul?", options: ["Rahul Verma", "Rahul Sharma", "Rahul (College)"]) },
             CGSize(width: 460, height: 280)),
            ("notch-confirm", sampleModel { $0.mode = .confirm
                $0.confirmation = ConfirmationCard(kind: .send, appName: "WhatsApp", recipientName: "Rahul", recipientHandle: "+91 98765 43210",
                                                   text: "Reaching in 10 mins, start without me 🙏", detail: "Luno will press enter in WhatsApp.") },
             CGSize(width: 520, height: 320)),
            ("notch-chat", sampleModel { $0.mode = .expanded; $0.tab = .chat; $0.chatStore = sampleChats }, CGSize(width: 800, height: 600)),
            ("notch-settings-general", sampleModel { $0.mode = .expanded; $0.tab = .settings; $0.settingsSection = .general; $0.companionManager = snapshotManager },
             CGSize(width: 800, height: 600)),
            ("notch-settings-shortcuts", sampleModel { $0.mode = .expanded; $0.tab = .settings; $0.settingsSection = .shortcuts; $0.companionManager = snapshotManager },
             CGSize(width: 800, height: 600)),
        ]
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var failures = 0
        for (name, model, size) in states {
            let png = render(NotchHubRootView(model: model).lunoPalette(.light).frame(width: size.width, height: size.height)
                .background(LunoDS.Colors.cream), size: size)
            try png.write(to: output.appendingPathComponent("\(name).png"))
            let reference = repo.appendingPathComponent("docs/design/snapshots/\(name).png")
            if mode == "record" {
                try png.write(to: reference)
                print("REC   \(name).png")
            } else if let expected = try? Data(contentsOf: reference) {
                let fraction = difference(png, expected)
                if fraction > 0.003 { print(String(format: "FAIL  %@ differs from its snapshot (%.2f%%)", name, fraction * 100)); failures += 1 }
                else { print("PASS  \(name) matches its snapshot") }
            } else {
                print("FAIL  \(name): no recorded snapshot (run with --record)"); failures += 1
            }
        }
        if failures > 0 { throw Failure("snapshots differ") }
    }

    static func render<V: View>(_ view: V, size: CGSize) -> Data {
        let host = NSHostingView(rootView: view.transaction { $0.disablesAnimations = true })
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.needsDisplay = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        return bitmap.representation(using: .png, properties: [:])!
    }

    static func difference(_ first: Data, _ second: Data) -> Double {
        guard let a = NSBitmapImageRep(data: first), let b = NSBitmapImageRep(data: second),
              a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return 1 }
        var different = 0, sampled = 0
        for y in stride(from: 0, to: a.pixelsHigh, by: 2) {
            for x in stride(from: 0, to: a.pixelsWide, by: 2) {
                sampled += 1
                guard let p = a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), let q = b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                if max(abs(p.redComponent - q.redComponent), abs(p.greenComponent - q.greenComponent), abs(p.blueComponent - q.blueComponent)) > 0.1 { different += 1 }
            }
        }
        return Double(different) / Double(max(sampled, 1))
    }

    // MARK: Behaviour

    static func checkMascotLaunches(manager: CompanionManager, root: URL) throws {
        let hub = NotchHubController(companionManager: manager)
        hub.model.isFocusOn = true

        func job(_ id: String, _ title: String) -> AgentCenter.Job {
            .init(id: id, title: title, task: title, folder: root.appendingPathComponent(id), startedAt: Date())
        }

        var research = job("research", "Compare laptops")
        var writer = job("writer", "Écris le résumé")
        var browser = job("browser", "टिकट ढूँढो")
        let coder = job("coder", "Check the build")
        var quiet = job("quiet", "Refresh ideas")
        quiet.isQuiet = true

        hub.jobsChanged([])
        try check(hub.model.helperLaunchCount == 0, "no helpers")
        hub.jobsChanged([research, writer, browser])
        try check(hub.model.helperLaunchCount == 1, "three helpers launch together")
        hub.jobsChanged([research, writer, browser])
        try check(hub.model.helperLaunchCount == 1, "the same jobs are published again")

        research.activity = "Comparing prices"
        hub.jobsChanged([research, writer, browser])
        try check(hub.model.helperLaunchCount == 1, "a helper reports progress")
        try check(hub.model.runningJobs.first?.activity == research.activity, "activity is reflected in the hub")
        writer.plan = [.init(text: "Rassembler les notes", status: .completed)]
        hub.jobsChanged([research, writer, browser])
        try check(hub.model.helperLaunchCount == 1, "a helper completes a plan step")
        try check(hub.model.runningJobs.first { $0.id == writer.id }?.stepsDone == 1, "plan progress is reflected in the hub")
        browser.status = .needsYou
        browser.needsYou = .init(requestID: .number(1), method: "item/fileChange/requestApproval", kind: .approval,
                                 title: "Approve file changes?", detail: "", options: [], questionIDs: [], requestedPermissionsJSON: nil)
        hub.jobsChanged([research, writer, browser])
        try check(hub.model.helperLaunchCount == 1, "a helper waits for approval")
        browser.status = .working
        browser.needsYou = nil
        hub.jobsChanged([browser, writer, research])
        try check(hub.model.helperLaunchCount == 1, "a helper resumes and the jobs are reordered")
        hub.jobsChanged([browser, writer, research, quiet])
        try check(hub.model.helperLaunchCount == 1, "a quiet helper launches")

        hub.jobsChanged([browser, writer, research, coder])
        try check(hub.model.helperLaunchCount == 2, "a fourth visible helper launches")
        writer.status = .finished
        hub.jobsChanged([browser, writer, research, coder])
        try check(hub.model.helperLaunchCount == 2, "one of four helpers finishes")
        try check(hub.model.showsFinishedFlash, "the finished helper flashes the check")
        hub.jobsChanged([])
        try check(hub.model.helperLaunchCount == 2, "the remaining jobs are removed")
        hub.jobsChanged([job("workflow", "Organiza mis notas")])
        try check(hub.model.helperLaunchCount == 3, "a new helper launches after idle")
    }

    static func behaviour(output: URL) async throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-notch-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        try checkMascotLaunches(manager: manager, root: root)
        print("PASS  mascot: a squish plays only when new visible helpers launch")
        UserDefaults.standard.removeObject(forKey: "notchHubSize")
        let hub = NotchHubController(companionManager: manager)
        hub.idleCollapseDelay = .milliseconds(800)
        hub.start()
        let model = hub.model
        guard let window = hub.window else { throw Failure("no hub window") }
        let collapsedFrame = window.frame
        try check(model.mode == .collapsed && window.isVisible, "starts collapsed and visible")
        try check(window.frame.width < 400 && window.frame.height < 80, "collapsed window is only pill-sized (\(window.frame.size))")
        try check(abs(window.frame.maxY - (NSScreen.screens.first { $0.frame.intersects(window.frame) }?.frame.maxY ?? 0)) < 0.5, "pill hangs from the top edge")
        print("PASS  collapsed: a pill-sized window at the top of the \(model.hasNotch ? "notch" : "screen (no notch)")")

        model.onHoverPill(true)
        try await Task.sleep(for: .milliseconds(150))
        try check(model.mode == .collapsed, "doesn't open before 300 ms of hover")
        // Opens soon after 300 ms (poll, so a busy machine doesn't flake).
        let hoverDeadline = ContinuousClock.now + .seconds(2)
        while model.mode != .expanded && ContinuousClock.now < hoverDeadline { try await Task.sleep(for: .milliseconds(25)) }
        try check(model.mode == .expanded, "opens after hovering 300 ms")
        try check(abs(window.frame.width - (model.hubSize.width + 2 * NotchGeometry.windowMargin)) < 1, "window grows to the hub size")
        model.onHoverPill(false)
        model.onHoverPill(true); model.onHoverPill(false)
        print("PASS  hover: opens after 300 ms (not before) to \(Int(model.hubSize.width))×\(Int(model.hubSize.height))")

        model.onHoverPanel(false)
        try await Task.sleep(for: .milliseconds(1300))
        try check(model.mode == .collapsed, "collapses when idle")
        try await Task.sleep(for: .milliseconds(500))
        try check(window.frame == collapsedFrame, "window shrinks back to the pill after collapsing")
        print("PASS  idle: collapses when the pointer stays away, and the window shrinks back")

        model.onClickPill()
        model.onTogglePin()
        model.onHoverPanel(false)
        try await Task.sleep(for: .milliseconds(1300))
        try check(model.mode == .expanded, "pinned hub stays open")
        model.onTogglePin()
        hub.collapse()
        print("PASS  pin: a pinned hub stays open")

        // 12L: the pill itself widens and says what Luno is doing; no panel drops down.
        hub.voiceStateChanged(.listening)
        let voiceWidth = collapsedFrame.width + 2 * (NotchGeometry.voiceWingWidth - NotchGeometry.statusWingWidth)
        try check(model.mode == .collapsed && model.voiceStatus == .listening, "hotkey keeps the pill collapsed and says Listening")
        try check(abs(window.frame.width - voiceWidth) < 0.5 && window.frame.height == collapsedFrame.height,
                  "the window widens for the voice wings at once (\(window.frame.width) vs \(voiceWidth))")
        hub.voiceStateChanged(.processing)
        try check(model.voiceStatus == .thinking, "the pill says Thinking")
        hub.voiceStateChanged(.responding)
        try check(model.voiceStatus == .answering, "the pill says Speaking")
        hub.voiceStateChanged(.idle)
        try await Task.sleep(for: .milliseconds(400))
        try check(model.voiceStatus == .answering, "a short pause before folding back, so turns don't flicker")
        try await Task.sleep(for: .milliseconds(1200))
        try check(model.mode == .collapsed && model.voiceStatus == .idle && window.frame == collapsedFrame, "the pill folds back after the answer")
        print("PASS  hotkey: the pill widens with Listening, Thinking and Speaking, then folds back")

        // The chips under the pill: the window grows for them and shrinks after.
        manager.screenDrawings.hasMarksOnScreen.send(true)
        try await Task.sleep(for: .milliseconds(100))
        try check(model.showsClearChip && window.frame.height == collapsedFrame.height + NotchGeometry.chipStripHeight, "× Clear hangs under the pill")
        manager.showFollowUps(["Why two pumps?", "What do valves do?", "दिल कैसे धड़कता है?"])
        try await Task.sleep(for: .milliseconds(100))
        try check(model.followUps.count == 3 && window.frame.width > collapsedFrame.width, "follow-ups widen the strip")
        var cleared = false
        model.onClearMarks = { cleared = true }
        model.onClearMarks()
        try check(cleared, "the Clear chip has an action")
        manager.screenDrawings.hasMarksOnScreen.send(false)
        manager.clearFollowUps()
        try await Task.sleep(for: .milliseconds(700))
        try check(!model.showsChipStrip && window.frame == collapsedFrame, "the window shrinks back once the chips go")
        print("PASS  chips: × Clear and follow-ups under the pill, sized to fit")

        let folder = root.appendingPathComponent("jobs/x")
        var asking = AgentCenter.Job(id: "x", title: "Delete old downloads", task: "delete", folder: folder, startedAt: Date())
        asking.status = .needsYou
        asking.needsYou = .init(requestID: .number(1), method: "item/fileChange/requestApproval", kind: .approval, title: "Delete 14 files?",
                                detail: "From Downloads", options: [], questionIDs: [], requestedPermissionsJSON: nil, spokenSummary: "")
        hub.jobsChanged([asking])
        try check(model.mode == .collapsed && model.tab == .home && model.jobsNeedingYou.count == 1, "a job needing you pulses the pill (stays collapsed)")
        model.onClickPill()
        try check(model.mode == .expanded && model.tab == .home, "clicking the pulsing pill opens Home at the question")
        model.onHoverPanel(false)
        try await Task.sleep(for: .milliseconds(1300))
        try check(model.mode == .expanded, "doesn't idle-collapse while a job needs you")
        hub.collapse()
        try await Task.sleep(for: .milliseconds(500))
        hub.noticeDuration = .milliseconds(700)
        var finished = asking
        finished.status = .finished; finished.needsYou = nil; finished.finishedAt = Date()
        hub.jobsChanged([finished])
        try check(model.showsFinishedFlash, "a finished job flashes the check")
        try check(model.mode == .notice && model.notice?.title == "Delete old downloads" && window.frame.height < 140, "a finished job shows a small notice under the notch")
        try await Task.sleep(for: .milliseconds(1400))
        try check(model.mode == .collapsed && window.frame == collapsedFrame, "the notice folds away by itself")
        model.isFocusOn = true
        var second = AgentCenter.Job(id: "y", title: "Summarise inbox", task: "summarise", folder: folder, startedAt: Date())
        hub.jobsChanged([second])
        second.status = .finished; second.finishedAt = Date()
        hub.jobsChanged([second])
        try check(model.mode == .collapsed, "in Focus, a finished job doesn't show a notice")
        model.isFocusOn = false
        print("PASS  jobs: needs-you pulses the pill, a click opens Home at the question; finishing flashes a check and a notice that folds away; Focus keeps it to a dot")

        model.onClickPill()
        model.onTogglePopOut()
        try check(model.isPoppedOut && window.isMovableByWindowBackground, "pops out into a movable window")
        let screen = NSScreen.screens.first { $0.frame.intersects(window.frame) }!
        try check(abs(window.frame.midX - screen.visibleFrame.midX) < 2, "popped-out window is centred")
        hub.collapse()
        try check(model.mode == .expanded, "a popped-out hub ignores collapse")
        model.onTogglePopOut()
        try check(!model.isPoppedOut && abs(window.frame.maxY - screen.frame.maxY) < 0.5, "docks back under the notch")
        print("PASS  pop-out: floats centred and movable, ignores collapse, docks back")

        hub.expand(.click)
        try await Task.sleep(for: .milliseconds(600))
        // The real event path: a click on the corner lands on the grip's view.
        let corner = CGPoint(x: window.frame.width / 2 + model.hubSize.width / 2 - 17, y: NotchGeometry.windowMargin + 17)
        let hit = window.contentView?.hitTest(corner)
        try check(hit.map { String(describing: type(of: $0)).contains("HandleView") } == true, "the corner belongs to the resize grip (got \(String(describing: hit)))")
        let handlers = (model.onResizeBegan, model.onResize, model.onResizeEnded)
        var events: [String] = []
        model.onResizeBegan = { _ in events.append("began") }
        model.onResize = { _ in events.append("moved") }
        model.onResizeEnded = { events.append("ended") }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            window.sendEvent(NSEvent.mouseEvent(with: type, location: corner, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
        }
        (model.onResizeBegan, model.onResize, model.onResizeEnded) = handlers
        try check(events == ["began", "moved", "ended"], "dragging the grip drives the resize (got \(events))")
        let before = model.hubSize
        let grip = CGPoint(x: window.frame.maxX - 30, y: window.frame.minY + 30)
        let dragged = CGPoint(x: grip.x + 40, y: grip.y - 30)
        model.onResizeBegan(grip)
        let frameWhileDragging = window.frame
        try check(frameWhileDragging.width > before.width + 2 * NotchGeometry.windowMargin, "docked: the window makes room when a drag starts")
        for _ in 0..<3 {
            model.onResize(dragged)
            try check(model.hubSize == CGSize(width: before.width + 80, height: before.height + 30), "resize follows the pointer (got \(model.hubSize))")
            model.onResize(grip)
            try check(model.hubSize == before, "back at the start point is back to the start size (got \(model.hubSize))")
            try check(window.frame == frameWhileDragging, "docked: the window holds still while dragging")
        }
        model.onResize(dragged)
        model.onResizeEnded()
        try check(abs(window.frame.width - (model.hubSize.width + 2 * NotchGeometry.windowMargin)) < 1
                  && abs(window.frame.height - (model.hubSize.height + NotchGeometry.windowMargin)) < 1,
                  "the window fits the hub after the drag (\(window.frame.size))")
        try check((UserDefaults.standard.array(forKey: "notchHubSize") as? [Double]) == [model.hubSize.width, model.hubSize.height], "size is remembered")
        model.onResizeBegan(grip)
        model.onResize(CGPoint(x: grip.x - 5000, y: grip.y + 5000))
        model.onResizeEnded()
        try check(model.hubSize == NotchGeometry.minimumHubSize, "never smaller than the minimum")
        try check(abs(window.frame.width - (model.hubSize.width + 2 * NotchGeometry.windowMargin)) < 1, "the window shrinks with it")
        model.onTogglePopOut()
        let floating = window.frame
        let size = model.hubSize
        model.onResizeBegan(grip)
        model.onResize(dragged)
        try check(model.hubSize == CGSize(width: size.width + 40, height: size.height + 30), "popped out: width follows the pointer one to one")
        try check(window.frame.minX == floating.minX && window.frame.maxY == floating.maxY, "popped out: the top-left corner stays put")
        model.onResizeEnded()
        model.onTogglePopOut()
        print("PASS  resize: follows the pointer without drift, window steady while dragging, remembered, stops at 600×440, pop-out keeps its corner")

        hub.collapse()
        var hubOpenings = 0
        let observer = NotificationCenter.default.addObserver(forName: .lunoHubDidOpen, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { hubOpenings += 1 }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        hub.expand(.click)
        try check(hubOpenings == 1, "opening the hub announces it (the menu panel closes)")
        NotificationCenter.default.post(name: .lunoMenuPanelDidOpen, object: nil)
        try check(model.mode == .collapsed, "opening the menu panel folds the hub")
        hub.setConfirmation(ConfirmationCard(kind: .send, appName: "WhatsApp", recipientName: "Rahul", recipientHandle: nil, text: "hi", detail: "Send"))
        NotificationCenter.default.post(name: .lunoMenuPanelDidOpen, object: nil)
        try check(model.mode == .confirm, "a confirm card stays when the menu panel opens")
        hub.setConfirmation(nil)
        print("PASS  one at a time: the hub and the menu panel never stack, confirm cards stay")

        let tall = NSHostingView(rootView: CompanionPanelView(companionManager: manager).lunoThemed().frame(width: CompanionPanelView.panelWidth))
        let capped = NSHostingView(rootView: CompanionPanelView(companionManager: manager, layout: MenuPanelLayout(maximumHeight: 500))
            .lunoThemed().frame(width: CompanionPanelView.panelWidth))
        try check(tall.fittingSize.height > 600, "the whole panel is taller than the cap used here (\(tall.fittingSize.height))")
        try check(abs(capped.fittingSize.height - 500) < 1, "the panel never grows past the screen (\(capped.fittingSize.height))")
        try render(CompanionPanelView(companionManager: manager, layout: MenuPanelLayout(maximumHeight: 500)).lunoPalette(.light),
                   size: CGSize(width: CompanionPanelView.panelWidth, height: 500)).write(to: output.appendingPathComponent("menu-panel-capped.png"))
        print("PASS  menu panel: \(Int(tall.fittingSize.height)) pt of content scrolls inside a 500 pt limit")
        UserDefaults.standard.removeObject(forKey: "notchHubSize")
        hub.stop()
    }

    struct Failure: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }
    static func check(_ condition: Bool, _ what: String) throws { if !condition { throw Failure(what) } }
}
