//
//  ComputerControlTests.swift
//  LunoTests
//
//  Shortcut parsing (in any keyboard layout) and the screen summary the
//  planner reads.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct ComputerControlTests {
    /// AZERTY: the A and Q keys swap places, as do Z and W.
    let azerty: [Character: CGKeyCode] = ["q": 0, "a": 12, "w": 6, "z": 13, "c": 8, "v": 9]

    @Test func parsesShortcutsInAnyOrderAndSpelling() throws {
        let save = try KeyCombo.parse("Cmd+Shift+S", layout: ["s": 1])
        #expect(save.keyCode == 1 && save.flags.contains(.maskCommand) && save.flags.contains(.maskShift) && save.text == "shift+cmd+s")
        #expect(try KeyCombo.parse("command + c", layout: ["c": 8]).text == "cmd+c")
    }

    @Test func namedKeysAndErrors() throws {
        #expect(try KeyCombo.parse("enter").keyCode == 36)
        #expect(try KeyCombo.parse("Escape").keyCode == 53)
        #expect(try KeyCombo.parse("ctrl+tab").flags.contains(.maskControl))
        #expect(try KeyCombo.parse("option+left").keyCode == 123)
        #expect(throws: KeyCombo.ParseError.onlyModifiers) { try KeyCombo.parse("cmd+shift") }
        #expect(throws: KeyCombo.ParseError.empty) { try KeyCombo.parse("  ") }
        #expect(throws: KeyCombo.ParseError.unknownKey("launchrocket")) { try KeyCombo.parse("cmd+launchrocket") }
    }

    @Test func lettersFollowTheKeyboardLayout() throws {
        // cmd+a means the key that types "a", wherever it is.
        #expect(try KeyCombo.parse("cmd+a", layout: azerty).keyCode == 12)
        #expect(try KeyCombo.parse("cmd+z", layout: azerty).keyCode == 13)
        // Missing from the layout: falls back to the US position.
        #expect(try KeyCombo.parse("cmd+m", layout: azerty).keyCode == 46)
    }

    @Test func screenSummaryHidesPasswordsAndFindsElements() {
        let elements = [
            ScreenElement(id: "e1", role: "AXButton", label: "Send", value: nil, frame: CGRect(x: 100, y: 200, width: 60, height: 24),
                          isEnabled: true, isFocused: false, isSecure: false, actions: ["AXPress"]),
            ScreenElement(id: "e2", role: "AXButton", label: "Send later", value: nil, frame: CGRect(x: 170, y: 200, width: 90, height: 24),
                          isEnabled: false, isFocused: false, isSecure: false, actions: ["AXPress"]),
            ScreenElement(id: "e3", role: "AXSecureTextField", label: "Password", value: nil, frame: CGRect(x: 100, y: 240, width: 200, height: 24),
                          isEnabled: true, isFocused: true, isSecure: true, actions: []),
        ]
        let summary = ScreenSummary(appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", windowTitle: "Rahul", windowFrame: nil, elements: elements)
        #expect(summary.elements(matching: "send").map(\.id) == ["e1", "e2"])
        #expect(elements[1].line.contains("[disabled]"))
        #expect(elements[2].line.contains("(password field)") && elements[2].line.contains("[focused]"))
        #expect(elements[0].line == "e1 button \u{201C}Send\u{201D} @ 130,212 60x24")
        #expect(summary.text.hasPrefix("App: WhatsApp (net.whatsapp.WhatsApp)\nWindow: Rahul"))
    }

    @Test func actionNamesMatchTheSchema() {
        #expect(ComputerAction.doubleClick(.element("e1")).name == "double_click")
        #expect(ComputerAction.typeText("hi", into: nil).name == "type_text")
        #expect(ComputerAction.waitFor(.appFrontmost("Finder"), timeout: 2).name == "wait_for")
        #expect(ActionTarget.point(CGPoint(x: 10.4, y: 20.6), label: "Export").description == "10,20 (Export)")
    }
}
