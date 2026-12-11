//
//  BrainRescueTests.swift
//  LunoTests
//
//  Prompt 12K: the classes behind "stuck on simple tasks": names in any
//  Indic script, a restated request taken as the message, new requests
//  swallowed by a waiting task, quizzes and app writes routed to the voice
//  lane, one-page documents, clicks that "succeeded" without changing
//  anything, and the wrong chat.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

struct BrainRescueTests {
    @Test func indicScriptsMatchLatinContacts() {
        #expect(ContactMatcher.key("પાર્થ") == "parth")           // Gujarati
        #expect(ContactMatcher.key("রাহুল") == "rahul")            // Bengali
        #expect(ContactMatcher.key("ਰਾਹੁਲ") == "rahul")             // Gurmukhi
        #expect(ContactMatcher.score("પાર્થ પાર્થ", "Parth Shah") > 0.75)
        #expect(ContactMatcher.resolve("પાર્થ", in: ["Parth Shah", "Rahul"]) == .one("Parth Shah"))
    }

    @Test func aRestatedRequestGivesItsWordsNotTheWholeSentence() {
        let answer = MessageSlots.textAnswer("can you message Parth saying when are you coming?", knownNames: ["Parth Shah"])
        guard case .restated(let slots) = answer else { Issue.record("expected restated, got \(answer)"); return }
        #expect(slots.text == "when are you coming?")
        #expect(MessageSlots.textAnswer("when are you coming?", knownNames: []) == .words("when are you coming?"))
        #expect(MessageSlots.textAnswer("And tell me what are the updates on mail?", knownNames: []) == .newRequest)
        #expect(MessageSlots.textAnswer("never mind", knownNames: []) == .cancel)
    }

    @Test func tellMeIsNeverAMessage() {
        #expect(MessageSlots.parse("And tell me what are the updates on mail? Just tell me today's mail.", knownNames: []) == nil)
        // …but "tell me" inside the message is the message.
        #expect(MessageSlots.parse("message Rahul on WhatsApp saying tell me when you reach", knownNames: ["Rahul"])?.text == "tell me when you reach")
    }

    @Test func aNewRequestIsNotAWaitingTasksAnswer() {
        #expect(WaitingReply.isNewRequest("And tell me what are the updates on mail?", confirming: false))
        #expect(WaitingReply.isNewRequest("can you turn on do not disturb", confirming: false))
        #expect(!WaitingReply.isNewRequest("when are you coming?", confirming: false))
        #expect(!WaitingReply.isNewRequest("Rahul Sharma", confirming: false))
        #expect(!WaitingReply.isNewRequest("yes send it", confirming: true))
        #expect(WaitingReply.isNewRequest("turn on do not disturb for an hour", confirming: true))
    }

    @Test func quizzesAndAppWritesRouteToTasks() {
        for sentence in ["solve this quiz", "solve this quiz and click the right answers", "answer all the questions on this page",
                         "attempt this MCQ test", "click the correct options in this form", "ye quiz solve karo"] {
            #expect(OnScreenAnswering.wants(sentence), "\(sentence)")
            #expect(IntentRouter.classify(sentence) == .appTask, "\(sentence)")
        }
        for sentence in ["what is a quiz", "make a quiz about the solar system", "how do I answer interview questions"] {
            #expect(!OnScreenAnswering.wants(sentence), "\(sentence)")
        }
        #expect(OnScreenAnswering.saysSubmit("solve this quiz and submit it"))
        #expect(!OnScreenAnswering.saysSubmit("fill this form but don't submit"))
        #expect(OnScreenAnswering.goal(for: "solve this quiz").contains("Don't press the final Submit"))
        #expect(IntentRouter.classify("write notes on python recursion in Notes") == .appTask)
        #expect(IntentRouter.classify("find the email from Amazon in Mail and summarize it") == .appTask)
    }

    @Test func lengthTargets() {
        #expect(LengthTarget.parse("make a 5 page PDF report on EVs") == LengthTarget(minimumPages: 5, maximumPages: 6, reason: "asked for 5 pages"))
        #expect(LengthTarget.parse("a five-page essay").minimumPages == 5)
        #expect(LengthTarget.parse("write a 2000 word article as a PDF").minimumPages == 3)  // 2000 words at 620 a page
        #expect(LengthTarget.parse("make a one pager on our product").maximumPages == 1)
        #expect(LengthTarget.parse("make a summary PDF of this").maximumPages == 1)
        #expect(LengthTarget.parse("make a detailed report on solar").minimumPages == 4)
        #expect(LengthTarget.parse("make notes on recursion as a pdf").minimumPages == 2)
        #expect(LengthTarget.parse("make a 5 page PDF report").accepts(pages: 5))
        #expect(!LengthTarget.parse("make a 5 page PDF report").accepts(pages: 1))
    }

