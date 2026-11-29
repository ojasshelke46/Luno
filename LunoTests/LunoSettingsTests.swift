//
//  LunoSettingsTests.swift
//  LunoTests
//
//  Settings persist, shortcuts clash where they should, and settings map to
//  what the rest of Luno uses.
//

import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct LunoSettingsTests {
    func freshDefaults() -> UserDefaults { UserDefaults(suiteName: "luno-settings-\(UUID().uuidString)")! }

    @Test func everySettingSurvivesARestart() {
        let defaults = freshDefaults()
        do {
            let settings = LunoSettings(defaults: defaults)
            settings.theme = .dark
            settings.soundsOn = false
            settings.showInMenuBar = false
            settings.hoverToExpandNotch = false
            settings.notchAutoCollapseSeconds = 15
            settings.spokenLanguage = "hi-IN"
            settings.voicePace = 1.25
            settings.speakTypedAnswers = true
            settings.microphoneDeviceUID = "BuiltInMicrophoneDevice"
            settings.noiseSuppression = true
            settings.dictationBlockedApps = ["com.apple.Terminal"]
            settings.mascotSize = 36
            settings.flightSpeed = 1.4
            settings.cursorSide = .topRight
            settings.blurCodesAndNumbers = false
            settings.talkShortcut = .shiftControl
            settings.drawShortcut = ShortcutBinding(keyCode: UInt16(kVK_ANSI_P), option: true, control: true)
        }
        let reopened = LunoSettings(defaults: defaults)
        #expect(reopened.theme == .dark && !reopened.soundsOn && !reopened.showInMenuBar && !reopened.hoverToExpandNotch)
        #expect(reopened.notchAutoCollapseSeconds == 15 && reopened.spokenLanguage == "hi-IN" && reopened.voicePace == 1.25)
        #expect(reopened.speakTypedAnswers && reopened.microphoneDeviceUID == "BuiltInMicrophoneDevice" && reopened.noiseSuppression)
        #expect(reopened.dictationBlockedApps == ["com.apple.Terminal"] && reopened.mascotSize == 36 && reopened.flightSpeed == 1.4)
        #expect(reopened.cursorSide == .topRight && !reopened.blurCodesAndNumbers && reopened.talkShortcut == .shiftControl)
        #expect(reopened.drawShortcut == ShortcutBinding(keyCode: UInt16(kVK_ANSI_P), option: true, control: true))
    }

    @Test func defaultsMatchTodaysBehaviour() {
        let settings = LunoSettings(defaults: freshDefaults())
        #expect(settings.theme == .light && settings.soundsOn && settings.showInMenuBar && settings.hoverToExpandNotch)
        #expect(settings.notchAutoCollapseSeconds == 8 && settings.spokenLanguage == "auto" && settings.voicePace == 1)
        #expect(settings.mascotSize == 28 && settings.cursorSide.offset == CGSize(width: 35, height: 25) && settings.blurCodesAndNumbers)
        #expect(settings.dictateShortcut == LunoSettings.defaultDictate && settings.drawShortcut.display == "⌃⇧D")
        #expect(settings.talkShortcut == .controlOption)
    }

    @Test func shortcutClashesAreCaught() {
        let settings = LunoSettings(defaults: freshDefaults())
        #expect(settings.conflict(for: ShortcutBinding(keyCode: UInt16(kVK_ANSI_D)), replacing: "Open hub")?.contains("Add") == true)
        #expect(settings.conflict(for: LunoSettings.defaultDraw, replacing: "Open hub") == "Already used for Draw.")
        #expect(settings.conflict(for: ShortcutBinding(keyCode: 49, command: true), replacing: "Open hub") == "macOS uses this for Spotlight.")
        #expect(settings.conflict(for: LunoSettings.defaultDraw, replacing: "Draw") == nil)
        #expect(settings.conflict(for: ShortcutBinding(keyCode: UInt16(kVK_ANSI_J), option: true, shift: true), replacing: "Open hub") == nil)
    }

    @Test func bindingsMatchEventsAndCarbon() {
        let draw = LunoSettings.defaultDraw
        #expect(draw.matches(keyCode: UInt16(kVK_ANSI_D), flags: [.maskControl, .maskShift]))
        #expect(!draw.matches(keyCode: UInt16(kVK_ANSI_D), flags: [.maskControl]))
        #expect(!draw.matches(keyCode: UInt16(kVK_ANSI_D), flags: [.maskControl, .maskShift, .maskCommand]))
        #expect(LunoSettings.defaultDictate.carbonModifiers == UInt32(controlKey | shiftKey))
        #expect(LunoSettings.defaultDictate.display == "⌃⇧Space")
    }
}
