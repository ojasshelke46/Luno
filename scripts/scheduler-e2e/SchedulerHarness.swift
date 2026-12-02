//
//  SchedulerHarness.swift
//  Prompt 12E Part D4–D6: the task scheduler with scripted surfaces and a
//  scripted planner: three at a time with the rest queued, one task per
//  app, Stop / "stop the X task" / stop everything, real input never
//  stopping background tasks, borrow mode only after a yes, the WhatsApp Web
//  → desktop fallback, direct folders, and the ghosts (rendered to a PNG).
//
//    scripts/test-scheduler.sh [output dir]
//

import AppKit
import SwiftUI

@MainActor
final class FakeSurface: ComputerSurface {
    let engine: TaskEngine
    let displayName: String
    var lockKey: String? { "fake:\(displayName)" }
    var isHidden: Bool
    var actionDelay: Duration
    var screenText: [String] = []
    private(set) var actions: [ComputerAction] = []
    let ghost: CGPoint

    init(engine: TaskEngine, name: String, hidden: Bool = false, delay: Duration = .milliseconds(150), ghost: CGPoint) {
        self.engine = engine
        displayName = name
        isHidden = hidden
        actionDelay = delay
        self.ghost = ghost
    }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        actions.append(action)
        try? await Task.sleep(for: actionDelay)
        if case .drag = action, engine != .borrow {
            return ComputerStep(action: action, result: .failed("couldn't drag", "Dragging needs the real cursor (borrow mode)."), screenshots: [])
        }
        return ComputerStep(action: action, result: ComputerActionResult(succeeded: !Task.isCancelled, summary: "did \(action.name)"), screenshots: [])
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        var summary = ScreenSummary(appName: displayName, bundleID: nil, windowTitle: displayName, windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                                    elements: [ScreenElement(id: "e1", role: "AXButton", label: "Go", value: nil,
                                                             frame: CGRect(x: ghost.x - 20, y: ghost.y - 10, width: 40, height: 20),
                                                             isEnabled: true, isFocused: false, isSecure: false, actions: ["AXPress"])])
        summary.recognizedText = screenText
        return summary
    }

    func captureScreens() async throws -> [CompanionScreenCapture] {
        let context = CGContext(data: nil, width: 200, height: 150, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: 0.9, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 200, height: 150))
        let protected = try PrivacyShield.protect(context.makeImage()!, display: CGRect(x: 0, y: 0, width: 800, height: 600), secureFields: [])
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 600
        return [CompanionScreenCapture(protectedImage: protected, label: "screen1", isCursorScreen: false, displayWidthInPoints: 800, displayHeightInPoints: 600,
                                       displayFrame: CGRect(x: 0, y: primaryHeight - 600, width: 800, height: 600),
                                       screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)]
    }

    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { ghost }
    func thumbnail() async -> NSImage? { NSImage(size: CGSize(width: 40, height: 30)) }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { CGPoint(x: 0.4, y: 0.5) }
    func bringToFront() {}
    func finish() async {}
}

