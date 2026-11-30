//
//  TaskSchedulerTests.swift
//  LunoTests
//
//  Prompt 12E Part D: which engine a task gets, direct folder tasks, plain
//  web searches, stop commands and the ghost colours.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct TaskSchedulerTests {
    @Test func enginesLeastIntrusiveFirst() {
        let folder = EnginePlanner.plan(goal: "create a folder called OJT on the Desktop", browserConnected: true, whatsAppInstalled: true)
        #expect(folder?.engine == .direct && folder?.direct == .createFolder(name: "OJT", parent: "Desktop"))
        // 12G: the installed app first, even with Chrome connected; web only when chosen in Settings → Apps or not installed.
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: true, whatsAppInstalled: true)?.engine == .background)
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: true, whatsAppInstalled: true)?.appName == "WhatsApp")
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: true, whatsAppInstalled: true, whatsAppPrefersWeb: true)?.appName == "WhatsApp Web")
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: true, whatsAppInstalled: false)?.appName == "WhatsApp Web")
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: false, whatsAppInstalled: true)?.engine == .background)
        #expect(EnginePlanner.plan(goal: "send Rahul 'hi' on WhatsApp", browserConnected: false, whatsAppInstalled: false) == nil)
        #expect(EnginePlanner.plan(goal: "search whisper flow on Google", browserConnected: true, whatsAppInstalled: true)?.kind == .research)
        #expect(EnginePlanner.plan(goal: "search whisper flow on Google", browserConnected: false, whatsAppInstalled: true) == nil)
        #expect(EnginePlanner.plan(goal: "fill the form on this page", browserConnected: true, whatsAppInstalled: true)?.onThisPage == true)
        let notes = EnginePlanner.plan(goal: "make a new note in Notes called groceries", browserConnected: true, whatsAppInstalled: true)
        #expect(notes?.engine == .background && notes?.appName == "Notes" && notes?.kind == .operator)
        #expect(EnginePlanner.plan(goal: "open the readme in VS Code", browserConnected: false, whatsAppInstalled: false)?.appName == "Visual Studio Code")
        #expect(EnginePlanner.appName(in: "play lofi on spotify") == "Spotify")
    }

    @Test func directFolders() {
        #expect(DirectTask.parse("create a folder called OJT on the Desktop") == .createFolder(name: "OJT", parent: "Desktop"))
        #expect(DirectTask.parse("make a new folder named \"Week 6\" in Documents") == .createFolder(name: "Week 6", parent: "Documents"))
        #expect(DirectTask.parse("create folder Reports") == .createFolder(name: "Reports", parent: "Desktop"))
        #expect(DirectTask.parse("create a folder called a/b") == nil)
        #expect(DirectTask.parse("open the folder") == nil)
    }

    @Test func plainWebSearches() {
        #expect(WebSearchRequest.query(in: "search whisper flow on Google") == "whisper flow")
        #expect(WebSearchRequest.query(in: "हे Luno, can you search on Chrome about Whisper Flow?") == "whisper flow")
        #expect(WebSearchRequest.query(in: "google the weather in Pune") == "weather in pune")
        #expect(WebSearchRequest.query(in: "look up the IPL schedule") == "ipl schedule")
        #expect(WebSearchRequest.query(in: "search for a flight and book it") == nil)
        #expect(WebSearchRequest.query(in: "open youtube.com") == nil)
        #expect(WebSearchRequest.spokenPart(of: "**Wispr Flow** is a dictation app.\n\n- a\n- b") == "Wispr Flow is a dictation app.")
        #expect(WebSearchRequest.url(for: "wispr flow").hasPrefix("https://www.google.com/search?q=wispr%20flow"))
    }

    @Test func stopCommands() {
        #expect(TaskStopCommand.parse("stop everything") == .all)
        #expect(TaskStopCommand.parse("Luno, stop all tasks") == .all)
        #expect(TaskStopCommand.parse("sab band karo") == .all)
        #expect(TaskStopCommand.parse("stop the WhatsApp task") == .matching("whatsapp"))
        #expect(TaskStopCommand.parse("cancel the Chrome one") == .matching("chrome"))
        #expect(TaskStopCommand.parse("stop") == nil)
        #expect(TaskStopCommand.parse("what is a stop sign") == nil)
        #expect(KillSwitchMonitor.Reason.userStop.spoken == "you asked me to stop")
    }

    @Test func ghostColours() {
        #expect(SubagentKind.operator.shade(0).css == "#FF5A5F")
        #expect(SubagentKind.browser.shade(0).css == "#9B5CF6")
        #expect(SubagentKind.research.shade(0).css == "#5BF29B")
        #expect(SubagentKind.writer.shade(0).css == "#FF4FA3")
        #expect(SubagentKind.coder.shade(0).css == "#19DAF5")
        #expect(SubagentKind.workflow.shade(0).css == "#FF7A1A")
        // A second task of the same kind is lighter.
        #expect(SubagentKind.operator.shade(1).css != SubagentKind.operator.shade(0).css)
        #expect(GhostModel.effect(of: .click(.element("e1"))) == .click)
        #expect(GhostModel.effect(of: .typeText("hi", into: nil)) == .typing)
        #expect(GhostModel.effect(of: .scroll(dx: 0, dy: 1, at: nil)) == .scroll)
    }
}
