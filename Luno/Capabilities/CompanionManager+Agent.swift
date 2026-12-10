//
//  CompanionManager+Agent.swift
//  Luno
//
//  Prompt 12J wiring: compare across sources (CompareSkill as a background
//  job), insert text where the user asked (TextInserter), draft-then-insert,
//  and follow-ups that point back at something Luno made ("paste it", "send
//  that", "make it shorter", "do the same on …"). Every turn records what it
//  made in the session's artifact registry, which every next turn sees.
//

import AppKit
import Foundation

/// Writing a draft that goes straight into an app: just the text, no preamble.
nonisolated enum DraftWriter {
    static let instructions = """
    You write text that Luno will put straight into the user's app or chat box. Reply with ONLY the text itself: no preamble \
    ("Here's a draft"), no quotes around it, no code fence unless the text is code, no notes after it. Use what the conversation and \
    the situation say (the screen, the selection, earlier answers) to make it specific. Write in the user's language.
    """

    static let rewriteInstructions = """
    You rewrite text for the user as asked. Reply with ONLY the rewritten text: no preamble, no quotes, no notes.
    """

    /// Strips what models add around a draft anyway.
    static func clean(_ text: String) -> String {
        var lines = text.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: "\n")
        let preamble = #"^(sure|okay|ok|certainly|of course|here('s| is)|below is)\b[^\n]{0,80}:\s*$"#
        if let first = lines.first, first.range(of: preamble, options: [.regularExpression, .caseInsensitive]) != nil { lines.removeFirst() }
        var body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("```"), body.hasSuffix("```"), body.count > 6 {
            body = String(body.dropFirst(3).dropLast(3))
            if let newline = body.firstIndex(of: "\n"), !body[..<newline].contains(" ") { body = String(body[body.index(after: newline)...]) }
            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for (open, close) in [("\u{201C}", "\u{201D}"), ("\"", "\"")] where body.hasPrefix(open) && body.hasSuffix(close) && body.count > 2 {
            body = String(body.dropFirst().dropLast())
        }
        return body
    }

    /// Whether a request asks Luno to write something (its answer is a draft, not an explanation).
    static func isDraftRequest(_ transcript: String) -> Bool {
        let words = Set(IntentRouter.content(transcript))
        let verbs: Set<String> = ["write", "draft", "compose", "prepare", "likho", "likh", "लिखो", "rewrite", "reply"]
        let things: Set<String> = ["prompt", "email", "mail", "message", "reply", "tweet", "post", "note", "letter", "caption", "bio", "summary", "paragraph", "response"]
        return !words.isDisjoint(with: verbs) && !words.isDisjoint(with: things) || words.contains("draft")
    }
}

extension CompanionManager {
    // MARK: The session's artifacts

    /// The registry for the current chat; a new chat (or 30 minutes idle, which starts one) clears it.
    func currentArtifacts() -> ArtifactRegistry {
        let chat = chatStore?.currentChatID
        if chat != artifactChatID {
            // The first turn creates its chat when it's recorded: that's the same session, not a new one.
            if artifactChatID != nil { sessionArtifacts.clear() }
            artifactChatID = chat
        }
        return sessionArtifacts
    }

    @discardableResult
    func addArtifact(_ kind: SessionArtifact.Kind, summary: String, content: String, request: String) -> SessionArtifact {
        _ = currentArtifacts()
        let artifact = sessionArtifacts.add(kind, summary: summary, content: content, request: request)
        LunoLog.note(LunoLog.router, "router", "artifact \(artifact.id) · \(kind.rawValue)", detail: summary)
        return artifact
    }

    /// After a voice answer: an answer, a table or (when it was asked for) a draft.
    func recordAnswerArtifact(transcript: String, spoken: String, card: String?) {
        let content = card ?? spoken
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let summary = ConversationReferents.topic(from: transcript) ?? TaskContract.short(transcript, 60)
        if DraftWriter.isDraftRequest(transcript) {
            addArtifact(.draftText, summary: summary, content: DraftWriter.clean(card ?? spoken), request: transcript)
        } else if let card, card.contains("|---") || card.contains("| --- |") {
            addArtifact(.table, summary: summary, content: card, request: transcript)
        } else {
            addArtifact(.answer, summary: summary, content: content, request: transcript)
        }
    }

