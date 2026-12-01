//
//  ResponsePlannerTests.swift
//  LunoTests
//
//  Prompt 12G part 4: the planner's overrides, screen kinds, the teaching vs
//  walkthrough decision and the line it gives the brain. The 60-case
//  accuracy run is scripts/test-planner.sh (tests/planner_eval.json).
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct ResponsePlannerTests {
    @Test func overridesWinForTheTurn() {
        #expect(ResponsePlanner.plan("explain this but no drawing", screen: .image).modalities == [.voice])
        #expect(ResponsePlanner.plan("just tell me what this chart shows and compare it", screen: .image).modalities == [.voice])
        #expect(ResponsePlanner.plan("what is the capital of France, draw it", screen: .empty).modalities == [.voice, .draw])
        #expect(ResponsePlanner.plan("explain this diagram", screen: .image).override == nil)
        #expect(ResponsePlanner.plan("bas batao ye kya hai", screen: .image).override == .justTell)
    }

    @Test func teachingIsNotAWalkthrough() {
        #expect(ResponsePlanner.plan("explain this diagram with drawings, step by step", screen: .image).modalities == [.voice, .draw])
        #expect(ResponsePlanner.plan("walk me through setting up GitHub two factor", screen: .appUI).modalities == [.walkthrough])
        #expect(ResponsePlanner.plan("how do I find the export button", screen: .appUI).modalities == [.voice, .point])
        #expect(ResponsePlanner.plan("point at the ball in this paused video with an arrow", screen: .video).modalities == [.voice, .draw])
        #expect(ResponsePlanner.plan("show me where the N plus is", screen: .image).modalities == [.voice, .point])
    }

    @Test func classifiesTheScreen() {
        #expect(ScreenKind.classify(bundleID: "com.apple.Preview", windowTitle: "resonance.png") == .image)
        #expect(ScreenKind.classify(bundleID: "com.apple.Preview", windowTitle: "chapter-6.pdf") == .document)
        #expect(ScreenKind.classify(bundleID: "com.microsoft.VSCode", windowTitle: "main.swift") == .code)
        #expect(ScreenKind.classify(bundleID: "com.google.Chrome", windowTitle: "Projectile motion - YouTube") == .video)
        #expect(ScreenKind.classify(bundleID: "com.google.Chrome", windowTitle: "notes.pdf") == .document)
        #expect(ScreenKind.classify(bundleID: "com.apple.systempreferences", windowTitle: "Appearance") == .appUI)
        #expect(ScreenKind.classify(bundleID: "com.apple.finder", windowTitle: "") == .empty)
        #expect(ScreenKind.classify(bundleID: nil, windowTitle: nil) == .empty)
    }

    @Test func tellsTheBrainThePlan() {
        let teaching = ResponsePlanner.plan("explain this chart and compare it with last year", screen: .image)
        #expect(teaching.modalities == [.voice, .draw, .card])
        #expect(teaching.promptLine?.contains("teach it with drawings") == true && teaching.promptLine?.contains("[CARD]") == true)
        #expect(ResponsePlanner.plan("send Rahul hi on WhatsApp", screen: .appUI).promptLine == nil)
        #expect(ResponsePlanner.plan("explain this but no drawing", screen: .image).promptLine?.contains("do not draw") == true)
        #expect(ResponsePlanner.plan("why is the sky blue", screen: .empty).summary.hasPrefix("voice"))
    }

    @Test func readsTheCapabilityList() {
        var available = Set(CapabilityRegistry.ID.allCases)
        available.remove(.browser)
        let search = ResponsePlanner.plan("open the Wikipedia page for black holes in a background tab", screen: .empty, available: available)
        #expect(search.modalities == [.action] && search.reason.contains("browser"))
        let everything = ResponsePlanner.plan("open the Wikipedia page for black holes in a background tab", screen: .empty)
        #expect(!everything.reason.contains("is off"))
        available.remove(.drawing)
        #expect(ResponsePlanner.plan("explain this diagram", screen: .image, available: available).modalities == [.voice, .point])
        let registry = CapabilityRegistry(sources: .init())
        registry.sources.browserName = { nil }
        #expect(!registry.availableIDs.contains(.browser) && registry.availableIDs.contains(.drawing))
    }

    @Test func circledQuestionsArePlannedToo() {
        // The real miss on 1 Dec: a circled chemistry image, "explain me this organic chemistry concept right here", answered as a card only.
        let circled = ResponsePlanner.plan("can you explain me this organic chemistry concept right here", screen: .image, aboutTheScreen: true)
        #expect(circled.modalities.contains(.draw))
        let button = ResponsePlanner.plan("Explain what I circled in more detail, simply, step by step.", screen: .image, aboutTheScreen: true)
        #expect(button.modalities == [.voice, .draw])
        let prompt = CircleImages.prompt(question: "explain this", text: "", plan: circled)
        #expect(prompt.contains("teach it with drawings") && prompt.contains("screen1") && !prompt.contains("put details in the card"))
        #expect(CircleImages.prompt(question: nil, text: "").contains("put details in the card"))
        #expect(ResponsePlanner.plan("translate this", screen: .image, aboutTheScreen: true).modalities == [.voice])
    }

    @Test func messageAsANounIsNotSending() {
        #expect(IntentRouter.classify("explain this error message") != .message)
        #expect(IntentRouter.classify("read me the last message") != .message)
        #expect(IntentRouter.classify("message Rahul good morning") == .message)
        #expect(IntentRouter.classify("send a message to Priya") == .message)
        #expect(MessageSlots.parse("explain this error message") == nil)
        #expect(ResponsePlanner.plan("how do I export this sheet as CSV in Numbers", screen: .appUI).modalities == [.walkthrough])
    }
}
