//
//  MessagingTests.swift
//  LunoTests
//
//  Prompt 12G part 3: the right app for a name, never a web search for it;
//  messages split into app, contact and text from natural speech (20
//  phrasings, English, Hinglish and Devanagari); contacts matched across
//  scripts and spellings; the per-service app → web → ask order.
//  Prompt 12I bug 2: drafts never send, sends keep the user's exact words,
//  only a short plain yes approves, and the box is read back before Send.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct MessagingTests {
    static let apps = [
        InstalledApp(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", url: URL(fileURLWithPath: "/Applications/WhatsApp.app")),
        InstalledApp(name: "Telegram", bundleID: "ru.keepcoder.Telegram", url: URL(fileURLWithPath: "/Applications/Telegram.app")),
        InstalledApp(name: "Messages", bundleID: "com.apple.MobileSMS", url: URL(fileURLWithPath: "/System/Applications/Messages.app")),
        InstalledApp(name: "Visual Studio Code", bundleID: "com.microsoft.VSCode", url: URL(fileURLWithPath: "/Applications/Visual Studio Code.app")),
        InstalledApp(name: "Google Chrome", bundleID: "com.google.Chrome", url: URL(fileURLWithPath: "/Applications/Google Chrome.app")),
        InstalledApp(name: "Spotify", bundleID: "com.spotify.client", url: URL(fileURLWithPath: "/Applications/Spotify.app")),
    ]

    static let phrasings: [(String, MessageSlots.Service?, String?, String?)] = [
        ("send message on WhatsApp to Rahul, good morning", .whatsapp, "Rahul", "good morning"),
        ("WhatsApp Rahul good morning", .whatsapp, "Rahul", "good morning"),
        ("Send Rahul a WhatsApp saying I'll be late", .whatsapp, "Rahul", "I'll be late"),
        ("tell Priya on WhatsApp that the meeting moved to 4", .whatsapp, "Priya", "the meeting moved to 4"),
        ("message Mom on WhatsApp: reached home", .whatsapp, "Mom", "reached home"),
        ("Rahul ko WhatsApp pe bolo good morning", .whatsapp, "Rahul", "good morning"),
        ("WhatsApp pe Rahul ko good night bhejo", .whatsapp, "Rahul", "good night"),
        ("राहुल को व्हाट्सएप पर गुड मॉर्निंग भेजो", .whatsapp, "राहुल", "गुड मॉर्निंग"),
        ("hey Luno can you WhatsApp Aman Sharma that I'm on my way", .whatsapp, "Aman Sharma", "I'm on my way"),
        ("send a WhatsApp message to +91 98765 43210 saying hello", .whatsapp, nil, "hello"),
        ("send a message on Telegram to Neha saying call me", .telegram, "Neha", "call me"),
        ("Telegram Neha see you tomorrow", .telegram, "Neha", "see you tomorrow"),
        ("Neha ko telegram pe message karo ki main aa raha hoon", .telegram, "Neha", "main aa raha hoon"),
        ("text Priya on iMessage see you at 5", .messages, "Priya", "see you at 5"),
        ("iMessage Dad I'll call you tonight", .messages, "Dad", "I'll call you tonight"),
        ("send an iMessage to Priya saying happy birthday", .messages, "Priya", "happy birthday"),
        ("message Ankit on iMessage that the cab is here", .messages, "Ankit", "the cab is here"),
        ("Papa ko iMessage karo ki dinner ready hai", .messages, "Papa", "dinner ready hai"),
        ("send a WhatsApp to Rahul", .whatsapp, "Rahul", nil),
        ("send good morning on WhatsApp", .whatsapp, nil, "good morning"),
    ]

    @Test func splitsTwentyPhrasings() {
        for (sentence, service, contact, text) in Self.phrasings {
            let slots = MessageSlots.parse(sentence, knownNames: ["Rahul Sharma", "Aman Sharma", "Priya", "Neha"])
            #expect(slots?.service == service && slots?.contact == contact && slots?.text == text)
        }
        #expect(MessageSlots.parse("send a WhatsApp message to +91 98765 43210 saying hello")?.phone == "919876543210")
        #expect(MessageSlots.parse("send a WhatsApp to Rahul")?.missing == ["text"])
        #expect(MessageSlots.parse("send good morning on WhatsApp")?.missing == ["contact"])
        #expect(MessageSlots.parse("open WhatsApp") == nil)
        #expect(MessageSlots.parse("what's the weather") == nil)
        // Naming an app without asking to send isn't a message (found while building the planner).
        for question in ["what is WhatsApp", "check my email", "explain this WhatsApp screenshot", "how do I send a message on Telegram",
                         "read my last WhatsApp message", "draw an arrow to the Slack icon", "summarise this email", "is Telegram better than WhatsApp"] {
            #expect(MessageSlots.parse(question) == nil, "\(question)")
        }
        // …and no app named still is one.
        let noApp = MessageSlots.parse("send a message to Rahul saying hi", knownNames: ["Rahul Sharma"])
        #expect(noApp?.contact == "Rahul" && noApp?.text == "hi")
        #expect(MessageSlots.parse("tell Rahul on WhatsApp that I'm late")?.text == "I'm late")
        #expect(MessageSlots.parse("Rahul ko WhatsApp pe good night bolo")?.service == .whatsapp)
        #expect(MessageSlots.parse("WhatsApp Rahul good morning")?.goal == "send Rahul \"good morning\" on WhatsApp")
    }

    // MARK: Prompt 12I bug 2

    @Test func fifteenDraftsNeverSend() {
        for (request, contact, text) in MessagePhrasings.drafts {
            let slots = MessageSlots.parse(request, knownNames: ["Rahul Sharma", "Mom"])
            #expect(slots?.mode == .draft, "\(request) → \(String(describing: slots?.mode))")
            #expect(slots?.contact == contact && slots?.text == text, "\(request) → \(slots?.contact ?? "-") · \(slots?.text ?? "-")")
            #expect(slots.map { MessageIntent.mode(ofGoal: $0.goal) } == .draft && slots?.goal.contains(MessageIntent.draftNote) == true)
            #expect(slots.flatMap { WhatsAppRequest.parse($0.goal) } == .init(recipient: .name(contact), message: text), "\(request): the WhatsApp route reads the goal")
        }
    }

    @Test func fifteenSendsKeepTheExactWords() {
        for (request, contact, text) in MessagePhrasings.sends {
            let slots = MessageSlots.parse(request, knownNames: ["Rahul Sharma", "Mom"])
            #expect(slots?.mode == .send && slots?.textSource == .dictated, "\(request) → \(String(describing: slots?.mode))")
            #expect(slots?.contact == contact && slots?.text == text, "\(request) → \(slots?.contact ?? "-") · \(slots?.text ?? "-")")
            #expect(slots.map { MessageIntent.mode(ofGoal: $0.goal) } == .send)
            #expect(slots.flatMap { WhatsAppRequest.parse($0.goal) } == .init(recipient: .name(contact), message: text), "\(request): the WhatsApp route reads the goal")
        }
        let (request, contact, text) = MessagePhrasings.hinglish
        let hinglish = MessageSlots.parse(request, knownNames: ["Rahul Sharma"])
        #expect(hinglish?.contact == contact && hinglish?.text == text && hinglish?.mode == .send, "Hinglish stays word for word: \(hinglish?.text ?? "-")")
    }

    @Test func wordsThatPointAtAnEarlierMessageAreNeverSent() {
        // 1 Dec: "Send him the message" sent the words "him the message".
        let slots = MessageSlots.parse("Send him the message")
        #expect(slots?.text == nil && slots?.textWasPlaceholder == true)
        #expect(MessageSlots.parse("send Rahul the message on WhatsApp")?.text == nil)
        #expect(MessageSlots.parse("send it to Rahul on WhatsApp")?.text == nil)
        #expect(MessageIntent.isPlaceholder("him the message") && MessageIntent.isPlaceholder("the same message") && !MessageIntent.isPlaceholder("call him"))
        // "Who should I send it to?" → the whole name, and the app.
        #expect(MessageSlots.recipientAnswer("Ravi Kishan Paliwal on WhatsApp") == ("Ravi Kishan Paliwal", .whatsapp))
        #expect(MessageSlots.recipientAnswer("to Mom").contact == "Mom")
    }

    @Test func lunoWritesOnlyWhenAsked() {
        let polite = MessageSlots.parse("send Rahul a polite message on WhatsApp saying I'll be late")
        #expect(polite?.textSource == .lunoWrote && polite?.mode == .send && polite?.text == "I'll be late")
        #expect(polite.map { MessageIntent.source(ofGoal: $0.goal) } == .lunoWrote)
        #expect(MessageSlots.parse("write a nice birthday message to Mom on WhatsApp")?.mode == .draft)
        #expect(MessageSlots.parse("WhatsApp Mom good morning")?.textSource == .dictated)
        // The trusted-contact shortcut never covers Luno's words.
        var policy = SafetyPolicy()
        policy.skipConfirmForTrustedTexts = true
        policy.trustedContacts = [TrustedContact(name: "Mom", handle: "+91 98200 12345")]
        #expect(ComputerSafety.messageVerdict(recipientName: "Mom", handle: "+91 98200 12345", isVerbatimDictation: true, policy: policy) == .instant)
        #expect(ComputerSafety.messageVerdict(recipientName: "Mom", handle: "+91 98200 12345", isVerbatimDictation: false, policy: policy) == .confirm(.send))
    }

    @Test func onlyAShortPlainYesApproves() {
        for yes in ["yes", "Yes, send it.", "ok go ahead", "haan bhej do", "yeah go ahead and send it", "send it", "हाँ भेजो", "okay send it now please"] {
            #expect(SpokenApproval.decide(yes) == .approve, "\(yes)")
        }
        for no in ["no", "don't send it", "no wait", "cancel", "nahi mat bhejo", "wrong person", MessagePhrasings.complaint,
                   "Hey, listen, I told you to draft the message. It was already past its deadline. I told you."] {
            #expect(SpokenApproval.decide(no) == .decline, "\(no)")
        }
        // Long or unrelated: never a yes; Luno asks again.
        for unclear in ["hmm", "what does it say", "send it to the whole group and also open my email and find the invoice from last week", ""] {
            #expect(SpokenApproval.decide(unclear) == .unclear, "\(unclear)")
        }
        #expect(!ComputerTaskRunner.isYes(MessagePhrasings.complaint))
    }

    @Test func theBoxIsReadBackBeforeSending() {
        #expect(MessageReadBack.mismatch(approved: "good morning", inBox: " good morning\u{FFFC} ") == nil)
        #expect(MessageReadBack.mismatch(approved: "good morning", inBox: "good morning!")?.contains("not \u{201C}good morning\u{201D}") == true)
        #expect(MessageReadBack.mismatch(approved: "good morning", inBox: "") == "The message box is empty, so I didn't send anything.")
        // The text in the box is what the card shows and what's compared.
        let box = ScreenElement(id: "e1", role: "AXTextArea", label: "Type a message", value: "hello", frame: CGRect(x: 0, y: 0, width: 100, height: 20),
                                isEnabled: true, isFocused: true, isSecure: false, actions: [])
        let screen = ScreenSummary(appName: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", windowTitle: "Mom", windowFrame: nil, elements: [box], focusedText: "hello")
        #expect(ComputerSafety.messageBoxText(on: screen, for: .key("enter")) == "hello")
        #expect(ComputerSafety.messageBoxText(on: screen, for: .typeText(" there\n", into: nil)) == "hello there")
        #expect(ComputerSafety.sendsMessage(.key("enter"), screen: screen) && !ComputerSafety.sendsMessage(.key("shift+enter"), screen: screen))
    }

    @Test func matchesContactsAcrossScriptsAndSpellings() {
        #expect(ContactMatcher.latin("राहुल") == "rahul")
        #expect(ContactMatcher.latin("प्रिया") == "priya")
        #expect(ContactMatcher.latin("नेहा") == "neha")
        let contacts = ["Rahul Sharma", "Priya Patel", "Neha", "Aman Sharma", "Mom"]
        #expect(ContactMatcher.resolve("राहुल", in: contacts) == .one("Rahul Sharma"))
        #expect(ContactMatcher.resolve("Prriya", in: contacts) == .one("Priya Patel"))
        #expect(ContactMatcher.resolve("aman sharma", in: contacts) == .one("Aman Sharma"))
        #expect(ContactMatcher.resolve("Mom", in: contacts) == .one("Mom"))
        #expect(ContactMatcher.resolve("Zoya", in: contacts) == .unknown("Zoya"))
        #expect(ContactMatcher.resolve("Sharma", in: contacts) == .ambiguous(["Aman Sharma", "Rahul Sharma"]) || ContactMatcher.resolve("Sharma", in: contacts) == .ambiguous(["Rahul Sharma", "Aman Sharma"]))
        if case .ambiguous(let options) = ContactMatcher.resolve("Rahul", in: ["Rahul Sharma", "Rahul Verma", "Neha"]) {
            #expect(Set(options) == ["Rahul Sharma", "Rahul Verma"])
        } else {
            #expect(Bool(false))
        }
    }

    @Test func resolvesInstalledAppsByNameAndAlias() {
        let resolver = AppResolver(apps: Self.apps)
        #expect(resolver.resolve("WhatsApp")?.bundleID == "net.whatsapp.WhatsApp")
        #expect(resolver.resolve("wa")?.name == "WhatsApp")
        #expect(resolver.resolve("व्हाट्सएप")?.name == "WhatsApp")
        #expect(resolver.resolve("vs code")?.name == "Visual Studio Code")
        #expect(resolver.resolve("chrome")?.name == "Google Chrome")
        #expect(resolver.resolve("whatsap")?.name == "WhatsApp")
        #expect(resolver.resolve("insta") == nil)
        #expect(resolver.openRequest("open WhatsApp")?.name == "WhatsApp")
        #expect(resolver.openRequest("WhatsApp kholo")?.name == "WhatsApp")
        #expect(resolver.openRequest("hey Luno can you open up VS Code please")?.name == "Visual Studio Code")
        #expect(resolver.openRequest("open the pdf about black holes") == nil)
        #expect(resolver.openRequest("what's on WhatsApp") == nil)
    }

    @Test func prefersTheAppThenTheWebThenAsks() {
        let installed = AppResolver(apps: Self.apps)
        let empty = AppResolver(apps: [])
        #expect(MessagingPreferences.choose(.whatsapp, resolver: installed, browserConnected: true, order: [.app, .web, .ask])
                == .app(Self.apps[0]))
        #expect(MessagingPreferences.choose(.whatsapp, resolver: installed, browserConnected: true, order: [.web, .app, .ask])
                == .web(URL(string: "https://web.whatsapp.com")!))
        #expect(MessagingPreferences.choose(.whatsapp, resolver: empty, browserConnected: true, order: [.app, .web, .ask])
                == .web(URL(string: "https://web.whatsapp.com")!))
        if case .ask = MessagingPreferences.choose(.whatsapp, resolver: empty, browserConnected: false, order: [.app, .web, .ask]) {} else { #expect(Bool(false)) }
        if case .ask = MessagingPreferences.choose(.messages, resolver: empty, browserConnected: true, order: [.app, .web, .ask]) {} else { #expect(Bool(false)) }
        #expect(MessagingPreferences.defaultService(resolver: installed) == .whatsapp)
        #expect(MessagingPreferences.defaultService(resolver: empty) == .messages)
    }
}
