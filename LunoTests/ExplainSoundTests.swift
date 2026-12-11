//
//  ExplainSoundTests.swift
//  LunoTests
//
//  Explain Mode's synthesized effects, where the session plays them, and the
//  saved video's soundtrack (narration timing, effects, a real audio track).
//

import AVFoundation
import AppKit
import Foundation
import Testing
@testable import Luno

@MainActor
final class RecordingSounds: ExplainSoundPlaying {
    var events: [String] = []
    func play(_ sound: ExplainSound) { events.append(sound.rawValue) }
    func startSketching() { events.append("sketch on") }
    func stopSketching() { events.append("sketch off") }
    func stopAll() { events.append("stop") }
}

@MainActor
struct ExplainSoundTests {
    @Test("Every effect is short, quiet, click-free at its edges and the same each time")
    func effectsAreWellFormed() {
        for sound in ExplainSound.allCases {
            let samples = ExplainSoundSynth.samples(sound)
            let seconds = Double(samples.count) / ExplainSoundSynth.sampleRate
            #expect(seconds > 0.02 && seconds <= 1.7, "\(sound) lasts \(seconds) s")
            #expect(samples.allSatisfy { $0.isFinite })
            let peak = samples.map(abs).max() ?? 0
            #expect(peak > 0.1 && peak <= ExplainSound.peak + 0.0001, "\(sound) peaks at \(peak)")
            #expect(abs(samples.first ?? 1) < 0.03 && abs(samples.last ?? 1) < 0.03, "\(sound) clicks at an edge")
            #expect(samples == ExplainSoundSynth.samples(sound))
        }
    }

    @Test("A beat sounds like its most visible action; the intro is quiet")
    func beatsChooseTheirSound() {
        func beat(_ kinds: [SceneSpec.Action.Kind], intro: Bool = false) -> SceneSpec.Beat {
            SceneSpec.Beat(say: "x", actions: kinds.map { SceneSpec.Action(kind: $0) }, isIntro: intro)
        }
        #expect(ExplainSoundSynth.sound(for: beat([.label, .cutaway])) == .cutaway)
        #expect(ExplainSoundSynth.sound(for: beat([.highlight, .flow])) == .flow)
        #expect(ExplainSoundSynth.sound(for: beat([.reveal, .label])) == .reveal)
        #expect(ExplainSoundSynth.sound(for: beat([.step])) == .step)
        #expect(ExplainSoundSynth.sound(for: beat([])) == .beat)
        #expect(ExplainSoundSynth.sound(for: beat([.reveal], intro: true)) == nil)
    }

    @Test("Each beat lasts as long as its narration, the frames follow, and the track fills the video")
    func soundtrackTiming() {
        let oneSecond = [Float](repeating: 0.5, count: Int(ExplainSoundtrack.sampleRate))
        let beats = [SceneSpec.Beat(say: "Spoken.", actions: [SceneSpec.Action(kind: .reveal)]),
                     SceneSpec.Beat(say: "Not cached and not rendered either.")]
        let mix = ExplainSoundtrack.mix(beats: beats, narration: [oneSecond, nil])
        #expect(mix.beatDurations.count == 2)
        #expect(abs(mix.beatDurations[0] - (ExplainSoundtrack.leadSeconds + 1 + 0.05 + ExplainSoundtrack.gapSeconds)) < 0.001)
        #expect(abs(mix.beatDurations[1] - (BeatPlayer.silentDuration(of: beats[1], pace: 1) + ExplainSoundtrack.tailSeconds)) < 0.001)
        #expect(mix.samples.count == Int(mix.beatDurations.reduce(0, +) * ExplainSoundtrack.sampleRate))
        #expect(mix.samples.allSatisfy { (-1...1).contains($0) })
        // The narration starts just after the lead.
        let middle = Int((ExplainSoundtrack.leadSeconds + 0.5) * ExplainSoundtrack.sampleRate)
        #expect(mix.samples[middle] > 0.3)

        let image = Self.image()
        let frames = [ExplainFrame(image: image, duration: 1, beat: 0), ExplainFrame(image: image, duration: 1, beat: 0),
                      ExplainFrame(image: image, duration: 1, beat: 1)]
        let retimed = ExplainSoundtrack.retime(frames, beatDurations: [2, 3])
        #expect(retimed.map(\.duration) == [1, 1, 3])
    }

    @Test("A saved video carries the soundtrack as an audio track as long as the pictures")
    func videoHasSound() async throws {
        let beats = [SceneSpec.Beat(say: "One."), SceneSpec.Beat(say: "Two.", actions: [SceneSpec.Action(kind: .highlight)])]
        let tone = (0..<Int(ExplainSoundtrack.sampleRate * 0.8)).map { Float(sin(Double($0) * 0.05) * 0.4) }
        let mix = ExplainSoundtrack.mix(beats: beats, narration: [tone, tone])
        let frames = ExplainSoundtrack.retime([ExplainFrame(image: Self.image(), duration: 1, beat: 0),
                                               ExplainFrame(image: Self.image(), duration: 1, beat: 1)], beatDurations: mix.beatDurations)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-explain-sound-\(UUID().uuidString).mp4")
        defer { try? FileManager.default.removeItem(at: url) }
        try await ExplainSave.mp4(frames, audio: mix.samples, to: url)
        let asset = AVURLAsset(url: url)
        #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
        #expect(try await asset.loadTracks(withMediaType: .audio).count == 1)
        let seconds = try await asset.load(.duration).seconds
        #expect(abs(seconds - mix.beatDurations.reduce(0, +)) < 0.15)
    }

    @Test("The system voice renders a sentence to samples without playing it")
    func systemVoiceRenders() async throws {
        let samples = try #require(await ExplainSoundtrack.systemVoice("Hello there.", languageCode: "en-US"))
        #expect(Double(samples.count) / ExplainSoundtrack.sampleRate > 0.3)
        #expect(samples.contains { abs($0) > 0.01 })
    }

    @Test("The window sketches while it waits, pops as parts build, sounds each beat and closes softly")
    func sessionPlaysEffects() {
        let sounds = RecordingSounds()
        let speaker = ManualSpeaker()
        let window = ExplainerWindowController()
        let session = ExplainSession(speaker: speaker, languageCode: nil, window: window, screen: NSScreen.screens[0], sounds: sounds)
        session.showSketching(question: "how does a pump work")
        #expect(sounds.events == ["open", "sketch on"])
        session.feed(#"{"title": "a pump", "visual": "model3d", "parts": [{"id": "case", "name": "Case", "geometry": {"type": "box"}}], "beats": [{"say": "The case.", "focus": "case"}, {"say": "It turns.", "actions": [{"do": "highlight", "parts": ["case"]}]}]}"#)
        session.finish()
        #expect(sounds.events.contains("reveal"))
        speaker.play(0)
        #expect(sounds.events.last == "sketch off")
        speaker.play(1)
        #expect(sounds.events.last == "highlight")
        speaker.drain()
        #expect(sounds.events.last == "finished")
        session.close()
        #expect(Array(sounds.events.suffix(2)) == ["stop", "close"])
    }

    private static func image() -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 48, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(CGColor(red: 0.9, green: 0.5, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 48))
        return context.makeImage()!
    }
}
