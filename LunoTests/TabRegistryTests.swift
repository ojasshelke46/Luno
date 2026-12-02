//
//  TabRegistryTests.swift
//  LunoTests
//
//  Prompt 12H FIX 3: "close the video tab you opened", "that YouTube tab",
//  "close all your tabs" resolve against the tabs Luno opened, never the user's.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct TabRegistryTests {
    let now = Date(timeIntervalSince1970: 100_000)
    var tabs: [LunoTab] {
        [LunoTab(tabID: 11, title: "Roblox Creator Updates", url: "https://create.roblox.com/updates", purpose: "Search the web for roblox",
                 taskID: "task-a", isPlayingMedia: false, openedAt: now - 300),
         LunoTab(tabID: 12, title: "(75) Roblox Just Made Luau So Much Cleaner - YouTube", url: "https://www.youtube.com/watch?v=x",
                 purpose: "Open a main tab on my", taskID: "task-b", isPlayingMedia: true, openedAt: now - 120),
         LunoTab(tabID: 13, title: "Luau documentation", url: "https://luau.org/", purpose: "look up Luau docs",
                 taskID: "task-c", isPlayingMedia: false, openedAt: now - 30)]
    }

    @Test func closeCommandsAreRecognised() {
        #expect(TabCloseCommand.parse("Close the video tab you opened") == .described(["video"]))
        #expect(TabCloseCommand.parse("Close this video, happy.") == .described(["video"]))
        #expect(TabCloseCommand.parse("close that YouTube tab") == .described(["youtube"]))
        #expect(TabCloseCommand.parse("close all your tabs") == .allOfLunos)
        #expect(TabCloseCommand.parse("sab tabs band karo") == .allOfLunos)
        #expect(TabCloseCommand.parse("close the luau docs tab") == .described(["luau", "docs"]))
        // Not ours to resolve, or not about tabs.
        #expect(TabCloseCommand.parse("close my tab") == nil)
        #expect(TabCloseCommand.parse("close Spotify") == nil)
        #expect(TabCloseCommand.parse("what's on this tab") == nil)
    }

    @Test func referencesResolveToTheRightTab() {
        #expect(TabCloseCommand.resolve(.described(["video"]), in: tabs).map(\.tabID) == [12])
        #expect(TabCloseCommand.resolve(TabCloseCommand.parse("Close the video tab you opened")!, in: tabs).map(\.tabID) == [12])
        #expect(TabCloseCommand.resolve(.described(["youtube"]), in: tabs).map(\.tabID) == [12])
        #expect(TabCloseCommand.resolve(.described(["luau", "docs"]), in: tabs).first?.tabID == 13)
        #expect(TabCloseCommand.resolve(.allOfLunos, in: tabs).count == 3)
        // "the tab you opened" with several: all candidates, newest first, so Luno asks.
        #expect(TabCloseCommand.resolve(.described([]), in: tabs).map(\.tabID) == [13, 12, 11])
        #expect(TabCloseCommand.resolve(.described(["video"]), in: []).isEmpty)
        #expect(tabs[1].pickerLabel == "youtube.com · (75) Roblox Just Made Luau So Much Cleaner - YouTube")
    }

    @Test func closingIsLunosOnlyWhenItSaysSoOrLunoHasTabs() {
        let video = TabCloseCommand.parse("close this video")!
        #expect(!CompanionManager.closeMeansLunosTabs("close this video", reference: video, knownTabs: 0, tasksStarted: 0))
        #expect(CompanionManager.closeMeansLunosTabs("close this video", reference: video, knownTabs: 1, tasksStarted: 0))
        #expect(CompanionManager.closeMeansLunosTabs("close the video tab you opened", reference: .described([]), knownTabs: 0, tasksStarted: 0))
        #expect(CompanionManager.closeMeansLunosTabs("close all your tabs", reference: .allOfLunos, knownTabs: 0, tasksStarted: 0))
        // Naming a tab always goes to Luno's own list (it never closes the user's).
        #expect(CompanionManager.closeMeansLunosTabs("close that video tab", reference: .described(["video"]), knownTabs: 0, tasksStarted: 0))
    }

    @Test func tabsDecodeFromTheExtension() {
        let tab = LunoTab(["tabId": 12, "title": "Video", "url": "https://youtube.com/watch", "audible": true, "purpose": "x", "taskId": "t", "openedAt": 1_000_000])
        #expect(tab?.tabID == 12 && tab?.isPlayingMedia == true && tab?.looksLikeVideo == true && tab?.openedAt.timeIntervalSince1970 == 1000)
        #expect(LunoTab(["title": "no id"]) == nil)
    }
}
