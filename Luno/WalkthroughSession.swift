//
//  WalkthroughSession.swift
//  Luno
//
//  Guided walkthroughs: a lesson pack (or a plan the brain writes) is shown
//  one step at a time. Each step is a normal voice turn: point, draw, speak.
//  Then Luno watches. After the user clicks or types (or every few seconds)
//  it takes a fresh screenshot and asks the fast voice lane "is step N
//  done?". Done → the next step. Not done after the user tried something
//  → the help is rephrased. "next", "back", "stop", "repeat" and
//  "save guide" work any time.
//
//  The session talks to the app only through `WalkthroughHost`, so tests
//  and the walkthrough harness can drive it with scripted screens.
//

import AppKit
import Combine
import ImageIO
import os

// MARK: - Host

struct WalkthroughPresentation {
    var spokenText: String
    /// The display the step was shown on (where it pointed or drew).
    var capture: CompanionScreenCapture
    /// Pixel coordinates in `capture`'s JPEG, after snapping.
    var pointedAt: CGPoint?
    var pointLabel: String?
    var annotations: [WalkthroughRecord.Annotation]
}

@MainActor
protocol WalkthroughHost: AnyObject {
    func walkthroughCaptureScreens() async throws -> [CompanionScreenCapture]
    /// A voice-lane turn whose reply is not spoken: plans and step checks.
    func walkthroughAskSilently(_ prompt: String, screens: [CompanionScreenCapture]) async throws -> (spoken: String, card: String?)
    /// A full voice turn (point, draw, speak). Returns when the brain has
    /// finished; speech may still be playing. nil if interrupted or failed.
    /// If the brain fails, the host says `fallbackInstruction` (the step as written).
    func walkthroughPresent(prompt: String, screens: [CompanionScreenCapture], stepLabel: String, fallbackInstruction: String) async -> WalkthroughPresentation?
    /// A short line that needs no screen or brain ("Okay, stopped.").
    func walkthroughSay(_ line: String)
    /// Listening, speaking or answering: don't check or rephrase now.
    var walkthroughUserIsBusy: Bool { get }
    func walkthroughDidFinish(_ record: WalkthroughRecord)
    func walkthroughSaveGuide(_ record: WalkthroughRecord)
}

// MARK: - Session

@MainActor
final class WalkthroughSession: ObservableObject {
    enum Phase: Equatable { case idle, planning, presenting, waiting, checking }

    struct Timing {
        /// Quiet time after the user's last click or key before checking.
        var settleAfterActivity: Duration = .milliseconds(1200)
        /// Check this often even without input (keyboard shortcuts, slow loads).
        var pollInterval: Duration = .seconds(8)
        /// Don't rephrase more often than this.
        var minimumTimeBetweenRephrases: Duration = .seconds(15)
        /// Rephrase once even without input after this long on one step.
        var rephraseWhenIdleAfter: Duration = .seconds(45)
        var maximumRephrasesPerStep = 3
        var waitTick: Duration = .milliseconds(200)
    }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var pack: LessonPack?
    @Published private(set) var currentStepIndex = 0
    /// The last finished or stopped walkthrough, for "save guide".
    @Published private(set) var lastRecord: WalkthroughRecord?

    var isActive: Bool { pack != nil || phase == .planning }
    var title: String? { pack?.title }
    var stepCount: Int { pack?.steps.count ?? 0 }
    /// 1-based, for display.
    var currentStepNumber: Int { currentStepIndex + 1 }

    weak var host: WalkthroughHost?
    var timing = Timing()
    private let activityMonitor = UserActivityMonitor()
    private var runTask: Task<Void, Never>?
    private var stepRecords: [Int: WalkthroughRecord.Step] = [:]
    private var startedAt = Date()
    private static let logger = Logger(subsystem: "in.luno.app", category: "walkthrough")

    init(host: WalkthroughHost? = nil) {
        self.host = host
    }

    // MARK: Starting

    func start(_ lessonPack: LessonPack) {
        cancelRun()
        pack = lessonPack
        currentStepIndex = 0
        stepRecords = [:]
        startedAt = Date()
        activityMonitor.start()
        Self.logger.info("▶️ walkthrough '\(lessonPack.title, privacy: .public)' · \(lessonPack.steps.count) steps")
        showCurrentStep(acknowledgePreviousStep: false)
    }

