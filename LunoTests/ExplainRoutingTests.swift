//
//  ExplainRoutingTests.swift
//  LunoTests
//
//  Explain Mode (12L) slice L5: which questions open the explainer (by
//  class, in English, Hinglish, Hindi and Marathi), how "this" is resolved
//  (ink, then the thing under the pointer, then the front window), where the
//  ink falls in the sentence, and the fact checker's reply.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

struct ExplainRouterTests {
    @Test("Mechanism questions open the explainer, in every language", arguments: [
        "How does a jet engine work?",
        "how does the heart pump blood",
        "How is glass made?",
        "What's inside a battery?",
        "what happens inside a nuclear reactor",
        "photosynthesis kaise kaam karta hai",
        "rocket kaise udta hai",
        "dil kaise dhadakta hai",
        "इंजन कैसे काम करता है",
        "बैटरी के अंदर क्या होता है",
        "पंप कसं काम करतं",
        "fridge kasa kaam karto",
        "show me how a lock works",
        "explain gears in 3D",
        "समझाओ और दिखाओ कैसे बिजली बनती है",
        "Tell me this windmill structure and in diagram draw diagram of it",
        "what is the structure of a wind turbine",
        "anatomy of the human eye",
        "explain a transformer with a diagram",
        "show the parts of a flower",
        "is windmill ki banawat batao",
        "पवनचक्की की संरचना बताओ",
    ])
    func opens(_ question: String) {
        #expect(ExplainRouter.wants(question))
    }

    @Test("Interface, opinion and outcome questions stay with the voice answer", arguments: [
        "How do I turn on dark mode?",
        "how to export this as PDF",
        "where is the share button",
        "how does this button work",
        "how does this setting work",
        "how does this function work",
        "How does this look?",
        "how did the meeting go",
        "how does the movie end",
        "how do these two compare",
        "what time is it",
        "explain this",
        "what's the structure of this page",
        "draw a diagram on this screenshot",
        "make a flowchart of my morning routine",
        "highlight the structure on the screen",
    ])
    func staysOut(_ question: String) {
        #expect(!ExplainRouter.wants(question))
    }

    @Test("Explain words open it only with ink on something that isn't a control or text")
    func explainNeedsInk() {
        #expect(ExplainRouter.wants("explain this", hasInk: true))
        #expect(ExplainRouter.wants("ise samjhao", hasInk: true))
        #expect(ExplainRouter.wants("हे समजावून सांग", hasInk: true))
        #expect(!ExplainRouter.wants("explain this error", hasInk: true))
        #expect(!ExplainRouter.wants("samjhao", hasInk: false))
    }

    @Test("The question hints at a visual type")
    func hints() {
        #expect(ExplainRouter.visualHint("show the heart in 3D") == .model3d)
        #expect(ExplainRouter.visualHint("explain this chart of rainfall") == .chart)
        #expect(ExplainRouter.visualHint("how do I solve this equation") == .math)
        #expect(ExplainRouter.visualHint("how does binary search work") == .code)
        #expect(ExplainRouter.visualHint("the history of printing") == .timeline)
        #expect(ExplainRouter.visualHint("how does the water cycle work") == .diagram2d)
        #expect(ExplainRouter.visualHint("how does a jet engine work") == nil)
    }
}

