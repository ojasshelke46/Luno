//
//  ExplainSoundtrack.swift
//  Luno
//
//  The saved video's sound: each beat's narration in the Sarvam voice the user
//  heard (its cached audio for that sentence; a sentence that isn't cached is
//  left silent, never spoken by another voice) with the same effects the
//  window plays, and the beat lengths the frames are held for.
//

import AVFoundation
import Foundation

nonisolated enum ExplainSoundtrack {
    static let sampleRate = ExplainSoundSynth.sampleRate
    /// Before the first beat: the opening sound and a breath.
    static let leadSeconds = 0.45
    /// After each beat's narration, before the next begins.
    static let gapSeconds = 0.35
    /// After the last beat, so the closing chord isn't cut off.
    static let tailSeconds = 0.8
    /// Effects under the voice.
    static let effectGain: Float = 0.8

    struct Mix: Sendable {
        var samples: [Float]
        /// How long each beat's frames stay up (the first includes the lead, the last the tail).
        var beatDurations: [Double]
    }

    /// Lays the narration and effects on one timeline. A beat with no narration keeps its reading time.
    static func mix(beats: [SceneSpec.Beat], narration: [[Float]?]) -> Mix {
        var track: [Float] = []
        var durations: [Double] = []
        var time = leadSeconds
        ExplainSoundSynth.mix(.open, into: &track, at: 0, gain: effectGain)
        for (index, beat) in beats.enumerated() {
            let voice = index < narration.count ? narration[index] : nil
            if let sound = ExplainSoundSynth.sound(for: beat), index > 0 || sound != .beat {
                ExplainSoundSynth.mix(sound, into: &track, at: time, gain: effectGain)
            }
            let length: Double
            if let voice, !voice.isEmpty {
                ExplainSoundSynth.add(voice, into: &track, at: time + 0.05)
                length = max(1.2, Double(voice.count) / sampleRate + 0.05 + gapSeconds)
            } else {
                length = BeatPlayer.silentDuration(of: beat, pace: 1)
            }
            durations.append(length + (index == 0 ? leadSeconds : 0))
            time += length
        }
        ExplainSoundSynth.mix(.finished, into: &track, at: time, gain: effectGain)
        if durations.isEmpty { durations = [leadSeconds] }
        durations[durations.count - 1] += tailSeconds
        let total = Int((durations.reduce(0, +)) * sampleRate)
        if track.count < total { track += [Float](repeating: 0, count: total - track.count) }
        track.removeLast(track.count - total)
        return Mix(samples: track.map { min(1, max(-1, $0)) }, beatDurations: durations)
    }

    /// Holds each beat's frames for that beat's length, shared evenly between them.
    static func retime(_ frames: [ExplainFrame], beatDurations: [Double]) -> [ExplainFrame] {
        let counts = Dictionary(grouping: frames, by: \.beat).mapValues(\.count)
        return frames.map { frame in
            guard frame.beat < beatDurations.count, let count = counts[frame.beat], count > 0 else { return frame }
            var retimed = frame
            retimed.duration = beatDurations[frame.beat] / Double(count)
            return retimed
        }
    }

    /// Sarvam's 24 kHz 16-bit mono as samples.
    static func samples(fromPCM16 data: Data) -> [Float] {
        data.withUnsafeBytes { raw in
            (0..<raw.count / 2).map { index in
                Float(Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))) / 32_768
            }
        }
    }
}

extension ExplainSoundtrack {
    /// Each beat's narration: the Sarvam audio cached when it was spoken, else silence (reading time).
    @MainActor
    static func narration(for beats: [SceneSpec.Beat], languageCode: String?, sarvam: SarvamTTSPlayer?) async -> [[Float]?] {
        let ttsLanguage = SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: languageCode)
        var clips: [[Float]?] = []
        for beat in beats {
            let text = beat.say.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { clips.append(nil); continue }
            if let ttsLanguage, let cached = sarvam?.cachedAudio(for: text, ttsLanguageCode: ttsLanguage) {
                clips.append(samples(fromPCM16: cached))
            } else {
                clips.append(nil)
            }
        }
        return clips
    }
}
