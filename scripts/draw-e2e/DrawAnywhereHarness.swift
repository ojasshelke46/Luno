//
//  DrawAnywhereHarness.swift
//  Prompt 12F: drawing on any pixel, through the real CompanionManager, the
//  real overlay windows, on-device OCR and silent speech (Sarvam unavailable: no other voice).
//
//  Pictures with nothing clickable in them are "on screen" as shielded
//  captures (DrawFixtures). A brain answers with [DRAW] records; Luno places
//  them, grounds them (OCR snap or the zoomed precision pass) and, while it
//  speaks, reveals each step with its sentence.
//
//    scripts/test-draw-anywhere.sh            stub brain (see below)
//    scripts/test-draw-anywhere.sh --live     the signed-in ChatGPT plan
//
//  The stub brain's first-pass coordinates are the true positions moved by a
//  fixed, realistic error (12–20 points), and its precision-pass answers are
//  the true positions inside the crop it was shown. So with the stub, the
//  "after" numbers test Luno's own chain (OCR, crops at Retina scale, every
//  coordinate map), not a model's eyesight. --live measures a real model.
//

import AppKit

@MainActor
final class ScriptBrain: LLMProvider {
    let displayName = "Drawing stub"
    var replies: [String] = []
    var truths: [Truth] = []
    private(set) var requests: [LunoBrainRequest] = []
    private(set) var precisionRequests = 0

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let reply: String
        if request.plannerInstructions == DrawingGrounder.precisionInstructions {
            precisionRequests += 1
            reply = precisionAnswer(request)
        } else {
            reply = replies.isEmpty ? "[POINT:none] Okay." : replies.removeFirst()
        }
        let pieces = Array(reply).chunked(5)
        return AsyncThrowingStream { continuation in
            Task {
                for piece in pieces {
                    continuation.yield(String(piece))
                    try? await Task.sleep(for: .milliseconds(3))
                }
                continuation.finish()
            }
        }
    }

    /// The crop's label says where it was taken; answer with the true place inside it.
    private func precisionAnswer(_ request: LunoBrainRequest) -> String {
        guard let capture = request.screenCaptures.first,
              let match = capture.label.firstMatch(of: /at (\d+),(\d+) points, (\d+)×(\d+) points/),
              let target = request.userTranscript.split(separator: "\n").first?.replacingOccurrences(of: "Find: ", with: "") else { return "{\"x\": null, \"y\": null}" }
        let crop = CGRect(x: Double(match.1)!, y: Double(match.2)!, width: Double(match.3)!, height: Double(match.4)!)
        let candidates = truths.filter { $0.name == target && crop.contains($0.center) }
        guard let truth = candidates.min(by: { DrawingGeometry.distance($0.center, CGPoint(x: crop.midX, y: crop.midY)) < DrawingGeometry.distance($1.center, CGPoint(x: crop.midX, y: crop.midY)) })
        else { return "{\"x\": null, \"y\": null}" }
        let scaleX = CGFloat(capture.screenshotWidthInPixels) / crop.width, scaleY = CGFloat(capture.screenshotHeightInPixels) / crop.height
        return "{\"x\": \(Int(((truth.center.x - crop.minX) * scaleX).rounded())), \"y\": \(Int(((truth.center.y - crop.minY) * scaleY).rounded()))}"
    }
}

extension Array {
    func chunked(_ size: Int) -> [[Element]] { stride(from: 0, to: count, by: size).map { Array(self[$0..<Swift.min($0 + size, count)]) } }
}

/// Precision passes still waiting for the brain (a live one takes seconds).
@MainActor var precisionInFlight = 0

struct Measured {
    let scenario: String
    let target: String
    let kind: String
    let method: String
    let before: CGFloat
    let after: CGFloat
}

