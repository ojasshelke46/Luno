//
//  ExplainSpecTests.swift
//  LunoTests
//
//  Prompt 12L slice L2: the scene spec. 40 generated specs (valid and
//  deliberately broken) must come out repaired and within limits, streamed
//  in any chunk sizes the same as parsed whole, and malformed replies must
//  never crash or leave an unshowable spec marked showable.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

/// A small deterministic generator, so the 40 specs are the same every run.
struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58476D1CE4E5B9
        value = (value ^ (value >> 27)) &* 0x94D049BB133111EB
        return value ^ (value >> 31)
    }
}

enum SpecFactory {
    static let geometries: [@Sendable (inout SeededGenerator) -> String] = [
        { _ in #"{"type": "box", "size": [0.6, 0.4, 0.3]}"# },
        { generator in #"{"type": "sphere", "radius": \#(Double.random(in: 0.05...0.8, using: &generator))}"# },
        { _ in #"{"type": "cylinder", "radius": 0.2, "height": 1.2}"# },
        { _ in #"{"type": "cone", "radiusTop": 0.1, "radiusBottom": 0.4, "height": 0.8}"# },
        { _ in #"{"type": "torus", "ring": 0.5, "pipe": 0.08}"# },
        { _ in #"{"type": "capsule", "radius": 0.15, "height": 0.9}"# },
        { _ in #"{"type": "lathe", "profile": [[0.3, -0.5], [0.45, 0], [0.3, 0.5], [0.1, 0.7]], "sweepAngle": 270}"# },
        { _ in #"{"type": "extrude", "shape": [[0, 0], [0.6, 0], [0.5, 0.4], [0.1, 0.5]], "depth": 0.1}"# },
        { _ in #"{"type": "tube", "points": [[-0.8, 0, 0], [0, 0.3, 0.2], [0.8, 0, 0]], "radius": 0.05}"# },
        { _ in #"{"type": "blob", "spheres": [[0, 0, 0, 0.4], [0.3, 0.1, 0, 0.3]]}"# },
        { _ in #"{"type": "text3d", "text": "A", "size": 0.3}"# },
        { _ in #"{"type": "plane", "size": [1, 0.5]}"# },
    ]

    /// A spec as the model might write it. `broken` adds the mistakes models make.
    static func json(seed: UInt64, broken: Bool) -> String {
        var generator = SeededGenerator(state: seed)
        let partCount = Int.random(in: broken ? 5...14 : 2...14, using: &generator)
        var parts: [String] = []
        for index in 0..<partCount {
            let geometry = geometries[Int.random(in: 0..<geometries.count, using: &generator)](&generator)
            var parent = index > 0 && Bool.random(using: &generator) ? #", "parent": "p\#(Int.random(in: 0..<index, using: &generator))""# : ""
            var id = "p\(index)"
            var position = "[\(Double.random(in: -1...1, using: &generator)), \(Double.random(in: -1...1, using: &generator)), 0]"
            if broken {
                if index == 4 { id = "p0" }                                   // duplicate id
                if index == 2 { parent = #", "parent": "ghost""# }           // unknown parent
                if index == 3 { position = #"["0.5", 99, -400]"# }           // strings and out of range
            }
            parts.append(#"{"id": "\#(id)", "name": "Part \#(index)", "geometry": \#(geometry), "material": "m\#(index % 3)", "position": \#(position)\#(parent)}"#)
        }
        if partCount > 2 {
            parts.append(#"{"id": "ring", "geometry": {"type": "array", "part": "p1", "count": \#(broken ? 500 : 12), "radius": 0.6}}"#)
        }
        let beatCount = Int.random(in: 3...8, using: &generator)
        var beats: [String] = []
        for index in 0..<beatCount {
            let say = broken && index == 0
                ? "This is the whole thing. It has many parts. Each part does a job. Let's look closer."    // 4 sentences
                : "Beat \(index) explains part \(index % partCount)."
            let target = broken && index == 1 ? "nobody" : "p\(index % partCount)"
            beats.append(#"{"say": "\#(say)", "focus": "\#(target)", "actions": [{"do": "reveal", "parts": ["\#(target)"]}, {"do": "label", "parts": ["\#(target)"], "text": "Part"}]}"#)
        }
        let labels = (0..<min(partCount, 5)).map { #"{"text": "Part \#($0)", "part": "\#(broken && $0 == 0 ? "missing" : "p\($0)")", "point": [0, 0.2, 0]}"# }
        let trailing = broken ? "," : ""
        return """
        Here you go:
        ```json
        {"title": "\(broken ? "  A Very Long Title That Goes On And On And On Past The Limit Of Words" : "test object \(seed)")",
         "visual": "\(broken ? "3D" : "model3d")",
         "mark": {"type": "outline", "box": [10, 20, 300, 400]},
         "materials": {"m0": {"color": "#E5533D"}, "m1": {"color": "blue", "finish": "glossy"}, "m2": {"color": "#abc", "hatch": true}\(trailing)},
         "parts": [\(parts.joined(separator: ",\n  "))\(trailing)],
         "labels": [\(labels.joined(separator: ", "))],
         "flows": [{"id": "air", "path": [[-1, 0, 0], [0, 0, 0], [1, 0, 0]], "color": "#3D7BE5"}],
         "camera": {"start": [30, 20, 1], "orbit": 6, "poses": {"side": [90, 0, 1.2]}},
         "beats": [\(beats.joined(separator: ",\n  "))],
         "followUps": ["Why?", "How fast?", "What else?", "One too many"]}
        ```
        """
    }
}

struct ExplainSpecTests {
    /// Every rule a repaired spec must keep.
    static func checkInvariants(_ spec: SceneSpec) {
        let ids = spec.parts.map(\.id)
        #expect(Set(ids).count == ids.count, "unique part ids")
        #expect(spec.parts.count <= SceneSpec.Limits.parts)
        let known = Set(ids)
        for part in spec.parts {
            if let parent = part.parent { #expect(known.contains(parent) && parent != part.id) }
            #expect(spec.materials[part.material] != nil, "every part has a material")
            #expect(abs(part.transform.position.x) <= SceneSpec.Limits.position && abs(part.transform.position.y) <= SceneSpec.Limits.position)
            if case .array(let source, let count, _, _, _) = part.geometry {
                #expect(known.contains(source) && count <= SceneSpec.Limits.arrayCopies)
            }
        }
        for label in spec.labels { #expect(known.contains(label.part)) }
        for beat in spec.beats {
            #expect(SceneSpec.sentences(beat.say).count <= 2)
            if let focus = beat.focus { #expect(known.contains(focus)) }
            for action in beat.actions where action.kind != .flow && action.kind != .camera && action.kind != .step {
                #expect(action.targets.allSatisfy(known.contains))
            }
        }
        #expect(spec.followUps.count <= 3)
        #expect(spec.title.count <= SceneSpec.Limits.titleLength && spec.title == spec.title.lowercased())
        #expect(spec.estimatedTriangles <= SceneSpec.Limits.triangles)
    }

    @Test(arguments: 0..<40)
    func generatedSpecsComeOutRepairedAndShowable(index: Int) throws {
        let broken = index % 2 == 1
        let reply = SpecFactory.json(seed: UInt64(index * 7919 + 13), broken: broken)
        let spec = try #require(SceneSpec.parse(reply))
        Self.checkInvariants(spec)
        #expect(spec.validate().isEmpty, "showable after repair: \(spec.validate())")
        #expect(spec.visual == .model3d)
        #expect(!spec.parts.isEmpty && !spec.beats.isEmpty)
        #expect(spec.mark?.kind == .outline && spec.mark?.box?.count == 4)

        // Streamed in uneven chunks, it's the same spec.
        var stream = ExplainJSONStream()
        var assembler = SceneSpecAssembler()
        var generator = SeededGenerator(state: UInt64(index))
        var rest = Substring(reply)
        var sawPartBeforeEnd = false
        while !rest.isEmpty {
            let size = Int.random(in: 1...37, using: &generator)
            let chunk = rest.prefix(size)
            rest = rest.dropFirst(size)
            for event in stream.feed(String(chunk)) {
                if case .part = assembler.apply(event), !rest.isEmpty { sawPartBeforeEnd = true }
            }
        }
        #expect(stream.isFinished)
        #expect(sawPartBeforeEnd, "parts arrive before the reply ends")
        var streamed = assembler.spec
        streamed.repair()
        #expect(streamed == spec)
    }

    @Test func brokenSpecsAreRepairedTheDocumentedWay() throws {
        let spec = try #require(SceneSpec.parse(SpecFactory.json(seed: 99, broken: true)))
        // Duplicate id renamed, unknown parent becomes root.
        #expect(spec.parts[0].id == "p0" && spec.parts[4].id == "p0_2")
        #expect(spec.parts[2].parent == nil)
        // Out-of-range numbers clamped; numbers given as strings read.
        #expect(spec.parts[3].transform.position == .init(x: 0.5, y: SceneSpec.Limits.position, z: -SceneSpec.Limits.position))
        // A label on a missing part moves to the nearest part.
        #expect(spec.labels.allSatisfy { spec.parts.map(\.id).contains($0.part) })
        // The 4-sentence beat became two beats of two.
        #expect(spec.beats[0].say == "This is the whole thing. It has many parts.")
        #expect(spec.beats[1].say == "Each part does a job. Let's look closer.")
        // Array copies capped; follow-ups capped; "3D" means model3d; the title trimmed and lowercased.
        if case .array(_, let count, _, _, _) = spec.parts.first(where: { $0.id == "ring" })?.geometry { #expect(count <= 64 && count >= 1) }
        else { Issue.record("the array part survived") }
        #expect(spec.followUps == ["Why?", "How fast?", "What else?"])
        #expect(spec.title.count <= 48 && spec.title.hasPrefix("a very long title"))
        #expect(spec.materials["m1"]?.color == "#3D7BE5" && spec.materials["m2"]?.color == "#AABBCC" && spec.materials["m2"]?.hatch == true)
    }

    @Test func revealedPartsStartHiddenAndOthersShow() throws {
        let spec = try #require(SceneSpec.parse(#"""
        {"title": "t", "visual": "model3d",
         "parts": [{"id": "base", "geometry": {"type": "box"}}, {"id": "lid", "geometry": {"type": "sphere"}}],
         "beats": [{"say": "Here is the base."}, {"say": "Then the lid.", "actions": [{"do": "reveal", "parts": ["lid"]}]}]}
        """#))
        #expect(spec.parts.first { $0.id == "base" }?.startsHidden == false)
        #expect(spec.parts.first { $0.id == "lid" }?.startsHidden == true)
    }

    @Test func malformedRepliesNeverCrashAndAreNotShowable() {
        let replies = [
            "", "no json here", "{", "{\"title\": ", "[1, 2, 3]", "{\"title\": 5}", "{\"parts\": \"many\"}",
            "{\"title\": \"x\", \"parts\": [{\"id\": \"a\"}], \"beats\": []}",
            "{\"title\": \"x\", \"parts\": [{\"id\": \"a\", \"geometry\": {\"type\": \"hyperboloid\"}}], \"beats\": [\"hi\"]}",
            "{\"title\": \"x\", \"visual\": \"chart\", \"beats\": [\"one\"]}",
            String(repeating: "{", count: 500),
        ]
        for reply in replies {
            if let spec = SceneSpec.parse(reply) {
                Self.checkInvariants(spec)
                #expect(!spec.validate().isEmpty, "not showable: \(reply.prefix(40))")
            }
        }
    }

    @Test func aTruncatedStreamKeepsWhatArrived() throws {
        let full = SpecFactory.json(seed: 5, broken: false)
        let cut = String(full.prefix(full.count * 2 / 3))
        let spec = try #require(SceneSpec.parse(cut))
        #expect(!spec.parts.isEmpty && spec.title.hasPrefix("test object"))
    }

    @Test func actionsAcceptTheShapesModelsWrite() {
        #expect(SceneSpecAssembler.action(.string("reveal fan blades")) == .init(kind: .reveal, targets: ["fan", "blades"]))
        #expect(SceneSpecAssembler.action(.object(["reveal": .array([.string("fan")])])) == .init(kind: .reveal, targets: ["fan"]))
        #expect(SceneSpecAssembler.action(.object(["do": .string("camera"), "pose": .string("side")])) == .init(kind: .camera, text: "side"))
        #expect(SceneSpecAssembler.action(.object(["do": .string("step"), "index": .number(2)])) == .init(kind: .step, index: 2))
        #expect(SceneSpecAssembler.action(.object(["do": .string("explode")])) == nil)
    }

    @Test func otherVisualsCarryTheirContent() throws {
        let math = try #require(SceneSpec.parse(#"{"title": "solve", "visual": "math", "steps": [{"expr": "2x + 3 = 7", "note": "start"}, {"expr": "x = 2", "note": "divide"}], "beats": [{"say": "Start.", "actions": [{"do": "step", "index": 0}]}]}"#))
        #expect(math.visual == .math && math.mathSteps.count == 2 && math.validate().isEmpty)
        let chart = try #require(SceneSpec.parse(#"{"title": "sales", "visual": "chart", "chart": {"kind": "line", "categories": ["a", "b"], "series": [{"name": "s", "values": ["1", 2]}]}, "beats": ["Look."]}"#))
        #expect(chart.chart?.kind == .line && chart.chart?.series.first?.values == [1, 2] && chart.validate().isEmpty)
        let code = try #require(SceneSpec.parse(#"{"title": "loop", "visual": "code", "code": {"language": "python", "lines": ["for i in range(3):", "    print(i)"], "steps": [{"line": 1, "note": "loop", "vars": {"i": 0}}, {"line": 9, "note": "bad"}]}, "beats": ["Run it."]}"#))
        #expect(code.code?.steps.count == 1 && code.code?.steps.first?.variables["i"] == "0")
        let timeline = try #require(SceneSpec.parse(#"{"title": "history", "visual": "timeline", "events": [{"when": "1947", "title": "Independence"}], "beats": ["Then."]}"#))
        #expect(timeline.timeline.count == 1 && timeline.validate().isEmpty)
    }

    @Test func theStreamFindsFieldsAndElementsAsTheyClose() {
        var stream = ExplainJSONStream()
        #expect(stream.feed("Sure! {\"title\": \"pu").isEmpty)
        #expect(stream.feed("mp\", \"followUps\": [\"a\", ") == [.field(key: "title", value: .string("pump")),
                                                              .element(key: "followUps", index: 0, value: .string("a"))])
        let events = stream.feed("\"b\"], \"n\": 3}")
        #expect(events == [.element(key: "followUps", index: 1, value: .string("b")),
                           .field(key: "followUps", value: .array([.string("a"), .string("b")])),
                           .field(key: "n", value: .number(3)), .finished])
        // Braces and quotes inside strings don't confuse it.
        var tricky = ExplainJSONStream()
        let trickyEvents = tricky.feed(#"{"title": "a \"}{\" b", "parts": [{"id": "x]"}]}"#)
        #expect(trickyEvents.contains(.field(key: "title", value: .string(#"a "}{" b"#))))
        #expect(trickyEvents.contains(.element(key: "parts", index: 0, value: .object(["id": .string("x]")]))))
    }

    @Test func trailingCommasAreForgiven() {
        #expect(JSONValue.parse("[1, 2, ]") == .array([.number(1), .number(2)]))
        #expect(JSONValue.parse(#"{"a": "x,]", }"#) == .object(["a": .string("x,]")]))
    }

    @Test func theSchemaIsValidJSONAndNamesEveryGeometry() throws {
        let schema = try #require(JSONValue.parse(ExplainInstructions.schemaJSON))
        let kinds = schema["properties"]?["parts"]?["items"]?["properties"]?["geometry"]?["properties"]?["type"]?["enum"]?.strings ?? []
        #expect(Set(kinds) == ["box", "sphere", "cylinder", "cone", "torus", "capsule", "plane", "lathe", "extrude", "tube", "blob", "array", "text3d"])
        let visuals = schema["properties"]?["visual"]?["enum"]?.strings ?? []
        #expect(Set(visuals) == Set(SceneSpec.Visual.allCases.map(\.rawValue)))
        let instructions = ExplainInstructions.system(languageName: "Hindi", visualHint: nil)
        #expect(instructions.contains("in Hindi") && !instructions.contains("```"))
    }

    @Test func theReplyLanguageFollowsTheSpeaker() {
        #expect(ExplainInstructions.languageName(for: "hi-IN", transcript: "यह कैसे काम करता है") == "Hindi")
        #expect(ExplainInstructions.languageName(for: "hi-IN", transcript: "ye kaise kaam karta hai").hasPrefix("Hinglish"))
        #expect(ExplainInstructions.languageName(for: "mr-IN", transcript: "") == "Marathi")
        #expect(ExplainInstructions.languageName(for: nil, transcript: "how does this work") == "English")
    }
}
