//
//  CompanionManager+Circle.swift
//  Luno
//
//  Circle to Search on the talk shortcut: hold, circle something (and say
//  "what is this?" or nothing), release. The answer goes to a card next to
//  the circle, spoken briefly, and into the chat and memory like any turn.
//

import AppKit
import Combine

extension CompanionManager {
    func beginCircleIfEnabled(screens: Task<[CompanionScreenCapture], Error>) {
        // The ink records on every press: Explain Mode reads "this" from it (12L).
        // Circle to Search only acts on a circle when it's turned on.
        if LunoSettings.shared.circleToSearch {
            warnAboutVoiceOverIfNeeded()
            circleTurnScreens = screens
        }
        circles.begin()
    }

    /// Control + Option is VoiceOver's key: say so once, and where to change Luno's.
    private func warnAboutVoiceOverIfNeeded() {
        guard !warnedAboutVoiceOver, NSWorkspace.shared.isVoiceOverEnabled, LunoSettings.shared.talkShortcut == .controlOption else { return }
        warnedAboutVoiceOver = true
        toasts.show(.info, "Control + Option is also VoiceOver's key",
                    detail: "Pick another talk and circle shortcut in Settings, Shortcuts, so they don't clash.")
    }

    func finishCircleGesture() {
        guard circles.isTracking else { return }
        guard let path = circles.end(), let screens = circleTurnScreens else {
            circleTurnScreens = nil
            return
        }
        circleTurnScreens = nil
        pendingCircle = (path, screens)
        LunoLog.note(LunoLog.router, "router", "circle selection \(Int(path.bounds.width))×\(Int(path.bounds.height)) pt")
        // A silent circle never gets a transcript: ask the default question.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1800))
            guard let self, self.pendingCircle?.path == path else { return }
            self.runCircleQuery(question: nil)
        }
    }

    /// The circled area as a crop, the screen as a small picture, the text read in it, then the brain.
    func runCircleQuery(question: String?) {
        guard let pending = pendingCircle else { return }
        pendingCircle = nil
        captureTask = nil
        voiceState = .processing
        let path = pending.path
        Task {
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            guard let captures = try? await pending.screens.value, !captures.isEmpty else {
                speakWhenFree("I couldn't see the screen to look at what you circled.")
                voiceState = .idle
                return
            }
            let screenRect = captures.first.map { CircleImages.displayRectCG($0, primaryHeight: primaryHeight) }
            let rect = path.selectionRect(within: CircleImages.capture(containing: path.bounds, in: captures, primaryHeight: primaryHeight)
                .map { CircleImages.displayRectCG($0, primaryHeight: primaryHeight) } ?? screenRect)
            guard let source = CircleImages.capture(containing: rect, in: captures, primaryHeight: primaryHeight),
                  let (crop, image) = try? CircleImages.crop(rect, from: source, primaryHeight: primaryHeight),
                  let small = try? CircleImages.small(source, number: 2) else {
                speakWhenFree("I couldn't cut out what you circled.")
                voiceState = .idle
                return
            }
            let text = await Task.detached(priority: .userInitiated) { CircleImages.recognizeText(image) }.value
            circleSession = ([crop, small], text, rect)
            let model = circleCard.model
            model.question = question.flatMap { $0.isEmpty ? nil : $0 } ?? "What is this?"
            model.answer = ""
            model.circledText = text
            model.thumbnail = NSImage(cgImage: image, size: CGSize(width: image.width, height: image.height))
            model.isWorking = true
            model.savedToChat = true
            model.copied = false
            model.status = ""
            wireCircleCardActions()
            circleCard.show(beside: rect)
            askAboutCircle(question)
        }
    }

    /// One question about the open circle (the first one, Explain, Translate or a follow-up).
    func askAboutCircle(_ question: String?) {
        guard let session = circleSession else { return }
        let model = circleCard.model
        model.isWorking = true
        model.answer = ""
        currentTurnTimer = currentTurnTimer ?? LunoTurnTimer()
        circleAnswerCancellable = $streamingAnswer
            .dropFirst()
            .sink { [weak model] text in if !text.isEmpty { model?.answer = text } }
        let shown = question.flatMap { $0.isEmpty ? nil : $0 } ?? "What is this? (circled)"
        // A question about the circle goes through the ResponsePlanner like any other turn:
        // "explain this" over a circled diagram teaches with drawings. A bare circle stays a quick card.
        let asked = question.flatMap { $0.isEmpty ? nil : $0 }
        let plan = asked.map { ResponsePlanner.plan($0, screen: ScreenKind.current(), available: capabilities.availableIDs, aboutTheScreen: true) }
        if let plan { currentTurnTimer?.mark(.responsePlanned, detail: plan.summary) }
        sendTranscriptToBrainWithScreenshot(transcript: shown, screens: Task { session.captures },
                                            brainPrompt: CircleImages.prompt(question: question, text: session.text, plan: plan),
                                            showsCards: false, plan: plan) { [weak self] outcome in
            guard let self else { return }
            self.circleAnswerCancellable = nil
            model.isWorking = false
            if let outcome {
                model.answer = [outcome.spokenText, outcome.card].compactMap { $0 }.joined(separator: "\n\n")
            } else if model.answer.isEmpty {
                model.answer = "I couldn't get an answer just now."
            }
        }
    }

    private func wireCircleCardActions() {
        circleCard.onExplain = { [weak self] in self?.askAboutCircle("Explain what I circled in more detail, simply, step by step.") }
        circleCard.onTranslate = { [weak self] in
            self?.askAboutCircle("Translate the circled text into English. If it's already English, translate it into Hindi. Show the translation first.")
        }
        circleCard.onFollowUp = { [weak self] text in self?.askAboutCircle(text) }
        circleCard.onSearch = { [weak self] in
            guard let self, let session = self.circleSession else { return }
            let fromText = session.text.split(separator: "\n").prefix(2).joined(separator: " ")
            let query = String((fromText.isEmpty ? WebSearchRequest.spokenPart(of: self.circleCard.model.answer) : fromText).prefix(90))
            guard !query.isEmpty else { return }
            let model = self.circleCard.model
            model.isWorking = true
            model.answer = ""
            model.status = "Searching Google in a background tab…"
            _ = self.startWebSearch(query, request: "Search the web for \(query)", source: .voice, chatID: nil) { [weak model] card in
                model?.isWorking = false
                model?.answer = card
            }
        }
        circleCard.onSave = { [weak self] in
            guard let self else { return }
            // Circle turns are saved like any other; this opens that chat.
            self.circleCard.model.savedToChat = true
            if let chatID = self.chatStore?.currentChatID { NotificationCenter.default.post(name: .lunoOpenChat, object: chatID) }
        }
        circleCard.onClose = { [weak self] in
            self?.circles.clearHighlight()
            self?.circleSession = nil
        }
    }
}
