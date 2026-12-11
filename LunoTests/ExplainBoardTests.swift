//
//  ExplainBoardTests.swift
//  LunoTests
//
//  Explain Mode (12L) slice L7: the 2D visuals' state and layout, and the
//  ladder that asks again, then for a diagram, before showing words.
//

import AppKit
import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct ExplainBoardTests {
    static func spec(_ json: String) throws -> SceneSpec { try #require(SceneSpec.parse(json)) }

    static let cycle = #"""
    {"title": "a cycle", "visual": "diagram2d",
     "parts": [{"id": "a", "name": "A", "geometry": {"type": "box"}, "position": [0, 1, 0]},
               {"id": "b", "name": "B", "geometry": {"type": "box"}, "position": [1, 0, 0], "hidden": true},
               {"id": "c", "name": "C", "geometry": {"type": "box"}, "position": [0, -1, 0]}],
     "flows": [{"id": "loop", "path": [[0, 1, 0], [1, 0, 0], [0, -1, 0], [0, 1, 0]], "color": "#3A7BD5"}],
     "beats": [{"say": "A.", "focus": "a"}, {"say": "Then B.", "actions": [{"do": "reveal", "parts": ["b"]}, {"do": "highlight", "parts": ["b"]}]},
               {"say": "Round again.", "actions": [{"do": "flow", "flow": "loop"}]}]}
    """#

    @Test("Steps spread over the beats so the last beat shows them all")
    func spreading() {
        #expect(Explain2DBoard.spreadStep(beatIndex: 0, beatCount: 4, stepCount: 2) == 0)
        #expect(Explain2DBoard.spreadStep(beatIndex: 3, beatCount: 4, stepCount: 2) == 1)
        #expect(Explain2DBoard.spreadStep(beatIndex: 1, beatCount: 2, stepCount: 6) == 5)
        #expect(Explain2DBoard.spreadStep(beatIndex: 0, beatCount: 0, stepCount: 3) == -1)
        #expect(Explain2DBoard.clampedStep(5, count: 5) == 4)
        #expect(Explain2DBoard.clampedStep(-2, count: 5) == 0)
    }

    @Test("Positioned boxes keep their layout (up is up) and flows become arrows between them")
    func diagramLayout() throws {
        let layout = Diagram2DLayout.make(try Self.spec(Self.cycle))
        #expect(layout.nodes.count == 3)
        let a = try #require(layout.nodes.first { $0.id == "a" }), c = try #require(layout.nodes.first { $0.id == "c" })
        #expect(a.centre.y < c.centre.y)
        #expect(layout.nodes.allSatisfy { (0...1).contains($0.centre.x) && (0...1).contains($0.centre.y) })
        #expect(layout.edges.map { "\($0.from)>\($0.to)" } == ["a>b", "b>c", "c>a"])
        #expect(layout.edges.allSatisfy { $0.flowID == "loop" })
    }

    @Test("Boxes without positions go on a circle for a cycle, in rows otherwise, joined in order")
    func diagramFallbackLayout() throws {
        let process = try Self.spec(#"{"title": "steps", "visual": "diagram2d", "parts": [{"id": "one", "geometry": {"type": "box"}}, {"id": "two", "geometry": {"type": "box"}}, {"id": "three", "geometry": {"type": "box"}}], "beats": ["Go."]}"#)
        let rows = Diagram2DLayout.make(process)
        #expect(Set(rows.nodes.map { $0.centre.y }).count == 1)
        #expect(rows.edges.map { "\($0.from)>\($0.to)" } == ["one>two", "two>three"])
        #expect(!Diagram2DLayout.overlaps(rows.nodes.map(\.centre)))

        let cycle = try Self.spec(#"{"title": "the rock cycle", "visual": "diagram2d", "parts": [{"id": "one", "geometry": {"type": "box"}}, {"id": "two", "geometry": {"type": "box"}}, {"id": "three", "geometry": {"type": "box"}}, {"id": "four", "geometry": {"type": "box"}}], "beats": ["Go."]}"#)
        let circle = Diagram2DLayout.make(cycle)
        #expect(circle.edges.last.map { "\($0.from)>\($0.to)" } == "four>one")
        #expect(!Diagram2DLayout.overlaps(circle.nodes.map(\.centre)))
        #expect(Diagram2DLayout.grid(7).count == 7 && !Diagram2DLayout.overlaps(Diagram2DLayout.grid(7)))
    }

    @Test("Beats reveal, highlight and run arrows on the board")
    func boardFollowsBeats() throws {
        let spec = try Self.spec(Self.cycle)
        let board = Explain2DBoard(spec: spec)
        #expect(board.shown == ["a", "c"])
        board.perform(spec.beats[0], index: 0)
        #expect(board.highlighted == ["a"])
        board.perform(spec.beats[1], index: 1)
        #expect(board.shown == ["a", "b", "c"] && board.highlighted == ["b"])
        board.perform(spec.beats[2], index: 2)
        #expect(board.runningFlows == ["loop"] && board.highlighted.isEmpty)
        let replayed = board.replayed(through: 1)
        #expect(replayed.shown.contains("b") && replayed.runningFlows.isEmpty)
    }

    @Test("A board started mid-stream steps one per beat, then spreads once it has the whole reply")
    func boardAdoptsTheFinalReply() throws {
        let full = try Self.spec(#"{"title": "t", "visual": "timeline", "events": [{"when": "1", "title": "a"}, {"when": "2", "title": "b"}, {"when": "3", "title": "c"}, {"when": "4", "title": "d"}], "beats": ["one", "two"]}"#)
        var partial = full
        partial.beats = Array(full.beats.prefix(1))
        let board = Explain2DBoard(spec: partial, complete: false)
        board.perform(full.beats[0], index: 0)
        #expect(board.step == 0)
        board.adopt(full)
        board.perform(full.beats[1], index: 1)
        #expect(board.step == 3)
        #expect(board.replayed(through: 1).step == 3)
    }

    @Test("Math steps follow step actions, 0-based")
    func mathSteps() throws {
        let spec = try Self.spec(#"{"title": "m", "visual": "math", "steps": [{"expr": "a", "note": ""}, {"expr": "b", "note": ""}, {"expr": "c", "note": ""}], "beats": [{"say": "x", "actions": [{"do": "step", "index": 0}]}, {"say": "y", "actions": [{"do": "step", "index": 2}]}]}"#)
        let board = Explain2DBoard(spec: spec)
        board.perform(spec.beats[0], index: 0)
        #expect(board.step == 0)
        board.perform(spec.beats[1], index: 1)
        #expect(board.step == 2)
        #expect(ExplainSave.boardImage(board, size: CGSize(width: 320, height: 240), scale: 1) != nil)
    }

    @Test("Replies that can't be drawn are reported; drawable ones and ones already playing aren't")
    func unusableReplies() {
        let window = ExplainerWindowController()
        func problems(_ reply: String) -> [String]? {
            let session = ExplainSession(speaker: nil, languageCode: nil, window: window, screen: NSScreen.screens[0])
            session.feed(reply)
            defer { session.close() }
            return session.unusableProblems()
        }
        #expect(problems("Sorry, no.") == ["the reply wasn't one JSON object"])
        #expect(problems(#"{"title": "x", "visual": "model3d", "beats": [{"say": "Words."}]}"#)?.contains("no parts to draw") == true)
        #expect(problems(#"{"title": "x", "visual": "code", "beats": ["Words."]}"#)?.contains("no code content") == true)
        #expect(problems(#"{"title": "x", "visual": "timeline", "events": [{"when": "1", "title": "a"}], "beats": ["Words."]}"#) == nil)
    }

    @Test("The second retry asks for a 2D diagram")
    func retryLadder() {
        var request = LunoBrainRequest(userTranscript: "how does a lock work", screenCaptures: [], conversationHistory: [])
        request.plannerInstructions = "original"
        let origin = ExplainOrigin(question: "how does a lock work", languageCode: "hi-IN", brainRequest: request,
                                   screen: NSScreen.screens[0], busy: BusyRegion())
        let first = CompanionManager.retryOrigin(origin, attempt: 0, problems: ["no parts to draw"])
        #expect(first.brainRequest.userTranscript.contains("couldn't be drawn (no parts to draw)"))
        #expect(first.brainRequest.plannerInstructions == "original")
        let second = CompanionManager.retryOrigin(first, attempt: 1, problems: ["no parts to draw"])
        #expect(second.brainRequest.userTranscript.contains("\"visual\": \"diagram2d\""))
        #expect(second.brainRequest.plannerInstructions?.contains("The question suggests diagram2d") == true)
        #expect(CompanionManager.explainRetries == 2)
    }

    @Test func windowGoesUpSketchingBeforeTheReplyAndTakesItsTitle() {
        let window = ExplainerWindowController()
        let session = ExplainSession(speaker: nil, languageCode: nil, window: window, screen: NSScreen.screens[0])
        session.showSketching(question: "How does a water pump work?")
        #expect(window.isShowing)
        #expect(session.firstVisibleAt != nil)
        #expect(window.model.title == "how does a water pump work")
        #expect(!window.model.hasContent)
        session.feed(#"{"title": "Inside A Pump", "visual": "model3d""#)
        #expect(window.model.title == "inside a pump")
        session.close()
    }

    @Test("An intro becomes the first beat, once, wherever the model put it")
    func introIsTheFirstBeat() throws {
        let spec = try Self.spec(#"{"title": "a pump", "visual": "model3d", "intro": "A pump pushes water uphill.", "parts": [{"id": "case", "geometry": {"type": "box"}}], "beats": ["First the case.", "Then it spins."], "opening": "Ignored second intro."}"#)
        #expect(spec.beats.map(\.say) == ["A pump pushes water uphill.", "First the case.", "Then it spins."])
        #expect(spec.beats.first?.isIntro == true && spec.beats.dropFirst().allSatisfy { !$0.isIntro })
    }

    @Test("The intro is spoken while the parts still stream, and the finished reply doesn't repeat it")
    func introSpeaksBeforeTheParts() {
        let speaker = ManualSpeaker()
        let window = ExplainerWindowController()
        let session = ExplainSession(speaker: speaker, languageCode: nil, window: window, screen: NSScreen.screens[0])
        session.feed(#"{"title": "a pump", "visual": "model3d", "intro": "A pump pushes water uphill.", "parts": ["#)
        #expect(speaker.queued.map(\.text) == ["A pump pushes water uphill."])
        #expect(window.isShowing)
        session.feed(#"{"id": "case", "name": "Case", "geometry": {"type": "box"}}, {"id": "rotor", "name": "Rotor", "geometry": {"type": "cylinder"}}], "beats": [{"say": "First the case.", "focus": "case"}, {"say": "Then the rotor spins.", "focus": "rotor"}]}"#)
        session.finish()
        speaker.play(0)
        speaker.play(1)
        #expect(speaker.queued.map(\.text) == ["A pump pushes water uphill.", "First the case.", "Then the rotor spins."])
        #expect(window.model.beatCount == 3)
        session.close()
    }
}