    /// What every voice turn's brain gets about this session: what Luno made, the front window, the selection.
    func sessionContextBlock() -> String? {
        var lines: [String] = []
        if let front = Self.frontWindow() { lines.append("In front of the user: \(front.app)" + (front.title.map { " — \u{201C}\($0.prefix(120))\u{201D}" } ?? "")) }
        if let selection = Self.selectedText() { lines.append("Selected there: \u{201C}\(selection.prefix(600))\u{201D}") }
        if let artifacts = currentArtifacts().promptBlock { lines.append(artifacts) }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    // MARK: Follow-ups that point back

    /// "send that to Rahul", "make it shorter", "do the same on <another site>", "open it": true when handled.
    /// ("paste it" is the insertText intent, which resolves the same way.)
    func routeArtifactReference(_ transcript: String, source: ChatMessage.Source, chatID: String?) -> Bool {
        let registry = currentArtifacts()
        guard !registry.isEmpty, let resolution = ReferenceResolver.resolve(transcript, in: registry) else { return false }
        let artifact = resolution.artifact
        LunoLog.note(LunoLog.router, "router", "reference → \(artifact.id) (\(artifact.kind.rawValue))", detail: transcript)
        switch resolution.verb {
        case .paste(let target):
            return insertText(artifact.content, into: target, announcing: resolution.spokenChoice, request: transcript, source: source, chatID: chatID)
        case .send(let recipient):
            guard let recipient, !recipient.isEmpty else {
                // The one thing only the user knows.
                speakWhenFree("Who should I send it to?")
                return true
            }
            speakWhenFree(resolution.spokenChoice)
            let goal = "Send \(recipient) this message: \u{201C}\(artifact.content.prefix(2000))\u{201D}"
            return routeIntent(goal, source: source, chatID: chatID, forcedIntent: .message)
        case .rewrite(let instruction):
            rewrite(artifact, instruction: instruction, request: transcript, source: source, chatID: chatID)
            return true
        case .repeatOn(let place):
            speakWhenFree(resolution.spokenChoice)
            let goal = artifact.request + " on " + place
            if !routeIntent(goal, source: source, chatID: chatID) { speakWhenFree("I couldn't start that on \(place).") }
            return true
        case .open:
            let target = artifact.content.hasPrefix("/") ? URL(fileURLWithPath: artifact.content) : URL(string: artifact.content)
            guard let target else { return false }
            speakWhenFree(resolution.spokenChoice)
            NSWorkspace.shared.open(target)
            return true
        }
    }

    private func rewrite(_ artifact: SessionArtifact, instruction: String, request: String, source: ChatMessage.Source, chatID: String?) {
        speakWhenFree("Rewriting it.")
        Task { [weak self] in
            guard let self else { return }
            var brainRequest = LunoBrainRequest(userTranscript: "Rewrite this as asked (\u{201C}\(instruction)\u{201D}):\n\n\(artifact.content)",
                                                screenCaptures: [], conversationHistory: [])
            brainRequest.plannerInstructions = DraftWriter.rewriteInstructions
            brainRequest.effort = "low"
            guard let (text, _) = try? await brainRouter.complete(brainRequest) else {
                speakWhenFree("I couldn't rewrite it just now.")
                return
            }
            let rewritten = DraftWriter.clean(text)
            addArtifact(.draftText, summary: artifact.summary, content: rewritten, request: request)
            responseCards.show(question: request, markdown: rewritten)
            speakWhenFree("Here it is. Say \u{201C}paste it\u{201D} and where, and I'll put it there.")
            chatStore?.recordTurn(question: request, source: source, answer: "Rewrote it.", card: rewritten, chips: ["rewrote \(artifact.summary)"],
                                  screenshots: [], into: chatID)
        }
    }

    // MARK: Insert and draft-then-insert

    /// "paste it", "paste it in the <app> chat", "<draft something> and paste it in <app>".
    func startInsert(_ transcript: String, source: ChatMessage.Source, chatID: String?) -> Bool {
        if let draft = DraftAndInsertRequest.parse(transcript) {
            return startDraftAndInsert(draft, request: transcript, source: source, chatID: chatID)
        }
        guard let insert = InsertRequest.parse(transcript) else { return false }
        let registry = currentArtifacts()
        if let resolution = ReferenceResolver.resolve(transcript, in: registry), case .paste = resolution.verb {
            return insertText(resolution.artifact.content, into: insert.target, announcing: resolution.spokenChoice, request: transcript, source: source, chatID: chatID)
        }
        if let latest = registry.latest([.draftText, .table, .prices, .answer]) {
            return insertText(latest.content, into: insert.target, announcing: ReferenceResolver.spoken(.paste(insert.target), latest),
                              request: transcript, source: source, chatID: chatID)
        }
        // Before the registry existed in this chat: the last answer is still "it".
        if let last = conversationHistory.last?.assistantResponse, !last.isEmpty {
            return insertText(last, into: insert.target, announcing: "Pasting my last answer \(insert.target == .focused ? "where your cursor is" : "into \(insert.target.spoken)").",
                              request: transcript, source: source, chatID: chatID)
        }
        // The only question allowed here: there's nothing at all to paste.
        speakWhenFree("There's nothing from me to paste yet. What should I write?")
        return true
    }

    func startDraftAndInsert(_ draft: DraftAndInsertRequest, request: String, source: ChatMessage.Source, chatID: String?) -> Bool {
        speakWhenFree("Writing it now.")
        let situation = situationSnapshot(for: request, chatID: chatID)
        let history = conversationHistory
        Task { [weak self] in
            guard let self else { return }
            let context = await situation.value
            var brainRequest = LunoBrainRequest(userTranscript: "Write: \(draft.instruction)\n\nThe user's words: \u{201C}\(request)\u{201D}\n\n\(context)",
                                                screenCaptures: [], conversationHistory: history)
            brainRequest.plannerInstructions = DraftWriter.instructions
            brainRequest.effort = "low"
            guard let (text, _) = try? await brainRouter.complete(brainRequest) else {
                speakWhenFree("I couldn't write it just now: the brain didn't answer.")
                return
            }
            let written = DraftWriter.clean(text)
            let artifact = addArtifact(.draftText, summary: TaskContract.short(draft.instruction, 60), content: written, request: request)
            _ = insertText(written, into: draft.target, announcing: nil, request: request, source: source, chatID: chatID, drafted: artifact)
        }
        return true
    }

    private func situationSnapshot(for request: String, chatID: String?) -> Task<String, Never> {
        Task { [weak self] in await self?.situation(for: request, chatID: chatID) ?? "" }
    }

    /// Puts text where asked, never submitting, and says where it went.
    @discardableResult
    func insertText(_ text: String, into target: InsertTarget, announcing: String?, request: String, source: ChatMessage.Source,
                    chatID: String?, drafted: SessionArtifact? = nil) -> Bool {
        if let announcing { speakWhenFree(announcing) }
        let started = Date()
        let contract = TaskContract.make(goal: request, kind: .insertText)
        Task { [weak self] in
            guard let self else { return }
            let outcome = await textInserter.insert(text, into: target)
            var trace = TaskTrace(goal: request, route: "insert · \(outcome.method)", contract: contract, startedAt: started)
            trace.steps.append(TaskTrace.Step(number: 1, atMs: Int(Date().timeIntervalSince(started) * 1000), call: "insert_text → \(target.spoken)",
                                              saw: "", url: nil, screenshots: 0, result: outcome.message, succeeded: outcome.inserted, planMs: 0,
                                              actMs: Int(Date().timeIntervalSince(started) * 1000), provider: nil, inputChars: 0, outputChars: 0,
                                              estimatedTokens: 0, stuck: nil, recovery: nil, note: outcome.verified ? "read back" : nil))
            trace.finishedAt = Date()
            trace.outcome = outcome.inserted ? "done" : "failed"
            trace.stopReason = outcome.inserted ? "inserted (not sent)" : outcome.message
            let spoken = drafted != nil && outcome.inserted ? "I wrote it and put it in \(outcome.place). I didn't send it." : outcome.message
            trace.spoken = spoken
            TraceStore.shared.save(trace)
            speakWhenFree(spoken)
            var chips = [outcome.inserted ? "inserted into \(outcome.place)" : "couldn't insert"]
            if drafted != nil { chips.insert("drafted", at: 0) }
            chatStore?.recordTurn(question: request, source: source, answer: spoken, card: drafted.map { _ in text }, chips: chips, screenshots: [], into: chatID)
            conversationHistory.append((userTranscript: request, assistantResponse: spoken + (drafted.map { _ in "\n" + text } ?? "")))
            if conversationHistory.count > 10 { conversationHistory.removeFirst(conversationHistory.count - 10) }
        }
        return true
    }

    // MARK: Compare across sources

    /// "cheapest <thing>", "compare <thing> prices everywhere": many sources at once, in the background.
    func startCompare(_ research: ResearchRequest, request: String, source: ChatMessage.Source, chatID: String?) -> Bool {
        speakWhenFree("On it. I'll check at least \(research.minimumSources) places in the background.")
        updateReferents(for: chatID) { $0.lastTopic = research.subject }
        let plan = EnginePlan(engine: .code, appName: "Compare", kind: .research)
        let job: TaskScheduler.Job = { [weak self] _, item in
            guard let self else { return WebSearchRequest.failedReport(item.goal, "Luno closed.") }
            return await self.runCompare(research, item: item)
        }
        return startComputerTask(request, source: source, chatID: chatID, plan: plan, job: job)
    }

    func runCompare(_ research: ResearchRequest, item: TaskScheduler.TaskItem) async -> ComputerTaskRunner.Report {
        let started = ContinuousClock.now
        let contract = TaskContract.make(goal: item.goal, kind: .compare, region: research.region)
        computerTasks.setPlanLines(item.id, contract.notchLines)
        var trace = TaskTrace(goal: item.goal, route: browserBridge.isConnected ? "compare · background tabs" : "compare · direct fetch", contract: contract)
        let skill = CompareSkill()
        skill.bridge = browserBridge.isConnected ? browserBridge : nil
        skill.brain = { [weak self] request in
            guard let self else { throw CancellationError() }
            return try await self.brainRouter.complete(request)
        }
        skill.onProgress = { [weak self] done, activity in self?.computerTasks.progress(item.id, step: done + 1, activity: activity) }
        var steps: [TaskTrace.Step] = []
        skill.onStep = { steps.append($0) }
        let result = await skill.run(research)
        trace.steps = steps
        trace.sources = result.records.map { "\($0.source): \($0.status.rawValue)" }

        let card = result.markdown
        responseCards.show(question: item.goal, markdown: card)
        let origin = computerTaskOrigins[item.id]
        let found = result.ranked.count
        var spoken = result.spokenLine
        if result.sourcesChecked < research.minimumSources {
            spoken += " Only \(result.sourcesChecked) of the \(research.minimumSources) places I aimed for could be checked."
        }
        chatStore?.recordTurn(question: item.goal, source: origin?.source ?? .voice, answer: spoken, card: card,
                              chips: ["checked \(result.sourcesChecked) sources", "\(found) with a price"], screenshots: [], into: origin?.chatID)
        addArtifact(.table, summary: "\(research.subject) prices", content: card, request: item.goal)
        if !result.ranked.isEmpty {
            let lines = result.ranked.map { "\($0.source): \(CompareResult.money($0.price, $0.currency)) — \($0.title) — \($0.url)" }
            addArtifact(.prices, summary: "\(research.subject) prices (\(found))", content: lines.joined(separator: "\n"), request: item.goal)
        }
        for record in result.ranked.prefix(3) { addArtifact(.page, summary: "\(record.source) listing", content: record.url, request: item.goal) }
        conversationHistory.append((userTranscript: item.goal, assistantResponse: spoken + "\n" + card))
        if conversationHistory.count > 10 { conversationHistory.removeFirst(conversationHistory.count - 10) }

        let outcome: ComputerTaskRunner.Report.Outcome = result.cheapest == nil ? .failed
            : result.sourcesChecked >= research.minimumSources ? .done : .partial
        trace.finishedAt = Date()
        trace.outcome = ComputerTaskRunner.outcomeName(outcome)
        trace.stopReason = "checked \(result.sourcesChecked) sources (\(found) with a usable price; target \(research.minimumSources))"
        trace.spoken = spoken
        TraceStore.shared.save(trace)
        let records = result.records.enumerated().map { index, record in
            ComputerStepRecord(number: index + 1, action: "source", summary: "\(record.source): \(record.price.map { CompareResult.money($0, record.currency) } ?? record.status.rawValue)",
                               succeeded: record.status == .found, detail: record.note)
        }
        var report = ComputerTaskRunner.Report(goal: item.goal, outcome: outcome, spoken: spoken, steps: records, thumbnails: [:], lane: .slow,
                                               providers: [], elapsed: ContinuousClock.now - started)
        report.traceID = trace.id
        return report
    }
}

extension String {
    /// nil for an empty string (joins of optional context blocks).
    nonisolated var nilIfEmpty: String? { isEmpty ? nil : self }
}
