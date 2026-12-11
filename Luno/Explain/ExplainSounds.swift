//
//  ExplainSounds.swift
//  Luno
//
//  Explain Mode's sound effects: a pencil sketching while the brain writes,
//  a pop as each part builds in, ticks for labels, a whoosh for flows, a
//  chime for highlights, quiz and save sounds. Every sound is synthesized
//  here from sines and filtered noise (no audio files ship with the app), and
//  the same samples are mixed into saved videos.
//

import AVFoundation
import Foundation

nonisolated enum ExplainSound: String, CaseIterable, Sendable {
    case open, sketch, reveal, label, flow, highlight, cutaway, camera, step, point, beat
    case quizRight, quizWrong, saved, finished, close

    /// The loudest an effect peaks at. Narration peaks near 1, so effects sit well under it.
    static let peak: Float = 0.22
}

/// One effect's samples (mono, `sampleRate`), made deterministically so videos and tests repeat exactly.
nonisolated enum ExplainSoundSynth {
    static let sampleRate: Double = 24_000

    static func samples(_ sound: ExplainSound, sampleRate: Double = sampleRate) -> [Float] {
        var synth = Synth(sampleRate: sampleRate, seed: UInt64(sound.rawValue.utf8.reduce(7) { $0 &* 31 &+ UInt64($1) }))
        switch sound {
        case .open:
            // An airy swell under two rising notes.
            synth.noise(start: 0, length: 0.32, gain: 0.35, attack: 0.12, decay: 0.12, band: (900, 2600))
            synth.tone(start: 0.04, length: 0.22, frequency: 523, gain: 0.5)
            synth.tone(start: 0.13, length: 0.28, frequency: 784, gain: 0.55)
        case .sketch:
            // Pencil strokes: bursts of band-passed grain, uneven like a hand, looped while sketching.
            let strokes: [(start: Double, length: Double, low: Double)] = [(0.00, 0.22, 2400), (0.30, 0.16, 3000), (0.52, 0.28, 2200),
                                                                           (0.92, 0.12, 3400), (1.10, 0.24, 2600), (1.42, 0.14, 2900)]
            for stroke in strokes {
                synth.noise(start: stroke.start, length: stroke.length, gain: 0.55, attack: 0.03, decay: stroke.length * 0.5,
                            band: (stroke.low, stroke.low * 2.2), wobble: 9)
            }
            synth.pad(to: 1.6)
        case .reveal:
            // A soft pluck that settles: something placed on the table.
            synth.glide(start: 0, length: 0.13, from: 660, to: 420, gain: 0.9)
            synth.noise(start: 0, length: 0.025, gain: 0.25, attack: 0.002, decay: 0.01, band: (1500, 5000))
        case .label:
            synth.tone(start: 0, length: 0.03, frequency: 1850, gain: 0.45)
        case .flow:
            // A whoosh whose band rises then falls.
            synth.sweep(start: 0, length: 0.5, from: 500, to: 2600, back: true, gain: 0.8)
        case .highlight:
            // A small bell: a fundamental with inharmonic partials.
            synth.tone(start: 0, length: 0.55, frequency: 1319, gain: 0.5, partials: [(2.76, 0.25), (5.4, 0.1)], decayShare: 0.3)
        case .cutaway:
            // A slice down through the band, then a low thud.
            synth.sweep(start: 0, length: 0.22, from: 4200, to: 700, back: false, gain: 0.7)
            synth.glide(start: 0.16, length: 0.18, from: 140, to: 80, gain: 0.9)
        case .camera:
            synth.sweep(start: 0, length: 0.38, from: 300, to: 1200, back: true, gain: 0.45)
        case .step:
            // Two marker taps.
            synth.noise(start: 0, length: 0.03, gain: 0.5, attack: 0.002, decay: 0.012, band: (1200, 3800))
            synth.noise(start: 0.07, length: 0.03, gain: 0.4, attack: 0.002, decay: 0.012, band: (1400, 4200))
        case .point:
            synth.glide(start: 0, length: 0.09, from: 900, to: 1400, gain: 0.45)
        case .beat:
            // A page turning, barely there.
            synth.noise(start: 0, length: 0.11, gain: 0.3, attack: 0.02, decay: 0.05, band: (2000, 6000))
        case .quizRight:
            for (index, frequency) in [659.0, 831, 988].enumerated() {
                synth.tone(start: Double(index) * 0.075, length: 0.26, frequency: frequency, gain: 0.55)
            }
        case .quizWrong:
            synth.tone(start: 0, length: 0.16, frequency: 220, gain: 0.7, partials: [(3, 0.2)])
            synth.tone(start: 0.14, length: 0.22, frequency: 175, gain: 0.7, partials: [(3, 0.2)])
        case .saved:
            // A shutter: two clicks with a breath between.
            synth.noise(start: 0, length: 0.035, gain: 0.8, attack: 0.001, decay: 0.01, band: (800, 6000))
            synth.noise(start: 0.075, length: 0.05, gain: 0.6, attack: 0.001, decay: 0.018, band: (600, 4000))
        case .finished:
            for (index, frequency) in [523.0, 659, 784].enumerated() {
                synth.tone(start: Double(index) * 0.09, length: 0.5 - Double(index) * 0.06, frequency: frequency, gain: 0.45)
            }
        case .close:
            synth.tone(start: 0, length: 0.1, frequency: 784, gain: 0.45)
            synth.tone(start: 0.07, length: 0.14, frequency: 523, gain: 0.45)
        }
        return synth.normalised(to: ExplainSound.peak)
    }

    /// Adds `sound` into `track` at `seconds` (the track grows to fit).
    static func mix(_ sound: ExplainSound, into track: inout [Float], at seconds: Double, gain: Float = 1) {
        add(samples(sound), into: &track, at: seconds, gain: gain)
    }

    static func add(_ samples: [Float], into track: inout [Float], at seconds: Double, gain: Float = 1) {
        let start = max(0, Int(seconds * sampleRate))
        if track.count < start + samples.count { track += [Float](repeating: 0, count: start + samples.count - track.count) }
        for (offset, sample) in samples.enumerated() { track[start + offset] += sample * gain }
    }

    /// The effect a beat gets when it starts: its most visible action, or a page turn.
    static func sound(for beat: SceneSpec.Beat) -> ExplainSound? {
        if beat.isIntro { return nil }
        let order: [SceneSpec.Action.Kind] = [.cutaway, .flow, .reveal, .highlight, .step, .camera, .label, .point]
        let kinds = Set(beat.actions.map(\.kind))
        guard let kind = order.first(where: kinds.contains) else { return .beat }
        switch kind {
        case .cutaway: return .cutaway
        case .flow: return .flow
        case .reveal: return .reveal
        case .highlight: return .highlight
        case .step: return .step
        case .camera: return .camera
        case .label: return .label
        case .point: return .point
        case .hide: return .beat
        }
    }

    /// The building blocks, written into one buffer.
    private struct Synth {
        let sampleRate: Double
        var buffer: [Float] = []
        var random: UInt64

        init(sampleRate: Double, seed: UInt64) {
            self.sampleRate = sampleRate
            self.random = seed | 1
        }

        private mutating func ensure(_ count: Int) {
            if buffer.count < count { buffer += [Float](repeating: 0, count: count - buffer.count) }
        }

        mutating func pad(to seconds: Double) { ensure(Int(seconds * sampleRate)) }

        private mutating func nextNoise() -> Double {
            random ^= random << 13
            random ^= random >> 7
            random ^= random << 17
            return Double(random % 20_001) / 10_000 - 1
        }

        /// 4 ms attack, exponential decay over `decayShare` of the length, a short fade at the end (no clicks).
        private func envelope(_ time: Double, length: Double, attack: Double, decay: Double) -> Double {
            let rise = min(1, time / max(attack, 0.0005))
            let fall = exp(-time / max(decay, 0.001))
            let tail = min(1, (length - time) / 0.006)
            return rise * fall * max(0, tail)
        }

        mutating func tone(start: Double, length: Double, frequency: Double, gain: Double,
                           partials: [(ratio: Double, gain: Double)] = [(2, 0.18)], decayShare: Double = 0.4) {
            let first = Int(start * sampleRate), count = Int(length * sampleRate)
            ensure(first + count)
            for index in 0..<count {
                let time = Double(index) / sampleRate
                var value = sin(2 * .pi * frequency * time)
                for partial in partials { value += partial.gain * sin(2 * .pi * frequency * partial.ratio * time) }
                buffer[first + index] += Float(value * gain * envelope(time, length: length, attack: 0.004, decay: length * decayShare))
            }
        }

        mutating func glide(start: Double, length: Double, from: Double, to: Double, gain: Double) {
            let first = Int(start * sampleRate), count = Int(length * sampleRate)
            ensure(first + count)
            var phase = 0.0
            for index in 0..<count {
                let time = Double(index) / sampleRate
                let frequency = from * pow(to / from, time / length)
                phase += 2 * .pi * frequency / sampleRate
                buffer[first + index] += Float((sin(phase) + 0.15 * sin(2 * phase)) * gain * envelope(time, length: length, attack: 0.003, decay: length * 0.45))
            }
        }

        mutating func noise(start: Double, length: Double, gain: Double, attack: Double, decay: Double,
                            band: (low: Double, high: Double), wobble: Double = 0) {
            let first = Int(start * sampleRate), count = Int(length * sampleRate)
            ensure(first + count)
            var filter = BandPass(low: band.low, high: band.high, sampleRate: sampleRate)
            for index in 0..<count {
                let time = Double(index) / sampleRate
                // A pencil's pressure wavers a few times a stroke.
                let pressure = wobble > 0 ? 0.7 + 0.3 * sin(2 * .pi * wobble * time) : 1
                let value = filter.process(nextNoise())
                buffer[first + index] += Float(value * gain * pressure * envelope(time, length: length, attack: attack, decay: decay))
            }
        }

        /// Noise through a band that moves from `from` to `to` (and back, for a whoosh that passes by).
        mutating func sweep(start: Double, length: Double, from: Double, to: Double, back: Bool, gain: Double) {
            let first = Int(start * sampleRate), count = Int(length * sampleRate)
            ensure(first + count)
            var filter = BandPass(low: from, high: from * 1.6, sampleRate: sampleRate)
            for index in 0..<count {
                let time = Double(index) / sampleRate
                let progress = time / length
                let shaped = back ? sin(.pi * progress) : progress
                let centre = from * pow(to / from, shaped)
                if index % 32 == 0 { filter = filter.retuned(low: centre / 1.3, high: centre * 1.3) }
                let loudness = back ? sin(.pi * progress) : envelope(time, length: length, attack: 0.01, decay: length * 0.5)
                buffer[first + index] += Float(filter.process(nextNoise()) * gain * loudness)
            }
        }

        func normalised(to peak: Float) -> [Float] {
            let loudest = buffer.map(abs).max() ?? 0
            guard loudest > 0 else { return buffer }
            return buffer.map { $0 / loudest * peak }
        }
    }

    /// A two-pole band-pass (RBJ cookbook), enough to colour noise.
    private struct BandPass {
        var b0 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
        var inputHistory = (0.0, 0.0), outputHistory = (0.0, 0.0)
        let sampleRate: Double

        init(low: Double, high: Double, sampleRate: Double) {
            self.sampleRate = sampleRate
            tune(low: low, high: high)
        }

        func retuned(low: Double, high: Double) -> BandPass {
            var copy = self
            copy.tune(low: low, high: high)
            return copy
        }

        private mutating func tune(low: Double, high: Double) {
            let nyquistSafeHigh = min(high, sampleRate * 0.45)
            let centre = sqrt(max(low, 20) * nyquistSafeHigh)
            let quality = centre / max(nyquistSafeHigh - low, 1)
            let omega = 2 * .pi * centre / sampleRate
            let alpha = sin(omega) / (2 * max(quality, 0.1))
            let a0 = 1 + alpha
            b0 = alpha / a0
            b2 = -alpha / a0
            a1 = -2 * cos(omega) / a0
            a2 = (1 - alpha) / a0
        }

        mutating func process(_ input: Double) -> Double {
            let output = b0 * input + b2 * inputHistory.1 - a1 * outputHistory.0 - a2 * outputHistory.1
            inputHistory = (input, inputHistory.0)
            outputHistory = (output, outputHistory.0)
            return output
        }
    }
}

