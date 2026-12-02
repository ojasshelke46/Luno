//
//  OverlayHarness.swift
//  Prompt 12I bug 4: opens each kind of overlay with Luno's real controllers
//  and windows, and checks that it is registered, can be moved, and goes away
//  (by its lifetime, its ✕, or Escape twice), while essential ones stay and
//  jobs keep running. The Helpers card's 6 s collapse and 4 s result use a
//  test clock; toasts use real time. Drags use the real dragger with a
//  scripted pointer, so the real mouse is never touched. Background jobs run
//  on the scripted Codex app-server (scripts/agent-e2e/mock-codex-agent.py).
//
//    scripts/test-overlays.sh
//

import AppKit

@main
struct OverlayHarness {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0

    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL")  \(message)")
        if condition { passes += 1 } else { failures += 1 }
    }

    static func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func visible(_ kind: OverlayKind) -> Bool {
        OverlayRegistry.shared.entries.contains { $0.kind == kind && ($0.window?.isVisible ?? true) }
    }

    /// Moves a window with the real dragger and a scripted pointer.
    static func drag(_ window: NSWindow, by offset: CGSize, dragger: CardPanelDragger = CardPanelDragger()) -> CGRect {
        var pointer = CGPoint(x: window.frame.midX, y: window.frame.maxY - 10)
        dragger.panel = window
        dragger.mouseLocation = { pointer }
        dragger.changed()
        pointer.x += offset.width
        pointer.y += offset.height
        dragger.changed()
        dragger.ended()
        return window.frame
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "overlay-harness")
        OverlayPositions.resetAll()
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-overlays-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: root) }
        // Never steer around the developer's real text field during the test.
        WindowLayoutManager.shared.focusedInputFrame = { nil }

        // 1. The Helpers card.
        let center = AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs")))
        center.playsSounds = false
        let tasks = TaskScheduler { _ in throw CancellationError() }
        let hud = AgentHUDController(center: center, tasks: tasks)
        var clock = Date()
        hud.now = { clock }
        let jobID = center.start(task: "keep watching prices for a week")
        let expanded = await waitUntil(5) { hud.mode == .expanded && visible(.helpers) }
        check(expanded, "Helpers card: appears expanded when a job starts, registered as an overlay (owner agents)")
        if let panel = OverlayRegistry.shared.entries.first(where: { $0.kind == .helpers })?.window {
            try? await Task.sleep(for: .milliseconds(200))
            let before = panel.frame
            // Drag by the header (the controller's own dragger), 300 pt left and 200 pt down.
            var pointer = CGPoint(x: before.midX, y: before.maxY - 20)
            hud.dragger.mouseLocation = { pointer }
            hud.actions.onDragChanged(.zero)
            pointer.x -= 300
            pointer.y -= 200
            hud.actions.onDragChanged(.zero)
            hud.actions.onDragEnded()
            let moved = panel.frame
            let saved = OverlayPositions.saved(.helpers)
            check(abs(moved.minX - (before.minX - 300)) < 1 && abs(moved.maxY - (before.maxY - 200)) < 1 && saved == CGPoint(x: moved.minX, y: moved.maxY),
                  "Helpers card: dragged by its header to a new spot, and the spot is remembered")
            // Dropped near the left edge: it snaps to it.
            if let screen = panel.screen?.visibleFrame {
                pointer = CGPoint(x: moved.midX, y: moved.maxY - 20)
                hud.actions.onDragChanged(.zero)
                pointer.x -= moved.minX - screen.minX - 20
                hud.actions.onDragChanged(.zero)
                hud.actions.onDragEnded()
                check(abs(panel.frame.minX - (screen.minX + OverlayPositions.edgeMargin)) < 1, "Helpers card: a drop near the screen edge snaps to it")
            }
            // Clicks pass through the card unless the pointer is on it.
            OverlayClickThrough.shared.update(at: CGPoint(x: panel.frame.maxX + 400, y: panel.frame.midY))
            let passesThrough = panel.ignoresMouseEvents
            OverlayClickThrough.shared.update(at: CGPoint(x: panel.frame.minX + 40, y: panel.frame.maxY - 40))
            check(passesThrough && !panel.ignoresMouseEvents, "Helpers card: clicks pass through unless the pointer is on the card")
        }
        // 6 s without hover while the job runs: the pill.
        clock += 7
        hud.refresh()
        check(hud.mode == .pill && visible(.helpersPill) && !visible(.helpers), "Helpers card: collapsed to the pill by the notch after 6 s without hover; the job keeps running")
        hud.actions.onHover(true)
        check(hud.mode == .expanded, "Helpers pill: hovering expands it")
        hud.actions.onHover(false)
        hud.closePressed()
        check(hud.mode == .pill && center.jobs.first?.isRunning == true, "Helpers card: ✕ collapses it to the pill and never stops the job")
        hud.actions.onExpand()
        hud.escapePressed()
        check(hud.mode == .pill, "Helpers card: Escape collapses it")
        // Escape twice: every non-essential overlay goes; the job keeps running; a confirm card stays.
        OverlayRegistry.shared.register("test-confirm", kind: .confirmCard, owner: "tasks", window: nil) {}
        let cleared = OverlayRegistry.shared.clearNonEssential()
        _ = await waitUntil(1) { !hud.isVisible }
        check(cleared >= 1 && !hud.isVisible && center.jobs.first?.isRunning == true && OverlayRegistry.shared.isShowing(.confirmCard),
              "Escape twice: the Helpers card and pill hide, the job keeps running, the confirm card (essential) stays")
        OverlayRegistry.shared.unregister("test-confirm")
        // The job finishes: its result shows for 4 s, then the card fades away by itself.
        center.stop(jobID)
        _ = await waitUntil(5) { center.jobs.first?.isRunning == false }
        _ = center.start(task: "keep watching prices for a week")       // new work wakes the card up
        _ = await waitUntil(5) { hud.mode == .expanded }
        for job in center.jobs where job.isRunning { center.stop(job.id) }
        _ = await waitUntil(5) { !center.jobs.contains(where: \.isRunning) }
        hud.refresh()
        let showsResult = hud.mode == .expanded
        clock += 5
        hud.refresh()
        try? await Task.sleep(for: .milliseconds(400))
        check(showsResult && hud.mode == .hidden && !hud.isVisible && center.jobs.filter { !$0.isQuiet }.isEmpty,
              "Helpers card: when everything is done it shows the result, then fades away after 4 s (never open with nothing to show)"
              + " [result shown \(showsResult), mode \(hud.mode), visible \(hud.isVisible), jobs left \(center.jobs.filter { !$0.isQuiet }.map { "\($0.status)" })]")

        // 2. Toasts: auto-hide after 4 s; the empty part of their window passes clicks through.
        let toasts = LunoToastPresenter()
        toasts.show(.info, "Overlay test")
        let toastShown = await waitUntil(1) { visible(.toast) }
        let toastWindow = OverlayRegistry.shared.entries.first { $0.kind == .toast }?.window
        if let toastWindow {
            OverlayClickThrough.shared.update(at: CGPoint(x: toastWindow.frame.midX, y: toastWindow.frame.minY + 20))
        }
        let toastClickThrough = toastWindow?.ignoresMouseEvents == true
        let toastGone = await waitUntil(5.5) { !visible(.toast) && OverlayRegistry.shared.entries.allSatisfy { $0.kind != .toast } }
        check(toastShown && toastClickThrough && toastGone, "Toast: shown, the empty part of its window passes clicks through, gone by itself within 4–5 s")

        // 3. The answer card: can be dragged, has ✕, cleared by Escape twice.
        let cards = ResponseCardController()
        cards.show(question: "Compare three laptops", markdown: "| Laptop | Price |\n|---|---|\n| A | 70k |")
        let cardShown = await waitUntil(2) { visible(.responseCard) }
        if let card = OverlayRegistry.shared.entries.first(where: { $0.kind == .responseCard })?.window {
            let before = card.frame
            let after = drag(card, by: CGSize(width: -120, height: -80))
            check(cardShown && abs(after.minX - (before.minX - 120)) < 1, "Answer card: registered, and dragging moves it")
        } else {
            check(false, "Answer card: wasn't registered")
        }
        OverlayRegistry.shared.clearNonEssential()
        check(!visible(.responseCard) && cards.currentCard == nil, "Answer card: Escape twice clears it")

        // 4. The file card: draggable, auto-hides, cleared by Escape twice.
        let file = root.appendingPathComponent("Report.pdf")
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data("%PDF-1.4".utf8).write(to: file)
        let files = FileCardController()
        files.show(file, near: CGPoint(x: 400, y: 600))
        let fileShown = await waitUntil(2) { visible(.fileCard) }
        if let window = OverlayRegistry.shared.entries.first(where: { $0.kind == .fileCard })?.window {
            let before = window.frame
            let after = drag(window, by: CGSize(width: 90, height: -40))
            check(fileShown && abs(after.minX - (before.minX + 90)) < 1, "File card: registered, and dragging moves it")
        } else {
            check(false, "File card: wasn't registered")
        }
        OverlayRegistry.shared.clearNonEssential()
        check(!visible(.fileCard), "File card: Escape twice clears it")

        // 5. Reset overlay positions forgets every spot.
        OverlayPositions.save(.preview, topLeft: CGPoint(x: 10, y: 10))
        OverlayPositions.resetAll()
        check(OverlayPositions.saved(.helpers) == nil && OverlayPositions.saved(.preview) == nil, "Settings → Reset overlay positions forgets every remembered spot")

        // 6. Nothing covers the field being typed in.
        let field = CGRect(x: 500, y: 500, width: 300, height: 40)
        let placed = WindowLayoutManager.placeAside(CGRect(x: 520, y: 460, width: 360, height: 200), avoiding: field, in: CGRect(x: 0, y: 0, width: 1440, height: 900))
        check(!placed.intersects(field.insetBy(dx: -WindowLayoutManager.clearance, dy: -WindowLayoutManager.clearance)),
              "WindowLayoutManager: an overlay that would cover the focused text field moves aside")

        print(failures == 0 ? "All overlay checks passed (\(passes))" : "FAIL  \(failures) overlay check(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
