//
//  CompanionManager+Messaging.swift
//  Luno
//
//  "Open WhatsApp" opens the installed app; "WhatsApp Rahul good morning"
//  sends through the app the user prefers (Settings → Apps), with the
//  contact matched in Contacts ("राहुल" = "Rahul"). Only missing pieces are
//  asked for, one short question at a time.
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
                let parsed = MessageSlots.parse("message " + reply, knownNames: ContactDirectory.shared.names())
                pending.contact = parsed?.contact ?? MessageSlots.cleanName(reply)
                if pending.text == nil { pending.text = parsed?.text }
            } else {
                pending.text = reply
            }
            return handleMessage(pending, source: source, chatID: chatID)
        }
        if let app = appResolver.openRequest(transcript) {
            openApp(app)
            return true
        }
        if let slots = MessageSlots.parse(transcript, knownNames: ContactDirectory.shared.names()) {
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
                Task { [weak self] in
                    guard let self else { return }
                    guard let index = await self.computerTasks.pickOutsideTask("Which \(spoken)?", options: options), options.indices.contains(index) else {
                        self.speakWhenFree("Okay, I won't send it.")
                        return
                    }
                    slots.contact = options[index]
                    self.handleMessage(slots, source: source, chatID: chatID)
                }
                return true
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
            speakWhenFree("What should I say to \(slots.contact ?? "them")?")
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
        LunoLog.note(LunoLog.router, "router", "message via \(plan.appName) (\(plan.engine)) · to \(slots.contact ?? slots.phone ?? "?")")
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
}