/// What the explainer plays effects through (tests pass a recorder).
@MainActor
protocol ExplainSoundPlaying: AnyObject {
    func play(_ sound: ExplainSound)
    func startSketching()
    func stopSketching()
    func stopAll()
}

/// Plays the effects on an engine of its own, so they mix with the voice without touching its queue.
@MainActor
final class ExplainSoundPlayer: ExplainSoundPlaying {
    /// Settings key; effects are on unless it is set to false.
    static let enabledDefaultsKey = "explainSoundEffectsEnabled"
    private static let voiceCount = 4
    /// The same effect again sooner than this is skipped (a burst of parts shouldn't rattle).
    private static let minimumRepeatSeconds = 0.09

    private let engine = AVAudioEngine()
    private var voices: [AVAudioPlayerNode] = []
    private let sketchVoice = AVAudioPlayerNode()
    private var nextVoice = 0
    private var buffers: [ExplainSound: AVAudioPCMBuffer] = [:]
    private var lastPlayedAt: [ExplainSound: Date] = [:]
    private var isSketching = false
    private var fadeTask: Task<Void, Never>?
    private let format = AVAudioFormat(standardFormatWithSampleRate: ExplainSoundSynth.sampleRate, channels: 1)

    var isEnabled: Bool { UserDefaults.standard.object(forKey: Self.enabledDefaultsKey) as? Bool ?? true }

