//
//  CompanionManager+ExplainFollowUp.swift
//  Luno
//
//  Explain Mode (12L) slice L6: the explainer after the first explanation.
//  A click on a part asks about it (new beats on the same scene), Simpler and
//  Deeper explain the subject again in the same window, Quiz me asks three
//  questions out loud, Save keeps it (PNG, GIF, MP4 or a note), and the chat
//  can play a saved explanation again.
//

import AppKit

extension CompanionManager {
    /// Connects the window's after-narration controls to this session.
    func wireExplainFollowUps(_ session: ExplainSession) {
        let window = session.window
        window.onPartClicked = { [weak self, weak session] part in
            guard let self, let session else { return }
            self.askAboutPart(part, in: session)
        }
        window.model.controls.simpler = { [weak self, weak session] in
            guard let self, let session else { return }
            self.explainAgain(.simpler, from: session)
        }
        window.model.controls.deeper = { [weak self, weak session] in
            guard let self, let session else { return }
            self.explainAgain(.deeper, from: session)
        }
        window.model.controls.quiz = { [weak self, weak session] in
            guard let self, let session else { return }
            self.startQuiz(in: session)
        }
        window.model.controls.answer = { [weak self, weak session] choice in
            guard let self, let session else { return }
            self.answerQuiz(choice, in: session)
        }
        window.model.controls.nextQuestion = { [weak self, weak session] in
            guard let self, let session else { return }
            self.nextQuizQuestion(in: session)
        }
        window.model.controls.save = { [weak self, weak session] format in
            guard let self, let session else { return }
            self.saveExplanation(format, from: session)
        }
    }

    private func languageName(_ session: ExplainSession) -> String {
        ExplainInstructions.languageName(for: session.languageCode, transcript: session.origin?.question ?? "")
    }

    // MARK: Click a part

    func askAboutPart(_ partID: String, in session: ExplainSession) {
        guard let spec = session.finalSpec, session.window.model.working == nil, session.window.model.quiz == nil else { return }
        let name = spec.labels.first { $0.part == partID }?.text ?? partID.replacingOccurrences(of: "_", with: " ")
        let question = ExplainPartQuestion.question(partName: name, languageCode: session.languageCode)
        session.player.pause()
        session.window.flashNotice(question)
        session.window.model.working = "part"
        var request = LunoBrainRequest(userTranscript: ExplainPartQuestion.prompt(spec: spec, partID: partID), screenCaptures: [], conversationHistory: [],
                                       replyLanguageCode: session.languageCode)
        request.plannerInstructions = ExplainPartQuestion.instructions(languageName: languageName(session))
        request.effort = "low"
        request.maxOutputTokens = 1500
        LunoLog.note(LunoLog.router, "router", "explain part question", detail: partID)
        Task { [weak self, weak session] in
            guard let self, let session else { return }
            let reply = try? await self.brainRouter.complete(request)
            guard self.explainSession === session else { return }
            session.window.model.working = nil
            guard let reply, let merged = ExplainPartQuestion.merged(spec, reply: reply.text) else {
                self.walkthroughSay(ExplainPhrases.couldNotExplain(languageCode: session.languageCode))
                return
            }
            self.voiceState = .responding
            session.continueWith(merged)
            self.showFollowUps(merged.followUps)
            let narration = merged.beats.map(\.say).joined(separator: " ")
            self.conversationHistory.append((userTranscript: question, assistantResponse: narration))
            self.chatStore?.recordTurn(question: question, source: .voice, answer: narration, card: nil, chips: ["explained: \(name)"], screenshots: [])
        }
    }

    // MARK: Simpler, deeper

    func explainAgain(_ depth: ExplainDepth, from session: ExplainSession) {
        guard var origin = session.origin, let spec = session.finalSpec, session.window.model.working == nil else { return }
        session.window.model.working = depth.rawValue
        let narration = spec.beats.map(\.say).joined(separator: " ")
        let previous = origin.brainRequest
        // The screen mark is already drawn: the new explanation lives in the window, so one screenshot is enough.
        origin.brainRequest = previous.with(userTranscript: previous.userTranscript + "\n\n" + depth.instruction(languageName: languageName(session)),
                                            screenCaptures: Array(previous.screenCaptures.prefix(1)),
                                            conversationHistory: previous.conversationHistory + [(userTranscript: origin.question, assistantResponse: narration)])
        session.retire()
        explainTask?.cancel()
        explainer.resetForNext(title: spec.title)
        voiceState = .processing
        LunoLog.note(LunoLog.router, "router", "explain \(depth.rawValue)", detail: origin.question)
        explainTask = Task { [weak self] in
            await self?.runExplain(origin, timer: nil)
        }
    }