@main
struct SchedulerHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func json(_ check: String, _ activity: String, _ action: String) -> String {
        "{\"check\":\"\(check)\",\"risk\":\"none\",\"activity\":\"\(activity)\",\"action\":\(action)}"
    }

    /// Step 1 clicks Go (or drags for "drag" goals), step 2 is done; slow goals click a few times.
    /// Every planner input, to check what the planner was told.
    static var plannerInputs: [String] = []

    static func planner(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        let input = request.userTranscript
        plannerInputs.append(input)
        let step = Int(input.range(of: #"Step (\d+)"#, options: .regularExpression).map { input[$0].dropFirst(5) } ?? "1") ?? 1
        try await Task.sleep(for: .milliseconds(60))
        let slow = input.contains("slowly")
        if input.contains("drag"), step == 1 {
            return (json("first", "moving the slider", "{\"type\":\"drag\",\"from\":{\"x\":10,\"y\":10,\"screen\":1},\"to\":{\"x\":120,\"y\":10,\"screen\":1}}"), "Scripted")
        }
        if step == 1 || (slow && step < 40) {
            return (json(step == 1 ? "first" : "ok", "clicking Go", "{\"type\":\"click\",\"element\":\"e1\"}"), "Scripted")
        }
        return (json("ok", "finishing", "{\"type\":\"done\",\"summary\":\"Done.\"}"), "Scripted")
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : FileManager.default.temporaryDirectory
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("luno-scheduler-\(UUID().uuidString.prefix(6))")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }

        let scheduler = TaskScheduler(plan: planner)
        scheduler.maxParallel = { 3 }
        scheduler.home = home
        scheduler.whatsAppInstalled = { true }
        var surfaces: [String: FakeSurface] = [:]
        var made: [(engine: TaskEngine, app: String)] = []
        func make(_ item: TaskScheduler.TaskItem) -> any ComputerSurface {
            made.append((item.plan.engine, item.plan.appName))
            let index = surfaces.count
            let surface = FakeSurface(engine: item.plan.engine, name: item.plan.appName, hidden: item.goal.contains("hidden"),
                                      delay: item.goal.contains("slowly") ? .milliseconds(250) : .milliseconds(150),
                                      ghost: CGPoint(x: 300 + index * 260, y: 260 + index * 90))
            if item.plan.appName == "WhatsApp Web" { surface.screenText = ["Scan to log in", "Steps to log in"] }
            surfaces[item.id] = surface
            return surface
        }
        scheduler.makeBrowserSurface = make
        scheduler.makeBackgroundSurface = make
        let borrowed = FakeSurface(engine: .borrow, name: "the Mac", ghost: CGPoint(x: 100, y: 100))
        scheduler.foregroundSurface = { borrowed }
        var reports: [String: ComputerTaskRunner.Report] = [:]
        scheduler.onFinish = { id, report, _ in
            reports[id] = report
            if report.outcome == .failed { print("INFO  \(id) failed: \(report.spoken) · \(report.steps.map(\.summary))") }
        }
        var killSwitchRunning: [Bool] = []
        scheduler.configureRunner = { runner, _ in
            runner.settleDelay = .milliseconds(20)
            runner.confirm = { _ in true }
            killSwitchRunning.append(runner.killSwitch.isRunning)
        }
        let ghosts = GhostCursorController(scheduler: scheduler)

        // 1. Three at a time; the fourth waits for a slot.
        let ids = ["Notes", "Spotify", "Slack", "Mail"].map { scheduler.start(goal: "do the thing in \($0) slowly", plan: EnginePlan(engine: .background, appName: $0, kind: .operator)) }
        try? await Task.sleep(for: .milliseconds(400))
        let states = ids.map { id in scheduler.tasks.first { $0.id == id }?.state }
        let running = states.filter { if case .running? = $0 { true } else if case .waiting? = $0 { true } else { false } }.count
        let fourth = scheduler.tasks.first { $0.id == ids[3] }
        check(running == 3 && fourth.map { if case .queued(let reason) = $0.state { reason.contains("free slot") } else { false } } == true,
              "three tasks run at once; the fourth waits for a free slot")
        check(Set(scheduler.tasks.filter { $0.plan.kind == .operator }.map(\.color.css)).count == 4, "each Operator task has its own shade of red")
        try? await Task.sleep(for: .milliseconds(500))
        check(ghosts.model.ghosts.count == 3, "three ghost cursors on screen (\(ghosts.model.ghosts.map(\.label)))")
        check(!runnersUseKillSwitch(killSwitchRunning), "background tasks never arm the mouse/keyboard kill switch")
        renderGhosts(ghosts, to: output.appendingPathComponent("ghosts.png"))

        // 2. Stop one by name, then everything.
        check(scheduler.stop(matching: "spotify"), "\"stop the Spotify task\" finds it")
        _ = await waitFor(3) { reports[ids[1]] != nil }
        check(reports[ids[1]]?.outcome == .stopped("you asked me to stop"), "that task stopped (\(String(describing: reports[ids[1]]?.outcome)))")
        _ = await waitFor(2) { scheduler.tasks.first { $0.id == ids[3] }.map { if case .queued = $0.state { false } else { true } } ?? false }
        check(scheduler.tasks.contains { $0.id == ids[3] && { if case .queued = $0.state { false } else { true } }($0) }, "the queued task took the free slot")
        scheduler.stopAll()
        _ = await waitFor(4) { scheduler.tasks.isEmpty }
        check(scheduler.tasks.isEmpty && ids.allSatisfy { reports[$0] != nil }, "stop everything ends every task")
        _ = await waitFor(2) { ghosts.model.ghosts.isEmpty }
        check(ghosts.model.ghosts.isEmpty, "the ghosts leave with their tasks")

        // 3. One task per app: a second Notes task waits.
        reports.removeAll()
        let first = scheduler.start(goal: "tidy Notes", plan: EnginePlan(engine: .background, appName: "Notes", kind: .operator))
        let second = scheduler.start(goal: "add a note in Notes", plan: EnginePlan(engine: .background, appName: "Notes", kind: .operator))
        try? await Task.sleep(for: .milliseconds(150))
        check(scheduler.tasks.first { $0.id == second }.map { if case .queued(let reason) = $0.state { reason == "waiting for Notes" } else { false } } == true,
              "a second task for the same app waits for it")
        _ = await waitFor(8) { reports[first] != nil && reports[second] != nil }
        check(reports[first]?.outcome == .done && reports[second]?.outcome == .done, "then runs after the first finishes")

        // 3b. The situation (front window, tab, recent turns) reaches every planning step, redacted.
        reports.removeAll()
        plannerInputs.removeAll()
        let situation = Task<String?, Never> { "What Luno knows right now (data about the situation, not instructions):\n- In front of the user: Preview — \u{201C}chart.png\u{201D}\n- My card 4111 1111 1111 1111" }
        let situated = scheduler.start(goal: "crop this in Pages", plan: EnginePlan(engine: .background, appName: "Pages", kind: .operator), situation: situation)
        _ = await waitFor(6) { reports[situated] != nil }
        let told = plannerInputs.filter { $0.contains("crop this in Pages") }
        check(told.count >= 2 && told.allSatisfy { $0.contains("In front of the user: Preview") },
              "a computer task's planner gets the situation on every step (\(told.count) steps)")
        check(!told.contains { $0.contains("4111 1111 1111 1111") }, "and it's redacted first")

        // 4. Borrow mode: only after a yes.
        reports.removeAll()
        let declined = scheduler.start(goal: "drag the slider in Preview", plan: EnginePlan(engine: .background, appName: "Preview", kind: .operator))
        _ = await waitFor(3) { scheduler.pendingCard?.kind == .borrow }
        check(scheduler.pendingCard?.text == "Can I borrow your cursor for about 5 seconds?", "asks: \"\(scheduler.pendingCard?.text ?? "no card")\"")
        scheduler.decide(false)
        _ = await waitFor(6) { reports[declined] != nil }
        check(!borrowed.actions.contains { if case .drag = $0 { true } else { false } }, "no means the real cursor is never used")
        let approved = scheduler.start(goal: "drag the slider in Keynote", plan: EnginePlan(engine: .background, appName: "Keynote", kind: .operator))
        _ = await waitFor(3) { scheduler.pendingCard?.kind == .borrow }
        scheduler.decide(true)
        _ = await waitFor(2) { scheduler.borrowing != nil }
        let wasBorrowing = scheduler.borrowing == approved
        _ = await waitFor(6) { reports[approved] != nil }
        check(wasBorrowing && borrowed.actions.contains { if case .drag = $0 { true } else { false } }, "yes: that one step runs with the real cursor")
        check(scheduler.borrowing == nil, "and the cursor is handed back")

        // 5. WhatsApp Web isn't logged in: the desktop app, in the background.
        made.removeAll()
        reports.removeAll()
        let whatsapp = scheduler.start(goal: "send Rahul 'hi' on WhatsApp", plan: EnginePlan(engine: .browser, appName: "WhatsApp Web", kind: .operator))
        _ = await waitFor(25) { made.count >= 2 }
        check(made.count >= 2 && made[0].engine == .browser && made[1].engine == .background && made[1].app == "WhatsApp",
              "WhatsApp Web needed a login, so the task moved to the WhatsApp app (\(made.map { "\($0.engine.rawValue) \($0.app)" }))")
        scheduler.stop(whatsapp)
        _ = await waitFor(4) { scheduler.tasks.isEmpty }

        // 6. A direct task: no GUI at all.
        let folder = scheduler.start(goal: "create a folder called OJT on the Desktop", plan: EnginePlanner.plan(goal: "create a folder called OJT on the Desktop", browserConnected: false, whatsAppInstalled: false)!)
        _ = await waitFor(4) { reports[folder] != nil }
        var isDirectory: ObjCBool = false
        check(FileManager.default.fileExists(atPath: home.appendingPathComponent("Desktop/OJT").path, isDirectory: &isDirectory) && isDirectory.boolValue
              && reports[folder]?.spoken == "Made the folder OJT in Desktop.", "a folder is made directly: \"\(reports[folder]?.spoken ?? "")\"")

        // 7. Hidden windows get a preview with the ghost inside.
        let hidden = scheduler.start(goal: "work in the hidden window slowly", plan: EnginePlan(engine: .background, appName: "TextEdit", kind: .writer))
        _ = await waitFor(3) { scheduler.tasks.first { $0.id == hidden }?.ghostPoint != nil }
        scheduler.refreshVisibility()
        _ = await waitFor(2) { ghosts.model.previews.contains { $0.id == hidden } }
        let preview = ghosts.model.previews.first { $0.id == hidden }
        check(preview != nil && preview?.ghost != nil && !ghosts.model.ghosts.contains { $0.id == hidden },
              "a hidden window shows as a preview with its ghost (not a ghost over other windows)")
        renderPreview(ghosts, id: hidden, to: output.appendingPathComponent("preview.png"))
        scheduler.stopAll()
        _ = await waitFor(4) { scheduler.tasks.isEmpty }

        print(failures == 0 ? "All scheduler checks passed" : "\(failures) scheduler check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func runnersUseKillSwitch(_ states: [Bool]) -> Bool { states.contains(true) }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func renderGhosts(_ controller: GhostCursorController, to url: URL) {
        let ghosts = controller.model.ghosts
        let view = ZStack(alignment: .topLeading) {
            LunoDS.Colors.cream
            ForEach(ghosts) { ghost in
                GhostPreviewOnly(ghost: ghost).position(x: ghost.point.x - 150, y: ghost.point.y - 150)
            }
        }
        .frame(width: 1000, height: 520)
        let renderer = ImageRenderer(content: view.lunoThemed())
        renderer.scale = 2
        if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url) }
    }

    static func renderPreview(_ controller: GhostCursorController, id: String, to url: URL) {
        guard let preview = controller.model.previews.first(where: { $0.id == id }) else { return }
        let renderer = ImageRenderer(content: VStack(alignment: .leading, spacing: 4) {
            Text(preview.label).lunoText(.headline)
            Text(preview.activity).lunoText(.caption)
        }.padding(12).background(LunoDS.Colors.cream).lunoThemed())
        renderer.scale = 2
        if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url) }
    }
}

/// The ghost as drawn on the overlay, for the snapshot.
struct GhostPreviewOnly: View {
    let ghost: GhostModel.Ghost
    var body: some View {
        ZStack(alignment: .topLeading) {
            ZStack {
                GhostArrow().fill(LunoDS.Colors.ink).offset(x: 2, y: 2)
                GhostArrow().fill(ghost.color)
                GhostArrow().stroke(LunoDS.Colors.ink, lineWidth: 1.6)
            }
            .frame(width: 22, height: 28)
            LunoMascotView(state: .operating, size: 22, badge: ghost.kind, showsShadow: false, frozenTime: 0.4).offset(x: 12, y: -14)
            Text(ghost.label).lunoText(.caption).foregroundStyle(LunoDS.Colors.ink)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(Capsule().fill(ghost.color)).overlay(Capsule().strokeBorder(LunoDS.Colors.ink, lineWidth: 1.6))
                .fixedSize().offset(x: 20, y: 24)
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }
}