    init() {
        guard let format else { return }
        for _ in 0..<Self.voiceCount {
            let voice = AVAudioPlayerNode()
            engine.attach(voice)
            engine.connect(voice, to: engine.mainMixerNode, format: format)
            voices.append(voice)
        }
        engine.attach(sketchVoice)
        engine.connect(sketchVoice, to: engine.mainMixerNode, format: format)
    }

    func play(_ sound: ExplainSound) {
        guard isEnabled, sound != .sketch, startEngineIfNeeded(), let buffer = buffer(for: sound), !voices.isEmpty else { return }
        let now = Date()
        if let last = lastPlayedAt[sound], now.timeIntervalSince(last) < Self.minimumRepeatSeconds { return }
        lastPlayedAt[sound] = now
        let voice = voices[nextVoice]
        nextVoice = (nextVoice + 1) % voices.count
        voice.stop()
        voice.scheduleBuffer(buffer, at: nil, options: [])
        voice.play()
    }

    func startSketching() {
        guard isEnabled, !isSketching, startEngineIfNeeded(), let buffer = buffer(for: .sketch) else { return }
        isSketching = true
        fadeTask?.cancel()
        sketchVoice.stop()
        sketchVoice.volume = 0.8
        sketchVoice.scheduleBuffer(buffer, at: nil, options: [.loops])
        sketchVoice.play()
    }

