//
//  ExplainSoundtrack.swift
//  Luno
//
//  The saved video's sound: each beat's narration in the voice the user heard
//  (Sarvam's cached audio for that sentence, the system voice for anything
//  not cached) with the same effects the window plays, and the beat lengths
//  the frames are held for so pictures and words stay together.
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

    /// A sentence in the macOS system voice, rendered to samples without playing it.
    static func systemVoice(_ text: String, languageCode: String?) async -> [Float]? {
        let collector = SpeechRenderCollector()
        let samples = await withCheckedContinuation { (continuation: CheckedContinuation<[Float]?, Never>) in
            collector.render(text, languageCode: languageCode) { continuation.resume(returning: $0) }
        }
        // The synthesizer stops writing if its owner goes away mid-sentence.
        withExtendedLifetime(collector) {}
        return samples
    }
}

extension ExplainSoundtrack {
    /// Each beat's narration: the Sarvam audio cached when it was spoken, else the system voice.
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
                clips.append(await systemVoice(text, languageCode: languageCode))
            }
        }
        return clips
    }
}

/// Collects `AVSpeechSynthesizer.write` buffers (they arrive on the synthesizer's own queue) at the soundtrack's rate.
nonisolated private final class SpeechRenderCollector: @unchecked Sendable {
    private let lock = NSLock()
    private let synthesizer = AVSpeechSynthesizer()
    private var samples: [Float] = []
    private var converter: AVAudioConverter?
    private var completion: (@Sendable ([Float]?) -> Void)?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: ExplainSoundtrack.sampleRate, channels: 1, interleaved: false)

    func render(_ text: String, languageCode: String?, completion: @escaping @Sendable ([Float]?) -> Void) {
        lock.withLock { self.completion = completion }
        let utterance = AVSpeechUtterance(string: text)
        if let languageCode { utterance.voice = AVSpeechSynthesisVoice(language: languageCode) }
        synthesizer.write(utterance) { [weak self] buffer in
            guard let self, let pcm = buffer as? AVAudioPCMBuffer else { return }
            if pcm.frameLength == 0 { self.finish(); return }
            self.append(pcm)
        }
        // A voice that never reports its end still lets the save finish.
        DispatchQueue.global().asyncAfter(deadline: .now() + 20) { [weak self] in self?.finish() }
    }

    private func append(_ input: AVAudioPCMBuffer) {
        guard let target else { return }
        lock.lock()
        defer { lock.unlock() }
        if converter == nil { converter = AVAudioConverter(from: input.format, to: target) }
        guard let converter else { return }
        let capacity = AVAudioFrameCount(Double(input.frameLength) * target.sampleRate / input.format.sampleRate) + 1024
        guard let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: capacity) else { return }
        // The converter calls this block synchronously, inside `convert`, under our lock; it's typed
        // @Sendable only because AVFAudio can't promise that in general.
        final class OneBuffer: @unchecked Sendable {
            var buffer: AVAudioPCMBuffer?
            init(_ buffer: AVAudioPCMBuffer) { self.buffer = buffer }
        }
        let pending = OneBuffer(input)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            guard let next = pending.buffer else {
                status.pointee = .noDataNow
                return nil
            }
            pending.buffer = nil
            status.pointee = .haveData
            return next
        }
        guard error == nil, let channel = output.floatChannelData?[0] else { return }
        samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private func finish() {
        lock.lock()
        let callback = completion
        completion = nil
        let result = samples.isEmpty ? nil : samples
        lock.unlock()
        callback?(result)
    }
}
