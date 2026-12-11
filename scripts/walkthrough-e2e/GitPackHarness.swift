// Runs the shipped "Set up Git" lesson pack from start to finish through the
// real CompanionManager, WalkthroughSession, voice pipeline (silent without Sarvam),
// pointing and TutorialExporter, then saves the guide as PDF and HTML.
//
// The "Mac" is a rendered Terminal whose contents follow a simulated user:
// after each step is spoken, the user does the step (and once makes a typo,
// which must be rephrased), and says "go back" once. With --mock the brain
// is scripted; without it the installed Codex app-server (the user's
// ChatGPT plan) judges every rendered screen itself.
import AppKit

@main
struct GitPackHarness {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    @MainActor static var world = TerminalWorld()

    static func run() async throws {
        let arguments = CommandLine.arguments
        let mock = arguments.contains("--mock")
        if arguments.contains("--brain-down") { return try await runWithBrainDown() }
        let outputDirectory = URL(fileURLWithPath: arguments.firstIndex(of: "--output").map { arguments[$0 + 1] } ?? NSTemporaryDirectory())
        let pack = try LessonPack.decode(Data(LessonPackSamples.gitSetup.json.utf8), id: LessonPackSamples.gitSetup.id)

        let manager = CompanionManager(codexProvider: CodexProvider(), brainProviders: mock ? [ScriptedWalkthroughBrain()] : nil)
        defer { manager.stop() }
        manager.walkthroughScreenCapture = { [world] in [world.capture()] }
        manager.walkthroughGuideDirectory = outputDirectory
        manager.opensSavedWalkthroughGuides = false
        let session = manager.walkthroughSession
        session.timing.settleAfterActivity = .milliseconds(mock ? 200 : 600)
        session.timing.pollInterval = .seconds(mock ? 1 : 4)
        session.timing.minimumTimeBetweenRephrases = .milliseconds(mock ? 300 : 1000)
        session.timing.waitTick = .milliseconds(50)

        let startedAt = ContinuousClock.now
        manager.startLesson(pack)
        print("START \(pack.title) · \(pack.steps.count) steps · \(mock ? "scripted brain" : "live ChatGPT brain")")

        var presentedSteps: [Int] = []
        var didTypo = false, didGoBack = false
        var lastPhase = session.phase
        let deadline = ContinuousClock.now + .seconds(mock ? 240 : 900)
        while session.isActive {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Timed out on step \(session.currentStepNumber)") }
            try await Task.sleep(for: .milliseconds(50))
            let stepIndex = session.currentStepIndex
            if session.phase != lastPhase {
                if session.phase == .presenting { presentedSteps.append(stepIndex) }
                lastPhase = session.phase
            }
            guard session.phase == .waiting, !manager.walkthroughUserIsBusy else { continue }

            // The user, played by the harness.
            if stepIndex == 5 && !didGoBack && world.completedSteps == 5 {
                didGoBack = true
                print("USER  says \"go back\" on step 6")
                _ = manager.routeWalkthroughTranscript("go back", screens: Task { [] })
                continue
            }
            guard world.completedSteps == stepIndex else { continue }
            if stepIndex == 3 && !didTypo {
                didTypo = true
                world.typo = true
                print("USER  makes a typo on step 4")
            } else if stepIndex == 3 && presentedSteps.filter({ $0 == 3 }).count < 2 {
                continue   // wait for the rephrase before fixing it
            } else {
                world.completedSteps += 1
                print("USER  does step \(stepIndex + 1)")
            }
            session.noteUserActivity()
        }

        guard let record = session.lastRecord else { throw BrainFailure("No walkthrough record") }
        let elapsed = startedAt.duration(to: .now).components.seconds
        print("DONE  \(record.outcome.rawValue) in \(elapsed) s · \(record.steps.count) steps recorded")
        guard record.outcome == .completed, record.steps.map(\.number) == Array(1...pack.steps.count) else {
            throw BrainFailure("Expected all \(pack.steps.count) steps completed, got \(record.outcome) \(record.steps.map(\.number))")
        }
        let unconfirmed = record.steps.filter { !$0.confirmedByCheck }.map(\.number)
        guard unconfirmed.isEmpty else { throw BrainFailure("Steps not confirmed by a screenshot check: \(unconfirmed)") }
        guard record.steps[3].rephraseCount >= 1 else { throw BrainFailure("The typo on step 4 wasn't rephrased") }
        guard presentedSteps.filter({ $0 == 4 }).count >= 2 else { throw BrainFailure("\"go back\" didn't return to step 5") }
        print("PASS  every step confirmed by a fresh-screenshot check; step 4 rephrased \(record.steps[3].rephraseCount)×; \"go back\" re-showed step 5")
        print("PASS  pointed on \(record.steps.filter { $0.pointedAt != nil }.count)/\(record.steps.count) steps, drew on \(record.steps.filter { !$0.annotations.isEmpty }.count)")

        // "save guide", as the user would say it.
        _ = manager.routeWalkthroughTranscript("save guide", screens: Task { [] })
        guard let saved = manager.lastSavedWalkthroughGuide else { throw BrainFailure("save guide didn't export") }
        guard let pdf = CGPDFDocument(saved.pdf as CFURL), pdf.numberOfPages == pack.steps.count + 1 else {
            throw BrainFailure("The PDF should have a cover plus \(pack.steps.count) step pages")
        }
        let html = try String(contentsOf: saved.html, encoding: .utf8)
        let inlinedImages = html.components(separatedBy: "data:image/jpeg;base64,").count - 1
        guard inlinedImages == pack.steps.count else { throw BrainFailure("The HTML should inline \(pack.steps.count) images, has \(inlinedImages)") }
        print("PASS  PDF \(pdf.numberOfPages) pages · \(saved.pdf.path)")
        print("PASS  HTML \(inlinedImages) inlined step images · \(saved.html.path)")
        try await Task.sleep(for: .seconds(3))
    }
}

