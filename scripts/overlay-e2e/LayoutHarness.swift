//
//  LayoutHarness.swift
//  Prompt 12G part 5's test: during a 4-step drawing explanation, a WhatsApp
//  send and an answer card both happen. The drawings stay fully visible and
//  nothing covers the diagram. Real drawing windows, the real answer card,
//  file card, task scheduler and ghost previews; a scripted planner and a fake
//  background WhatsApp (nothing is sent, the real mouse isn't moved).
//
//    scripts/test-window-layout.sh
//

import AppKit
import SwiftUI

@MainActor
final class FakeWhatsApp: ComputerSurface {
    let engine: TaskEngine = .background
    let displayName = "WhatsApp"
    var lockKey: String? { "fake:whatsapp" }
    var isHidden = true
    private(set) var actions: [ComputerAction] = []
    private(set) var broughtToFront = 0

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        actions.append(action)
        // Slow enough to still be running while the explanation plays.
        try? await Task.sleep(for: .seconds(3))
        return ComputerStep(action: action, result: ComputerActionResult(succeeded: true, summary: "did \(action.name)"), screenshots: [])
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        ScreenSummary(appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", windowTitle: "Rahul", windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                      elements: [ScreenElement(id: "e1", role: "AXTextArea", label: "Type a message", value: nil, frame: CGRect(x: 300, y: 540, width: 400, height: 30),
                                               isEnabled: true, isFocused: true, isSecure: false, actions: [])])
    }

    func captureScreens() async throws -> [CompanionScreenCapture] { [] }
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }
    func thumbnail() async -> NSImage? { NSImage(size: CGSize(width: 40, height: 30)) }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { CGPoint(x: 0.5, y: 0.9) }
    func bringToFront() { broughtToFront += 1 }
    func finish() async {}
}

@main
struct LayoutHarness {
    static var failures = 0
    static var passes = 0

    static func check(_ condition: Bool, _ message: String) {
        print(condition ? "PASS  \(message)" : "FAIL  \(message)")
        if condition { passes += 1 } else { failures += 1 }
    }

