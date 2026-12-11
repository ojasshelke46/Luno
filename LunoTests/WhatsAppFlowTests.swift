//
//  WhatsAppFlowTests.swift
//  LunoTests
//
//  Understanding WhatsApp requests (names, numbers, quotes, Hinglish),
//  deep links, the "Which Rahul?" picker, finding chats and the message box,
//  and the app recipes.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct WhatsAppFlowTests {
    func parse(_ text: String) -> WhatsAppRequest? { WhatsAppRequest.parse(text) }

    @Test func understandsRequests() {
        #expect(parse("open WhatsApp and send Rahul 'reaching in 10 mins'") == .init(recipient: .name("Rahul"), message: "reaching in 10 mins"))
        #expect(parse("send Mom \"on my way\" on WhatsApp") == .init(recipient: .name("Mom"), message: "on my way"))
        #expect(parse("Send a message to Rahul Sharma on WhatsApp saying I'm stuck in traffic") == .init(recipient: .name("Rahul Sharma"), message: "I'm stuck in traffic"))
        #expect(parse("WhatsApp Priya that the meeting moved to 4") == .init(recipient: .name("Priya"), message: "the meeting moved to 4"))
        #expect(parse("send Rahul 'I'm late, sorry' on whatsapp") == .init(recipient: .name("Rahul"), message: "I'm late, sorry"))
        #expect(parse("Rahul ko WhatsApp pe bolo ki main 10 minute mein aa raha hoon") == .init(recipient: .name("Rahul"), message: "main 10 minute mein aa raha hoon"))
        #expect(parse("send “मैं आ रहा हूँ” to Mom on WhatsApp") == .init(recipient: .name("Mom"), message: "मैं आ रहा हूँ"))
        #expect(parse("WhatsApp 98765 43210 saying hi") == .init(recipient: .phone("919876543210"), message: "hi"))
        #expect(parse("send +44 7700 900123 'landed' on whatsapp") == .init(recipient: .phone("447700900123"), message: "landed"))
        #expect(parse("open WhatsApp") == nil)
        #expect(parse("send Rahul hi on Telegram") == nil)
        #expect(parse("open WhatsApp and check my unread messages from the last week from everyone in the office group saying hi") == nil)
    }

    @Test func deepLinksAndNumbers() {
        let request = WhatsAppRequest(recipient: .phone("919876543210"), message: "on my way 🙏")
        #expect(request.deepLink(web: false)?.absoluteString == "whatsapp://send?phone=919876543210&text=on%20my%20way%20%F0%9F%99%8F")
        #expect(request.deepLink(web: true)?.host == "web.whatsapp.com")
        #expect(request.displayName == "+91 98765 43210")
        #expect(WhatsAppRequest(recipient: .name("Mom"), message: "x").deepLink(web: false) == nil)
    }

    @Test func picker() {
        let options = ["Rahul Verma", "Rahul Sharma", "Rahul (College)"]
        #expect(PickerCard.match("the second one", in: options) == 1)
        #expect(PickerCard.match("Sharma", in: options) == 1)
        #expect(PickerCard.match("Rahul Verma please", in: options) == 0)
        #expect(PickerCard.match("doosra wala", in: options) == 1)
        #expect(PickerCard.match("the last one", in: options) == 2)
        #expect(PickerCard.match("college wala", in: options) == 2)
        #expect(PickerCard.match("Rahul", in: options) == nil)
        #expect(PickerCard.match("fifth", in: options) == nil)
    }

    func element(_ id: String, _ role: String, _ label: String, value: String? = nil, y: CGFloat = 0, focused: Bool = false) -> ScreenElement {
        ScreenElement(id: id, role: role, label: label, value: value, frame: CGRect(x: 0, y: y, width: 100, height: 20), isEnabled: true,
                      isFocused: focused, isSecure: false, actions: [])
    }

    @Test func findsChatsAndTheMessageBox() {
        let elements = [element("e1", "AXSearchField", "Search", value: "rahul", y: 10),
                        element("e2", "AXButton", "Rahul Sharma, Ok see you, 10:42", y: 60),
                        element("e3", "AXButton", "Rahul Verma, typing…", y: 90),
                        element("e4", "AXStaticText", "Rahul Sharma", y: 30),
                        element("e5", "AXButton", "Raghav", y: 120),
                        element("e6", "AXTextArea", "Type a message", y: 500)]
        let found = WhatsAppScreen.candidates(for: "rahul", in: elements, excluding: ["e1"])
        #expect(found.map(\.name) == ["Rahul Verma", "Rahul Sharma"])
        #expect(WhatsAppScreen.candidates(for: "rahul sharma", in: elements, excluding: ["e1"]).map(\.name) == ["Rahul Sharma"])
        #expect(WhatsAppScreen.candidates(for: "sha", in: elements, excluding: ["e1"]).map(\.name) == ["Rahul Sharma"])
        #expect(WhatsAppScreen.searchField(in: elements)?.id == "e1")
        #expect(WhatsAppScreen.composer(in: elements)?.id == "e6")
        // Without a label, the lowest text box that isn't search.
        #expect(WhatsAppScreen.composer(in: [element("a", "AXTextField", "", y: 10), element("b", "AXTextView", "", y: 50), element("c", "AXTextField", "", y: 400)])?.id == "c")
        #expect(WhatsAppScreen.sameText("मैं आ रहा हूँ \n", "मैं आ रहा हूँ"))
        #expect(ComputerTaskRunner.needsLogin(ScreenSummary(appName: "Safari", bundleID: nil, windowTitle: nil, windowFrame: nil,
                                                            elements: [element("q", "AXStaticText", "Scan the QR code to log in")])))
    }

    @Test func trustedContactsForTheFlow() {
        var policy = SafetyPolicy(trustedContacts: [TrustedContact(name: "Mom", handle: "9820012345")], skipConfirmForTrustedTexts: true)
        #expect(ComputerSafety.messageVerdict(recipientName: "Mom", handle: "+91 98200 12345", isVerbatimDictation: true, policy: policy) == .instant)
        #expect(ComputerSafety.messageVerdict(recipientName: "Mom", handle: nil, isVerbatimDictation: true, policy: policy) == .confirm(.send))
        policy.skipConfirmForTrustedTexts = false
        #expect(ComputerSafety.messageVerdict(recipientName: "Mom", handle: "+91 98200 12345", isVerbatimDictation: true, policy: policy) == .confirm(.send))
    }

    @Test func recipes() {
        let names = Set(AppRecipes.all.map(\.name))
        #expect(names == ["whatsapp", "chrome", "safari", "finder", "notes", "spotify", "system-settings", "mail", "calendar", "chat"])
        #expect(AppRecipes.all.allSatisfy { !$0.body.isEmpty && !$0.apps.isEmpty && $0.body.split(separator: "\n").count <= 8 })
        let finder = ScreenSummary(appName: "Finder", bundleID: "com.apple.finder", windowTitle: "Desktop", windowFrame: nil, elements: [])
        #expect(AppRecipes.recipes(goal: "make a folder called OJT on the Desktop", screen: finder).map(\.name) == ["finder"])
        #expect(AppRecipes.recipes(goal: "open WhatsApp and send Mom hi", screen: finder).map(\.name) == ["finder", "whatsapp"])
        var gmail = ScreenSummary(appName: "Google Chrome", bundleID: "com.google.Chrome", windowTitle: "Inbox", windowFrame: nil, elements: [])
        gmail.url = "https://mail.google.com/mail/u/0/"
        #expect(AppRecipes.recipes(goal: "reply to Priya", screen: gmail).map(\.name) == ["mail", "chrome"])
        #expect(AppRecipe.parse("no front matter", name: "x") == nil)
        let input = ComputerPlanner.stepInput(goal: "g", stepNumber: 1, maximumSteps: 40, history: [], userAnswers: [], screen: nil, note: nil,
                                              recipes: AppRecipes.recipes(goal: "send on whatsapp", screen: nil))
        #expect(input.contains("Tips (whatsapp):") && input.contains("whatsapp://send?phone="))
    }
}
