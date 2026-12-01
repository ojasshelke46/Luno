//
//  CompanionManager+Diagrams.swift
//  Luno
//
//  "Explain it through a diagram" when nothing on screen can be drawn on:
//  Luno asks the brain for a DiagramSpec about the topic (the previous turn's
//  topic for a follow-up), shows it in a DiagramCard and teaches it, each
//  step's boxes appearing with its spoken sentence. "Next", "again" and
//  "slower" work like drawn explanations.
//

import AppKit

/// One generated diagram and how it was asked for.
@MainActor
final class DiagramSession {
    let spec: DiagramSpec
    let question: String
    let source: ChatMessage.Source
    let chatID: String?
    let createdAt = Date()
    /// The step being spoken (or last spoken).
    var currentStep = -1
    var isRecent: Bool { Date().timeIntervalSince(createdAt) < 15 * 60 }

    init(spec: DiagramSpec, question: String, source: ChatMessage.Source, chatID: String?) {
        self.spec = spec; self.question = question; self.source = source; self.chatID = chatID
    }
}

extension CompanionManager {
    /// The conversation's topic so far, for a follow-up like "explain it through a diagram".
    func recentTopicContext(chatID: String?) -> String {
        var lines: [String] = []
        if let topic = referents(for: chatID).lastTopic { lines.append("Current topic: \(topic)") }
        for turn in conversationHistory.suffix(3) {
            lines.append("User: \(turn.userTranscript.prefix(240))")
            lines.append("Luno: \(turn.assistantResponse.prefix(500))")
        }
        return lines.joined(separator: "\n")
    }

    /// Makes a diagram about the topic and teaches it.
    func makeDiagram(for request: String, source: ChatMessage.Source, chatID: String?) {
        screenDrawings.beginQuestion()
        diagramCards.beginQuestion()
        let timer = currentTurnTimer
        speakWhenFree("Let me draw that out.")
        voiceState = .processing
        currentResponseTask?.cancel()
        currentResponseTask = Task { [weak self] in
            guard let self else { return }
            let context = recentTopicContext(chatID: chatID)
            var brainRequest = LunoBrainRequest(
                userTranscript: "Request: \(request)" + (context.isEmpty ? "" : "\n\nThe conversation so far (the topic to stay on):\n\(context)"),
                screenCaptures: [], conversationHistory: [], replyLanguageCode: lastSpokenLanguageCode)
            brainRequest.plannerInstructions = DiagramSpec.instructions
            brainRequest.effort = "low"
            let started = ContinuousClock.now
            let reply = try? await brainRouter.complete(brainRequest)
            guard !Task.isCancelled else { return }
            guard let text = reply?.text, let spec = DiagramSpec.parse(text) else {
                LunoLog.note(LunoLog.tools, "tools", "diagram maker: no usable spec; answering with a card instead")
                timer?.mark(.diagramPlanned, detail: "failed")
                voiceState = .idle
                sendTranscriptToBrainWithScreenshot(transcript: request, screens: Task { [] }, source: source, chatID: chatID,
                                                    plan: ResponsePlan(modalities: [.voice, .card], reason: "diagram fallback", override: nil, screen: .unknown))
                return
            }
            timer?.mark(.diagramPlanned, detail: "\(spec.nodes.count) boxes · \(spec.steps.count) steps · \(Self.milliseconds(since: started)) ms · \(reply?.providerName ?? "?")")
            let session = DiagramSession(spec: spec, question: request, source: source, chatID: chatID)
            diagramSession = session
            diagramCards.show(spec)
            updateReferents(for: chatID) { $0.lastTopic = spec.title }
            conversationHistory.append((request, spec.spokenText))
            if conversationHistory.count > 10 { conversationHistory.removeFirst(conversationHistory.count - 10) }
            chatStore?.recordTurn(question: request, source: source, answer: spec.spokenText, card: spec.details, chips: ["Diagram: \(spec.title)"],
                                  screenshots: [], into: chatID)
            // Wait for the card to draw (offline, well under a second) before the first box appears.
            let renderDeadline = ContinuousClock.now + .seconds(3)
            while diagramCards.renderedAt == nil, ContinuousClock.now < renderDeadline { try? await Task.sleep(for: .milliseconds(40)) }
            timer?.mark(.diagramRendered, detail: diagramCards.renderedAt == nil ? "still drawing" : "drawn")
            teachDiagram(session, pace: 1, fromStep: 0)
        }
    }

    /// Speaks the steps from `fromStep`, each step's boxes appearing as its sentence starts.
    func teachDiagram(_ session: DiagramSession, pace: Double, fromStep: Int) {
        let steps = Array(session.spec.steps.enumerated()).dropFirst(fromStep)
        if fromStep > 0 { diagramCards.reveal(step: fromStep - 1) }
        guard !steps.isEmpty else { diagramCards.finish(); return }
        if let spokenLineObserver {
            for (index, step) in steps {
                session.currentStep = index
                diagramCards.reveal(step: index)
                spokenLineObserver(step.say)
            }
            diagramCards.finish()
            return
        }
        speechOutput.begin(languageCode: lastSpokenLanguageCode, pace: pace) { [weak self] _ in
            self?.voiceState = .responding
        } onFinished: { [weak self] in
            guard let self else { return }
            if diagramSession === session, session.currentStep >= session.spec.steps.count - 1 { diagramCards.finish() }
            voiceState = .idle
            scheduleTransientHideIfNeeded()
        }
        for (index, step) in steps {
            speechOutput.enqueue(step.say) { [weak self] in
                guard let self, diagramSession === session else { return }
                session.currentStep = index
                diagramCards.reveal(step: index)
            }
        }
        speechOutput.finishText()
    }

    /// "Next", "again", "slower" while a diagram explanation is the latest thing Luno did.
    func routeDiagramCommand(_ command: TeachingCommand) -> Bool {
        guard let session = diagramSession, session.isRecent, diagramCards.isShowing else { return false }
        if let drawn = teachingSession, drawn.isRecent, drawn.startedAt > session.createdAt { return false }
        switch command {
        case .again: teachDiagram(session, pace: 1, fromStep: 0)
        case .slower: teachDiagram(session, pace: 0.75, fromStep: 0)
        case .next:
            let next = session.currentStep + 1
            if next < session.spec.steps.count { teachDiagram(session, pace: 1, fromStep: next) }
            else { speakWhenFree("That's the whole diagram. Ask me about any box.") }
        case .clear: diagramCards.close(force: true)
        case .explainThisPart: return false
        }
        return true
    }

    nonisolated static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}
