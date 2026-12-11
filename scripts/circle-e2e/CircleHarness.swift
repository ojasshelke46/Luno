//
//  CircleHarness.swift
//  Prompt 12E Part E: Circle to Search through the real CompanionManager with
//  a stub brain: a page with a word is "on screen" (a shielded capture), a
//  circle is drawn around the word, the question arrives (or doesn't), and
//  Luno crops, reads the text on device, asks, and answers in a card next
//  to the circle. Search on Google fills the same card from a background tab.
//
//    scripts/test-circle.sh [output dir]
//

import AppKit
import SwiftUI

@MainActor
final class CircleBrain: LLMProvider {
    let displayName = "Circle stub"
    private(set) var requests: [LunoBrainRequest] = []
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let reply: String
        if request.plannerInstructions == WebSearchRequest.summaryInstructions {
            reply = "Photosynthesis is how plants make food from light.\n\n- **Photosynthesis**: light, water and CO2 become sugar (wikipedia.org)"
        } else if request.question.contains("Identify and explain") {
            reply = "[POINT:none] That's the word photosynthesis, from a biology page. [CARD] **Photosynthesis**: how plants turn light into food."
        } else {
            reply = "[POINT:none] It means making food from sunlight. [CARD] **Photosynthesis**: plants use light, water and carbon dioxide to make sugar."
        }
        return AsyncThrowingStream { continuation in
            Task {
                for word in reply.split(separator: " ", omittingEmptySubsequences: false) {
                    continuation.yield(String(word) + " ")
                    try? await Task.sleep(for: .milliseconds(4))
                }
                continuation.finish()
            }
        }
    }
}

/// A background tab with search results (the browser engine is tested elsewhere).
@MainActor
final class ResultsTab: ComputerSurface {
    var engine: TaskEngine { .browser }
    var displayName: String { "Google" }
    var lockKey: String? { nil }
    var isHidden: Bool { true }
    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        ComputerStep(action: action, result: ComputerActionResult(succeeded: true, summary: "opened google.com in a background tab"), screenshots: [])
    }
    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        var summary = ScreenSummary(appName: "Chrome", bundleID: nil, windowTitle: "photosynthesis - Google Search", windowFrame: nil, elements: [])
        summary.recognizedText = ["Photosynthesis - Wikipedia", "Photosynthesis is a process used by plants to convert light energy into chemical energy."]
        return summary
    }
    func captureScreens() async throws -> [CompanionScreenCapture] { [] }
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }
    func thumbnail() async -> NSImage? { nil }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { nil }
    func bringToFront() {}
    func finish() async {}
}