    // MARK: Quiz

    func startQuiz(in session: ExplainSession) {
        guard let spec = session.finalSpec, session.window.model.working == nil else { return }
        session.player.pause()
        session.window.model.working = "quiz"
        var request = LunoBrainRequest(userTranscript: ExplainQuiz.prompt(spec: spec), screenCaptures: [], conversationHistory: [],
                                       replyLanguageCode: session.languageCode)
        request.plannerInstructions = ExplainQuiz.instructions(languageName: languageName(session))
        request.effort = "low"
        request.maxOutputTokens = 1200
        Task { [weak self, weak session] in
            guard let self, let session else { return }
            let reply = try? await self.brainRouter.complete(request)
            guard self.explainSession === session else { return }
            session.window.model.working = nil
            guard let reply, let quiz = ExplainQuiz.parse(reply.text, partIDs: Set(spec.parts.map(\.id))) else {
                session.window.flashNotice("Couldn't make a quiz this time")
                return
            }
            session.window.model.quiz = ExplainQuizProgress(quiz: quiz)
            self.askCurrentQuestion(in: session)
        }
    }

    private func askCurrentQuestion(in session: ExplainSession) {
        guard let question = session.window.model.quiz?.current else { return }
        session.window.point(at: question.part)
        walkthroughSay(question.prompt)
    }

    func answerQuiz(_ choice: Int, in session: ExplainSession) {
        guard var progress = session.window.model.quiz, let question = progress.current, progress.chosen == nil else { return }
        let right = progress.choose(choice)
        session.window.model.quiz = progress
        session.sounds?.play(right ? .quizRight : .quizWrong)
        walkthroughSay(ExplainQuizProgress.feedback(right: right, why: question.why, languageCode: session.languageCode))
    }

    func nextQuizQuestion(in session: ExplainSession) {
        guard var progress = session.window.model.quiz else { return }
        if progress.isFinished {
            session.window.model.quiz = nil
            session.window.point(at: nil)
            return
        }
        progress.advance()
        session.window.model.quiz = progress
        if progress.isFinished {
            session.window.point(at: nil)
            walkthroughSay(ExplainQuizProgress.summary(score: progress.score, of: progress.quiz.questions.count, languageCode: session.languageCode))
        } else {
            askCurrentQuestion(in: session)
        }
    }

    // MARK: Save

