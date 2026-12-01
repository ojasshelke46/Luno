//
//  DiagramTests.swift
//  LunoTests
//
//  Prompt 12H FIX 1: diagram specs from the brain, their Mermaid, the
//  planner's "diagram, never text only" rule and follow-ups that stay on topic.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct DiagramTests {
    static let reply = """
    Here you go:
    {"title":"Roblox Studio development","kind":"flowchart","direction":"TD",
     "nodes":[{"id":"studio","label":"Roblox Studio","group":0},{"id":"explorer","label":"Explorer & Properties","group":9},
      {"id":"server-script","label":"Server \\"Script\\""},{"id":"server-script","label":"Duplicate id"},{"id":"empty","label":"  "}],
     "edges":[{"from":"studio","to":"explorer","label":"build"},{"from":"explorer","to":"ghost"},{"from":"studio","to":"studio"}],
     "steps":[{"say":"You build in Roblox Studio.","show":["studio","nope"]},{"say":"  ","show":["explorer"]}],
     "details":"- facts"}
    """

    @Test func repliesAreParsedAndRepaired() throws {
        let spec = try #require(DiagramSpec.parse(Self.reply))
        #expect(spec.nodes.map(\.id) == ["studio", "explorer", "serverscript", "serverscriptx"])
        #expect(spec.nodes[1].group == 5, "groups are clamped to the six colours")
        #expect(spec.edges.count == 1 && spec.edges[0].label == "build", "arrows to unknown boxes and self-loops dropped")
        #expect(spec.steps.count == 1, "empty sentences dropped")
        // Every box appears in some step.
        #expect(Set(spec.steps.flatMap(\.show)) == Set(spec.nodes.map(\.id)))
        #expect(spec.direction == "TD")
        #expect(DiagramSpec.parse("no json here") == nil)
        #expect(DiagramSpec.parse("{\"title\":\"x\",\"kind\":\"flowchart\",\"nodes\":[],\"edges\":[],\"steps\":[]}") == nil)
    }

    @Test func mermaidIsSafeAndStyled() throws {
        let spec = try #require(DiagramSpec.parse(Self.reply))
        let source = spec.mermaidSource
        #expect(source.hasPrefix("flowchart TD"))
        #expect(source.contains("studio[\"Roblox Studio\"]:::g0") && source.contains("studio -->|\"build\"| explorer"))
        #expect(source.contains("serverscript[\"Server 'Script'\"]"), "quotes can't break the Mermaid string")
        #expect(source.contains("classDef g0 fill:#FFD22E,stroke:#121212"))
        // A mind map is a tree from the first box.
        var map = spec
        map.kind = .mindmap
        #expect(map.mermaidSource.hasPrefix("mindmap\n  studio((\"Roblox Studio\"))") && map.mermaidSource.contains("    explorer[\"Explorer & Properties\"]"))
        #expect(map.drawingOrder.first == "studio")
        // Sequence diagrams use the model's own Mermaid.
        var sequence = spec
        sequence.kind = .sequence
        sequence.mermaid = "sequenceDiagram\n  Client->>Server: FireServer"
        #expect(sequence.mermaidSource.hasPrefix("sequenceDiagram") && !sequence.revealsStepByStep)
        #expect(DiagramCardController.fileName(for: "Roblox: Studio / dev?") == "Roblox  Studio   dev")
    }

    @Test func diagramRequestsNeverGetTextOnly() {
        let follow = ResponsePlanner.plan("Give me details and explain me through a diagram", screen: .appUI)
        #expect(follow.modalities == [.voice, .diagram], "\(follow.summary)")
        // The real 1 Dec wording: "search it" with a diagram is a diagram, not a web search for the words.
        let real = ResponsePlanner.plan("Can you search it on Google and tell me about its details with a proper diagram and graph?", screen: .appUI)
        #expect(real.modalities.contains(.diagram), "\(real.summary)")
        #expect(ResponsePlanner.plan("make a flowchart of how photosynthesis works", screen: .empty).modalities.contains(.diagram))
        #expect(ResponsePlanner.plan("show me visually how DNS works", screen: .code).modalities.contains(.diagram))
        // Pointing at the screen: draw on it instead (12F).
        #expect(ResponsePlanner.plan("explain this diagram", screen: .image).modalities == [.voice, .draw])
        #expect(ResponsePlanner.plan("explain this diagram", screen: .appUI).modalities == [.voice, .draw])
        // "No drawing" and "just tell me" still win.
        #expect(!ResponsePlanner.plan("explain the water cycle with a diagram, actually just tell me", screen: .empty).modalities.contains(.diagram))
        #expect(ResponsePlanner.plan("Give me details about Roblox Studio development", screen: .appUI).modalities.isDisjoint(with: [.diagram, .draw]))
        #expect(ResponsePlanner.plan("explain through a diagram", screen: .appUI).promptLine == nil)
    }

    @Test func followUpsStayOnTheTopic() {
        #expect(ConversationReferents.topic(from: "Give me details about Roblox Studio development") == "Roblox Studio development")
        #expect(ConversationReferents.topic(from: "Hey Luno, search about Roblox studio development updates on Chrome.") == "Roblox studio development updates")
        #expect(ConversationReferents.topic(from: "explain it through a diagram") == nil)
        #expect(ConversationReferents.topic(from: "next") == nil)
        var referents = ConversationReferents()
        referents.lastTopic = "Roblox Studio development"
        #expect(referents.resolveTopic("Can you search it on Google") == "Can you search Roblox Studio development on Google")
        #expect(referents.resolveTopic("tell me about its details") == "tell me about Roblox Studio development's details")
        #expect(referents.resolveTopic("what time is it") == "what time is it", "only searches are rewritten")
        #expect(ConversationReferents().resolveTopic("search it") == "search it")
    }
}