extension GitPackHarness {
    /// Every brain call fails (offline, signed out, plan limit): each step is
    /// read out as written, checks give up after two tries and say so once,
    /// and "next" carries the lesson to the end. The guide still saves.
    static func runWithBrainDown() async throws {
        let pack = try LessonPack.decode(Data(LessonPackSamples.gitSetup.json.utf8), id: LessonPackSamples.gitSetup.id)
        let manager = CompanionManager(codexProvider: CodexProvider(), brainProviders: [FailingBrain()])
        defer { manager.stop() }
        manager.walkthroughScreenCapture = { [world] in [world.capture()] }
        manager.walkthroughGuideDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-brain-down-\(UUID().uuidString)")
        manager.opensSavedWalkthroughGuides = false
        let session = manager.walkthroughSession
        session.timing.pollInterval = .milliseconds(400)
        session.timing.settleAfterActivity = .milliseconds(200)
        session.timing.waitTick = .milliseconds(50)
        manager.startLesson(pack)
        let deadline = ContinuousClock.now + .seconds(240)
        var saidNextOn = -1
        var clickedOn = -1
        while session.isActive {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Brain-down run stuck on step \(session.currentStepNumber)") }
            try await Task.sleep(for: .milliseconds(100))
            // The user clicks around once after the first failed check.
            if session.phase == .waiting, clickedOn != session.currentStepIndex, FailingBrain.calls >= 3 * session.currentStepIndex + 2 {
                clickedOn = session.currentStepIndex
                session.noteUserActivity()
            }
            // Two failed checks, then the "can't check" line, then waiting.
            guard session.phase == .waiting, !manager.walkthroughUserIsBusy, FailingBrain.calls >= 3 * (session.currentStepIndex + 1),
                  saidNextOn != session.currentStepIndex else { continue }
            try await Task.sleep(for: .milliseconds(300))
            guard !manager.walkthroughUserIsBusy else { continue }
            saidNextOn = session.currentStepIndex
            world.completedSteps += 1
            _ = manager.routeWalkthroughTranscript("next", screens: Task { [] })
        }
        guard let record = session.lastRecord, record.outcome == .completed, record.steps.count == pack.steps.count,
              record.steps.allSatisfy({ !$0.confirmedByCheck && $0.spokenGuidance == pack.steps[$0.number - 1].instruction }) else {
            throw BrainFailure("Brain-down walkthrough didn't finish with every written step: \(String(describing: session.lastRecord?.steps.count))")
        }
        _ = manager.routeWalkthroughTranscript("save guide", screens: Task { [] })
        guard let saved = manager.lastSavedWalkthroughGuide, CGPDFDocument(saved.pdf as CFURL)?.numberOfPages == pack.steps.count + 1 else {
            throw BrainFailure("Brain-down guide didn't save")
        }
        print("PASS  brain down: every step read as written, checks gave up and said so, \"next\" finished all \(pack.steps.count) steps, guide saved (\(FailingBrain.calls) failed brain calls)")
    }
}