struct ExplainTargetTests {
    static let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)

    static func path(_ points: [CGPoint], start: TimeInterval = 100) -> CirclePath {
        var path = CirclePath()
        for (index, point) in points.enumerated() { path.add(point, at: start + Double(index) * 0.02) }
        return path
    }

    static func loop(centre: CGPoint, radius: CGFloat) -> CirclePath {
        path((0...24).map { step in
            let angle = Double(step) / 24 * 2 * .pi
            return CGPoint(x: centre.x + radius * cos(angle), y: centre.y + radius * sin(angle))
        })
    }

    @Test("Ink wins over the element and the window")
    func inkFirst() {
        let ink = Self.loop(centre: CGPoint(x: 400, y: 300), radius: 60)
        let target = ExplainTargetResolver.resolve(stroke: ink, element: (CGRect(x: 10, y: 10, width: 50, height: 50), "Image"),
                                                   window: (CGRect(x: 0, y: 0, width: 800, height: 600), "Editor"), screen: Self.screen)
        #expect(target.source == .ink)
        #expect(target.rect.contains(CGPoint(x: 400, y: 300)))
        #expect(target.strokes.count == 1)
        #expect(target.inkStartedAt == 100)
        #expect(target.description.contains("circled"))
    }

    @Test("A twitch isn't ink: the element under the pointer is next, then the window, then the screen")
    func fallbackOrder() {
        let twitch = Self.path([CGPoint(x: 400, y: 300), CGPoint(x: 401, y: 300), CGPoint(x: 402, y: 301)])
        #expect(!ExplainTargetResolver.isInk(twitch))
        let element = (rect: CGRect(x: 100, y: 100, width: 300, height: 200), name: "Image, engine diagram")
        let window = (rect: CGRect(x: 0, y: 0, width: 1000, height: 800), title: "Preview")
        #expect(ExplainTargetResolver.resolve(stroke: twitch, element: element, window: window, screen: Self.screen).source == .element)
        // A pane that fills most of the screen isn't "this".
        let pane = (rect: CGRect(x: 0, y: 0, width: 1400, height: 880), name: "Group")
        #expect(ExplainTargetResolver.resolve(stroke: nil, element: pane, window: window, screen: Self.screen).source == .window)
        #expect(ExplainTargetResolver.resolve(stroke: nil, element: nil, window: nil, screen: Self.screen).source == .screen)
    }

    @Test("Shapes read as words, and short marks grow to a useful box")
    func shapes() {
        let underline = Self.path((0...10).map { CGPoint(x: 200 + Double($0) * 20, y: 500) })
        #expect(ExplainTargetResolver.shape(of: underline) == "underlined")
        let underlineBox = ExplainTargetResolver.inkRect(underline, screen: Self.screen)
        // The words sit above an underline.
        #expect(underlineBox.minY < 500 - 20)
        #expect(underlineBox.height >= ExplainTargetResolver.minimumInkBox.height)

        let tap = Self.path([CGPoint(x: 700, y: 400), CGPoint(x: 703, y: 404), CGPoint(x: 706, y: 401), CGPoint(x: 712, y: 409), CGPoint(x: 700, y: 410)])
        #expect(ExplainTargetResolver.shape(of: tap) == "tapped")
        let tapBox = ExplainTargetResolver.inkRect(tap, screen: Self.screen)
        #expect(tapBox.width >= ExplainTargetResolver.minimumInkBox.width && tapBox.height >= ExplainTargetResolver.minimumInkBox.height)

        let corner = Self.path((0...10).map { CGPoint(x: 1430 + Double($0), y: 890 + Double($0)) })
        #expect(Self.screen.contains(ExplainTargetResolver.inkRect(corner, screen: Self.screen)))
    }

    @Test("The crop grows by a fifth on each side and stays on screen")
    func expanded() {
        let grown = ExplainTargetResolver.expanded(CGRect(x: 100, y: 100, width: 100, height: 50), within: Self.screen)
        #expect(grown == CGRect(x: 80, y: 90, width: 140, height: 70))
        let edge = ExplainTargetResolver.expanded(CGRect(x: 0, y: 0, width: 100, height: 100), within: Self.screen)
        #expect(edge.minX == 0 && edge.minY == 0)
    }

    @Test("[ink] goes where the user was in the sentence when they started drawing")
    func aligned() {
        let partials: [(time: TimeInterval, text: String)] = [(99.0, "how does"), (100.5, "how does this part"), (101.0, "how does this part work")]
        #expect(ExplainTargetResolver.aligned(transcript: "how does this part work", partials: partials, inkStartedAt: 100)
                == "how does [ink] this part work")
        #expect(ExplainTargetResolver.aligned(transcript: "how does this work", partials: partials, inkStartedAt: 98)
                == "[ink] how does this work")
        #expect(ExplainTargetResolver.aligned(transcript: "how does this work", partials: partials, inkStartedAt: nil) == "how does this work")
    }
}

struct ExplainVerifierTests {
    static func spec(_ says: [String]) throws -> SceneSpec {
        let beats = says.map { #"{"say":"\#($0)"}"# }.joined(separator: ",")
        return try #require(SceneSpec.parse(#"{"title":"t","visual":"diagram2d","beats":[\#(beats)]}"#))
    }

    @Test("Fixes are 0-based, in range and non-empty; sources keep only web links")
    func parse() {
        let reply = """
        Here you go: {"fixes":[{"beat":2,"say":"It spins at about ten thousand turns a minute."},{"beat":9,"say":"out of range"},{"beat":1,"say":"  "}],
        "sources":[{"title":"A reference","url":"https://example.org/a"},{"title":"Local","url":"file:///etc/passwd"},{"title":"","url":"https://x.org"}]}
        """
        let report = ExplainVerifier.parse(reply, beatCount: 3)
        #expect(report.fixes == [.init(beat: 1, say: "It spins at about ten thousand turns a minute.")])
        #expect(report.sources.count == 2)
        #expect(report.sources[0].url == "https://example.org/a")
        #expect(report.sources[1].url == nil)
        #expect(ExplainVerifier.parse("no json here", beatCount: 3) == .init())
    }

    @Test("Numbers, superlatives and discoveries are checked; plain description isn't")
    func factCheck() throws {
        #expect(ExplainVerifier.needsFactCheck(try Self.spec(["The fan pulls in air.", "It spins at 10000 rpm."])))
        #expect(ExplainVerifier.needsFactCheck(try Self.spec(["This is the largest muscle."])))
        #expect(ExplainVerifier.needsFactCheck(try Self.spec(["It was invented to pump water."])))
        #expect(!ExplainVerifier.needsFactCheck(try Self.spec(["Air comes in at the front.", "It leaves at the back, faster."])))
    }

    @Test("Questions about things that change also get a web check")
    func webCheck() {
        #expect(ExplainVerifier.needsWebCheck("how does the latest phone chip work"))
        #expect(ExplainVerifier.needsWebCheck("how does the 2026 model differ"))
        #expect(ExplainVerifier.needsWebCheck("abhi ka naya engine kaise kaam karta hai"))
        #expect(!ExplainVerifier.needsWebCheck("how does a jet engine work"))
    }

    @Test("Corrections are said in the explanation's language")
    func corrections() {
        let fix = ExplainVerifier.Fix(beat: 0, say: "x")
        #expect(ExplainVerifier.correction(fix, languageCode: "en-IN").hasPrefix("One correction"))
        #expect(ExplainVerifier.correction(fix, languageCode: "hi-IN").hasPrefix("एक सुधार"))
        #expect(ExplainVerifier.correction(fix, languageCode: "mr-IN").hasPrefix("एक दुरुस्ती"))
    }

    @Test("Structure problems are named")
    func structure() throws {
        #expect(ExplainVerifier.structuralIssues(try Self.spec(["Air comes in."])).isEmpty)
        let long = Array(repeating: "word", count: 60).joined(separator: " ")
        #expect(ExplainVerifier.structuralIssues(try Self.spec([long])).contains { $0.contains("too long") })
    }
}
