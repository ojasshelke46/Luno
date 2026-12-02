//
//  CompanionManager+Tabs.swift
//  Luno
//
//  Prompt 12H FIX 2: the user's tab when they point at it, a background tab
//  otherwise, and corrections that stick. Runs before anything else routes a
//  request (even an answer to a task's question), because "use my current
//  window" is never an answer to "what should I open?".
//

import AppKit

extension CompanionManager {
    private func ruleKey(_ chatID: String?) -> String { chatID ?? chatStore?.currentChatID ?? "" }

    func sessionRules(for chatID: String?) -> Set<SessionRule> { sessionRulesByChat[ruleKey(chatID)] ?? sessionRulesByChat[""] ?? [] }

    /// Chips for the notch chat (current chat).
    var currentSessionRules: [SessionRule] { SessionRule.allCases.filter(sessionRules(for: nil).contains) }

    func liftSessionRule(_ rule: SessionRule, chatID: String? = nil) {
        sessionRulesByChat[ruleKey(chatID), default: []].remove(rule)
    }

    /// True when this took the request: a correction, a lifted rule, or the user's own tab.
    @discardableResult
    func routeTabRequest(_ transcript: String, source: ChatMessage.Source, chatID: String?,
                         screens: Task<[CompanionScreenCapture], Error>? = nil) -> Bool {
        if let reference = TabCloseCommand.parse(transcript), browserBridge.isConnected,
           Self.closeMeansLunosTabs(transcript, reference: reference, knownTabs: tabRegistry.cachedTabs.count, tasksStarted: browserTasksStarted) {
            closeLunoTabs(reference, request: transcript, source: source, chatID: chatID)
            return true
        }
        let change = TabTargetPolicy.ruleChange(in: transcript)
        if !change.isEmpty {
            applyRuleChange(change, transcript: transcript, source: source, chatID: chatID, screens: screens)
            return true
        }
        // "This page" in Preview or Word is a question about the screen, not the Chrome tab.
        let front = ComputerController.frontApplication()?.bundleIdentifier
        guard TabTargetPolicy.meansChromeTab(transcript, frontmostBundleID: front),
              let target = TabTargetPolicy.target(for: transcript, rules: sessionRules(for: chatID), isBrowserWork: false) else { return false }
        guard browserBridge.isConnected else {
            speakWhenFree("I can't see your Chrome tab yet: set up the Luno extension in Settings, Connections.")
            return true
        }
        // A task asking "what should I open?" was answered with "my tab": that task was the wrong tool.
        stopAgentTabTasks()
        switch target {
        case .readActiveTab:
            readActiveTab(question: transcript, source: source, chatID: chatID, screens: screens)
        case .actInActiveTab:
            lastWebRequestByChat[ruleKey(chatID)] = (transcript, false)
            speakWhenFree("On it, in your tab.")
            startComputerTask(transcript, source: source, chatID: chatID,
                              plan: EnginePlan(engine: .browser, appName: "Chrome", kind: .browser, onThisPage: true))
        case .agentTab:
            return false
        }
        return true
    }

    /// "Close the video" is about Luno's tabs when it says so, or when Luno has tabs open.
    nonisolated static func closeMeansLunosTabs(_ transcript: String, reference: TabReference, knownTabs: Int, tasksStarted: Int) -> Bool {
        if reference == .allOfLunos { return true }
        let words = TabTargetPolicy.normalized(transcript)
        if [" you ", " your ", " opened ", " luno ", " tumne "].contains(where: words.contains) { return true }
        // Naming a tab: Luno only ever closes its own, and says so when it has none like that
        // (the foreground planner pressing cmd+w in the user's tab is how 1 Dec crashed).
        if [" tab ", " tabs "].contains(where: words.contains) { return true }
        return knownTabs > 0 || tasksStarted > 0
    }

    /// Resolves and closes Luno's tabs in the background: no switching, the task in it stops first.
    func closeLunoTabs(_ reference: TabReference, request: String, source: ChatMessage.Source, chatID: String?) {
        let timer = currentTurnTimer
        Task { [weak self] in
            guard let self else { return }
            let started = ContinuousClock.now
            let tabs = await tabRegistry.refresh()
            var targets = TabCloseCommand.resolve(reference, in: tabs)
            if targets.isEmpty {
                speakWhenFree(tabs.isEmpty ? "I don't have any tabs open." : "I couldn't tell which of my tabs you mean.")
                return
            }
            if targets.count > 1, reference != .allOfLunos {
                // Ambiguous: a small picker (voice or click).
                guard let index = await computerTasks.pickOutsideTask("Which tab should I close?", options: targets.map(\.pickerLabel)),
                      targets.indices.contains(index) else { return }
                targets = [targets[index]]
            }
            for target in targets {
                if let task = computerTasks.tasks.first(where: { $0.id == target.taskID }) { computerTasks.stop(task.id) }
            }
            do {
                let closed = try await tabRegistry.close(targets)
                timer?.mark(.browserTabsClosed, detail: "\(closed) tab(s) · \(Int((ContinuousClock.now - started).components.attoseconds / 1_000_000_000_000_000 + (ContinuousClock.now - started).components.seconds * 1000)) ms")
                let line = closed == 0 ? "That tab was already closed." : closed == 1 ? "Closed it." : "Closed \(closed) tabs."
                speakWhenFree(line)
                chatStore?.recordTurn(question: request, source: source, answer: line, card: nil, chips: [], screenshots: [], into: chatID)
            } catch {
                speakWhenFree("I couldn't close it: \(browserBridge.explain(error).localizedDescription)")
            }
        }
    }