    /// No lesson pack fits: the brain plans the steps from the request and
    /// what's on screen.
    func startPlanned(request: String) {
        guard let host else { return }
        cancelRun()
        pack = nil
        phase = .planning
        host.walkthroughSay("Okay, let me plan that.")
        runTask = Task {
            do {
                let screens = try await host.walkthroughCaptureScreens()
                let reply = try await host.walkthroughAskSilently(WalkthroughPrompts.plan(request: request), screens: screens)
                try Task.checkCancellation()
                guard let plan = WalkthroughPrompts.parsePlan(reply.card ?? reply.spoken) else {
                    throw BrainFailure("The plan wasn't valid JSON")
                }
                phase = .idle
                start(plan)
            } catch is CancellationError {
                return
            } catch {
                Self.logger.error("planning failed: \(error.localizedDescription, privacy: .public)")
                phase = .idle
                host.walkthroughSay("Sorry, I couldn't plan that walkthrough.")
            }
        }
    }

    // MARK: Commands

    /// Returns true when the transcript was a walkthrough command.
    @discardableResult
    func handle(_ command: WalkthroughCommand) -> Bool {
        switch command {
        case .saveGuide:
            let record = pack != nil ? currentRecord(outcome: .stopped) : lastRecord
            guard let record, !record.steps.isEmpty else {
                host?.walkthroughSay("There's no walkthrough to save yet.")
                return true
            }
            host?.walkthroughSaveGuide(record)
            return true
        case .next, .back, .stop, .repeatStep:
            guard let pack else { return false }
            switch command {
            case .next:
                if currentStepIndex + 1 >= pack.steps.count { finish(.completed) } else { advance(confirmedByCheck: false) }
            case .back:
                cancelRun()
                currentStepIndex = max(0, currentStepIndex - 1)
                showCurrentStep(acknowledgePreviousStep: false)
            case .stop:
                finish(.stopped)
            case .repeatStep:
                cancelRun()
                showCurrentStep(acknowledgePreviousStep: false)
            case .saveGuide:
                break
            }
            return true
        }
    }

    /// A question asked mid-walkthrough is answered with the step as context.
    func contextualQuestion(_ transcript: String) -> String? {
        guard let pack else { return nil }
        return WalkthroughPrompts.question(transcript, pack: pack, stepIndex: currentStepIndex)
    }

    func stop() { finish(.stopped) }

    // MARK: Steps

    private func showCurrentStep(acknowledgePreviousStep: Bool, rephraseBecause observation: String? = nil) {
        guard let host, let pack else { return }
        let stepIndex = currentStepIndex
        phase = .presenting
        runTask?.cancel()
        runTask = Task {
            do {
                let screens = try await host.walkthroughCaptureScreens()
                try Task.checkCancellation()
                let prompt = WalkthroughPrompts.step(pack: pack, stepIndex: stepIndex, acknowledgePreviousStep: acknowledgePreviousStep,
                                                     rephraseBecause: observation)
                let presentation = await host.walkthroughPresent(prompt: prompt, screens: screens,
                                                                 stepLabel: "step \(stepIndex + 1)/\(pack.steps.count)",
                                                                 fallbackInstruction: pack.steps[stepIndex].instruction)
                try Task.checkCancellation()
                if let presentation {
                    record(presentation, forStepAt: stepIndex, isRephrase: observation != nil)
                } else if stepRecords[stepIndex] == nil, let screen = screens.first(where: \.isCursorScreen) ?? screens.first {
                    // The brain failed and the instruction was read out as
                    // written; keep the step (without a pointer) for the guide.
                    record(WalkthroughPresentation(spokenText: pack.steps[stepIndex].instruction, capture: screen,
                                                   pointedAt: nil, pointLabel: nil, annotations: []),
                           forStepAt: stepIndex, isRephrase: false)
                }
                try await watchForCompletion(ofStepAt: stepIndex, lastScreens: screens)
            } catch {
                // Cancelled by a command, a new step or stop.
            }
        }
    }

