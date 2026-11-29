//
//  SystemControlsTests.swift
//  LunoTests
//
//  Recognising spoken system requests (and leaving everything else to the
//  brain), level maths, DDC/CI packets, shortcut matching and the helper
//  shortcut's workflow.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct SystemControlsTests {
    func parse(_ text: String) -> SystemCommand? { SystemCommandParser.parse(text) }

    @Test func brightnessRequests() {
        #expect(parse("turn the brightness down") == .brightness(.down))
        #expect(parse("Brightness down 30%") == .brightness(.by(-30)))
        #expect(parse("set brightness to 40") == .brightness(.to(40)))
        #expect(parse("brightness 70 percent") == .brightness(.to(70)))
        #expect(parse("make the screen brighter") == .brightness(.up))
        #expect(parse("dim the screen") == .brightness(.down))
        #expect(parse("increase brightness by 20%") == .brightness(.by(20)))
        #expect(parse("brightness full") == .brightness(.to(100)))
        #expect(parse("brightness kam karo") == .brightness(.down))
        #expect(parse("ब्राइटनेस कम करो") == .brightness(.down))
        #expect(parse("brightness by 20") == nil)
    }

    @Test func volumeAndMute() {
        #expect(parse("volume to 20%") == .volume(.to(20)))
        #expect(parse("Hey Luno, can you turn the volume up please") == .volume(.up))
        #expect(parse("louder") == .volume(.up))
        #expect(parse("make it quieter") == .volume(.down))
        #expect(parse("lower the volume by 15") == .volume(.by(-15)))
        #expect(parse("awaaz badhao") == .volume(.up))
        #expect(parse("mute") == .mute(true))
        #expect(parse("unmute") == .mute(false))
        #expect(parse("turn off the sound") == .mute(true))
        #expect(parse("turn the sound on") == .mute(false))
        #expect(parse("mute my microphone") == nil)
    }

    @Test func togglesAndModes() {
        #expect(parse("turn on dark mode") == .darkMode(true))
        #expect(parse("dark mode off") == .darkMode(false))
        #expect(parse("switch to light mode") == .darkMode(false))
        #expect(parse("toggle dark mode") == .darkMode(nil))
        #expect(parse("turn on Do Not Disturb") == .doNotDisturb(true))
        #expect(parse("DND off") == .doNotDisturb(false))
        #expect(parse("turn off focus") == .doNotDisturb(false))
        #expect(parse("turn wi-fi off") == .wifi(false))
        #expect(parse("wifi chalu karo") == .wifi(true))
        #expect(parse("turn on bluetooth") == .bluetooth(true))
        #expect(parse("disable blue tooth") == .bluetooth(false))
    }

    @Test func mediaAndOthers() {
        #expect(parse("pause") == .media(.pause, player: nil))
        #expect(parse("pause the music") == .media(.pause, player: nil))
        #expect(parse("next song on Spotify") == .media(.next, player: .spotify))
        #expect(parse("play music in Apple Music") == .media(.play, player: .music))
        #expect(parse("previous track") == .media(.previous, player: nil))
        #expect(parse("run my Morning shortcut") == .runShortcut("morning"))
        #expect(parse("run the shortcut called Log Water") == .runShortcut("log water"))
        #expect(parse("lock my Mac") == .lockScreen)
        #expect(parse("put the display to sleep") == .sleepDisplay)
        #expect(parse("take a screenshot") == .screenshot)
        #expect(parse("show the desktop") == .showDesktop)
        #expect(parse("set up the Luno helper") == .installHelperShortcut)
    }

    @Test func settingsPanes() {
        #expect(parse("open bluetooth settings") == .openSettings(SettingsPaneCatalog.pane(in: "bluetooth")!))
        #expect(parse("open sound settings")?.name == "open_settings")
        if case .openSettings(let pane) = parse("open system settings for screen recording") {
            #expect(pane.identifier.hasSuffix("?Privacy_ScreenCapture"))
        } else { Issue.record("screen recording pane") }
        if case .openSettings(let pane) = parse("go to time machine settings") {
            #expect(pane.name == "Time Machine")
        } else { Issue.record("time machine pane") }
        #expect(parse("open system settings") == nil)
    }

    /// Questions, longer tasks and on-screen phrasing go to the brain.
    @Test func leavesEverythingElseToTheBrain() {
        for text in [
            "how do I turn on dark mode",
            "what's the wifi password",
            "why is my brightness so low",
            "send Rahul the wifi password",
            "open WhatsApp and send Mom on my way",
            "focus on the email and summarise it",
            "play the latest episode of my podcast on spotify",
            "is bluetooth on",
            "explain this chart",
            "next",
            "turn it up a notch and then open the settings for my printer and add a new one",
        ] {
            #expect(parse(text) == nil, "\(text)")
        }
    }

    @Test func levelMath() {
        #expect(LevelChange.up.apply(to: 0.5) == 0.6)
        #expect(LevelChange.down.apply(to: 0.05) == 0)
        #expect(LevelChange.by(-30).apply(to: 0.8) == 0.5)
        #expect(abs(LevelChange.to(20).apply(to: 0.9) - 0.2) < 0.0001)
        #expect(LevelChange.by(50).apply(to: 0.9) == 1)
    }

    @Test func ddcPackets() {
        // The standard "get luminance" request.
        #expect(DDCDisplayControl.getLuminancePacket() == [0x82, 0x01, 0x10, 0xAC])
        #expect(DDCDisplayControl.setLuminancePacket(value: 50) == [0x84, 0x03, 0x10, 0x00, 0x32, 0x9A])
        let reply: [UInt8] = [0x6E, 0x88, 0x02, 0x00, 0x10, 0x00, 0x00, 0x64, 0x00, 0x32, 0x00, 0x00]
        #expect(DDCDisplayControl.parseReply(reply)?.current == 50)
        #expect(DDCDisplayControl.parseReply(reply)?.maximum == 100)
        var unsupported = reply
        unsupported[3] = 0x01
        #expect(DDCDisplayControl.parseReply(unsupported) == nil)
        #expect(DDCDisplayControl.parseReply([0, 0, 0]) == nil)
    }

    @Test func shortcutMatching() {
        let names = ["Morning Routine", "Log Water", "Luno Helper", "Water Plants"]
        #expect(ShortcutsCLI.bestMatch(for: "morning", in: names) == "Morning Routine")
        #expect(ShortcutsCLI.bestMatch(for: "log water", in: names) == "Log Water")
        #expect(ShortcutsCLI.bestMatch(for: "water", in: names) == nil)
        #expect(ShortcutsCLI.bestMatch(for: "routine morning", in: names) == "Morning Routine")
    }

    @Test func screenshotNames() {
        var parts = DateComponents()
        (parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second) = (2026, 11, 30, 9, 5, 7)
        let date = Calendar.current.date(from: parts)!
        #expect(SystemControls.screenshotFileNames(at: date, displays: 1) == ["Screenshot 2026-11-30 at 09.05.07.png"])
        #expect(SystemControls.screenshotFileNames(at: date, displays: 2).last == "Screenshot 2026-11-30 at 09.05.07 (2).png")
    }

    @Test func helperWorkflowHasOneBranchPerCommand() throws {
        let workflow = HelperShortcut.workflow()
        let actions = try #require(workflow["WFWorkflowActions"] as? [[String: Any]])
        let identifiers = actions.compactMap { $0["WFWorkflowActionIdentifier"] as? String }
        #expect(identifiers.filter { $0 == "is.workflow.actions.conditional" }.count == 8)
        #expect(identifiers.filter { $0 == "is.workflow.actions.dnd.set" }.count == 2)
        #expect(identifiers.filter { $0 == "is.workflow.actions.bluetooth.set" }.count == 2)
        let inputs = actions.compactMap { ($0["WFWorkflowActionParameters"] as? [String: Any])?["WFConditionalActionString"] as? String }
        #expect(inputs == ["focus on", "focus off", "bluetooth on", "bluetooth off"])
        #expect(try PropertyListSerialization.data(fromPropertyList: workflow, format: .binary, options: 0).count > 0)
    }

    @Test func spokenLines() {
        #expect(CompanionManager.spokenLine(for: ComputerActionResult(succeeded: true, summary: "brightness 40%")) == "Brightness 40%.")
        let failed = ComputerActionResult.failed("couldn't change the brightness", "Your LG doesn't accept brightness changes from apps.")
        #expect(CompanionManager.spokenLine(for: failed) == "Couldn't change the brightness. Your LG doesn't accept brightness changes from apps.")
    }
}
