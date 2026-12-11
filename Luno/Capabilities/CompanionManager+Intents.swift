//
//  CompanionManager+Intents.swift
//  Luno
//
//  Routes every voice and typed request by intent: answers and pointing stay
//  on the voice lane, everything else goes to a lane with tools. Also runs
//  the voice lane's quick [DO:] actions, resolves "him" from the chat, and
//  turns a refusal Luno doesn't mean into a retry on the tool lane.
//

import AppKit
import Combine
import Foundation

extension CompanionManager {
    /// Live sources for the capability registry (called once at start).
    func configureCapabilities() {
        // Luno's tabs survive app restarts in the extension: learn them on every connect.
        browserBridge.$connectedBrowser.removeDuplicates().sink { [weak self] browser in
            guard browser != nil else { return }
            Task { await self?.tabRegistry.refresh() }
        }.store(in: &settingsCancellables)
        // A real, answering connection (12G part 6): an open socket to a frozen Chrome doesn't count.
        capabilities.sources.browserName = { [weak self] in self?.browserBridge.isAlive == true ? self?.browserBridge.browserDisplayName : nil }
        capabilities.sources.tabCount = { [weak self] in
            self?.refreshTabCountIfStale()
            return self?.cachedTabCount
        }
        capabilities.sources.connectedApps = { [weak self] in self?.connections?.connectedApps.map(\.name) ?? [] }
        capabilities.sources.brains = { [weak self] in
            guard let self else { return [] }
            let signedIn: Bool = { if case .signedIn = self.authManager.state { return true } else { return false } }()
            return providerOrder.map { provider in
                switch provider {
                case .codex: (provider.rawValue, codexProvider.accountStatus == "ChatGPT connected")
                case .bedrock, .gemini: (provider.rawValue, signedIn)
                }
            }
        }
        agents.capabilityBlock = { [weak self] in self?.capabilities.promptBlock() }
    }

    private func refreshTabCountIfStale() {
        guard browserBridge.isConnected, Date().timeIntervalSince(tabCountRefreshed) > 20 else {
            if !browserBridge.isConnected { cachedTabCount = nil }
            return
        }
        tabCountRefreshed = Date()
        Task { [weak self] in
            guard let self, let reply = try? await browserBridge.send("tabs.list", timeout: .seconds(3)) else { return }
            cachedTabCount = (reply["tabs"] as? [Any])?.count
        }
    }

    // MARK: Referents

    func referents(for chatID: String?) -> ConversationReferents {
        referentsByChat[chatID ?? chatStore?.currentChatID ?? ""] ?? referentsByChat[""] ?? ConversationReferents()
    }

    func updateReferents(for chatID: String?, _ change: (inout ConversationReferents) -> Void) {
        var current = referents(for: chatID)
        change(&current)
        referentsByChat[chatID ?? chatStore?.currentChatID ?? ""] = current
        referentsByChat[""] = current
    }

    // MARK: Routing