    /// Waits for the step to be done, checking after user input, and
    /// rephrases when the user tried something that didn't work.
    private func watchForCompletion(ofStepAt stepIndex: Int, lastScreens: [CompanionScreenCapture]) async throws {
        guard let host, let pack else { return }
        try await waitUntilHostIsFree()
        phase = .waiting
        let step = pack.steps[stepIndex]
        var lastFingerprint = ScreenFingerprint(lastScreens)
        var lastGuidanceAt = ContinuousClock.now
        var lastCheckAt = ContinuousClock.Instant.now - timing.pollInterval
        var checkedSinceGuidance = false
        var rephrases = 0
        var userActedSinceGuidance = false
        var consecutiveCheckFailures = 0

        while true {
            try Task.checkCancellation()
            // The first check runs right away: the step may already be done.
            var userActed = !checkedSinceGuidance
            if checkedSinceGuidance {
                userActed = try await waitForTrigger(after: lastCheckAt) == .userActivity
            }
            if host.walkthroughUserIsBusy { try await waitUntilHostIsFree(); continue }

            let screens = try await host.walkthroughCaptureScreens()
            try Task.checkCancellation()
            let fingerprint = ScreenFingerprint(screens)
            let changed = !fingerprint.isClose(to: lastFingerprint)
            if changed || (userActed && checkedSinceGuidance) { userActedSinceGuidance = true }
            // Once the rephrases are used up, only a changed screen is worth a check.
            let idleTooLong = rephrases < timing.maximumRephrasesPerStep
                && lastGuidanceAt.duration(to: .now) >= timing.rephraseWhenIdleAfter
            // Input always earns a check (one typed command is a tiny change);
            // a timer poll only checks a screen that changed.
            if !userActed && !changed && !idleTooLong {
                lastCheckAt = .now
                continue
            }
            lastFingerprint = fingerprint
            lastCheckAt = .now
            checkedSinceGuidance = true

            phase = .checking
            let checkStartedAt = ContinuousClock.now
            let verdict: StepCheckVerdict
            do {
                let reply = try await host.walkthroughAskSilently(WalkthroughPrompts.check(pack: pack, stepIndex: stepIndex), screens: screens)
                verdict = StepCheckVerdict.parse(reply.spoken)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                Self.logger.error("step check failed: \(error.localizedDescription, privacy: .public)")
                phase = .waiting
                consecutiveCheckFailures += 1
                if consecutiveCheckFailures == 2 {
                    // The brain is unreachable (offline, signed out, plan limit).
                    // Say so once and leave the step to the user's "next".
                    host.walkthroughSay("I can't check your screen right now. Say next when you've done this step.")
                    Self.logger.error("step \(stepIndex + 1): checks unavailable, waiting for a command")
                    try await waitForCommand()
                }
                continue
            }
            consecutiveCheckFailures = 0
            try Task.checkCancellation()
            let checkMilliseconds = Self.milliseconds(checkStartedAt.duration(to: .now))
            Self.logger.info("🔎 step \(stepIndex + 1) check · \(verdict.isDone ? "done" : "not done", privacy: .public) · \(checkMilliseconds)ms · \(verdict.observation, privacy: .public)")
            phase = .waiting

            if verdict.isDone {
                stepRecords[stepIndex]?.confirmedByCheck = true
                if stepIndex + 1 >= pack.steps.count {
                    finish(.completed)
                } else {
                    advance(confirmedByCheck: true)
                }
                return
            }

            let sinceGuidance = lastGuidanceAt.duration(to: .now)
            let shouldRephrase = rephrases < timing.maximumRephrasesPerStep
                && sinceGuidance >= timing.minimumTimeBetweenRephrases
                && (userActedSinceGuidance || idleTooLong)
            guard shouldRephrase, !host.walkthroughUserIsBusy else { continue }
            rephrases += 1
            Self.logger.info("💬 rephrasing step \(stepIndex + 1) (\(rephrases)): \(step.instruction, privacy: .public)")
            phase = .presenting
            let prompt = WalkthroughPrompts.step(pack: pack, stepIndex: stepIndex, acknowledgePreviousStep: false, rephraseBecause: verdict.observation)
            if let presentation = await host.walkthroughPresent(prompt: prompt, screens: screens, stepLabel: "step \(stepIndex + 1)/\(pack.steps.count) again",
                                                                fallbackInstruction: step.instruction) {
                record(presentation, forStepAt: stepIndex, isRephrase: true)
            }
            try Task.checkCancellation()
            try await waitUntilHostIsFree()
            phase = .waiting
            lastGuidanceAt = .now
            userActedSinceGuidance = false
        }
    }

