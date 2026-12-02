//
//  sessions_more.swift
//  Prompt 12H FIX 6: five more sessions like the Roblox one: follow-ups,
//  corrections and tab references.
//

import AppKit

@MainActor
enum MoreSessions {
    /// A follow-up search keeps the topic; "close all your tabs" closes only Luno's.
    static func followUpSearch(_ kit: SessionKit) async {
        let name = "Follow-up"
        let starting = await kit.tabs().count
        await kit.step(name, 1, said: "Tell me about black holes", expected: "an answer",
                       done: { kit.manager.responseCards.currentCard != nil }) { (kit.manager.responseCards.currentCard?.markdown.contains("Black holes") == true, "") }
        await kit.step(name, 2, said: "search it on Google", expected: "searches black holes, not \"it\"", timeout: 15,
                       done: { kit.spoken.contains { $0.hasPrefix("Searching for") } && kit.brain.requests.contains { $0.plannerInstructions == WebSearchRequest.summaryInstructions } }) {
            let line = kit.spoken.first { $0.hasPrefix("Searching for") } ?? ""
            return (line.lowercased().contains("black holes"), "\"\(line)\"")
        }
        await kit.step(name, 3, said: "close all your tabs", expected: "Luno's tabs closed, the user's kept",
                       done: { kit.spoken.contains { $0.hasPrefix("Closed") } }) {
            let count = await kit.tabs().count
            return (count == starting, "tabs \(count) (started with \(starting))")
        }
    }

    /// "No, use my current tab" in the middle of a search: one apology, redone in the user's tab, then lifted.
    static func correctionMidTask(_ kit: SessionKit) async {
        let name = "Correction"
        let starting = await kit.tabs().count
        await kit.step(name, 1, said: "search Luau RemoteEvents documentation", expected: "a background agent tab", timeout: 15,
                       done: { kit.spoken.contains { $0.hasPrefix("Searching for") } }) {
            try? await Task.sleep(for: .milliseconds(1500))
            let count = await kit.tabs().count
            return (count == starting + 1, "tabs \(starting) → \(count)")
        }
        await kit.step(name, 2, said: "no, use my current tab", expected: "one apology; the search redone in the user's tab", timeout: 15,
                       done: { kit.spoken.contains { $0.hasPrefix("Sorry") } }) {
            var url = ""
            for _ in 0..<40 {
                url = await kit.activeTab()?.url ?? ""
                if url.contains("google.html") { break }
                try? await Task.sleep(for: .milliseconds(250))
            }
            let apologies = kit.spoken.filter { $0.hasPrefix("Sorry") }.count
            return (apologies == 1 && url.contains("google.html") && url.lowercased().contains("luau") && kit.manager.sessionRules(for: nil).contains(.useCurrentTab),
                    "\(apologies) apology, the user's tab is now \(url.split(separator: "/").last ?? "?")")
        }
        await kit.step(name, 3, said: "you can open new tabs again", expected: "the rule is lifted",
                       done: { !kit.spoken.isEmpty }) {
            (kit.manager.sessionRules(for: nil).isEmpty && kit.manager.currentSessionRules.isEmpty, "\"\(kit.spoken.first ?? "")\"")
        }
    }

    /// "That video tab", "the tab you opened", and a picker when it's unclear.
    static func tabReferences(_ kit: SessionKit) async {
        let name = "Tabs"
        func open(_ page: String, _ id: String, _ title: String) async -> Int {
            let tab = BrowserTabSurface(bridge: kit.bridge, taskID: id, kind: .research, title: title)
            _ = await tab.perform(.openURL("\(kit.base)/\(page)"), screenshot: false)
            await tab.finish()
            return tab.tabID ?? -1
        }
        let video = await open("video.html", "t-video", "Luau video")
        let docs = await open("search.html", "t-docs", "Luau docs")
        await kit.step(name, 1, said: "close that video tab", expected: "only the video tab closes",
                       done: { kit.spoken.contains("Closed it.") }) {
            let ids = await kit.tabs().compactMap { $0["tabId"] as? Int }
            return (!ids.contains(video) && ids.contains(docs), "")
        }
        await kit.step(name, 2, said: "close the tab you opened", expected: "the one left closes",
                       done: { kit.spoken.contains("Closed it.") }) {
            let ids = await kit.tabs().compactMap { $0["tabId"] as? Int }
            return (!ids.contains(docs) && ids == [kit.userTabID], "")
        }
        let first = await open("search.html", "t-a", "Search one")
        let second = await open("google.html", "t-b", "Search two")
        await kit.step(name, 3, said: "close the tab you opened", expected: "unclear: a picker asks which",
                       done: { kit.manager.computerTasks.isWaitingForUser }) { (kit.manager.computerTasks.isWaitingForUser, "") }
        await kit.step(name, 4, said: "the second one", expected: "the picked tab closes",
                       done: { kit.spoken.contains("Closed it.") }) {
            let ids = await kit.tabs().compactMap { $0["tabId"] as? Int }
            return (ids.count == 2 && (ids.contains(first) != ids.contains(second)), "left: \(ids.count) tabs")
        }
    }

    /// "Stop playing videos": a rule, media paused, and Luno's tabs stay silent.
    static func mediaRule(_ kit: SessionKit) async {
        let name = "Media"
        await kit.step(name, 1, said: "stop playing videos", expected: "one apology, the rule, media paused",
                       done: { kit.spoken.contains { $0.hasPrefix("Sorry") } }) {
            try? await Task.sleep(for: .milliseconds(500))
            let paused = kit.bridge.recentCommandTimes.contains { $0.command == "media.pause" }
            return (kit.manager.sessionRules(for: nil).contains(.noMedia) && paused && kit.manager.currentSessionRules.map(\.chip) == ["No videos"], "media.pause sent: \(paused)")
        }
        await kit.step(name, 2, said: "search Roblox music videos", expected: "the search tab stays silent", timeout: 15,
                       done: { kit.brain.requests.contains { $0.plannerInstructions == WebSearchRequest.summaryInstructions } }) {
            let audible = await kit.lunoTabsAudible()
            return (!audible, "Luno tab audible: \(audible)")
        }
    }

    /// A diagram for a follow-up, then "slower" and "again" in the chat.
    static func diagramFollowUps(_ kit: SessionKit) async {
        let name = "Diagram"
        await kit.step(name, 1, said: "What is photosynthesis?", expected: "an answer",
                       done: { kit.brain.requests.contains { $0.userTranscript.lowercased().contains("photosynthesis") } }) { (true, "") }
        await kit.step(name, 2, said: "draw it out", expected: "a photosynthesis diagram, on topic",
                       done: { kit.manager.diagramCards.isShowing && kit.spoken.count >= 3 }) {
            let request = kit.brain.requests.last { $0.plannerInstructions == DiagramSpec.instructions }
            return (request?.userTranscript.contains("photosynthesis") == true && kit.manager.diagramCards.spec?.title == "Photosynthesis",
                    "kind \(kit.manager.diagramCards.spec?.kind.rawValue ?? "?")")
        }
        await kit.step(name, 3, said: "slower", expected: "taught again from the start",
                       done: { kit.spoken.count >= 2 }) { (kit.spoken.first == "Photosynthesis needs three things.", "") }
        await kit.step(name, 4, said: "next", expected: "says the diagram is complete",
                       done: { !kit.spoken.isEmpty }) { (kit.spoken.first?.hasPrefix("That's the whole diagram") == true, "") }
    }
}
