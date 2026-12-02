//
//  session_roblox.swift
//  Prompt 12H FIX 6: the 1 Dec session, step for step, against a local test
//  page (a fake Roblox Studio article with an autoplaying video) in the
//  user's tab. Every step must do what the table in Prompt 12H expects.
//
//  | # | Said                                              | Expected                                                  |
//  | 1 | Give me details about Roblox Studio development   | a good answer in a text card                              |
//  | 2 | Give me details and explain me through a diagram  | a Roblox Studio diagram, taught step by step              |
//  | 3 | Give me details opened on my browser's tab        | reads the user's open tab and explains it; nothing opens  |
//  | 4 | I said use the current browser main window        | one apology; the user's tab from now on                   |
//  | 5 | Close the video tab you opened                    | closed quietly in the background, "Closed it", no crash   |
//

import AppKit

@MainActor
enum RobloxSession {
    static func run(_ kit: SessionKit) async {
        let name = "Roblox"
        // Earlier that day Luno had opened a video in a tab of its own (step 5 closes it).
        let earlier = BrowserTabSurface(bridge: kit.bridge, taskID: "earlier-video", kind: .research, title: "Roblox Luau video")
        _ = await earlier.perform(.openURL("\(kit.base)/video.html"), screenshot: false)
        await earlier.finish()
        let videoTab = earlier.tabID ?? -1
        let startingTabs = await kit.tabs().count
        let cpuStart = ProcessStats.cpuSeconds(), wallStart = Date()

        await kit.step(name, 1, said: "Give me details about Roblox Studio development", expected: "an answer in a text card",
                       done: { kit.manager.responseCards.currentCard != nil }) {
            let card = kit.manager.responseCards.currentCard
            let count = await kit.tabs().count
            return (card?.markdown.contains("Roblox Studio") == true && count == startingTabs && kit.brain.plannerCalls == 0,
                    "card \"\(card?.blocks.count ?? 0) blocks\", tabs \(count)")
        }

        await kit.step(name, 2, said: "Give me details and explain me through a diagram", expected: "a Roblox Studio diagram, taught step by step",
                       done: { kit.manager.diagramCards.isShowing && kit.spoken.count >= 6 }) {
            let request = kit.brain.requests.last { $0.plannerInstructions == DiagramSpec.instructions }
            let onTopic = request?.userTranscript.contains("Roblox Studio") == true
            let taught = Array(kit.spoken.dropFirst())
            let count = await kit.tabs().count
            return (onTopic && kit.manager.diagramCards.spec?.title == "Roblox Studio development" && taught.count == 5 && count == startingTabs,
                    "on topic: \(onTopic), \(taught.count) steps spoken, tabs \(count)")
        }

        await kit.step(name, 3, said: "Give me details opened on my browser's tab", expected: "reads the user's open tab; opens nothing",
                       done: { kit.brain.requests.last?.userTranscript.contains("Page text:") == true && kit.manager.responseCards.currentCard?.markdown.contains("beginner") == true }) {
            let request = kit.brain.requests.last?.userTranscript ?? ""
            let readIt = request.contains("Roblox Studio development: a beginner's guide") && request.contains("RemoteEvents between client and server")
            let count = await kit.tabs().count
            let audible = await kit.lunoTabsAudible()
            let card = kit.manager.responseCards.currentCard
            return (readIt && count == startingTabs && !audible, "read the article: \(readIt), tabs \(count), Luno tab audible: \(audible), card: \(card?.question ?? "none") / \(card?.markdown.prefix(60) ?? "")")
        }

        await kit.step(name, 4, said: "I said use the current browser main window", expected: "one apology, the user's tab from now on",
                       done: { kit.spoken.contains { $0.hasPrefix("Sorry") } }) {
            let apologies = kit.spoken.filter { $0.hasPrefix("Sorry") }.count
            let rule = kit.manager.sessionRules(for: nil).contains(.useCurrentTab)
            let chips = kit.manager.currentSessionRules.map(\.chip)
            let count = await kit.tabs().count
            return (apologies == 1 && rule && chips.contains("Your tab only") && count == startingTabs && kit.brain.plannerCalls == 0,
                    "\(apologies) apology, rule chips \(chips), tabs \(count)")
        }

        await kit.step(name, 5, said: "Close the video tab you opened", expected: "closed quietly, \"Closed it\", no crash",
                       done: { kit.spoken.contains("Closed it.") }) {
            let remaining = await kit.tabs()
            let closed = !remaining.contains { $0["tabId"] as? Int == videoTab }
            return (closed && remaining.count == startingTabs - 1 && kit.brain.plannerCalls == 0,
                    "video tab closed: \(closed), tabs \(startingTabs) → \(remaining.count), planner calls \(kit.brain.plannerCalls)")
        }

        // The busy seconds of answering and drawing are expected; what matters is what's left running.
        let busy = (ProcessStats.cpuSeconds() - cpuStart) / Date().timeIntervalSince(wallStart) * 100
        let idleStart = ProcessStats.cpuSeconds(), idleWall = Date()
        try? await Task.sleep(for: .seconds(10))
        let idle = (ProcessStats.cpuSeconds() - idleStart) / Date().timeIntervalSince(idleWall) * 100
        print(String(format: "INFO  [Roblox] CPU while answering %.0f%% for %.1f s · idle afterwards %.1f%% · crashes: none", busy, idleWall.timeIntervalSince(wallStart), idle))
        kit.results.append(StepResult(session: name, number: 6, said: "(10 s after the session)", expected: "idle CPU < 2%, still running",
                                      passed: idle < 2, milliseconds: 10_000, notes: String(format: "idle CPU %.1f%%", idle)))
    }
}