@main
struct CircleHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: URL(fileURLWithPath: "Luno/Fonts"))
        let output = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1]) : FileManager.default.temporaryDirectory
        let screen = NSScreen.screens[0]
        let primaryHeight = screen.frame.height

        // A page on screen with the word to circle, as a shielded capture.
        let wordOrigin = CGPoint(x: 420, y: 360)     // AppKit, bottom-left origin
        let size = screen.frame.size
        let image = NSImage(size: size, flipped: false) { rect in
            NSColor.white.setFill()
            rect.fill()
            let body: [NSAttributedString.Key: Any] = [.font: NSFont(name: "Helvetica", size: 22)!, .foregroundColor: NSColor.darkGray]
            NSString(string: "Chapter 4 · How plants live").draw(at: CGPoint(x: 120, y: 520), withAttributes: body)
            NSString(string: "Plants make their own food by").draw(at: CGPoint(x: 120, y: 420), withAttributes: body)
            NSString(string: "photosynthesis").draw(at: wordOrigin, withAttributes: [.font: NSFont(name: "Helvetica-Bold", size: 34)!, .foregroundColor: NSColor.black])
            return true
        }
        let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
        let protected = try! PrivacyShield.protect(cgImage, display: CGRect(origin: .zero, size: size), secureFields: [])
        let capture = CompanionScreenCapture(protectedImage: protected, label: "screen1", isCursorScreen: true,
                                             displayWidthInPoints: Int(size.width), displayHeightInPoints: Int(size.height), displayFrame: screen.frame,
                                             screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luno-circle-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: root) }
        let brain = CircleBrain()
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [brain], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        var spoken: [String] = []
        manager.spokenLineObserver = { spoken.append($0) }
        manager.circles.followsPointer = false
        manager.computerTasks.makeBrowserSurface = { _ in ResultsTab() }

        /// Circles the word: an ellipse around it, in AppKit coordinates.
        func circleTheWord(question: String?) {
            manager.beginCircleIfEnabled(screens: Task { [capture] })
            for step in 0...40 {
                let angle = Double(step) / 40 * 2 * .pi * 1.08
                manager.circles.record(CGPoint(x: wordOrigin.x + 115 + cos(angle) * 150, y: wordOrigin.y + 20 + sin(angle) * 55))
            }
            manager.finishCircleGesture()
            if let question { manager.runCircleQuery(question: question) }
        }

        // 1. A short twitch while talking is not a circle.
        manager.beginCircleIfEnabled(screens: Task { [capture] })
        manager.circles.record(CGPoint(x: 500, y: 500))
        manager.circles.record(CGPoint(x: 503, y: 502))
        manager.finishCircleGesture()
        // 12L: the short trail still dries on screen (and is kept for Explain Mode), but nothing is circled.
        check(manager.pendingCircle == nil && manager.circles.model.highlight == nil && manager.circles.lastStroke != nil,
              "holding talk without circling is plain push to talk")
        let dried = await waitFor(2) { manager.circles.model.phase == .hidden }
        check(dried, "the short trail dries and its overlay goes")

        // 2. Circle the word and ask.
        let started = ContinuousClock.now
        circleTheWord(question: "what does this mean")
        _ = await waitFor(8) { !manager.circleCard.model.isWorking && !manager.circleCard.model.answer.isEmpty }
        let elapsed = started.duration(to: .now)
        let request = brain.requests.last
        check(request?.screenCaptures.count == 2 && request?.screenCaptures[0].label.contains("circled area") == true
              && request?.screenCaptures[1].label.contains("whole screen, small") == true, "the brain got the crop and a small whole screen")
        let crop = request?.screenCaptures.first
        check(crop.map { $0.screenshotWidthInPixels < protected.width / 2 && $0.screenshotWidthInPixels > 200 } == true,
              "the crop is just the circled area (\(crop?.screenshotWidthInPixels ?? 0)×\(crop?.screenshotHeightInPixels ?? 0) px)")
        check(request?.question.contains("The user circled part of their screen") == true && request?.question.lowercased().contains("photosynthesis") == true
              && request?.question.contains("The user asks: what does this mean") == true, "the prompt says it was circled, with the text read on device and the question")
        check(manager.circleCard.isVisible && manager.circleCard.model.answer.contains("making food from sunlight"),
              "the answer is in the card next to the circle, in \(elapsed)")
        if let card = NSApp.windows.first(where: { $0 is CircleCardPanel && $0.isVisible }) {
            let wordRect = CGRect(x: wordOrigin.x - 40, y: wordOrigin.y - 40, width: 310, height: 120)
            check(!card.frame.intersects(wordRect), "the card sits beside the circled word, not on it")
            snapshot(card, to: output.appendingPathComponent("circle-card.png"))
        }
        check(manager.circles.model.phase == .fading && manager.circles.model.highlight != nil, "the ink starts fading; the area is highlighted")
        try? await Task.sleep(for: .milliseconds(1700))
        check(manager.circles.model.phase == .highlighting && manager.circles.model.highlight != nil, "after 1.5 s only the soft highlight is left while the card is open")
        renderInk(manager, to: output.appendingPathComponent("circle-ink.png"), primaryHeight: primaryHeight)
        let exchanges = manager.chatStore.flatMap { store in store.currentChatID.map(store.exchanges(in:)) } ?? []
        check(exchanges.last?.question == "what does this mean" && exchanges.last?.answer.contains("sunlight") == true, "the circle turn is saved to the chat (and memory)")

        // 3. Search on Google: a background tab, results summarised in the same card.
        manager.circleCard.onSearch()
        _ = await waitFor(8) { manager.circleCard.model.answer.contains("## ") }
        check(manager.circleCard.model.answer.hasPrefix("## ") && manager.circleCard.model.answer.lowercased().contains("photosynthesis")
              && manager.circleCard.model.answer.contains("plants make food"),
              "Search on Google filled the card from a background tab")
        if !manager.circleCard.model.answer.contains("## ") {
            print("INFO  card: \(manager.circleCard.model.answer.prefix(200)) · status \(manager.circleCard.model.status) · spoken \(spoken.suffix(3)) · tasks \(manager.computerTasks.tasks.map(\.state))")
        }

        // 4. Copy text and close.
        let before = NSPasteboard.general.string(forType: .string)
        manager.circleCard.copyText()
        check(NSPasteboard.general.string(forType: .string)?.lowercased().contains("photosynthesis") == true, "Copy text copies what was circled (only when pressed)")
        if let before { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(before, forType: .string) }
        manager.circleCard.close()
        check(manager.circles.model.phase == .hidden && manager.circles.model.highlight == nil, "closing the card clears the highlight")

        // 5. A silent circle: the default question.
        let count = brain.requests.count
        circleTheWord(question: nil)
        _ = await waitFor(6) { brain.requests.count > count && !manager.circleCard.model.isWorking }
        check(brain.requests.last?.question.contains("The user asks: Identify and explain what I circled.") == true
              && manager.circleCard.model.answer.contains("the word photosynthesis"), "with no question, Luno explains what was circled")
        manager.circleCard.close()
        print(failures == 0 ? "All circle checks passed" : "\(failures) circle check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }

    static func snapshot(_ window: NSWindow, to url: URL) {
        guard let view = window.contentView, let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: url)
    }

    static func renderInk(_ manager: CompanionManager, to url: URL, primaryHeight: CGFloat) {
        let model = CircleInkModel()
        model.path = manager.circles.model.path
        model.phase = .fading
        model.highlight = manager.circles.model.highlight
        let frame = CGRect(x: 300, y: primaryHeight - 640, width: 560, height: 360)
        let renderer = ImageRenderer(content: CircleInkView(model: model, screenFrame: frame).background(Color.white).lunoThemed())
        renderer.scale = 2
        if let image = renderer.cgImage { try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url) }
    }
}