    /// True when a lane with tools took the request. `forcedIntent` comes from
    /// the refusal guard (it skips classification and never escalates again).
    @discardableResult
    func routeIntent(_ transcript: String, source: ChatMessage.Source, chatID: String? = nil,
                     screens: Task<[CompanionScreenCapture], Error>? = nil, forcedIntent: Intent? = nil) -> Bool {
        // "stop the WhatsApp task", "stop everything".
        if forcedIntent == nil, computerTasks.isActive, let stop = TaskStopCommand.parse(transcript) {
            switch stop {
            case .all:
                computerTasks.stopAll()
                speakWhenFree("Stopping everything.")
            case .matching(let words):
                speakWhenFree(computerTasks.stop(matching: words) ? "Stopping that." : "I couldn't find a task called \(words).")
            }
            return true
        }
        // A message for a follow-up that had none ("send another to him" → "What should I say?").
        if forcedIntent == nil, let contact = pendingMessageRecipient {
            pendingMessageRecipient = nil
            let intent = IntentRouter.classify(transcript)
            if intent == .answer || intent == .message {
                // The answer is the message, word for word; "…, don't send it" makes it a draft.
                let (text, held) = MessageIntent.strippingTrailingHold(transcript.trimmingCharacters(in: CharacterSet(charactersIn: " .\"'“”")))
                guard !MessageIntent.isPlaceholder(text) else {
                    pendingMessageRecipient = contact
                    speakWhenFree("Tell me the exact words and I'll type them.")
                    return true
                }
                return startComputerTask(MessageIntent.goal(contact: contact.handle ?? contact.name, text: text, service: contact.app,
                                                            mode: held ? .draft : .send, source: .dictated), source: source, chatID: chatID)
            }
        }
        // "send that to Rahul", "make it shorter", "do the same on …": something Luno made this session (Prompt 12J).
        if forcedIntent == nil, routeArtifactReference(transcript, source: source, chatID: chatID) {
            captureTask?.cancel()
            captureTask = nil
            voiceState = .idle
            return true
        }
        let referents = referents(for: chatID)
        // "Search it on Google" after a Roblox answer searches Roblox, not the word "it".
        let resolved = referents.resolveTopic(referents.resolve(transcript))
        // An installed app by name, or a message with its pieces: before anything else may search the web for it.
        if forcedIntent == nil, pendingMessageRecipient == nil, routeAppOrMessage(resolved, source: source, chatID: chatID) {
            LunoLog.note(LunoLog.router, "router", "intent app or message", detail: resolved)
            return true
        }
        let intent = forcedIntent ?? IntentRouter.classify(resolved)
        LunoLog.note(LunoLog.router, "router", "intent \(intent.name)\(resolved == transcript ? "" : " (resolved a pronoun)")\(forcedIntent == nil ? "" : " · forced by the refusal guard")", detail: resolved)
        guard intent.needsTools, intent != .circleQuery else { return false }
        if intent == .systemSetting { return routeSystemCommand(resolved, source: source, chatID: chatID) }

        captureTask?.cancel()
        captureTask = nil
        voiceState = .idle
        if let blocker = capabilities.blocker(for: intent) {
            speakWhenFree("I can't do that right now: \(blocker).")
            return true
        }
        if let toolLaneObserver {
            toolLaneObserver(intent, resolved)
            return true
        }
        switch intent {
        case .message:
            if WhatsAppRequest.parse(resolved) != nil { return startComputerTask(resolved, source: source, chatID: chatID) }
            if let contact = referents.contact, resolved != transcript {
                // "Send another to him": who is known, what isn't.
                pendingMessageRecipient = contact
                speakWhenFree("What should I send \(contact.name)?")
                return true
            }
            return startComputerTask(resolved, source: source, chatID: chatID)
        case .appTask:
            if OnScreenAnswering.wants(resolved) {
                // The quiz is on the user's screen: their own tab (DOM first) when it's in Chrome, else the app in front.
                let front = ComputerController.frontApplication()?.localizedName ?? "the app in front"
                let inChrome = ["Google Chrome", "Chrome", "Chromium"].contains(front) && browserBridge.isConnected
                let plan = inChrome ? EnginePlan(engine: .browser, appName: "Chrome", kind: .browser, onThisPage: true)
                                    : EnginePlan(engine: .background, appName: front, kind: .operator)
                LunoLog.note(LunoLog.router, "router", "on-screen answering · \(plan.engine.rawValue) · \(front)", detail: resolved)
                return startComputerTask(OnScreenAnswering.goal(for: resolved), source: source, chatID: chatID, plan: plan)
            }
            return startComputerTask(resolved, source: source, chatID: chatID)
        case .makeFile(let format):
            return startFileTask(resolved, format: format, source: source, chatID: chatID)
        case .browserTask:
            return startBrowserTask(resolved, source: source, chatID: chatID)
        case .compare:
            guard let research = ResearchRequest.parse(resolved) else { return startBrowserTask(resolved, source: source, chatID: chatID) }
            return startCompare(research, request: resolved, source: source, chatID: chatID)
        case .insertText:
            return startInsert(transcript, source: source, chatID: chatID)
        case .job:
            // With what Luno knows right now: the front app, the user's tab, recent turns, rules and memories.
            Task { [weak self] in
                guard let self else { return }
                let situation = await self.situation(for: resolved, chatID: chatID)
                self.agents.start(task: resolved, situation: situation)
            }
            speakWhenFree("On it. I'll work on that in the background.")
            return true
        case .answer, .point, .systemSetting, .circleQuery:
            return false
        }
    }

