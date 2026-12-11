//
//  CompanionManager+Explain.swift
//  Luno
//
//  Explain Mode (12L), from the released shortcut to the last beat:
//
//  1. decide the question wants an explanation (ExplainRouter);
//  2. read "this": the ink drawn while talking, else the thing under the
//     pointer, else the front window, else the screen;
//  3. stream the scene spec into an ExplainSession (window within 2 s);
//  4. once the reply is in: follow-up chips, the chat, and a fact check
//     (web evidence for current facts) whose fixes revise beats not yet
//     spoken, or add a one-line correction at the end.
//

import AppKit

extension CompanionManager {
    /// Web evidence is waited for this long before the check runs without it.
    static let explainWebEvidenceTimeout: Duration = .seconds(12)

    /// True when the transcript was taken as an explanation.
    func routeExplain(_ transcript: String, screens: Task<[CompanionScreenCapture], Error>) -> Bool {
        let stroke = circles.lastStroke.flatMap { ExplainTargetResolver.isInk($0) ? $0 : nil }
        guard ExplainRouter.wants(transcript, hasInk: stroke != nil) else { return false }
        // The ink belongs to the explanation, not to Circle to Search.
        pendingCircle = nil
        circles.model.highlight = nil
        captureTask = nil
        startExplain(question: transcript, stroke: stroke, screens: screens)
        return true
    }