    private func advance(confirmedByCheck: Bool) {
        cancelRun()
        if !confirmedByCheck { stepRecords[currentStepIndex]?.confirmedByCheck = false }
        currentStepIndex += 1
        showCurrentStep(acknowledgePreviousStep: confirmedByCheck)
    }

    private func finish(_ outcome: WalkthroughRecord.Outcome) {
        guard let pack else { return }
        cancelRun()
        activityMonitor.stop()
        let record = currentRecord(outcome: outcome)
        lastRecord = record
        self.pack = nil
        phase = .idle
        Self.logger.info("⏹️ walkthrough '\(pack.title, privacy: .public)' \(outcome.rawValue, privacy: .public) · \(record.steps.count) steps recorded")
        switch outcome {
        case .completed:
            host?.walkthroughSay("That's it, you finished \(pack.title)! Say save guide if you'd like a step-by-step copy.")
        case .stopped:
            host?.walkthroughSay("Okay, I've stopped the walkthrough.")
        }
        host?.walkthroughDidFinish(record)
    }

    private func currentRecord(outcome: WalkthroughRecord.Outcome) -> WalkthroughRecord {
        WalkthroughRecord(
            title: pack?.title ?? lastRecord?.title ?? "Walkthrough",
            goal: pack?.goal ?? "",
            lessonPackID: pack.flatMap { $0.id.isEmpty ? nil : $0.id },
            startedAt: startedAt,
            finishedAt: Date(),
            outcome: outcome,
            steps: stepRecords.keys.sorted().compactMap { stepRecords[$0] }
        )
    }

    private func record(_ presentation: WalkthroughPresentation, forStepAt stepIndex: Int, isRephrase: Bool) {
        guard let pack else { return }
        let previousRephrases = stepRecords[stepIndex]?.rephraseCount ?? 0
        stepRecords[stepIndex] = WalkthroughRecord.Step(
            number: stepIndex + 1,
            instruction: pack.steps[stepIndex].instruction,
            spokenGuidance: presentation.spokenText,
            screenshotJPEG: presentation.capture.imageData,
            screenshotPixelWidth: presentation.capture.screenshotWidthInPixels,
            screenshotPixelHeight: presentation.capture.screenshotHeightInPixels,
            pointedAt: presentation.pointedAt,
            pointLabel: presentation.pointLabel,
            annotations: presentation.annotations,
            confirmedByCheck: false,
            rephraseCount: isRephrase ? previousRephrases + 1 : previousRephrases
        )
    }

    // MARK: Waiting

    private func waitUntilHostIsFree() async throws {
        while host?.walkthroughUserIsBusy == true {
            try await Task.sleep(for: timing.waitTick)
        }
    }

    private enum CheckTrigger { case userActivity, poll }

    /// Returns once the user has done something and then paused, or when
    /// the poll interval passes.
    private func waitForTrigger(after lastCheckAt: ContinuousClock.Instant) async throws -> CheckTrigger {
        while true {
            try await Task.sleep(for: timing.waitTick)
            let now = ContinuousClock.now
            if let lastActivity = activityMonitor.lastActivityAt, lastActivity > lastCheckAt,
               lastActivity.duration(to: now) >= timing.settleAfterActivity {
                return .userActivity
            }
            if lastCheckAt.duration(to: now) >= timing.pollInterval { return .poll }
        }
    }

    /// Parks the step until a command ("next", "back", "stop") cancels it.
    private func waitForCommand() async throws {
        while true { try await Task.sleep(for: .seconds(3600)) }
    }

    /// Lets tests and harnesses report input without real events.
    func noteUserActivity() { activityMonitor.noteActivity() }

    private func cancelRun() {
        runTask?.cancel()
        runTask = nil
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        Int(duration.components.seconds) * 1000 + Int(duration.components.attoseconds / 1_000_000_000_000_000)
    }
}

// MARK: - Voice commands

enum WalkthroughCommand: Equatable {
    case next, back, stop, repeatStep, saveGuide