    /// A computer task in the background (up to three at once), whatever the trigger words.
    @discardableResult
    func startComputerTask(_ goal: String, source: ChatMessage.Source, chatID: String?, plan: EnginePlan? = nil, job: TaskScheduler.Job? = nil) -> Bool {
        // Browser tabs and code jobs (compare) don't drive the Mac, so they don't need Accessibility.
        guard AXIsProcessTrusted() || plan?.engine == .browser || plan?.engine == .code else {
            speakWhenFree("To do that I need Accessibility access. Turn on Luno in System Settings, Privacy and Security, Accessibility.")
            return true
        }
        // Typed in the hub: fold it away so the ghosts and previews are visible.
        if NSRunningApplication.current.isActive {
            NotificationCenter.default.post(name: .lunoCollapseHub, object: nil)
            NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
        }
        // A custom job (web search) runs its own code; the planner gets what Luno knows right now.
        let situation = job == nil ? computerTaskSituation(for: goal, chatID: chatID) : nil
        let id = plan.map { computerTasks.start(goal: goal, plan: $0, job: job, situation: situation) } ?? computerTasks.start(goal: goal, situation: situation)
        if let id, computerTasks.tasks.first(where: { $0.id == id })?.plan.engine == .browser { browserTasksStarted += 1 }
        guard let id else {
            // No engine fits (Chrome isn't connected for a web task): a background agent does it.
            agents.start(task: goal)
            speakWhenFree("On it. I'll work on that in the background.")
            return true
        }
        computerTaskOrigins[id] = (goal, source, chatID, currentTurnTimer)
        explainDebuggingBarOnce(for: plan ?? computerTasks.tasks.first { $0.id == id }?.plan)
        return true
    }

    /// Chrome shows "Luno started debugging this browser" while an agent tab works: say why, once.
    private func explainDebuggingBarOnce(for plan: EnginePlan?) {
        guard plan?.engine == .browser, !LunoSettings.shared.toldAboutDebuggingBar else { return }
        LunoSettings.shared.toldAboutDebuggingBar = true
        toasts.show(.info, "Chrome's \u{201C}debugging this browser\u{201D} bar is Luno",
                    detail: "It shows while Luno works in its own background tab. Your tab isn't touched.")
    }

    /// Files: written and rendered by Luno itself, no app GUI. The file card
    /// opens it; the chat keeps it; "open it" later means this file.
    func startFileTask(_ request: String, format: FileFormat, source: ChatMessage.Source, chatID: String?) -> Bool {
        speakWhenFree("On it. Making the \(format.displayName).")
        let timer = currentTurnTimer
        Task {
            do {
                let url = try await fileMaker.make(request: request, format: format)
                timer?.mark(.agentLaunched, detail: "file maker \(format.rawValue)")
                fileCards.show(url)
                let place = url.deletingLastPathComponent().lastPathComponent
                let pages = fileMaker.lastCheck.map { " (\($0.components(separatedBy: " · ").first ?? $0))" } ?? ""
                let answer = "I made \(url.deletingPathExtension().lastPathComponent) as a \(format.displayName)\(pages) in \(place)."
                speakWhenFree(answer)
                chatStore?.recordFile(question: request, source: source, answer: answer, file: url, into: chatID)
                updateReferents(for: chatID) { $0.lastFile = url }
            } catch {
                LunoLog.note(LunoLog.tools, "tools", "file maker failed: \(error.localizedDescription)")
                speakWhenFree("I couldn't make that file: \(error.localizedDescription)")
            }
        }
        return true
    }

    /// The web: a plain search runs in a background tab and comes back as a
    /// summary card; anything more is a browser task with the planner. Without
    /// the extension, a background agent (with web search) does it.
    func startBrowserTask(_ request: String, source: ChatMessage.Source, chatID: String?, announces: Bool = true) -> Bool {
        let usesAgentTab = TaskScheduler.applying(sessionRules(for: chatID), to: EnginePlan(engine: .browser, appName: "Chrome", kind: .browser), goal: request).onThisPage == false
        // Also under "no chat yet": this turn's chat may only be created when its answer is recorded.
        lastWebRequestByChat[chatID ?? chatStore?.currentChatID ?? ""] = (request, usesAgentTab)
        lastWebRequestByChat[""] = (request, usesAgentTab)
        guard browserBridge.isConnected else {
            agents.start(task: request + "\n\nFinish with a short summary of what you found.")
            speakWhenFree("On it. I'll do that in the background.")
            return true
        }
        if let query = WebSearchRequest.query(in: request) {
            return startWebSearch(query, request: request, source: source, chatID: chatID, announces: announces)
        }
        if announces { speakWhenFree(usesAgentTab ? "On it. I'll do that in a background tab." : "On it, in your tab.") }
        return startComputerTask(request, source: source, chatID: chatID)
    }