@main
struct DrawAnywhereHarness {
    static var failures = 0
    static var results: [Measured] = []
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }
    static func info(_ line: String) { print("INFO  \(line)") }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            if ContinuousClock.now > deadline { return false }
            try? await Task.sleep(for: .milliseconds(15))
        }
        return true
    }

    static func capture(_ fixture: Fixture, on screen: NSScreen, number: Int = 1) -> CompanionScreenCapture {
        let protected = try! PrivacyShield.protect(fixture.image, display: CGRect(origin: .zero, size: fixture.size), secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen\(number) · \(protected.width)×\(protected.height) pixels", isCursorScreen: number == 1,
                                      displayWidthInPoints: Int(fixture.size.width), displayHeightInPoints: Int(fixture.size.height), displayFrame: screen.frame,
                                      screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }

    /// Display points → "x,y" in the capture's pixels, moved by `error` points (the first pass's mistake).
    static func px(_ point: CGPoint, _ capture: CompanionScreenCapture, error: CGVector = .zero) -> String {
        let pixel = DrawingGeometry.pixel(ofDisplayPoint: CGPoint(x: point.x + error.dx, y: point.y + error.dy),
                                          pixelSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels),
                                          displaySize: capture.displayFrame.size)
        return "\(Int(pixel.x.rounded())),\(Int(pixel.y.rounded()))"
    }

    static func box(_ rect: CGRect, _ capture: CompanionScreenCapture, pad: CGFloat, error: CGVector = .zero) -> String {
        let padded = rect.insetBy(dx: -pad, dy: -pad)
        return px(padded.origin, capture, error: error) + ":" + px(CGPoint(x: padded.maxX, y: padded.maxY), capture, error: error)
    }

    /// How far a mark is from where it belongs, in points.
    static func error(of mark: ScreenMark, _ truth: Truth) -> CGFloat {
        switch mark.kind {
        case .arrow, .curve, .double:
            // The tip should touch the thing: anywhere on it or just outside its edge.
            let zone = truth.rect.insetBy(dx: -8, dy: -8)
            let dx = max(zone.minX - mark.end.x, 0, mark.end.x - zone.maxX), dy = max(zone.minY - mark.end.y, 0, mark.end.y - zone.maxY)
            return hypot(dx, dy)
        case .underline:
            // Just under the line, and not running off either end of it (part of a line is fine).
            let overflow = max(0, truth.rect.minX - 6 - min(mark.start.x, mark.end.x)) + max(0, max(mark.start.x, mark.end.x) - truth.rect.maxX - 6)
            return abs(mark.start.y - (truth.rect.maxY + 3)) + overflow
        case .label:
            return DrawingGeometry.distance(mark.pointer ?? mark.start, truth.center)
        default:
            return DrawingGeometry.distance(mark.center, truth.center)
        }
    }

    /// Asks one question, waits for the turn and its grounding, and measures every grounded mark.
    @discardableResult
    static func ask(_ manager: CompanionManager, _ brain: ScriptBrain?, fixture: Fixture, capture: CompanionScreenCapture, transcript: String,
                    reply: String?, speaks: Bool = false, scenario: String, onTick: (() -> Void)? = nil) async -> (outcome: VoiceTurnOutcome?, marks: [ScreenMark]) {
        if let brain, let reply { brain.replies = [reply]; brain.truths = fixture.truths }
        manager.currentTurnTimer = LunoTurnTimer()
        var outcome: VoiceTurnOutcome??
        manager.sendTranscriptToBrainWithScreenshot(transcript: transcript, screens: Task { [capture] }, speaks: speaks) { outcome = .some($0) }
        _ = await waitFor(brain == nil ? 90 : 40) {
            onTick?()
            return outcome != nil && !manager.speechOutput.isSpeaking
        }
        // Grounding settles: no precision pass in flight and positions stop changing.
        var last = manager.screenDrawings.marks.map { "\($0.start)\($0.end)" }
        for _ in 0..<(brain == nil ? 60 : 12) {
            try? await Task.sleep(for: .milliseconds(500))
            let now = manager.screenDrawings.marks.map { "\($0.start)\($0.end)" }
            if now == last && precisionInFlight == 0 { break }
            last = now
        }
        let marks = manager.screenDrawings.marks
        let drawn = (outcome ?? nil)?.drawings ?? []
        let boxes = await DrawingGrounder.textBoxes(in: capture)
        for (instruction, mark) in zip(drawn, marks) where instruction.target != nil {
            guard let raw = ScreenMark(instruction, capture: capture) else { continue }
            // The truth whose name shares the most words with the target ("2023 bar" → "tallest bar"), nearest first.
            let wanted = DrawingGrounder.meaningfulTokens(instruction.target!)
            let overlap = { (truth: Truth) in wanted.intersection(DrawingGrounder.meaningfulTokens(truth.name)).count }
            let best = fixture.truths.map(overlap).max() ?? 0
            // Same rule as grounding: at least half of the target's words name the truth.
            let candidates = best == 0 || best < (wanted.count + 1) / 2 ? [] : fixture.truths.filter { overlap($0) == best }
            guard let truth = candidates.min(by: { DrawingGeometry.distance($0.center, raw.center) < DrawingGeometry.distance($1.center, raw.center) }) else {
                info("\(scenario): no truth for target \"\(instruction.target!)\"")
                continue
            }
            let method = DrawingGrounder.match(target: instruction.target!, near: raw.center, in: boxes) != nil ? "OCR snap" : "precision pass"
            results.append(Measured(scenario: scenario, target: instruction.target!, kind: instruction.kind.rawValue, method: method,
                                    before: error(of: raw, truth), after: error(of: mark, truth)))
        }
        return (outcome ?? nil, marks)
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: URL(fileURLWithPath: "Luno/Fonts"))
        let live = CommandLine.arguments.contains("--live")
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first { !$0.hasPrefix("--") } ?? NSTemporaryDirectory())
        let anchorWindowPath = ProcessInfo.processInfo.environment["LUNO_ANCHOR_WINDOW"]
        let screen = NSScreen.screens[0]
        let size = screen.frame.size
        let pixelScale = screen.backingScaleFactor
        info("screen1 \(Int(size.width))×\(Int(size.height)) pt at \(Int(pixelScale))×, \(NSScreen.screens.count) display(s), brain: \(live ? "ChatGPT (live)" : "stub")")

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luno-draw-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: root) }
        let brain: ScriptBrain? = live ? nil : ScriptBrain()
        let codex = CodexProvider()
        let manager = CompanionManager(codexProvider: codex, sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: brain.map { [$0] } ?? [codex], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        // No backend here, so Sarvam is unavailable and Luno stays silent at reading pace (it has no other voice).
        if live {
            // Show what the model answers in each zoomed precision pass.
            let ask = manager.drawingGrounder.complete
            manager.drawingGrounder.complete = { request in
                precisionInFlight += 1
                defer { precisionInFlight -= 1 }
                let reply = try await ask(request)
                info("precision pass: \(request.userTranscript.split(separator: "\n").first ?? "") · \(request.screenCaptures.first?.label ?? "") → \(reply.text.prefix(60))")
                return reply
            }
        }
        // As CompanionManager.start() wires it (the harness doesn't start the whole app).
        var redrawAsked = false
        manager.screenDrawings.onRedraw = { redrawAsked = true }

        // Fixtures, and the precision pass's full-resolution crops come from them.
        let ncert = DrawFixtures.nitrobenzene(size)
        let fixtures = [ncert, DrawFixtures.chart(size), DrawFixtures.pdf(size), DrawFixtures.pausedVideo(size), DrawFixtures.emptyDesktop(size)]
        var shown = ncert
        manager.drawingGrounder.regionImage = { _, rect in
            let scale = DrawFixtures.scale
            return shown.image.cropping(to: CGRect(x: rect.minX * scale, y: rect.minY * scale, width: rect.width * scale, height: rect.height * scale))!
        }
        for fixture in fixtures {
            let data = NSBitmapImageRep(cgImage: fixture.image).representation(using: .png, properties: [:])
            try? data?.write(to: output.appendingPathComponent("12f-fixture-\(fixture.name.replacingOccurrences(of: " ", with: "-")).png"))
        }

        // MARK: 1. The NCERT page, taught in four steps while speaking
        do {
            shown = ncert
            let capture = capture(ncert, on: screen)
            let n = ncert.truth("N+"), bond = ncert.truth("ring double bond"), name = ncert.truth("Nitrobenzene")
            let pluses = ncert.truths.filter { $0.name == "+" }
            let reply = """
            [POINT:none]
            [DRAW:badge:screen1:\(px(CGPoint(x: n.rect.minX - 46, y: n.rect.minY - 10), capture)):1][DRAW:circle:screen1:\(box(n.rect, capture, pad: 12, error: CGVector(dx: 14, dy: -11)))|for=N+|color=pink] Nitrogen in the nitro group is positive, so it pulls electrons toward itself.
            [DRAW:badge:screen1:\(px(CGPoint(x: bond.rect.maxX + 30, y: bond.rect.minY), capture)):2][DRAW:curve:screen1:\(px(bond.center, capture)):\(px(n.center, capture, error: CGVector(dx: -34, dy: 28)))|for=N+|bend=0.45|color=cyan] The pi electrons of the ring shift toward the nitro group.
            \(pluses.enumerated().map { "[DRAW:highlight:screen1:\(box($0.element.rect, capture, pad: 9, error: CGVector(dx: [13, -15, 11][$0.offset], dy: [12, 9, -14][$0.offset])))|for=+|color=yellow]" }.joined()) So a positive charge lands on the ortho and para positions.
            [DRAW:underline:screen1:\(px(CGPoint(x: name.rect.minX, y: name.rect.maxY + 3), capture, error: CGVector(dx: 10, dy: 12))):\(px(CGPoint(x: name.rect.maxX, y: name.rect.maxY + 3), capture, error: CGVector(dx: 10, dy: 12)))|for=Nitrobenzene|color=green][DRAW:label:screen1:\(px(CGPoint(x: name.rect.maxX + 40, y: name.rect.minY + 30), capture)):meta directing!|to=\(px(name.rect.origin, capture))|color=green] That is why nitrobenzene is meta directing.
            """
            // Watch the reveal: marks of a step appear only once its sentence plays, earlier steps dim.
            var timeline: [(ContinuousClock.Instant, Int?)] = []
            var violations: [String] = []
            let started = ContinuousClock.now
            let tick = {
                let step = manager.screenDrawings.currentStep
                if timeline.last?.1 != step { timeline.append((.now, step)) }
                guard manager.screenDrawings.isTeaching, let step else { return }
                for mark in manager.screenDrawings.marks {
                    if mark.isRevealed != (mark.step <= step) { violations.append("step \(mark.step) \(mark.isRevealed ? "shown" : "hidden") during \(step)") }
                    if mark.isRevealed && mark.isDimmed != (mark.step < step) { violations.append("step \(mark.step) dim=\(mark.isDimmed) during \(step)") }
                }
            }
            let speaks = brain != nil
            let (outcome, marks) = await ask(manager, brain, fixture: ncert, capture: capture,
                                             transcript: "explain the resonance in nitrobenzene with drawings, step by step", reply: reply, speaks: speaks,
                                             scenario: "NCERT", onTick: speaks ? tick : nil)
            check(marks.count >= (live ? 3 : 9), "NCERT: drew \(marks.count) marks on a flat image (circle, curved arrow, highlights, underline, label, badges)")
            if live {
                info("NCERT live reply: \(outcome?.spokenText ?? "none")")
                info("NCERT live drawings: " + (outcome?.drawings.map { "\($0.kind.rawValue)\($0.target.map { " for \($0)" } ?? "")" }.joined(separator: ", ") ?? ""))
            } else {
                check(Set(marks.map(\.kind)) == [.badge, .circle, .curve, .highlight, .underline, .label], "NCERT: every planned shape was placed")
                let steps = timeline.compactMap { $0.1 }.filter { $0 >= 0 }
                check(steps == [0, 1, 2, 3], "teaching: steps revealed in order with their sentences: \(steps)")
                let times = timeline.filter { ($0.1 ?? -1) >= 0 }.map { started.duration(to: $0.0) }
                info("teaching: steps appeared at " + times.map { String(format: "%.2f s", Double($0.components.attoseconds) / 1e18 + Double($0.components.seconds)) }.joined(separator: ", "))
                check(zip(times, times.dropFirst()).allSatisfy { $1 - $0 > .milliseconds(400) }, "teaching: each step waited for its sentence to start (> 0.4 s apart)")
                check(violations.isEmpty, "teaching: no mark showed early, and earlier steps were dimmed to 40% (\(violations.prefix(3)))")
                check(marks.allSatisfy(\.isRevealed) && !manager.screenDrawings.isTeaching, "teaching: everything shows when the explanation ends")
                check(manager.teachingSession?.sentences.count == 4, "teaching: the explanation is kept for voice commands")
            }
        }

        // MARK: 2–5. A chart, a PDF, a paused video, an empty desktop
        let chart = fixtures[1], pdf = fixtures[2], video = fixtures[3], desktop = fixtures[4]
        do {
            shown = chart
            let capture = capture(chart, on: screen)
            let bar = chart.truth("tallest bar")
            let (_, marks) = await ask(manager, brain, fixture: chart, capture: capture, transcript: "circle the highest bar on this chart",
                                       reply: "[POINT:none][DRAW:circle:screen1:\(box(bar.rect, capture, pad: 18, error: CGVector(dx: 18, dy: 20)))|for=tallest bar|color=red] The tallest bar is 2023, at 71 thousand users.",
                                       scenario: "chart")
            let circle = marks.first { $0.kind == .circle }
            check(circle.map { CGRect(x: min($0.start.x, $0.end.x), y: min($0.start.y, $0.end.y), width: abs($0.end.x - $0.start.x), height: abs($0.end.y - $0.start.y)).contains(bar.center) } == true,
                  "chart: the circle surrounds the highest bar")
        }
        do {
            shown = pdf
            let capture = capture(pdf, on: screen)
            let sentence = pdf.truth(DrawFixtures.pdfTarget)
            let (_, marks) = await ask(manager, brain, fixture: pdf, capture: capture, transcript: "underline the sentence about chlorophyll in this PDF",
                                       reply: "[POINT:none][DRAW:underline:screen1:\(px(CGPoint(x: sentence.rect.minX, y: sentence.rect.maxY + 3), capture, error: CGVector(dx: -8, dy: 10))):\(px(CGPoint(x: sentence.rect.maxX, y: sentence.rect.maxY + 3), capture, error: CGVector(dx: -8, dy: 10)))|for=\(DrawFixtures.pdfTarget)|color=pink] This line says chlorophyll absorbs mostly red and blue light.",
                                       scenario: "PDF")
            let line = marks.first { $0.kind == .underline }
            check(line.map { $0.start.x <= sentence.rect.minX + 10 && $0.end.x >= sentence.rect.maxX - 10 } == true, "PDF: the underline spans the named sentence")
        }
        do {
            shown = video
            let capture = capture(video, on: screen)
            let ball = video.truth("yellow ball")
            _ = await ask(manager, brain, fixture: video, capture: capture, transcript: "point at the ball in this paused video with an arrow",
                          reply: "[POINT:none][DRAW:arrow:screen1:\(px(CGPoint(x: ball.rect.minX - 190, y: ball.rect.minY - 110), capture)):\(px(ball.center, capture, error: CGVector(dx: 44, dy: -30)))|for=yellow ball|color=yellow|thick] That yellow ball is the projectile at the top of its path.",
                          scenario: "video")
        }
        do {
            shown = desktop
            let capture = capture(desktop, on: screen)
            let center = CGPoint(x: size.width / 2, y: size.height / 2), radius = size.height * 0.3
            let face = (0...36).map { step -> String in
                let angle = CGFloat(step) / 36 * 2 * .pi
                return px(CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius), capture)
            }.joined(separator: ";")
            let smile = (0...12).map { step -> String in
                let angle = (20 + CGFloat(step) / 12 * 140) * .pi / 180
                return px(CGPoint(x: center.x + cos(angle) * radius * 0.6, y: center.y + sin(angle) * radius * 0.55), capture)
            }.joined(separator: ";")
            let eye = { (dx: CGFloat) in box(CGRect(x: center.x + dx - 18, y: center.y - radius * 0.35 - 22, width: 36, height: 44), capture, pad: 0) }
            let (_, marks) = await ask(manager, brain, fixture: desktop, capture: capture, transcript: "draw a big smiley on my empty desktop",
                                       reply: "[POINT:none][DRAW:path:screen1:\(face)|color=yellow|thick][DRAW:circle:screen1:\(eye(-radius * 0.35))][DRAW:circle:screen1:\(eye(radius * 0.35))][DRAW:path:screen1:\(smile)|color=pink|thick] Here's a big smiley for you!",
                                       scenario: "desktop")
            let paths = marks.filter { $0.kind == .path }
            // The face is the widest freehand stroke (eyes and the smile are smaller).
            let faceBounds = paths.map { mark in mark.points.reduce(CGRect.null) { $0.union(CGRect(origin: $1, size: .zero)) } }.max { $0.width < $1.width }
            check(marks.count >= 4 && paths.count >= (live ? 1 : 2), "desktop: drew a smiley on empty space (\(marks.count) marks, \(paths.count) freehand)")
            check(faceBounds.map { $0.width >= size.height * (live ? 0.2 : 0.3) && CGRect(origin: .zero, size: size).contains($0) } == true,
                  "desktop: the face is big and on screen (\(Int(faceBounds?.width ?? 0)) pt wide)")
        }

        // MARK: Precision numbers
        let grounded = results
        if !grounded.isEmpty {
            let beforeAverage = grounded.map(\.before).reduce(0, +) / CGFloat(grounded.count)
            let afterAverage = grounded.map(\.after).reduce(0, +) / CGFloat(grounded.count)
            for result in grounded {
                info(String(format: "error %@ %@ \"%@\" (%@): %.1f pt → %.1f pt", result.scenario, result.kind, result.target, result.method, result.before, result.after))
            }
            info(String(format: "average error before grounding %.1f pt (%.0f px), after %.1f pt (%.0f px), %d marks", beforeAverage, beforeAverage * pixelScale,
                        afterAverage, afterAverage * pixelScale, grounded.count))
            let worst = grounded.map(\.after).max() ?? 0
            if live {
                info(String(format: "live: worst mark after grounding %.1f pt (%.0f px)", worst, worst * pixelScale))
            } else {
                check(worst * pixelScale <= 10, String(format: "every grounded mark lands within 10 px of its target (worst %.1f px)", worst * pixelScale))
                check((brain?.precisionRequests ?? 0) > 0 && grounded.contains { $0.method == "OCR snap" }, "both OCR snapping and the precision pass were used (\(brain?.precisionRequests ?? 0) precision requests)")
            }
            let lines = grounded.map { String(format: "%@\t%@\t%@\t%@\t%.2f\t%.2f", $0.scenario, $0.kind, $0.target, $0.method, $0.before, $0.after) }
            try? (["scenario\tkind\ttarget\tmethod\tbefore_pt\tafter_pt"] + lines).joined(separator: "\n")
                .write(to: output.appendingPathComponent("12f-pixel-error\(live ? "-live" : "").tsv"), atomically: true, encoding: .utf8)
        }

        guard let brain else {
            print(failures == 0 ? "All live draw-anywhere checks passed" : "\(failures) live draw-anywhere check(s) failed")
            exit(failures == 0 ? 0 : 1)
        }

        // MARK: 6. "Only buttons" is held back and retried with drawing forced
        do {
            shown = ncert
            let capture = capture(ncert, on: screen)
            let n = ncert.truth("N+")
            brain.truths = ncert.truths
            brain.replies = ["[POINT:none] The board is a flat image in WhatsApp, so there aren't any controls inside it for me to mark with arrows.",
                             "[POINT:none][DRAW:circle:screen1:\(box(n.rect, capture, pad: 12))|for=N+|color=pink] This N plus is the positive nitrogen of the nitro group."]
            let before = brain.requests.count
            manager.currentTurnTimer = LunoTurnTimer()
            var finished = false
            manager.sendTranscriptToBrainWithScreenshot(transcript: "can you explain this photo with drawing feature?", screens: Task { [capture] }, speaks: false) { _ in finished = true }
            _ = await waitFor(10) { finished }
            let asked = brain.requests.dropFirst(before).filter { $0.plannerInstructions == nil }
            check(asked.count == 2 && asked.last?.userTranscript.contains("Answer this by drawing") == true, "refusal: \"no controls to mark\" was held back and asked again with drawing forced")
            check(manager.screenDrawings.marks.contains { $0.kind == .circle }, "refusal: the retry drew on the image")
            let chat = manager.chatStore?.exchanges(in: manager.chatStore?.currentChatID ?? "") ?? []
            check(!manager.streamingAnswer.contains("controls") && !chat.contains { $0.answer.contains("flat image") }, "refusal: the refusal was never shown, spoken or saved")
        }

        // MARK: 7. Voice commands after a drawn explanation
        do {
            shown = ncert
            let capture = capture(ncert, on: screen)
            let n = ncert.truth("N+"), name = ncert.truth("Nitrobenzene")
            brain.replies = ["[POINT:none][DRAW:circle:screen1:\(box(n.rect, capture, pad: 12))|for=N+] Nitrogen is positive. [DRAW:underline:screen1:\(px(CGPoint(x: name.rect.minX, y: name.rect.maxY + 3), capture)):\(px(CGPoint(x: name.rect.maxX, y: name.rect.maxY + 3), capture))|for=Nitrobenzene] So nitrobenzene is meta directing."]
            manager.currentTurnTimer = LunoTurnTimer()
            var done = false
            manager.sendTranscriptToBrainWithScreenshot(transcript: "explain this with drawings", screens: Task { [capture] }, speaks: true) { _ in done = true }
            _ = await waitFor(20) { done && !manager.speechOutput.isSpeaking }
            let screens = Task<[CompanionScreenCapture], Error> { [capture] }

            func replay(_ command: String) async -> (steps: [Int], seconds: Double) {
                var steps: [Int] = []
                let started = ContinuousClock.now
                let handled = manager.routeTeachingCommand(command, screens: screens)
                guard handled else { return ([], 0) }
                _ = await waitFor(20) {
                    if let step = manager.screenDrawings.currentStep, steps.last != step, step >= 0 { steps.append(step) }
                    return !manager.speechOutput.isSpeaking && !manager.screenDrawings.isTeaching
                }
                let elapsed = started.duration(to: .now).components
                return (steps, Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18)
            }
            let again = await replay("again")
            check(again.steps == [0, 1] && manager.screenDrawings.marks.count == 2, "\"again\" replays both steps with their sentences (\(again.steps))")
            let slower = await replay("a bit slower")
            check(slower.steps == [0, 1] && slower.seconds > again.seconds * 1.12,
                  String(format: "\"slower\" replays at a slower pace (%.2f s vs %.2f s)", slower.seconds, again.seconds))
            brain.replies = ["[POINT:none][DRAW:path:screen1:\(px(CGPoint(x: name.rect.maxX + 20, y: name.rect.midY), capture));\(px(CGPoint(x: name.rect.maxX + 32, y: name.rect.midY + 14), capture));\(px(CGPoint(x: name.rect.maxX + 58, y: name.rect.midY - 18), capture))|color=green] And that's the whole idea."]
            let marksBefore = manager.screenDrawings.marks.count
            _ = manager.routeTeachingCommand("next", screens: screens)
            _ = await waitFor(20) { manager.screenDrawings.marks.count > marksBefore && !manager.speechOutput.isSpeaking && !manager.screenDrawings.isTeaching }
            let continuation = brain.requests.last { $0.plannerInstructions == nil }
            check(continuation?.userTranscript.contains("Continue with the next step only") == true && manager.screenDrawings.marks.count == marksBefore + 1,
                  "\"next\" after the end asks for one more step and draws it on top (\(manager.screenDrawings.marks.count) marks)")
            check(manager.screenDrawings.marks.first { $0.kind == .path }.map { $0.step >= 2 } == true, "\"next\": the new step is numbered after the earlier ones")
            brain.replies = ["[POINT:none][DRAW:circle:screen1:\(box(n.rect, capture, pad: 8))|for=N+] This part is the nitro group's positive nitrogen."]
            _ = manager.routeTeachingCommand("explain this part", screens: screens)
            _ = await waitFor(20) { brain.requests.last?.userTranscript.contains("explain this part") == true && !manager.speechOutput.isSpeaking }
            let zoom = brain.requests.last { $0.userTranscript.contains("points the mouse at") }
            if zoom == nil { info("requests: " + brain.requests.suffix(3).map { String($0.userTranscript.prefix(70)) }.joined(separator: " | ")) }
            check(zoom?.userTranscript.contains("points the mouse at screen1 pixel") == true, "\"explain this part\" asks about the part under the mouse")
            _ = await waitFor(10) { !manager.screenDrawings.marks.isEmpty }
            check(manager.routeTeachingCommand("clear the screen", screens: screens) && manager.screenDrawings.marks.isEmpty, "\"clear\" removes the drawings")
            check(TeachingCommand.parse("what is the next planet") == nil, "ordinary questions aren't taken as commands")
        }

        // MARK: 8. Drawings follow their window; a content change fades them and offers "Redraw?"
        if let anchorWindowPath {
            let frame = CGRect(x: screen.frame.minX + 260, y: screen.frame.minY + 240, width: 640, height: 420)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: anchorWindowPath)
            process.arguments = [frame.minX, frame.minY, frame.width, frame.height].map { String(Int($0)) }
            let pipe = Pipe()
            process.standardOutput = pipe
            try? process.run()
            defer { process.terminate() }
            // Titles are empty without Screen Recording, so match the window to the fixture's process.
            let fixtureOnTop = await waitFor(8) {
                guard let top = DrawingAnchors.window(at: CGPoint(x: frame.midX, y: screen.frame.maxY - frame.midY)) else { return false }
                let list = (CGWindowListCopyWindowInfo([.optionIncludingWindow], top.id) as? [[String: Any]]) ?? []
                return (list.first?[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == process.processIdentifier
            }
            check(fixtureOnTop, "anchor: the fixture window is the top window under the test point")
            try? await Task.sleep(for: .milliseconds(600))
            let capture = capture(desktop, on: screen)
            let local = CGPoint(x: frame.midX - screen.frame.minX, y: screen.frame.maxY - frame.midY)
            manager.screenDrawings.beginQuestion()
            let id = manager.screenDrawings.draw(DrawingInstruction(Substring("circle:screen1:\(box(CGRect(x: local.x - 80, y: local.y - 30, width: 160, height: 60), capture, pad: 0))"))!, captures: [capture])
            let start = id.flatMap { manager.screenDrawings.mark($0)?.center }
            let anchor = manager.screenDrawings.anchors.anchors.values.first
            check(id != nil && anchor.map { DrawingAnchors.window(at: CGPoint(x: frame.midX, y: screen.frame.maxY - frame.midY))?.id == $0.windowID } == true,
                  "anchor: the mark belongs to the other app's window under it")
            // Window titles need Screen Recording; a terminal without it reads them as empty.
            let titlesReadable = anchor?.title.isEmpty == false
            kill(process.processIdentifier, SIGUSR1)
            let moved = await waitFor(4) { id.flatMap { manager.screenDrawings.mark($0)?.center } != start }
            try? await Task.sleep(for: .milliseconds(500))
            let end = id.flatMap { manager.screenDrawings.mark($0)?.center }
            check(moved && start != nil && end.map { abs($0.x - start!.x - 120) < 2 && abs($0.y - start!.y - 80) < 2 } == true,
                  "anchor: the window moved 120,80 and the mark moved with it (\(start.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-") → \(end.map { "\(Int($0.x)),\(Int($0.y))" } ?? "-"))")
            if titlesReadable {
                kill(process.processIdentifier, SIGUSR2)
            } else {
                info("anchor: window titles aren't readable without Screen Recording, so the content change is the window closing")
                kill(process.processIdentifier, SIGINT)
            }
            let faded = await waitFor(4) { manager.screenDrawings.marks.isEmpty }
            check(faded && manager.screenDrawings.redrawOffer.isVisible,
                  "anchor: \(titlesReadable ? "a new page" : "the window closing") under the mark faded it and offered \"Redraw?\"")
            manager.screenDrawings.redrawOffer.hide()
            _ = redrawAsked
        } else {
            info("anchor window fixture not built: skipped")
        }

        // MARK: 9. A second display
        if NSScreen.screens.count > 1 {
            let second = NSScreen.screens[1]
            shown = DrawFixtures.chart(second.frame.size)
            let capture = capture(shown, on: second, number: 1)
            let bar = shown.truth("tallest bar")
            results.removeAll()
            _ = await ask(manager, brain, fixture: shown, capture: capture, transcript: "circle the highest bar",
                          reply: "[POINT:none][DRAW:circle:screen1:\(box(bar.rect, capture, pad: 18, error: CGVector(dx: 18, dy: 20)))|for=tallest bar] That one.", scenario: "second display")
            check(results.first.map { $0.after * second.backingScaleFactor <= 10 } == true, "second display: the grounded circle lands within 10 px")
        } else {
            info("one display connected: the multi-display maps are covered by DrawAnywhereTests (negative and offset origins)")
        }

        manager.screenDrawings.clear()
        print(failures == 0 ? "All draw-anywhere checks passed" : "\(failures) draw-anywhere check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