    func saveExplanation(_ format: ExplainSaveFormat, from session: ExplainSession) {
        guard let spec = session.finalSpec, session.window.model.working == nil else { return }
        let window = session.window
        switch format {
        case .png:
            guard let image = window.currentImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil),
                  let captioned = ExplainSave.captioned(NSImage(cgImage: image, size: .zero), caption: "", title: spec.title),
                  let data = ExplainSave.pngData(captioned) else { window.flashNotice("Couldn't make the picture"); return }
            guard let url = ExplainSave.chooseDestination(.png, title: spec.title) else { return }
            do {
                try data.write(to: url, options: .atomic)
                session.sounds?.play(.saved)
                window.flashNotice("Saved \(url.lastPathComponent)")
            }
            catch { window.flashNotice("Couldn't save: \(error.localizedDescription)") }
        case .gif, .mp4:
            guard let url = ExplainSave.chooseDestination(format, title: spec.title) else { return }
            window.model.working = "save"
            let frames = exportFrames(spec, session: session)
            let sarvam = speechOutput.sarvam
            Task { [weak window, weak session] in
                do {
                    if format == .gif {
                        guard let data = ExplainSave.gif(frames) else { throw CocoaError(.fileWriteUnknown) }
                        try data.write(to: url, options: .atomic)
                    } else {
                        // The narration as it was heard, the effects under it, each picture held for its sentence.
                        let narration = await ExplainSoundtrack.narration(for: spec.beats, languageCode: session?.languageCode, sarvam: sarvam)
                        let mix = ExplainSoundtrack.mix(beats: spec.beats, narration: narration)
                        let timed = ExplainSoundtrack.retime(frames, beatDurations: mix.beatDurations)
                        try await ExplainSave.mp4(timed, audio: mix.samples, to: url)
                    }
                    session?.sounds?.play(.saved)
                    window?.model.working = nil
                    window?.flashNotice("Saved \(url.lastPathComponent)")
                } catch {
                    window?.model.working = nil
                    window?.flashNotice("Couldn't save: \(error.localizedDescription)")
                }
            }
        case .notes:
            let picture = window.currentImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil).flatMap { ExplainSave.jpegData($0, quality: 0.75) }
            let html = ExplainSave.notesHTML(title: spec.title, picture: picture, beats: spec.beats.map(\.say), sources: window.model.sources)
            let outcome = AppleScriptRunner.run(ExplainSave.notesScript(title: spec.title, html: html), app: "Notes")
            if let failure = outcome.failure {
                toasts.show(.error, failure.summary, detail: failure.detail)
            } else {
                session.sounds?.play(.saved)
                window.flashNotice("Added to Notes")
            }
        }
    }

    /// The beats as frames: replayed on a fresh 3D scene, or the window's picture with each caption.
    private func exportFrames(_ spec: SceneSpec, session: ExplainSession) -> [ExplainFrame] {
        let viewSize = session.window.sceneView.bounds.size
        let aspect = viewSize.width > 0 ? viewSize.height / viewSize.width : 0.75
        if spec.visual == .model3d, session.scene != nil {
            return ExplainSave.frames(of: spec, size: CGSize(width: ExplainSave.exportWidth, height: (ExplainSave.exportWidth * aspect).rounded()))
        }
        if let board = session.board {
            return ExplainSave.frames(of: board, size: CGSize(width: 720, height: (720 * aspect).rounded()))
        }
        let still = session.window.currentImage()
        return ExplainSave.frames(beats: spec.beats, title: spec.title) { _ in still }
    }

    // MARK: From the chat

    /// A saved explanation, played again in the window (no screen marks: the screen has moved on).
    func playExplanation(_ record: ExplainRecord) {
        guard let spec = record.spec() else {
            toasts.show(.error, "This explanation can't be opened again")
            return
        }
        closeExplainer()
        let mouse = NSEvent.mouseLocation
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main else { return }
        let busy = WindowLayoutManager.shared.busyRegion()
        let languageName = ExplainInstructions.languageName(for: record.languageCode, transcript: spec.title)
        var request = LunoBrainRequest(userTranscript: "Explain: \(spec.title)", screenCaptures: [], conversationHistory: [],
                                       replyLanguageCode: record.languageCode)
        request.plannerInstructions = ExplainInstructions.system(languageName: languageName, visualHint: spec.visual)
        request.effort = "low"
        request.maxOutputTokens = ExplainRequest.maxOutputTokens
        let session = ExplainSession(speaker: speechOutput, languageCode: record.languageCode, window: explainer, screen: screen,
                                     busy: busy, screenPointer: explainPointer, sounds: explainSounds)
        session.origin = ExplainOrigin(question: spec.title, languageCode: record.languageCode, brainRequest: request, screen: screen, busy: busy)
        explainSession = session
        wireExplainFollowUps(session)
        session.onFirstBeat = { [weak self] in self?.voiceState = .responding }
        session.onPlaybackFinished = { [weak self, weak session] in
            guard let self, let session, self.explainSession === session, self.voiceState == .responding else { return }
            self.voiceState = .idle
        }
        session.load(spec)
    }
}

extension LunoBrainRequest {
    /// The same settings with a new question, pictures and history (the three are fixed at creation).
    func with(userTranscript: String, screenCaptures: [CompanionScreenCapture],
              conversationHistory: [(userTranscript: String, assistantResponse: String)]) -> LunoBrainRequest {
        var copy = LunoBrainRequest(userTranscript: userTranscript, screenCaptures: screenCaptures, conversationHistory: conversationHistory,
                                    replyLanguageCode: replyLanguageCode)
        copy.memoryContext = memoryContext
        copy.capabilities = capabilities
        copy.plannerInstructions = plannerInstructions
        copy.effort = effort
        copy.workerLane = workerLane
        copy.maxOutputTokens = maxOutputTokens
        return copy
    }
}