    @Test func pagesNeverBreakThroughALine() {
        // 120 lines of 20 px, a heading every 10 lines, a 300 px picture in the middle.
        var boxes: [PageBreaker.Box] = []
        var y: CGFloat = 0
        for line in 0..<120 {
            if line % 10 == 0 { boxes.append(.init(top: y, bottom: y + 30, keepsWithNext: true)); y += 34 }
            boxes.append(.init(top: y, bottom: y + 20))
            y += 23
            if line == 60 { boxes.append(.init(top: y, bottom: y + 300)); y += 304 }
        }
        let plan = PageBreaker.plan(boxes: boxes, totalHeight: y + 40, pageHeight: 1000)
        #expect(plan.bands.count >= 4)
        #expect(plan.unavoidableCuts == 0)
        for cut in plan.bands.dropFirst().map(\.lowerBound) {
            #expect(!boxes.contains { $0.top < cut - 0.5 && $0.bottom > cut + 0.5 }, "cut at \(cut) splits a box")
            // No heading ends a page.
            #expect(!boxes.contains { $0.keepsWithNext && $0.bottom <= cut && $0.bottom > cut - 40 })
        }
        // Bands are contiguous and cover the content.
        for (first, second) in zip(plan.bands, plan.bands.dropFirst()) { #expect(first.upperBound == second.lowerBound) }
    }

    @Test func sectionsCutOffAreTrimmedAndChecked() throws {
        let (section, trimmed) = try DocumentWriter.parseSection(#"{"paragraphs": ["A full sentence.", "Another one. And this stops mid"]}"#)
        #expect(trimmed)
        #expect(section.paragraphs?.last == "Another one.")
        #expect(throws: (any Error).self) { try DocumentWriter.parseSection(#"{"paragraphs": ["never closed"#) }
        let document = LunoDocument(title: "T", sections: [.init(heading: "Alpha", paragraphs: ["The end of alpha is here."]),
                                                          .init(heading: "Beta", paragraphs: ["Beta finishes with these words."])])
        let good = DocumentCheck.check(pages: ["T\nAlpha\nThe end of alpha is here.", "Beta\nBeta finishes with these words."], document: document)
        #expect(good.missingHeadings.isEmpty && good.missingEndings.isEmpty && good.splitLines.isEmpty)
        let cut = DocumentCheck.check(pages: ["T\nAlpha\nThe end of alpha is here.\nBeta\nBeta finishes with"], document: document)
        #expect(cut.missingEndings == ["Beta"])
    }

    @Test func clicksAreCheckedAgainstState() {
        let radio = ElementState(role: "AXRadioButton", value: "0", selected: nil, focused: false, expanded: nil)
        #expect(!radio.differs(from: radio))
        #expect(ElementState(role: "AXRadioButton", value: "1", selected: nil, focused: false, expanded: nil).differs(from: radio))
        // Gone after the click (the page moved on): changed.
        #expect(ElementState().differs(from: radio))
        // Focus alone isn't a change.
        #expect(!ElementState(role: "AXRadioButton", value: "0", selected: nil, focused: true, expanded: nil).differs(from: radio))
        #expect(GroundedClick.isChecked(role: "AXRadioButton") && GroundedClick.isChecked(role: "AXCheckBox"))
        #expect(!GroundedClick.isChecked(role: "AXButton"))   // Submit and Send are never retried
    }

    @Test func textMarksReadTopToBottom() {
        let marks = ComputerController.marks(from: [("B option", CGRect(x: 300, y: 100, width: 80, height: 14)),
                                                    ("Question 1", CGRect(x: 20, y: 40, width: 120, height: 16)),
                                                    ("A option", CGRect(x: 20, y: 102, width: 80, height: 14))])
        #expect(marks.map(\.id) == ["m1", "m2", "m3"])
        #expect(marks.map(\.label) == ["Question 1", "A option", "B option"])
    }

    @Test func theRightChatBeforeSending() {
        #expect(MessageIntent.contact(ofGoal: #"send Parth Shah "when are you coming?" on WhatsApp"#) == "Parth Shah")
        let chat = ScreenSummary(appName: "WhatsApp", bundleID: nil, windowTitle: "WhatsApp", windowFrame: nil, elements: [
            ScreenElement(id: "e1", role: "AXStaticText", label: "Parth Shah", value: nil, frame: .zero, isEnabled: true, isFocused: false, isSecure: false, actions: []),
            ScreenElement(id: "e2", role: "AXTextArea", label: "Type a message", value: "Rahul", frame: .zero, isEnabled: true, isFocused: true, isSecure: false, actions: []),
        ], truncated: false)
        #expect(ChatHeader.shows("Parth", on: chat))
        #expect(ChatHeader.shows("પાર્થ", on: chat))
        // A name typed in the message box isn't the chat header.
        #expect(!ChatHeader.shows("Rahul", on: chat))
    }

    @Test @MainActor func plannerRequestsUseTheStrongestModel() {
        var request = LunoBrainRequest(userTranscript: "x", screenCaptures: [], conversationHistory: [])
        #expect(!request.wantsStrongestModel)
        request.workerLane = nil
        #expect(request.wantsStrongestModel)
        #expect(request.limitsSummary(model: "m").contains("max output 1536 tokens"))
        #expect(CodexProvider.strongest(in: [["model": "gpt-5.4-mini"], ["model": "gpt-5.5"]]) == "gpt-5.5")
        #expect(CodexProvider.strongest(in: [["model": "a-mini"], ["model": "b", "isDefault": true]]) == "b")
    }
}
