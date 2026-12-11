//
//  CompanionManager+Messaging.swift
//  Luno
//
//  "Open WhatsApp" opens the installed app; "WhatsApp Rahul good morning"
//  sends through the app the user prefers (Settings → Apps), with the
//  contact matched in Contacts ("राहुल" = "Rahul"). Only missing pieces are
//  asked for, one short question at a time.
//
//  Prompt 12I bug 2: "draft", "write", "type" and "don't send" only type the
//  message; the words are the user's own, exactly, unless they asked Luno to
//  write them; words that only point at an earlier message ("send him the
//  message") are never sent: Luno asks for the exact words.
//

import AppKit

extension CompanionManager {
    /// True when the request was opening an app or sending a message, and it's handled.
    func routeAppOrMessage(_ transcript: String, source: ChatMessage.Source, chatID: String?) -> Bool {
        // The answer to "Who should I send it to?" / "What should I say?".
        if var pending = pendingMessage {
            pendingMessage = nil
            let reply = transcript.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'“”"))
            if pending.contact == nil && pending.phone == nil {
                let saysWhatToo = [", ", ": ", " saying ", " that ", " ki ", " कि ", "\"", "“", "'"].contains(where: reply.contains)
                if pending.text == nil, saysWhatToo {
                    // "Who and what?": one answer with both ("Rahul, good morning").
                    let parsed = MessageSlots.parse("message " + reply, knownNames: ContactDirectory.shared.names())
                    pending.contact = parsed?.contact ?? MessageSlots.cleanName(reply)
                    pending.text = parsed?.text
                } else {
                    // Only "who": the whole name ("Ravi Kishan Paliwal on WhatsApp" → all three words, and the app).
                    let answer = MessageSlots.recipientAnswer(reply)
                    pending.contact = answer.contact
                    if let service = answer.service { pending.service = service }
                }
                return handleMessage(pending, source: source, chatID: chatID)
            }
            // "What should I say?"
            switch MessageSlots.textAnswer(reply, knownNames: ContactDirectory.shared.names()) {
            case .cancel:
                speakWhenFree("Okay, I won't send it.")
                return true
            case .restated(let restated):
                // The request again: its words, and its person or app when it names them.
                LunoLog.note(LunoLog.router, "router", "message answer restated the request: using its words")
                if let contact = restated.contact { pending.contact = contact }
                if let phone = restated.phone { pending.phone = phone }
                if let service = restated.service { pending.service = service }
                pending.text = restated.text
                pending.mode = restated.mode
                pending.textSource = restated.textSource
                return handleMessage(pending, source: source, chatID: chatID)
            case .newRequest:
                // Not the message: Luno drops the question and handles this like any request.
                LunoLog.note(LunoLog.router, "router", "message answer was a new request: dropped the message", detail: reply)
            case .words:
                // The answer is the message, word for word ("…, don't send it" makes it a draft).
                let (kept, held) = MessageIntent.strippingTrailingHold(reply)
                if held { pending.mode = .draft }
                guard !MessageIntent.isPlaceholder(kept) else {
                    pendingMessage = pending
                    speakWhenFree("Tell me the exact words and I'll type them.")
                    return true
                }
                pending.text = kept
                return handleMessage(pending, source: source, chatID: chatID)
            }
        }
        if let app = appResolver.openRequest(transcript) {
            openApp(app)
            return true
        }
        if var slots = MessageSlots.parse(transcript, knownNames: ContactDirectory.shared.names()) {
            // "send him …": the app the conversation was using with him.
            if slots.service == nil, let known = referents(for: chatID).contact, known.name == slots.contact,
               let service = MessageSlots.Service.allCases.first(where: { $0.displayName == known.app }) {
                slots.service = service
            }
            LunoLog.note(LunoLog.router, "router", "message request · \(slots.mode.rawValue) · \(slots.textSource.rawValue) · text \(slots.text == nil ? (slots.textWasPlaceholder ? "points at an earlier message: asking" : "missing") : "given")")
            return handleMessage(slots, source: source, chatID: chatID)
        }
        return false
    }

    /// Opens an installed app the user asked for (in front: they asked to see it).
    func openApp(_ app: InstalledApp) {
        LunoLog.note(LunoLog.router, "router", "open installed app \(app.name) (\(app.bundleID))")
        if let appOpenObserver { appOpenObserver(app); return }
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        speakWhenFree("Opening \(app.name).")
    }