    func startExplain(question: String, stroke: CirclePath?, screens: Task<[CompanionScreenCapture], Error>) {
        closeExplainer()
        voiceState = .processing
        let timer = currentTurnTimer
        let languageCode = lastSpokenLanguageCode
        // Read where "this" is now, before the window or the brain changes what's in front.
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let mouse = NSEvent.mouseLocation
        let pointerCG = CGPoint(x: mouse.x, y: primaryHeight - mouse.y)
        let element = stroke == nil ? ExplainTargetReader.element(at: pointerCG) : nil
        let frontWindow = ExplainTargetReader.frontWindow()
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens.first
        let partials = explainPartials

        explainTask = Task { [weak self] in
            guard let self else { return }
            guard let captures = try? await screens.value, !captures.isEmpty, let screen else {
                self.speakWhenFree(ExplainPhrases.couldNotExplain(languageCode: languageCode))
                self.voiceState = .idle
                return
            }
            guard !Task.isCancelled else { return }
            let screenCG = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
                                  width: screen.frame.width, height: screen.frame.height)
            let target = ExplainTargetResolver.resolve(stroke: stroke, element: element, window: frontWindow, screen: screenCG)
            let memory = self.memoryService?.context(for: question, chatID: nil)
            let history = memory.map { $0.history.isEmpty ? self.conversationHistory : $0.history } ?? self.conversationHistory
            let note = [memory?.note, self.sessionContextBlock()].compactMap { $0 }.joined(separator: "\n\n").nilIfEmpty
            let built = ExplainRequest.build(question: question, languageCode: languageCode, target: target, captures: captures,
                                             partials: partials, history: history, memory: note)
            LunoLog.note(LunoLog.router, "router", "explain target \(target.source.rawValue)", detail: target.description)

            // The window keeps clear of what's being explained (busy regions are AppKit coordinates).
            var busy = WindowLayoutManager.shared.busyRegion()
            if target.source != .screen {
                busy.hard.append(CGRect(x: target.rect.minX, y: primaryHeight - target.rect.maxY,
                                        width: target.rect.width, height: target.rect.height))
            }
            let origin = ExplainOrigin(question: question, languageCode: languageCode, brainRequest: built.brainRequest, screen: screen, busy: busy)
            await self.runExplain(origin, captures: built.markCaptures, fallbackRegion: built.targetPixels, timer: timer)
        }
    }

    /// Streams one explanation into a new session (the window is reused when it's already up). A reply that
    /// can't be drawn is asked for again once, then as a 2D diagram; after that its words are shown (never an empty window).
    func runExplain(_ origin: ExplainOrigin, captures: [CompanionScreenCapture] = [], fallbackRegion: CGRect? = nil, timer: LunoTurnTimer?,
                    attempt: Int = 0) async {
        let session = ExplainSession(speaker: speechOutput, languageCode: origin.languageCode, window: explainer, screen: origin.screen,
                                     busy: origin.busy, drawings: screenDrawings, screenPointer: explainPointer,
                                     captures: captures, fallbackRegion: fallbackRegion, sounds: explainSounds)
        session.origin = origin
        explainSession = session
        wireExplainFollowUps(session)
        session.onFirstVisible = { timer?.mark(.explainWindowShown) }
        if attempt == 0 { session.showSketching(question: origin.question) }
        session.onFirstBeat = { timer?.mark(.explainFirstBeat) }
        wireExplainSpeaking(session)
        session.onFinished = { [weak self, weak session] spec in
            guard let self, let session else { return }
            self.explainFinished(spec, question: origin.question, languageCode: origin.languageCode, session: session)
        }

        do {
            let reply = try await brainRouter.streamPlain(origin.brainRequest,
                onFirstToken: { timer?.mark(.brainFirstToken, detail: $0) },
                onRestart: { [weak session] in session?.restartStream() },
                onChunk: { [weak session] in session?.feed($0) })
            timer?.mark(.brainComplete, detail: reply.providerName)
        } catch {
            if Task.isCancelled || explainSession !== session { return }
            timer?.mark(.turnFailed, detail: error.localizedDescription)
        }
        guard explainSession === session else { return }
        if attempt < Self.explainRetries, let problems = session.unusableProblems() {
            LunoLog.note(LunoLog.router, "router", "explain retry \(attempt + 1)", detail: problems.joined(separator: ", "))
            session.retire()
            let retry = Self.retryOrigin(origin, attempt: attempt, problems: problems)
            await runExplain(retry, captures: captures, fallbackRegion: fallbackRegion, timer: timer, attempt: attempt + 1)
            return
        }
        // Whatever arrived is shown: a scene, a 2D visual, text in the window, or a spoken apology.
        session.finish()
    }

    /// Luno looks like it's speaking exactly while a beat is heard: not when paused, interrupted or done.
    func wireExplainSpeaking(_ session: ExplainSession) {
        session.onSpeakingChanged = { [weak self, weak session] speaking in
            guard let self, let session, self.explainSession === session else { return }
            if speaking {
                if self.voiceState != .listening { self.voiceState = .responding }
            } else if self.voiceState == .responding {
                self.voiceState = .idle
            }
        }
    }

    /// Two more tries after a reply that can't be drawn: the same ask, then a 2D diagram.
    static let explainRetries = 2

    static func retryOrigin(_ origin: ExplainOrigin, attempt: Int, problems: [String]) -> ExplainOrigin {
        var retry = origin
        let original = origin.brainRequest
        let note: String
        if attempt == 0 {
            note = "Your last reply couldn't be drawn (\(problems.joined(separator: ", "))). Reply again with ONE JSON object that follows the schema."
        } else {
            note = "Two replies couldn't be drawn. This time use \"visual\": \"diagram2d\": 3 to 8 parts as boxes with 2D positions, flows as arrows between them, 4 to 8 beats."
        }
        retry.brainRequest = original.with(userTranscript: original.userTranscript + "\n\n" + note, screenCaptures: original.screenCaptures,
                                           conversationHistory: original.conversationHistory)
        if attempt >= 1 {
            let languageName = ExplainInstructions.languageName(for: origin.languageCode, transcript: origin.question)
            retry.brainRequest.plannerInstructions = ExplainInstructions.system(languageName: languageName, visualHint: .diagram2d)
        }
        return retry
    }

    /// The reply is complete: chips and history now; the fact check, then the chat (with what it fixed).
    private func explainFinished(_ spec: SceneSpec, question: String, languageCode: String?, session: ExplainSession) {
        guard explainSession === session else { return }
        if spec.beats.isEmpty {
            // Nothing came back (the window went up sketching before the reply): take it down and say so.
            closeExplainer()
            speakWhenFree(ExplainPhrases.couldNotExplain(languageCode: languageCode))
            voiceState = .idle
            return
        }
        showFollowUps(spec.followUps)
        let narration = spec.beats.map(\.say).joined(separator: " ")
        conversationHistory.append((userTranscript: question, assistantResponse: narration))
        let checks = ExplainVerifier.needsFactCheck(spec) || ExplainVerifier.needsWebCheck(question)
        Task { [weak self, weak session] in
            guard let self else { return }
            if checks, let session { await self.checkExplanation(spec, question: question, languageCode: languageCode, session: session) }
            self.chatStore?.recordTurn(question: question, source: .voice, answer: narration, card: nil, chips: ["explained: \(spec.title)"],
                                       screenshots: [], explanation: session?.record)
        }
    }

    private func checkExplanation(_ spec: SceneSpec, question: String, languageCode: String?, session: ExplainSession) async {
        let evidence = ExplainVerifier.needsWebCheck(question) ? await explainWebEvidence(for: question) : nil
        guard explainSession === session else { return }
        var request = LunoBrainRequest(userTranscript: ExplainVerifier.factCheckPrompt(question: question, spec: spec, webEvidence: evidence),
                                       screenCaptures: [], conversationHistory: [])
        request.plannerInstructions = ExplainVerifier.factCheckInstructions
        request.effort = "low"
        request.maxOutputTokens = 1200
        guard let reply = try? await brainRouter.complete(request), explainSession === session else { return }
        let report = ExplainVerifier.parse(reply.text, beatCount: spec.beats.count)
        LunoLog.note(LunoLog.router, "router", "explain check \(report.fixes.count) fixes, \(report.sources.count) sources")
        session.apply(report, languageCode: languageCode)
    }

    /// A background web search's summary, or nil if it doesn't come in time.
    private func explainWebEvidence(for question: String) async -> String? {
        let box = ExplainEvidenceBox()
        let started = startWebSearch(question, request: question, source: .voice, chatID: nil, announces: false) { summary in
            box.value = summary
        }
        guard started else { return nil }
        let deadline = ContinuousClock.now + Self.explainWebEvidenceTimeout
        while box.value == nil, ContinuousClock.now < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return box.value
    }

    /// Closes the window, the marks and the ghost pointer, and stops the voice.
    func closeExplainer() {
        explainTask?.cancel()
        explainTask = nil
        if let session = explainSession {
            explainSession = nil
            session.close()
        }
    }
}

/// What an explanation was asked with: enough to ask again, simpler or deeper.
struct ExplainOrigin {
    var question: String
    var languageCode: String?
    var brainRequest: LunoBrainRequest
    var screen: NSScreen
    var busy: BusyRegion
}

/// Where the web search's summary lands while the check waits for it.
@MainActor
private final class ExplainEvidenceBox {
    var value: String?
}