    /// Stops browser tasks working in Luno's own tabs (never one in the user's tab).
    func stopAgentTabTasks() {
        for item in computerTasks.tasks where item.plan.engine == .browser && !item.plan.onThisPage {
            computerTasks.stop(item.id)
        }
    }

    private func applyRuleChange(_ change: SessionRuleChange, transcript: String, source: ChatMessage.Source, chatID: String?,
                                 screens: Task<[CompanionScreenCapture], Error>?) {
        // The chat this belongs to exists once the turn is recorded: key the rules after that,
        // or a correction said first in a new chat would be filed under no chat.
        let preview = SessionRule.allCases.first { change.added.contains($0) }?.apology
            ?? (change.lifted.contains(.noMedia) && change.lifted.count == 1 ? "Okay, videos can play again." : "Okay, I'll use my own tabs again.")
        chatStore?.recordTurn(question: transcript, source: source, answer: preview, card: nil,
                              chips: SessionRule.allCases.filter(change.added.contains).map { "Rule: \($0.chip)" }, screenshots: [], into: chatID)
        let key = ruleKey(chatID)
        var rules = sessionRulesByChat[key] ?? sessionRulesByChat[""] ?? []
        sessionRulesByChat[""] = nil
        rules.subtract(change.lifted)
        let newlyAdded = change.added.subtracting(rules)
        rules.formUnion(change.added)
        sessionRulesByChat[key] = rules
        LunoLog.note(LunoLog.router, "router", "session rules → \(SessionRule.allCases.filter(rules.contains).map(\.rawValue))")

        if !change.lifted.isEmpty && change.added.isEmpty {
            let line = change.lifted.contains(.noMedia) && change.lifted.count == 1 ? "Okay, videos can play again." : "Okay, I'll use my own tabs again."
            speakWhenFree(line)
            return
        }
        // One apology, for the most important new rule, then do it right.
        let apology = (SessionRule.allCases.first { newlyAdded.contains($0) } ?? SessionRule.allCases.first { change.added.contains($0) })?.apology
            ?? "Okay."
        speakWhenFree(apology)
        if change.added.contains(.noMedia) {
            Task { [browserBridge] in _ = try? await browserBridge.send("media.pause", timeout: .seconds(3)) }
        }
        if change.added.contains(.useCurrentTab) || change.added.contains(.noNewTabs) {
            stopAgentTabTasks()
            // Redo the last browser request the right way; never repeat the wrong action.
            if let last = lastWebRequestByChat[key] ?? lastWebRequestByChat[""], last.usedAgentTab {
                lastWebRequestByChat[key] = (last.request, false)
                lastWebRequestByChat[""] = nil
                if !startBrowserTask(last.request, source: source, chatID: chatID, announces: false) {
                    readActiveTab(question: last.request, source: source, chatID: chatID, screens: screens)
                }
            }
        }
    }

    /// Reads the user's active tab through the extension (text, title, URL; the
    /// screen capture carries what's visible) and answers from it. Nothing opens,
    /// nothing is clicked.
    func readActiveTab(question: String, source: ChatMessage.Source, chatID: String?, screens: Task<[CompanionScreenCapture], Error>?) {
        lastWebRequestByChat[ruleKey(chatID)] = (question, false)
        let timer = currentTurnTimer
        Task { [weak self] in
            guard let self else { return }
            let started = ContinuousClock.now
            let page: [String: Any]
            do {
                page = try await browserBridge.send("tabs.readActive", ["maxChars": 15000, "screenshot": false], timeout: .seconds(8))
            } catch {
                let explained = browserBridge.explain(error)
                speakWhenFree((explained as? BrowserError)?.code == "unsupported_page"
                              ? "Chrome doesn't let me read that page. Its own pages and the Web Store are off limits." : "I couldn't read your tab: \(explained.localizedDescription)")
                return
            }
            timer?.mark(.browserTabRead, detail: "\(Int((ContinuousClock.now - started).components.seconds * 1000 + (ContinuousClock.now - started).components.attoseconds / 1_000_000_000_000_000)) ms")
            let title = page["title"] as? String ?? "", address = page["url"] as? String ?? ""
            if let url = URL(string: address) { updateReferents(for: chatID) { $0.lastURL = url } }
            let prompt = Self.activeTabPrompt(question: question, title: title, url: address, text: page["text"] as? String ?? "")
            sendTranscriptToBrainWithScreenshot(transcript: question, screens: screens ?? Task { [] }, brainPrompt: prompt,
                                                source: source, chatID: chatID)
        }
    }

    nonisolated static func activeTabPrompt(question: String, title: String, url: String, text: String) -> String {
        let cleaned = text.split(separator: "\n").map { SensitiveText.redacted(String($0)) }.joined(separator: "\n")
        return """
        \(question)

        (The user means the page open in their Chrome tab, read through the Luno extension. Answer from it; don't suggest opening anything else.
        Title: \(title)
        URL: \(url)
        Page text:
        \(String(cleaned.prefix(15000))))
        """
    }
}