    /// Fades the pencil out over ~150 ms rather than cutting it mid-stroke.
    func stopSketching() {
        guard isSketching else { return }
        isSketching = false
        fadeTask?.cancel()
        fadeTask = Task { [weak self] in
            for step in stride(from: 5, through: 0, by: -1) {
                guard let self, !Task.isCancelled else { return }
                self.sketchVoice.volume = 0.8 * Float(step) / 5
                try? await Task.sleep(for: .milliseconds(30))
            }
            guard let self, !Task.isCancelled else { return }
            self.sketchVoice.stop()
        }
    }

    func stopAll() {
        isSketching = false
        fadeTask?.cancel()
        sketchVoice.stop()
        for voice in voices { voice.stop() }
    }

    /// Starts lazily (a new output device stops the engine; the next effect restarts it).
    private func startEngineIfNeeded() -> Bool {
        if engine.isRunning { return true }
        engine.mainMixerNode.outputVolume = 0.9
        do {
            try engine.start()
            return true
        } catch {
            LunoLog.note(LunoLog.router, "explain", "sound effects unavailable", detail: error.localizedDescription)
            return false
        }
    }

    private func buffer(for sound: ExplainSound) -> AVAudioPCMBuffer? {
        if let cached = buffers[sound] { return cached }
        guard let format else { return nil }
        let samples = ExplainSoundSynth.samples(sound)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        samples.withUnsafeBufferPointer { source in
            if let base = source.baseAddress { channel.update(from: base, count: samples.count) }
        }
        buffers[sound] = buffer
        return buffer
    }
}