@MainActor
final class FailingBrain: LLMProvider {
    static var calls = 0
    let displayName = "Unreachable"
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        Self.calls += 1
        return AsyncThrowingStream { $0.finish(throwing: BrainFailure("ChatGPT returned an error or reached a limit")) }
    }
}

/// The rendered Mac: a desktop, then a Terminal that fills in as steps are done.
@MainActor
final class TerminalWorld {
    var completedSteps = 0
    var typo = false
    let size = CGSize(width: 1280, height: 800)
    static let terminalFrame = CGRect(x: 140, y: 90, width: 1000, height: 620)

    var lines: [String] {
        guard completedSteps >= 1 else { return [] }
        var lines = ["Last login: Sun Nov 29 09:41:02 on ttys000"]
        var folder = "~"
        func run(_ command: String, _ output: [String] = []) {
            lines.append("you@Mac \(folder) % \(command)")
            lines.append(contentsOf: output)
        }
        if completedSteps >= 2 { run("git --version", ["git version 2.39.5 (Apple Git-154)"]) }
        if completedSteps >= 3 { run("git config --global user.name \"Ada Lovelace\"") }
        if typo { run("git confg --global user.email \"ada@example.com\"", ["git: 'confg' is not a git command. See 'git --help'.", "", "The most similar command is", "        config"]) }
        if completedSteps >= 4 { run("git config --global user.email \"ada@example.com\"") }
        if completedSteps >= 5 { run("git config --global init.defaultBranch main") }
        if completedSteps >= 6 { run("mkdir ~/hello-git"); run("cd ~/hello-git"); folder = "hello-git" }
        if completedSteps >= 7 { run("git init", ["Initialized empty Git repository in /Users/you/hello-git/.git/"]) }
        if completedSteps >= 8 {
            run("echo \"# Hello Git\" > README.md")
            run("git add README.md")
            run("git commit -m \"First commit\"", ["[main (root-commit) 3f2a1bc] First commit", " 1 file changed, 1 insertion(+)", " create mode 100644 README.md"])
        }
        if completedSteps >= 9 { run("git log --oneline", ["3f2a1bc (HEAD -> main) First commit"]) }
        lines.append("you@Mac \(folder) % ")
        return Array(lines.suffix(30))
    }