    /// Only short utterances count, so "what's the next button for?" is a question.
    static func parse(_ transcript: String) -> WalkthroughCommand? {
        let words = PointSnapper.normalizedWords(transcript).filter { !fillerWords.contains($0) }
        guard !words.isEmpty, words.count <= 4 else { return nil }
        let phrase = words.joined(separator: " ")
        for (command, phrases) in phrasesByCommand where phrases.contains(phrase) { return command }
        return nil
    }

    private static let fillerWords: Set<String> = ["ok", "okay", "please", "luno", "now", "the", "a", "hey", "so", "just", "karo", "kar", "do", "ji", "please"]
    private static let phrasesByCommand: [(WalkthroughCommand, Set<String>)] = [
        (.saveGuide, ["save guide", "save", "export", "export guide", "save tutorial", "save as pdf", "export pdf", "save it", "guide save",
                      "save this guide", "save walkthrough", "export tutorial", "export it"]),
        (.next, ["next", "next step", "done", "i m done", "im done", "i did it", "did it", "finished", "skip", "skip it", "skip step", "go on",
                 "continue", "aage", "agla", "aage chalo", "agla step", "ho gaya", "हो गया", "आगे", "अगला"]),
        (.back, ["back", "go back", "previous", "previous step", "last step", "peeche", "pichla", "wapas", "piche", "pichla step", "पीछे", "पिछला"]),
        (.stop, ["stop", "stop lesson", "stop walkthrough", "stop tutorial", "quit", "exit", "cancel", "end", "end lesson", "that s enough",
                 "ruko", "band", "bas", "बंद", "रुको", "बस"]),
        (.repeatStep, ["repeat", "again", "say again", "say that again", "what", "phir se", "dobara", "फिर से", "दोबारा"]),
    ]
}

/// "walk me through …", "teach me …", "… step by step", "… sikhao".
enum WalkthroughRequest {
    static func isWalkthroughRequest(_ transcript: String) -> Bool {
        let text = " " + PointSnapper.normalizedWords(transcript).joined(separator: " ") + " "
        return triggers.contains { text.contains(" \($0) ") }
    }

    private static let triggers = [
        "walk me through", "walkthrough", "walk through", "guide me", "teach me", "step by step", "lesson", "tutorial",
        "show me how to", "sikhao", "sikha do", "sikhaiye", "सिखाओ", "सिखा दो",
    ]
}

// MARK: - Check verdicts

struct StepCheckVerdict: Equatable {
    var isDone: Bool
    var observation: String

    /// The check reply is "DONE …" or "NOT_DONE …" after [POINT:none].
    static func parse(_ reply: String) -> StepCheckVerdict {
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = PointSnapper.normalizedWords(String(trimmed.prefix(24)))
        let isDone = words.first == "done" || (words.first == "yes" && words.dropFirst().first != "but")
        var observation = trimmed
        for marker in ["NOT_DONE", "NOT DONE", "NOTDONE", "DONE", "Not done", "Done", "YES", "NO", "Yes", "No"] where observation.hasPrefix(marker) {
            observation = String(observation.dropFirst(marker.count))
            break
        }
        observation = observation.trimmingCharacters(in: CharacterSet(charactersIn: " .:—-–,\n"))
        return StepCheckVerdict(isDone: isDone, observation: observation)
    }
}

// MARK: - Prompts

enum WalkthroughPrompts {
    static func plan(request: String) -> String {
        """
        Guided walkthrough planning. The user asked: "\(request)"
        Plan the steps to do this on this Mac, starting from what the screenshots show. Reply with [POINT:none], then one short sentence, then [CARD] followed only by a JSON object, no code fence:
        {"title": "short title", "goal": "one sentence", "steps": [{"instruction": "one action the user does, with exact text to type", "targetHint": "where on screen", "check": "what the screen shows when this step is done"}]}
        Use 3 to 10 steps. Each step is one visible action. Every check must be visible in a screenshot.
        """
    }