    static func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    /// A screen capture of the display the pointer is on, in points (1 px = 1 pt), for the drawing instructions.
    static func capture(of screen: NSScreen) throws -> CompanionScreenCapture {
        let context = CGContext(data: nil, width: 160, height: 100, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let protected = try PrivacyShield.protect(context.makeImage()!, display: screen.frame, secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen1", isCursorScreen: true,
                                      displayWidthInPoints: Int(screen.frame.width), displayHeightInPoints: Int(screen.frame.height),
                                      displayFrame: screen.frame, screenshotWidthInPixels: Int(screen.frame.width), screenshotHeightInPixels: Int(screen.frame.height))
    }

    static func planner(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        let input = request.userTranscript
        let step = Int(input.range(of: #"Step (\d+)"#, options: .regularExpression).map { input[$0].dropFirst(5) } ?? "1") ?? 1
        try await Task.sleep(for: .milliseconds(80))
        let action = step == 1 ? #"{"type":"type","element":"e1","text":"reaching in 10"}"# : #"{"type":"done","summary":"Sent."}"#
        return (#"{"check":"\#(step == 1 ? "first" : "ok")","risk":"none","activity":"typing the message","action":\#(action)}"#, "Scripted")
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let layout = WindowLayoutManager.shared
        // The test never reads the user's real focused field or window.
        layout.focusedInputFrame = { nil }
        layout.focusedWindowFrame = { nil }
        let frontBefore = NSWorkspace.shared.frontmostApplication?.processIdentifier

        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main,
              let capture = try? capture(of: screen) else {
            print("FAIL  no screen to draw on")
            exit(1)
        }
        let frame = screen.frame
        let visible = screen.visibleFrame
        // Display-local pixels (top-left origin).
        func local(_ point: CGPoint) -> CGPoint { CGPoint(x: point.x - frame.minX, y: frame.maxY - point.y) }
        func clamp(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x, visible.minX + 40), visible.maxX - 40), y: min(max(point.y, visible.minY + 40), visible.maxY - 40))
        }
        // The diagram sits right where the answer card wants to go (beside and below the pointer),
        // and its last step reaches the bottom-right corner where task previews stack.
        let anchor = clamp(CGPoint(x: min(mouse.x, visible.maxX - 640), y: max(mouse.y, visible.minY + 420)))
        let drawings = ScreenDrawingController()
        layout.setBusySource("drawings") { drawings.markFrames() }
        layout.frontIsBusy = { !drawings.marks.isEmpty || drawings.isInking }
        drawings.beginTeaching()
        let steps: [(DrawingInstruction.Kind, CGPoint, CGPoint, String?)] = [
            (.box, CGPoint(x: anchor.x - 20, y: anchor.y + 20), CGPoint(x: anchor.x + 420, y: anchor.y - 160), "Light"),
            (.arrow, CGPoint(x: anchor.x + 60, y: anchor.y - 170), CGPoint(x: anchor.x + 60, y: anchor.y - 340), "Chlorophyll"),
            (.circle, CGPoint(x: anchor.x + 200, y: anchor.y - 200), CGPoint(x: anchor.x + 440, y: anchor.y - 380), "Glucose"),
            (.box, CGPoint(x: visible.maxX - 420, y: visible.minY + 220), CGPoint(x: visible.maxX - 20, y: visible.minY + 20), "Oxygen out"),
        ]
        var ids: [UUID] = []
        for (index, step) in steps.enumerated() {
            var instruction = DrawingInstruction(kind: step.0, screenNumber: 1, start: local(clamp(step.1)), end: local(clamp(step.2)), label: step.3)
            instruction.step = index
            if let id = drawings.draw(instruction, captures: [capture], revealed: false) { ids.append(id) }
        }
        check(ids.count == 4, "a 4-step teaching explanation is drawn (\(ids.count) marks)")
        drawings.reveal(step: 0)

        // The WhatsApp send starts in the background during step 1.
        let scheduler = TaskScheduler(plan: planner)
        scheduler.maxParallel = { 3 }
        let whatsApp = FakeWhatsApp()
        scheduler.makeBackgroundSurface = { _ in whatsApp }
        scheduler.configureRunner = { runner, _ in runner.settleDelay = .milliseconds(20); runner.confirm = { _ in true }; runner.usesBuiltInFlows = false }
        var finished = false
        scheduler.onFinish = { _, _, _ in finished = true }
        let ghosts = GhostCursorController(scheduler: scheduler)
        _ = ghosts
        _ = scheduler.start(goal: "send Rahul 'reaching in 10' on WhatsApp", plan: EnginePlan(engine: .background, appName: "WhatsApp", kind: .operator))
        try? await Task.sleep(for: .milliseconds(500))
        drawings.reveal(step: 1)

        // An answer card during step 2, where the diagram is.
        let cards = ResponseCardController()
        cards.show(question: "what's photosynthesis", markdown: "## Photosynthesis\n\n| In | Out |\n|---|---|\n| Light, water, CO₂ | Glucose, oxygen |\n\nPlants turn light into sugar.")
        try? await Task.sleep(for: .milliseconds(400))
        drawings.reveal(step: 2)
        try? await Task.sleep(for: .milliseconds(400))
        drawings.reveal(step: 3)
        try? await Task.sleep(for: .milliseconds(600))

        let marks = drawings.markFrames()
        let drawingLevel = WindowLayoutManager.level(for: .drawing)
        let drawingWindows = NSApp.windows.filter { $0.isVisible && $0.level == drawingLevel }
        check(!drawingWindows.isEmpty && drawingWindows.allSatisfy { $0.frame == frame }, "the drawings are in their own full-screen layer (\(drawingWindows.count) window)")
        let others = NSApp.windows.filter { $0.isVisible && $0.alphaValue > 0.01 && $0.level != drawingLevel }
        check(others.allSatisfy { $0.level < drawingLevel }, "every other Luno window is below the drawings (\(others.count) windows)")

        let card = OverlayRegistry.shared.entries.first { $0.kind == .responseCard }?.window
        check(card.map { cardWindow in !marks.contains { $0.intersects(cardWindow.frame) } } == true,
              "the answer card doesn't cover the diagram (card \(card.map { NSStringFromRect($0.frame) } ?? "missing"))")
        _ = await waitUntil(4) { OverlayRegistry.shared.isShowing(.preview) }
        let previews = OverlayRegistry.shared.entries.filter { $0.kind == .preview }.compactMap(\.window)
        check(!previews.isEmpty && previews.allSatisfy { preview in !marks.contains { $0.intersects(preview.frame) } },
              "the WhatsApp task's preview doesn't cover the diagram (\(previews.map { NSStringFromRect($0.frame) }))")
        // Anything that does reach over a drawing is a full-screen, click-through layer below it (the ghost cursors).
        let covering = others.filter { window in marks.contains { $0.intersects(window.frame) } }
        check(covering.allSatisfy { $0.ignoresMouseEvents && $0.frame == frame && $0.level < drawingLevel },
              "nothing else covers a drawing (\(covering.count) transparent full-screen layer(s) below it)")
        check(drawings.marks.count == 4 && drawings.marks.allSatisfy(\.isRevealed), "all 4 steps are still on screen")

        _ = await waitUntil(15) { finished }
        let typed = whatsApp.actions.contains { $0.name.hasPrefix("type") }
        check(finished && typed, "the WhatsApp send ran in the background meanwhile (\(whatsApp.actions.map(\.name)))")
        check(whatsApp.broughtToFront == 0 && NSWorkspace.shared.frontmostApplication?.processIdentifier == frontBefore,
              "no app came to the front during the explanation")

        // An app the user asks for waits behind the drawing, then comes forward.
        check(!layout.mayBringToFront(), "while drawings are up, apps don't come to the front")

        // At most 2 floating cards: a third sends the oldest into the notch.
        let files = FileCardController()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-layout-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("Photosynthesis.pdf")
        try? Data("%PDF-1.4\n".utf8).write(to: file)
        files.show(file)
        try? await Task.sleep(for: .milliseconds(200))
        let fileWindow = OverlayRegistry.shared.entries.first { $0.kind == .fileCard }?.window
        check(fileWindow.map { window in !marks.contains { $0.intersects(window.frame) } } == true, "the file card doesn't cover the diagram either")
        let third = NSPanel(contentRect: CGRect(x: visible.minX + 20, y: visible.minY + 20, width: 300, height: 160), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        third.orderFrontRegardless()
        OverlayRegistry.shared.register("layout-third", kind: .circleCard, owner: "test", window: third) { third.orderOut(nil) }
        let cardKinds = WindowLayoutManager.floatingCardKinds
        check(OverlayRegistry.shared.entries.filter { cardKinds.contains($0.kind) }.count == 2 && !OverlayRegistry.shared.isShowing(.responseCard),
              "a third card sends the oldest (the answer) into the notch: \(OverlayRegistry.shared.entries.filter { cardKinds.contains($0.kind) }.map(\.kind.rawValue))")
        try? await Task.sleep(for: .milliseconds(400))
        check(card?.isVisible != true, "the answer card has left the screen")

        // Cleared drawings free the front again.
        drawings.clear()
        check(layout.mayBringToFront(), "once the drawings are cleared, apps may come to the front")
        OverlayRegistry.shared.clearNonEssential()
        try? FileManager.default.removeItem(at: folder)
        print(failures == 0 ? "All window layout checks passed (\(passes))" : "FAIL  \(failures) window layout check(s)")
        exit(failures == 0 ? 0 : 1)
    }
}