    func capture() -> CompanionScreenCapture {
        let lines = self.lines
        let image = NSImage(size: size, flipped: true) { [size] _ in
            NSGradient(starting: NSColor(calibratedRed: 0.18, green: 0.22, blue: 0.42, alpha: 1),
                       ending: NSColor(calibratedRed: 0.45, green: 0.30, blue: 0.55, alpha: 1))?.draw(in: CGRect(origin: .zero, size: size), angle: 90)
            NSColor(white: 0.96, alpha: 0.85).setFill()
            CGRect(x: 0, y: 0, width: size.width, height: 24).fill()
            let menuFont = NSFont.systemFont(ofSize: 13, weight: .semibold)
            (lines.isEmpty ? "Finder    File    Edit    View    Go    Window    Help" : "Terminal    Shell    Edit    View    Window    Help" as NSString)
                .draw(at: CGPoint(x: 40, y: 4), withAttributes: [.font: menuFont, .foregroundColor: NSColor.black])
            ("🔍    Sun 29 Nov  9:41" as NSString).draw(at: CGPoint(x: 1110, y: 4), withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.black])
            guard !lines.isEmpty else { return true }
            let frame = TerminalWorld.terminalFrame
            NSColor(white: 0.12, alpha: 1).setFill()
            NSBezierPath(roundedRect: frame, xRadius: 10, yRadius: 10).fill()
            NSColor(white: 0.22, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: frame.minX, y: frame.minY, width: frame.width, height: 28), xRadius: 10, yRadius: 10).fill()
            for (index, color) in [NSColor.systemRed, .systemYellow, .systemGreen].enumerated() {
                color.setFill()
                NSBezierPath(ovalIn: CGRect(x: frame.minX + 14 + CGFloat(index) * 20, y: frame.minY + 8, width: 12, height: 12)).fill()
            }
            ("Terminal — -zsh — 100×30" as NSString).draw(at: CGPoint(x: frame.midX - 80, y: frame.minY + 6),
                                                          withAttributes: [.font: NSFont.systemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor(white: 0.8, alpha: 1)])
            let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)
            for (index, line) in lines.enumerated() {
                (line as NSString).draw(at: CGPoint(x: frame.minX + 14, y: frame.minY + 40 + CGFloat(index) * 19),
                                        withAttributes: [.font: font, .foregroundColor: NSColor(white: 0.92, alpha: 1)])
            }
            return true
        }
        // Through the same on-device privacy shield every real capture uses.
        var rect = CGRect(origin: .zero, size: size)
        let protected = try! PrivacyShield.protect(image.cgImage(forProposedRect: &rect, context: nil, hints: nil)!,
                                                   display: CGRect(origin: .zero, size: size), secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen1 · \(protected.width)×\(protected.height) pixels · cursor here",
                                      isCursorScreen: true, displayWidthInPoints: Int(size.width), displayHeightInPoints: Int(size.height),
                                      displayFrame: CGRect(origin: .zero, size: size),
                                      screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }

    /// Where the prompt line is, in screenshot pixels.
    var promptPoint: CGPoint {
        let row = max(lines.count - 1, 0)
        return CGPoint(x: TerminalWorld.terminalFrame.minX + 160, y: TerminalWorld.terminalFrame.minY + 40 + CGFloat(row) * 19 + 9)
    }
}

/// A brain that reads the world's state instead of the image.
@MainActor
final class ScriptedWalkthroughBrain: LLMProvider {
    let displayName = "Scripted"

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        let prompt = request.userTranscript
        let world = GitPackHarness.world
        let stepNumber = Self.stepNumber(in: prompt)
        let reply: String
        if prompt.contains("Walkthrough check") {
            let done = world.completedSteps >= stepNumber
            reply = done ? "[POINT:none] DONE The Terminal shows the result of step \(stepNumber)."
                : (world.typo && stepNumber == 4 ? "[POINT:none] NOT_DONE Terminal says 'confg' is not a git command; the email isn't set."
                   : "[POINT:none] NOT_DONE Nothing for this step is on screen yet.")
        } else if stepNumber == 1 {
            reply = "[POINT:1118,12:Spotlight:screen1] Press Command and Space, type Terminal, then press Return."
        } else {
            let point = world.promptPoint
            let command = ["", "", "git --version", "git config --global user.name \"Your Name\"", "git config --global user.email \"you@example.com\"",
                           "git config --global init.defaultBranch main", "mkdir ~/hello-git", "git init", "git add README.md", "git log --oneline"][min(stepNumber, 9)]
            let again = prompt.contains("hasn't finished") ? "Almost: check the spelling, it's config, not confg. " : ""
            let drawing = stepNumber % 3 == 0 ? "[DRAW:arrow:screen1:\(Int(point.x) + 260),\(Int(point.y) - 120):\(Int(point.x) + 20),\(Int(point.y) - 6)]" : ""
            reply = "[POINT:\(Int(point.x)),\(Int(point.y)):Terminal prompt:screen1]\(drawing) \(again)In Terminal, type \(command) and press Return.\n[CARD]\n```\n\(command)\n```"
        }
        return AsyncThrowingStream { output in
            Task {
                for chunk in reply.chunked(into: 12) {
                    output.yield(chunk)
                    try? await Task.sleep(for: .milliseconds(8))
                }
                output.finish()
            }
        }
    }

    static func stepNumber(in prompt: String) -> Int {
        guard let range = prompt.range(of: #"step (\d+) of"#, options: .regularExpression) else { return 1 }
        return Int(prompt[range].split(separator: " ")[1]) ?? 1
    }
}

extension String {
    func chunked(into size: Int) -> [String] {
        stride(from: 0, to: count, by: size).map { offset in
            let start = index(startIndex, offsetBy: offset)
            return String(self[start..<(index(start, offsetBy: size, limitedBy: endIndex) ?? endIndex)])
        }
    }
}