    static func step(pack: LessonPack, stepIndex: Int, acknowledgePreviousStep: Bool, rephraseBecause observation: String?) -> String {
        let step = pack.steps[stepIndex]
        var lines = [
            "You are guiding the user through the lesson \"\(pack.title)\". Goal: \(pack.goal)",
            "Now: step \(stepIndex + 1) of \(pack.steps.count): \(step.instruction)",
        ]
        if let hint = step.targetHint, !hint.isEmpty { lines.append("Where: \(hint)") }
        lines.append("Point at the control the user should use now, or [POINT:none] if it isn't visible or this is a keyboard step. Draw one arrow or circle only if it helps. Say only this step, in one or two short sentences. Don't read out step numbers or later steps.")
        lines.append("If the user must type something, also add [CARD] and the exact text in a Markdown code block.")
        if acknowledgePreviousStep { lines.append("Start with two or three words saying the last step worked.") }
        if let observation {
            lines.append("The user hasn't finished this step yet. What the screen shows now: \(observation.isEmpty ? "unclear" : observation)")
            lines.append("Explain it differently and more concretely than before, based on what is on screen right now.")
        }
        return lines.joined(separator: "\n")
    }

    static func check(pack: LessonPack, stepIndex: Int) -> String {
        let step = pack.steps[stepIndex]
        return """
        Walkthrough check. Don't guide or point. Lesson "\(pack.title)", step \(stepIndex + 1) of \(pack.steps.count): \(step.instruction)
        Done looks like: \(step.check)
        Judge only from these screenshots. Reply with [POINT:none] then DONE or NOT_DONE, then one short sentence about what you see that decides it. No [DRAW] or [CARD].
        """
    }

    static func question(_ transcript: String, pack: LessonPack, stepIndex: Int) -> String {
        """
        The user is on step \(stepIndex + 1) of \(pack.steps.count) of the lesson "\(pack.title)": \(pack.steps[stepIndex].instruction)
        They ask: \(transcript)
        Answer the question for this step.
        """
    }

    /// The brain's plan, from the card after [CARD] (or any text holding the JSON).
    static func parsePlan(_ text: String) -> LessonPack? {
        guard let open = text.firstIndex(of: "{"), let close = text.lastIndex(of: "}"), open < close else { return nil }
        return try? LessonPack.decode(Data(text[open...close].utf8), id: "")
    }
}

// MARK: - Change detection

/// A tiny greyscale thumbnail of each display, so an unchanged screen
/// doesn't cost a brain check. A moving mouse cursor barely registers.
struct ScreenFingerprint {
    private var thumbnailsByDisplay: [String: [UInt8]] = [:]

    init(_ screens: [CompanionScreenCapture]) {
        for screen in screens {
            thumbnailsByDisplay["\(screen.displayFrame)"] = Self.thumbnail(screen.imageData)
        }
    }

    func isClose(to other: ScreenFingerprint) -> Bool {
        guard thumbnailsByDisplay.keys.sorted() == other.thumbnailsByDisplay.keys.sorted() else { return false }
        for (display, pixels) in thumbnailsByDisplay {
            guard let otherPixels = other.thumbnailsByDisplay[display], otherPixels.count == pixels.count, !pixels.isEmpty else { return false }
            // A few clearly changed cells, not an average: one new line of
            // text is small, a moving mouse pointer is one or two cells.
            let changedCells = zip(pixels, otherPixels).filter { abs(Int($0) - Int($1)) > 10 }.count
            if changedCells >= 4 { return false }
        }
        return true
    }

    static let width = 128, height = 80

    static func thumbnail(_ jpeg: Data) -> [UInt8] {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return [] }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: width * height))
    }
}

// MARK: - User activity

/// Clicks, keys and scrolls anywhere, so a check runs right after the user
/// acts instead of on a timer. Only the time is kept, never which key.
@MainActor
final class UserActivityMonitor {
    private(set) var lastActivityAt: ContinuousClock.Instant?
    private var monitor: Any?

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseUp, .rightMouseUp, .keyUp, .scrollWheel], handler: Self.makeHandler { [weak self] in
            self?.noteActivity()
        })
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    func noteActivity() { lastActivityAt = .now }

    /// Global monitors call back on the main thread; built nonisolated so
    /// Swift 6 doesn't treat the closure as main-actor-only at the call site.
    nonisolated private static func makeHandler(_ onActivity: @escaping @MainActor @Sendable () -> Void) -> @Sendable (NSEvent) -> Void {
        return { _ in
            MainActor.assumeIsolated { onActivity() }
        }
    }
}
