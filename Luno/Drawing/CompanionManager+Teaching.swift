//
//  CompanionManager+Teaching.swift
//  Luno
//
//  Voice controls for an explanation drawn on screen: "next", "again",
//  "slower", "clear" and "explain this part" (the mouse says which part; a
//  circle with the talk shortcut works too, through Circle to Search). And
//  "Redraw?" after the content under the drawings changed.
//

import AppKit

extension CompanionManager {
    /// True when the press was a teaching command and has been handled.
    func routeTeachingCommand(_ transcript: String, screens: Task<[CompanionScreenCapture], Error>) -> Bool {
        guard !walkthroughSession.isActive, let command = TeachingCommand.parse(transcript) else { return false }
        if command == .clear {
            guard !screenDrawings.marks.isEmpty else { return false }
            captureTask = nil
            voiceState = .idle
            screenDrawings.clear()
            return true
        }
        // A generated diagram is the explanation in progress: its own steps.
        if routeDiagramCommand(command) {
            captureTask = nil
            voiceState = .idle
            return true
        }
        guard let session = teachingSession, session.isRecent else { return false }
        LunoLog.note(LunoLog.router, "router", "teaching command \(command)", detail: transcript)
        captureTask = nil
        voiceState = .idle
        switch command {
        case .again: replayTeaching(session, pace: 1)
        case .slower: replayTeaching(session, pace: 0.75)
        case .next: nextTeachingStep(session, screens: screens)
        case .explainThisPart: explainPartUnderMouse(session, screens: screens)
        case .clear: break
        }
        return true
    }

    /// Speaks the explanation again from `fromStep`, each step's drawings appearing with its sentence.
    func replayTeaching(_ session: TeachingSession, pace: Double, fromStep: Int = 0) {
        currentResponseTask?.cancel()
        currentResponseTask = nil
        if screenDrawings.marks.isEmpty {
            // Expired or cleared: draw them again from the record.
            screenDrawings.beginQuestion()
            for drawing in session.drawings { screenDrawings.draw(drawing, captures: session.captures, revealed: false) }
        } else {
            screenDrawings.continueQuestion()
        }
        screenDrawings.restartTeaching()
        if fromStep > 0 { screenDrawings.reveal(step: fromStep - 1) }
        let remaining = Array(session.sentences.enumerated().dropFirst(fromStep))
        guard !remaining.isEmpty else {
            screenDrawings.finishTeaching()
            return
        }
        if let spokenLineObserver {
            // Harnesses: reveal in order without audio.
            for (step, sentence) in remaining {
                screenDrawings.reveal(step: step)
                spokenLineObserver(sentence)
            }
            screenDrawings.finishTeaching()
            return
        }
        speechOutput.begin(languageCode: lastSpokenLanguageCode, pace: pace) { [weak self] _ in
            self?.voiceState = .responding
        } onFinished: { [weak self] in
            guard let self else { return }
            screenDrawings.finishTeaching()
            voiceState = .idle
            scheduleTransientHideIfNeeded()
        }
        for (step, sentence) in remaining {
            speechOutput.enqueue(sentence) { [weak self] in
                self?.screenDrawings.reveal(step: step)
                self?.screenDrawings.replay(step: step)
            }
        }
        speechOutput.finishText()
    }

    /// Mid-explanation: skip to the next step. At the end: ask for one more step, drawn on top.
    func nextTeachingStep(_ session: TeachingSession, screens: Task<[CompanionScreenCapture], Error>) {
        if let current = screenDrawings.currentStep, current + 1 < session.sentences.count {
            replayTeaching(session, pace: 1, fromStep: max(current + 1, 0))
            return
        }
        sendTranscriptToBrainWithScreenshot(transcript: "next", screens: Task { session.captures }, brainPrompt: session.continuationPrompt(),
                                            source: session.source, chatID: session.chatID, keepsDrawings: true)
    }

    /// "Explain this part": the part under the mouse, on this press's screenshot.
    func explainPartUnderMouse(_ session: TeachingSession, screens: Task<[CompanionScreenCapture], Error>) {
        let mouse = NSEvent.mouseLocation
        let nearMark = screenDrawings.markNearest(globalAppKitPoint: mouse)
        let markName = nearMark?.target ?? nearMark?.label
        Task {
            let fresh = (try? await screens.value) ?? []
            let captures = fresh.isEmpty ? session.captures : fresh
            guard let index = captures.firstIndex(where: { $0.displayFrame.contains(mouse) }) ?? captures.indices.first else { return }
            let capture = captures[index]
            let local = CGPoint(x: mouse.x - capture.displayFrame.minX, y: capture.displayFrame.maxY - mouse.y)
            let pixel = DrawingGeometry.pixel(ofDisplayPoint: local,
                                              pixelSize: CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels),
                                              displaySize: capture.displayFrame.size)
            sendTranscriptToBrainWithScreenshot(transcript: "explain this part", screens: Task { captures },
                                                brainPrompt: session.zoomPrompt(screenNumber: index + 1, pixel: pixel, near: markName),
                                                source: session.source, chatID: session.chatID)
        }
    }

    /// "Redraw?": the same question on a fresh screenshot.
    func redrawLastExplanation() {
        guard let session = teachingSession else { return }
        LunoLog.note(LunoLog.router, "router", "redraw after the content changed", detail: session.transcript)
        let (_, screens) = prepareBrainTurn()
        sendTranscriptToBrainWithScreenshot(transcript: session.transcript, screens: screens, brainPrompt: session.transcript + DrawingRequest.nudge,
                                            recordsHistory: false, source: session.source, chatID: session.chatID)
    }
}