    /// "Search Wispr Flow on Google": a background tab, then a summary card.
    func startWebSearch(_ query: String, request: String, source: ChatMessage.Source, chatID: String?, announces: Bool = true,
                        onSummary: ((String) -> Void)? = nil) -> Bool {
        if announces { speakWhenFree("Searching for \(query).") }
        updateReferents(for: chatID) { $0.lastTopic = query }
        let plan = EnginePlan(engine: .browser, appName: "Google", kind: .research)
        let job: TaskScheduler.Job = { [weak self] surface, item in
            guard let self else { return WebSearchRequest.failedReport(item.goal, "Luno closed.") }
            return await self.runWebSearch(query, surface: surface, item: item)
        }
        let started = startComputerTask(request, source: source, chatID: chatID, plan: plan, job: job)
        if let onSummary, let id = computerTasks.tasks.last?.id { webSearchSummaryHandlers[id] = onSummary }
        return started
    }

    // MARK: Quick actions from the voice lane

    func runQuickAction(_ action: QuickAction) {
        LunoLog.note(LunoLog.tools, "tools", "quick action \(action.kind.rawValue)", detail: action.value)
        switch action.kind {
        case .openURL:
            if let url = URL(string: action.value) { NSWorkspace.shared.open(url) }
        case .openApp:
            // Opens it in front (the user asked for it by voice), but never over a drawing or an
            // explanation: switching apps would wipe it. It comes forward once they're cleared.
            if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: action.value)
                ?? appResolver.resolve(action.value)?.url ?? AppLocator.url(forName: action.value) {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = WindowLayoutManager.shared.mayBringToFront()
                let deferred = !configuration.activates
                // The async form: a completion handler written here would be main-actor and AppKit calls it elsewhere.
                Task {
                    let app = try? await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
                    if deferred, let app { WindowLayoutManager.shared.bringForward(app) }
                }
            }
        case .system:
            if let command = SystemCommandParser.parse(action.value) {
                Task { _ = await systemControls.perform(command) }
            }
        case .search:
            // A search for an installed app's name means the app.
            if let app = appResolver.resolve(action.value) {
                openApp(app)
                return
            }
            _ = browserBridge.isConnected ? startWebSearch(action.value, request: "Search the web for \(action.value)", source: .voice, chatID: nil)
                : startBrowserTask("Search the web for: \(action.value)", source: .voice, chatID: nil)
        }
    }

    // MARK: Refusal guard

    /// The voice lane said "I can't" to something Luno can do: retry once on
    /// the tool lane with tools forced, or say the real reason.
    func escalateRefusal(_ transcript: String, source: ChatMessage.Source, chatID: String?) {
        let classified = IntentRouter.classify(referents(for: chatID).resolve(transcript))
        let forced = classified.needsTools && classified != .circleQuery ? classified : IntentRouter.forcedToolIntent(transcript)
        LunoLog.note(LunoLog.router, "router", "refusal guard: held back a refusal, retrying as \(forced.name)", detail: transcript)
        if let blocker = capabilities.blocker(for: forced) {
            speakWhenFree("I can't do that right now: \(blocker).")
            return
        }
        if !routeIntent(transcript, source: source, chatID: chatID, forcedIntent: forced) {
            speakWhenFree("I couldn't start that. The request didn't match any of my tools, so try saying what app or site to use.")
        }
    }
}

extension IntentRouter {
    /// The best tool lane for a request the voice lane refused.
    static func forcedToolIntent(_ transcript: String) -> Intent {
        if let format = fileFormat(in: transcript) { return .makeFile(format) }
        let all = Set(content(transcript))
        if !all.isDisjoint(with: messageWords) { return .message }
        if !all.isDisjoint(with: browserWords) || !all.isDisjoint(with: ["weather", "score", "news", "price", "stock", "latest", "today", "live", "current"]) {
            return .browserTask
        }
        if let first = content(transcript).first, appVerbs.contains(first) { return .appTask }
        return .job
    }
}

/// Finds an installed app by its name ("Spotify", "VS Code").
nonisolated enum AppLocator {
    static let aliases = ["vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "chrome": "Google Chrome", "settings": "System Settings",
                          "whatsapp": "WhatsApp", "music": "Music", "notes": "Notes", "finder": "Finder", "mail": "Mail", "messages": "Messages"]

    static func url(forName rawName: String) -> URL? {
        let name = aliases[rawName.lowercased()] ?? rawName
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities",
                       FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path, "/System/Library/CoreServices"]
        for folder in folders {
            let candidate = URL(fileURLWithPath: folder).appendingPathComponent(name + ".app")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        // Case-insensitive match in /Applications.
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/Applications")) ?? []
        return entries.first { $0.lowercased() == name.lowercased() + ".app" }.map { URL(fileURLWithPath: "/Applications").appendingPathComponent($0) }
    }
}
