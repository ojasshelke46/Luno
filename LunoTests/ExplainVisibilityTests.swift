//
//  ExplainVisibilityTests.swift
//  LunoTests
//
//  Explain Mode: a part a beat labels must be seen, not hidden inside a shell.
//  A lathed casing turns its opening to the camera (or is cut open); anything
//  else in the way fades to a ghost.
//

import AppKit
import Metal
import SceneKit
import Testing
@testable import Luno

@MainActor
struct ExplainVisibilityTests {
    /// An engine on its side: a closed casing round a compressor and a shaft.
    static let engine = #"""
    {"title": "an engine", "visual": "model3d",
     "parts": [{"id": "casing", "name": "Casing", "geometry": {"type": "lathe", "profile": [[0.9, -1.2], [1.0, 0], [0.8, 1.2]]}, "rotation": [0, 0, 90]},
               {"id": "compressor", "name": "Compressor", "geometry": {"type": "cylinder", "radius": 0.5, "height": 0.6}, "position": [-0.4, 0, 0], "rotation": [0, 0, 90]},
               {"id": "shaft", "name": "Shaft", "geometry": {"type": "cylinder", "radius": 0.08, "height": 2.2}, "rotation": [0, 0, 90]}],
     "labels": [{"part": "compressor", "text": "Compressor"}, {"part": "shaft", "text": "Shaft"}],
     "beats": [{"say": "The casing.", "focus": "casing"},
               {"say": "Inside, the compressor.", "actions": [{"do": "label", "parts": ["compressor"]}]},
               {"say": "And the shaft.", "actions": [{"do": "label", "parts": ["shaft"]}]}]}
    """#

    @Test("Labelling a part inside a closed casing opens the casing towards the camera", arguments: [true, false])
    func casingOpensForInnerLabels(animated: Bool) throws {
        var spec = try #require(SceneSpec.parse(Self.engine))
        spec.repair()
        let scene = ExplainScene(spec: spec, streaming: false)
        let compressor = try #require(scene.worldCentre(of: "compressor"))
        #expect(scene.partsHiding("compressor", point: compressor) == ["casing"])
        for beat in spec.beats { scene.perform(beat, animated: animated) }
        #expect(scene.openingHalfAngle["casing"] != nil)
        #expect(scene.partsHiding("compressor", point: compressor).isEmpty)
        let shaft = try #require(scene.worldCentre(of: "shaft"))
        #expect(scene.partsHiding("shaft", point: shaft).isEmpty)
        // The casing itself stays solid: it was opened, not faded.
        #expect(!scene.ghostedParts.contains("casing"))
    }

    @Test("A solid part in front of a labelled one fades; parts not in the way don't")
    func blockersFade() throws {
        var spec = try #require(SceneSpec.parse(#"""
        {"title": "a box", "visual": "model3d",
         "parts": [{"id": "lid", "name": "Lid", "geometry": {"type": "box", "size": [2, 2, 0.1]}, "position": [0, 0, 1]},
                   {"id": "gem", "name": "Gem", "geometry": {"type": "sphere", "radius": 0.3}},
                   {"id": "side", "name": "Side", "geometry": {"type": "box", "size": [0.2, 0.2, 0.2]}, "position": [2, 0, 0]}],
         "camera": {"start": {"yaw": 0, "pitch": 0, "distance": 1}},
         "beats": [{"say": "The gem.", "actions": [{"do": "label", "parts": ["gem"]}]}]}
        """#))
        spec.repair()
        let scene = ExplainScene(spec: spec, streaming: false)
        scene.perform(spec.beats[0], animated: false)
        #expect(scene.ghostedParts == ["lid"])
    }

    @Test("Labels projected without the scene lock land where SceneKit projects them")
    func projectorMatchesSceneKit() throws {
        var spec = try #require(SceneSpec.parse(Self.engine))
        spec.repair()
        let scene = ExplainScene(spec: spec, streaming: false)
        let size = CGSize(width: 640, height: 480)
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = scene.scene
        renderer.pointOfView = scene.cameraNode
        // A snapshot sets the renderer's viewport to `size`.
        _ = renderer.snapshot(atTime: 0, with: size, antialiasingMode: .none)
        let project = try #require(ExplainRender.projector(camera: scene.cameraNode, size: size))
        for part in ["casing", "compressor", "shaft"] {
            let world = try #require(scene.worldCentre(of: part))
            let expected = renderer.projectPoint(world)
            let actual = project(world)
            #expect(abs(actual.x - expected.x) < 1 && abs(actual.y - expected.y) < 1, "\(part): \(actual) vs \(expected)")
            #expect(actual.z > 0 && actual.z < 1)
        }
    }
}

/// A voice another line can take over, like the app's shared `LunoSpeechOutput`.
@MainActor
final class SharedVoice: BeatSpeaking {
    var replyID = 0
    var isSpeaking = false
    var queued: [String] = []
    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        replyID += 1
        isSpeaking = true
    }
    func enqueue(_ sentence: String, onStart: (() -> Void)?) { queued.append(sentence) }
    func finishText() {}
    func stopSpeaking() { isSpeaking = false }
    /// Someone else (a quiz question, a follow-up) starts speaking: the player's `onFinished` is dropped.
    func takeOver() { replyID += 1 }
}

@MainActor
struct ExplainSpeakingStateTests {
    /// The watch runs on the main actor every 400 ms; under a full parallel test run it can be late.
    static func waitUntil(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test("When another line takes the voice after the last beat, the player finishes and doesn't stop that line")
    func takenOverAtTheEndFinishes() async throws {
        let voice = SharedVoice()
        let player = BeatPlayer(speaker: voice, languageCode: nil)
        for text in ["one", "two"] { player.append(SceneSpec.Beat(say: text)) }
        player.finishBeats()
        player.start()
        voice.takeOver()
        try await Self.waitUntil { player.state != .playing }
        #expect(player.state == .finished)
        #expect(voice.isSpeaking)
    }

    @Test("Taken over half way, the player pauses so it can be resumed")
    func takenOverMidwayPauses() async throws {
        let voice = SharedVoice()
        let player = BeatPlayer(speaker: voice, languageCode: nil)
        for text in ["one", "two", "three", "four"] { player.append(SceneSpec.Beat(say: text)) }
        player.finishBeats()
        player.start()
        voice.takeOver()
        try await Self.waitUntil { player.state != .playing }
        #expect(player.state == .paused)
    }

    @Test("Luno looks like it's speaking while a beat is heard, and stops when paused or done")
    func speakingFollowsPlayback() {
        let speaker = ManualSpeaker()
        let session = ExplainSession(speaker: speaker, languageCode: nil, window: ExplainerWindowController(), screen: NSScreen.screens[0])
        var speaking: [Bool] = []
        session.onSpeakingChanged = { speaking.append($0) }
        session.feed(#"{"title": "two", "visual": "model3d", "parts": [{"id": "a", "geometry": {"type": "box"}}], "beats": ["One.", "Two."]}"#)
        session.finish()
        speaker.play(0)
        #expect(speaking.last == true)
        session.player.pause()
        #expect(speaking.last == false)
        session.player.resume()
        speaker.play(0)
        #expect(speaking.last == true)
        speaker.play(1)
        speaker.drain()
        #expect(speaking.last == false)
        session.close()
    }
}