    @discardableResult
    func handleMessage(_ incoming: MessageSlots, source: ChatMessage.Source, chatID: String?) -> Bool {
        var slots = incoming
        if slots.service == nil { slots.service = MessagingPreferences.defaultService(resolver: appResolver) }
        let service = slots.service!

        // Who: matched against Contacts and people messaged before.
        if let spoken = slots.contact {
            switch ContactMatcher.resolve(spoken, in: ContactDirectory.shared.names()) {
            case .one(let name):
                slots.contact = name
            case .unknown:
                break
            case .ambiguous(let options):
                // Prompt 12K: pick the best match and name it on the confirm card; ask only when nobody matches.
                // Someone the user messaged through Luno before wins a tie.
                let messagedBefore = Set(ContactDirectory.shared.extraNames())
                let chosen = options.first(where: messagedBefore.contains) ?? options[0]
                LunoLog.note(LunoLog.router, "router", "contact \(spoken): \(options.count) close matches; picked \(chosen), the card names it")
                slots.contact = chosen
            }
        }

        // Ask only for what's missing.
        switch (slots.contact == nil && slots.phone == nil, slots.text == nil) {
        case (true, true):
            pendingMessage = slots
            speakWhenFree("Who should I message on \(service.displayName), and what should I say?")
            return true
        case (true, false):
            pendingMessage = slots
            speakWhenFree("Who should I send it to?")
            return true
        case (false, true):
            pendingMessage = slots
            // Never fill the words in from older chat: ask for them.
            speakWhenFree(slots.textWasPlaceholder ? "What exactly should I say to \(slots.contact ?? "them")? I'll use your words as they are."
                                                   : "What should I say to \(slots.contact ?? "them")?")
            return true
        case (false, false):
            break
        }

        let choice = MessagingPreferences.choose(service, resolver: appResolver, browserConnected: browserBridge.isConnected)
        let plan: EnginePlan
        switch choice {
        case .app(let app): plan = EnginePlan(engine: .background, appName: app.name, kind: .operator)
        case .web: plan = EnginePlan(engine: .browser, appName: "\(service.displayName) Web", kind: .operator)
        case .ask(let reason):
            speakWhenFree(reason)
            return true
        }
        // "Write a polite message saying I'm late": Luno writes the words first; the card will say so.
        if slots.textSource == .lunoWrote, let instruction = slots.text {
            Task { [weak self] in
                guard let self else { return }
                guard let written = await self.composeMessage(instruction: instruction, to: slots.contact ?? slots.phone ?? "them", service: service) else {
                    self.speakWhenFree("I couldn't write that message just now. Tell me the exact words and I'll type them.")
                    var retry = slots
                    retry.text = nil
                    retry.textSource = .dictated
                    self.pendingMessage = retry
                    return
                }
                var composed = slots
                composed.text = written
                composed.textSource = .lunoWrote
                self.startMessageTask(composed, plan: plan, choice: choice, service: service, source: source, chatID: chatID)
            }
            return true
        }
        return startMessageTask(slots, plan: plan, choice: choice, service: service, source: source, chatID: chatID)
    }

    @discardableResult
    func startMessageTask(_ slots: MessageSlots, plan: EnginePlan, choice: MessagingChoice, service: MessageSlots.Service,
                          source: ChatMessage.Source, chatID: String?) -> Bool {
        LunoLog.note(LunoLog.router, "router", "message via \(plan.appName) (\(plan.engine)) · \(slots.mode.rawValue) · \(slots.textSource.rawValue) · to \(slots.contact ?? slots.phone ?? "?")")
        updateReferents(for: chatID) {
            $0.contact = .init(name: slots.contact ?? slots.phone ?? "", handle: slots.phone, app: service.displayName)
            $0.lastMessage = slots.text
        }
        if let messagePlanObserver {
            messagePlanObserver(slots, plan, choice)
            return true
        }
        return startComputerTask(slots.goal, source: source, chatID: chatID, plan: plan)
    }

    /// The words for "a polite message saying I'm late" (one fast brain call); nil when it fails.
    func composeMessage(instruction: String, to recipient: String, service: MessageSlots.Service) async -> String? {
        if let messageComposer { return await messageComposer(instruction, recipient) }
        var request = LunoBrainRequest(userTranscript: "Recipient: \(recipient) on \(service.displayName)\nWhat to say: \(instruction)",
                                       screenCaptures: [], conversationHistory: [], replyLanguageCode: lastSpokenLanguageCode)
        request.plannerInstructions = MessageIntent.composeInstructions
        request.effort = "low"
        guard let reply = try? await brainRouter.complete(request) else { return nil }
        let text = reply.text.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”"))
        return text.isEmpty ? nil : String(text.prefix(1000))
    }
}
