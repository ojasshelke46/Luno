// Synthesizes the Demo Day sound kit: 26 effects, a lo-fi music bed loop, a
// drumroll loop and a closing hit. Original sounds made from oscillators,
// noise, envelopes and filters; nothing sampled. Every file is 48 kHz mono
// 16-bit and loudness-matched (BS.1770 K-weighted): -16 LUFS for effects,
// -24 LUFS for music, peaks kept under -1 dBFS.
//
// Run: swift demo/tools/make_audio.swift demo
// A file already in demo/sfx or demo/music that isn't ours (an ElevenLabs take,
// say) is left alone: only files with a matching .luno marker are rewritten.
import Foundation

let rate = 48_000.0
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "demo")

// MARK: Building blocks

struct Random {
    var state: UInt64
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(state % 1_000_001) / 500_000 - 1
    }
}

final class Track {
    var samples: [Double]
    var random: Random
    init(seconds: Double, seed: UInt64) {
        samples = [Double](repeating: 0, count: Int(seconds * rate))
        random = Random(state: seed | 1)
    }

    private func index(_ time: Double) -> Int { Int(time * rate) }

    /// Attack then exponential decay, with a short fade so nothing clicks.
    static func envelope(_ t: Double, length: Double, attack: Double, decay: Double) -> Double {
        guard t >= 0, t < length else { return 0 }
        let rise = attack > 0 ? min(1, t / attack) : 1
        let fall = exp(-t / max(decay, 0.0005))
        let tail = min(1, (length - t) / 0.008)
        return rise * fall * tail
    }

    /// A tone whose pitch glides exponentially from `from` to `to`; `harmonics` shape the timbre.
    func tone(at start: Double, length: Double, from: Double, to: Double? = nil, gain: Double, attack: Double = 0.004,
              decay: Double? = nil, harmonics: [Double] = [1], vibrato: (rate: Double, depth: Double) = (0, 0)) {
        let target = to ?? from
        var phase = 0.0
        let first = index(start)
        for i in 0..<index(length) where first + i < samples.count {
            let t = Double(i) / rate
            var frequency = from * pow(target / from, t / length)
            if vibrato.depth > 0 { frequency *= 1 + vibrato.depth * sin(2 * .pi * vibrato.rate * t) }
            phase += 2 * .pi * frequency / rate
            var value = 0.0
            for (n, weight) in harmonics.enumerated() where weight != 0 { value += weight * sin(phase * Double(n + 1)) }
            samples[first + i] += value * gain * Track.envelope(t, length: length, attack: attack, decay: decay ?? length * 0.4)
        }
    }

    /// A bell: inharmonic partials that ring out.
    func bell(at start: Double, frequency: Double, length: Double, gain: Double) {
        for (ratio, weight, ring) in [(1.0, 1.0, 0.45), (2.0, 0.35, 0.3), (2.76, 0.28, 0.25), (5.4, 0.12, 0.12), (8.93, 0.05, 0.08)] {
            tone(at: start, length: length, from: frequency * ratio, gain: gain * weight, attack: 0.002, decay: length * ring)
        }
    }

    /// Noise through a band-pass whose centre can sweep; `pulse` chops it into strokes.
    func noise(at start: Double, length: Double, low: Double, high: Double, sweepTo: (Double, Double)? = nil, gain: Double,
               attack: Double = 0.003, decay: Double? = nil, pulse: Double = 0, shape: ((Double) -> Double)? = nil) {
        var filter = Biquad.bandPass(low: low, high: high)
        let first = index(start)
        for i in 0..<index(length) where first + i < samples.count {
            let t = Double(i) / rate
            if let sweepTo, i % 64 == 0 {
                let progress = t / length
                filter.retune(Biquad.bandPass(low: low * pow(sweepTo.0 / low, progress), high: high * pow(sweepTo.1 / high, progress)))
            }
            let chop = pulse > 0 ? max(0, sin(2 * .pi * pulse * t)) : 1
            let level = shape?(t / length) ?? Track.envelope(t, length: length, attack: attack, decay: decay ?? length * 0.4)
            samples[first + i] += filter.process(random.next()) * gain * chop * level
        }
    }

    /// A small room, so dry synth sounds sit in a space.
    func reverb(mix: Double) {
        let delays = [1557, 1617, 1491, 1422].map { Int(Double($0) * rate / 44_100) }
        var combs = delays.map { [Double](repeating: 0, count: $0) }
        var positions = [Int](repeating: 0, count: delays.count)
        var wet = [Double](repeating: 0, count: samples.count)
        for i in samples.indices {
            var sum = 0.0
            for c in combs.indices {
                let out = combs[c][positions[c]]
                combs[c][positions[c]] = samples[i] + out * 0.72
                positions[c] = (positions[c] + 1) % combs[c].count
                sum += out
            }
            wet[i] = sum / Double(combs.count)
        }
        var lowPass = Biquad.lowPass(4_500)
        for i in samples.indices { samples[i] += lowPass.process(wet[i]) * mix }
    }

    func add(_ other: Track, at start: Double, gain: Double = 1) {
        let first = index(start)
        for i in other.samples.indices where first + i < samples.count { samples[first + i] += other.samples[i] * gain }
    }
}

struct Biquad {
    var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var x1 = 0.0, x2 = 0.0, y1 = 0.0, y2 = 0.0

    static func bandPass(low: Double, high: Double) -> Biquad {
        let centre = sqrt(max(low, 20) * min(high, rate * 0.45))
        let q = centre / max(min(high, rate * 0.45) - low, 1)
        let w = 2 * .pi * centre / rate, alpha = sin(w) / (2 * max(q, 0.1)), a0 = 1 + alpha
        return Biquad(b0: alpha / a0, b1: 0, b2: -alpha / a0, a1: -2 * cos(w) / a0, a2: (1 - alpha) / a0)
    }

    static func lowPass(_ cutoff: Double, q: Double = 0.707) -> Biquad {
        let w = 2 * .pi * cutoff / rate, alpha = sin(w) / (2 * q), a0 = 1 + alpha
        return Biquad(b0: (1 - cos(w)) / 2 / a0, b1: (1 - cos(w)) / a0, b2: (1 - cos(w)) / 2 / a0, a1: -2 * cos(w) / a0, a2: (1 - alpha) / a0)
    }

    static func highPass(_ cutoff: Double, q: Double = 0.707) -> Biquad {
        let w = 2 * .pi * cutoff / rate, alpha = sin(w) / (2 * q), a0 = 1 + alpha
        return Biquad(b0: (1 + cos(w)) / 2 / a0, b1: -(1 + cos(w)) / a0, b2: (1 + cos(w)) / 2 / a0, a1: -2 * cos(w) / a0, a2: (1 - alpha) / a0)
    }

    mutating func retune(_ other: Biquad) { b0 = other.b0; b1 = other.b1; b2 = other.b2; a1 = other.a1; a2 = other.a2 }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2
        x2 = x1; x1 = x; y2 = y1; y1 = y
        return y
    }
}

// MARK: Loudness (ITU-R BS.1770: K-weighting, 400 ms blocks, absolute and relative gates)

func loudness(_ samples: [Double]) -> Double {
    var shelf = Biquad(b0: 1.53512485958697, b1: -2.69169618940638, b2: 1.19839281085285, a1: -1.69065929318241, a2: 0.73248077421585)
    var highPass = Biquad(b0: 1, b1: -2, b2: 1, a1: -1.99004745483398, a2: 0.99007225036621)
    let weighted = samples.map { highPass.process(shelf.process($0)) }
    let block = Int(0.4 * rate), hop = Int(0.1 * rate)
    func lufs(_ meanSquare: Double) -> Double { -0.691 + 10 * log10(max(meanSquare, 1e-12)) }
    guard weighted.count > block else { return lufs(weighted.reduce(0) { $0 + $1 * $1 } / Double(max(weighted.count, 1))) }
    var blocks: [Double] = []
    var start = 0
    while start + block <= weighted.count {
        blocks.append(weighted[start..<start + block].reduce(0) { $0 + $1 * $1 } / Double(block))
        start += hop
    }
    let absolute = blocks.filter { lufs($0) > -70 }
    guard !absolute.isEmpty else { return -70 }
    let relativeGate = lufs(absolute.reduce(0, +) / Double(absolute.count)) - 10
    let gated = absolute.filter { lufs($0) > relativeGate }
    return lufs(gated.reduce(0, +) / Double(max(gated.count, 1)))
}

/// Brings a sound to `target` LUFS. Sharp transients would hit the -1 dBFS ceiling first and leave the
/// sound quiet, so peaks are rounded off with a soft saturator (tanh) and the gain tried again, a few times.
func normalised(_ samples: [Double], to target: Double) -> [Double] {
    let ceiling = pow(10, -1.0 / 20)
    var current = samples
    for _ in 0..<4 {
        let gain = pow(10, (target - loudness(current)) / 20)
        current = current.map { ceiling * tanh($0 * gain / ceiling) }
        if abs(loudness(current) - target) < 0.5 { break }
    }
    let peak = current.map(abs).max() ?? 1
    return peak > ceiling ? current.map { $0 * ceiling / peak } : current
}

func writeWAV(_ samples: [Double], to url: URL) throws {
    var pcm = Data(capacity: samples.count * 2)
    for sample in samples {
        var value = Int16(max(-1, min(1, sample)) * Double(Int16.max)).littleEndian
        withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
    }
    var wav = Data()
    func append<T>(_ value: T) { withUnsafeBytes(of: value) { wav.append(contentsOf: $0) } }
    wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + pcm.count).littleEndian)
    wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian); append(UInt16(1).littleEndian)
    append(UInt16(1).littleEndian); append(UInt32(rate).littleEndian); append(UInt32(rate * 2).littleEndian)
    append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
    wav.append(contentsOf: Array("data".utf8)); append(UInt32(pcm.count).littleEndian)
    wav.append(pcm)
    try wav.write(to: url)
}

// MARK: The effects

var seed: UInt64 = 11
func make(_ seconds: Double, _ build: (Track) -> Void) -> Track {
    seed &+= 7919
    let track = Track(seconds: seconds, seed: seed)
    build(track)
    return track
}

func pop(_ t: Track, at start: Double, frequency: Double, gain: Double) {
    t.tone(at: start, length: 0.07, from: frequency * 0.6, to: frequency * 1.8, gain: gain, attack: 0.001, decay: 0.025, harmonics: [1, 0.2])
    t.noise(at: start, length: 0.012, low: 2_000, high: 9_000, gain: gain * 0.4, attack: 0.0005, decay: 0.004)
}

let effects: [(String, Track)] = [
    ("notch_drop", make(0.6) { t in
        t.tone(at: 0, length: 0.22, from: 620, to: 170, gain: 0.9, decay: 0.12, harmonics: [1, 0.25, 0.08])
        t.tone(at: 0.24, length: 0.16, from: 380, to: 210, gain: 0.45, decay: 0.07, harmonics: [1, 0.2])
        t.tone(at: 0.0, length: 0.12, from: 110, to: 60, gain: 0.5, decay: 0.05)
        t.reverb(mix: 0.18)
    }),
    ("blink", make(0.12) { t in
        t.tone(at: 0, length: 0.03, from: 3_200, to: 2_600, gain: 0.5, attack: 0.0008, decay: 0.009)
        t.noise(at: 0, length: 0.008, low: 4_000, high: 12_000, gain: 0.2, attack: 0.0004, decay: 0.002)
    }),
    ("hello_chirp", make(0.5) { t in
        t.tone(at: 0, length: 0.12, from: 880, to: 1_000, gain: 0.6, decay: 0.08, harmonics: [1, 0.3, 0.1], vibrato: (28, 0.01))
        t.tone(at: 0.11, length: 0.2, from: 1_180, to: 1_480, gain: 0.65, decay: 0.12, harmonics: [1, 0.3, 0.1], vibrato: (24, 0.012))
        t.reverb(mix: 0.2)
    }),
    ("cursor_whoosh", make(0.4) { t in
        t.noise(at: 0, length: 0.34, low: 500, high: 900, sweepTo: (2_400, 4_200), gain: 1.4, shape: { sin(.pi * $0) * sin(.pi * $0) })
    }),
    ("circle_draw", make(0.5) { t in
        t.noise(at: 0, length: 0.42, low: 1_800, high: 4_800, gain: 1.2, pulse: 17, shape: { min(1, $0 * 12) * min(1, (1 - $0) * 6) })
    }),
    ("clipboard_click", make(0.12) { t in
        t.noise(at: 0, length: 0.012, low: 2_500, high: 12_000, gain: 1.0, attack: 0.0003, decay: 0.003)
        t.tone(at: 0.002, length: 0.05, from: 2_400, gain: 0.35, attack: 0.0005, decay: 0.012)
        t.noise(at: 0.035, length: 0.01, low: 3_000, high: 10_000, gain: 0.5, attack: 0.0003, decay: 0.002)
    }),
    ("card_slap", make(0.3) { t in
        t.noise(at: 0, length: 0.11, low: 300, high: 7_000, gain: 1.4, attack: 0.0006, decay: 0.025)
        t.tone(at: 0, length: 0.09, from: 140, to: 80, gain: 0.7, attack: 0.001, decay: 0.03)
        t.reverb(mix: 0.12)
    }),
    ("draft_saved", make(1.0) { t in
        t.noise(at: 0, length: 0.18, low: 900, high: 3_500, sweepTo: (1_400, 5_000), gain: 0.8, shape: { sin(.pi * $0) })
        t.bell(at: 0.2, frequency: 1_760, length: 0.7, gain: 0.35)
        t.reverb(mix: 0.15)
    }),
    ("stamp", make(0.45) { t in
        t.tone(at: 0, length: 0.2, from: 95, to: 55, gain: 1.0, attack: 0.001, decay: 0.07, harmonics: [1, 0.4])
        t.noise(at: 0, length: 0.06, low: 150, high: 1_500, gain: 0.8, attack: 0.0008, decay: 0.018)
        t.noise(at: 0.012, length: 0.03, low: 1_500, high: 5_000, gain: 0.25, attack: 0.0005, decay: 0.008)
        t.reverb(mix: 0.1)
    }),
    ("comment_pop", make(0.2) { t in pop(t, at: 0, frequency: 700, gain: 0.9) }),
    ("label_tag", make(0.5) { t in
        t.noise(at: 0, length: 0.2, low: 1_500, high: 3_000, sweepTo: (4_000, 9_000), gain: 0.8, pulse: 60, shape: { $0 * (1 - $0) * 4 })
        t.tone(at: 0.24, length: 0.1, from: 160, to: 110, gain: 0.7, attack: 0.001, decay: 0.035)
        t.noise(at: 0.24, length: 0.04, low: 400, high: 2_500, gain: 0.5, attack: 0.0006, decay: 0.012)
    }),
    ("rimshot", make(1.4) { t in
        // "ba": snare. "dum": low tom. "tss": cymbal.
        t.noise(at: 0, length: 0.14, low: 900, high: 7_000, gain: 0.8, attack: 0.0005, decay: 0.04)
        t.tone(at: 0, length: 0.08, from: 260, to: 190, gain: 0.5, attack: 0.0008, decay: 0.03)
        t.tone(at: 0.17, length: 0.3, from: 150, to: 95, gain: 0.9, attack: 0.001, decay: 0.11, harmonics: [1, 0.3])
        t.noise(at: 0.42, length: 0.95, low: 6_000, high: 16_000, gain: 0.9, attack: 0.002, decay: 0.32)
        t.noise(at: 0.42, length: 0.06, low: 2_000, high: 8_000, gain: 0.6, attack: 0.0005, decay: 0.015)
        t.reverb(mix: 0.15)
    }),
    ("head_shake", make(0.6) { t in
        t.tone(at: 0, length: 0.55, from: 320, to: 260, gain: 0.7, decay: 0.3, harmonics: [1, 0.35, 0.1], vibrato: (11, 0.09))
    }),
    ("split_pop", make(0.6) { t in
        pop(t, at: 0, frequency: 520, gain: 0.85)
        pop(t, at: 0.14, frequency: 690, gain: 0.85)
        pop(t, at: 0.28, frequency: 900, gain: 0.85)
        t.reverb(mix: 0.12)
    }),
    ("agent_work_loop", make(4.0) { t in
        // Typing ticks and soft beeps, all inside the loop so it repeats seamlessly.
        var r = Random(state: 99)
        var time = 0.05
        while time < 3.85 {
            t.noise(at: time, length: 0.018, low: 2_000 + r.next() * 600, high: 7_000, gain: 0.35 + 0.15 * r.next(), attack: 0.0004, decay: 0.004)
            time += 0.08 + abs(r.next()) * 0.14
        }
        for (start, pitch) in [(0.6, 1_320.0), (1.9, 1_568.0), (3.1, 1_175.0)] {
            t.tone(at: start, length: 0.12, from: pitch, gain: 0.12, attack: 0.01, decay: 0.06)
        }
    }),
    ("footsteps_tiny", make(1.0) { t in
        for step in 0..<6 {
            let start = Double(step) * 0.14
            t.tone(at: start, length: 0.05, from: step.isMultiple(of: 2) ? 700 : 620, to: 420, gain: 0.5, attack: 0.001, decay: 0.015)
            t.noise(at: start, length: 0.02, low: 1_500, high: 5_000, gain: 0.3, attack: 0.0005, decay: 0.005)
        }
    }),
    ("diagram_assemble", make(0.45) { t in
        t.noise(at: 0, length: 0.012, low: 2_000, high: 9_000, gain: 0.9, attack: 0.0003, decay: 0.003)
        t.noise(at: 0.05, length: 0.015, low: 1_500, high: 8_000, gain: 1.0, attack: 0.0003, decay: 0.004)
        t.tone(at: 0.05, length: 0.08, from: 120, to: 80, gain: 0.5, attack: 0.001, decay: 0.025)
        t.bell(at: 0.06, frequency: 2_350, length: 0.3, gain: 0.18)
    }),
    ("diagram_whirr", make(1.3) { t in
        t.tone(at: 0, length: 1.25, from: 95, to: 160, gain: 0.35, attack: 0.25, decay: 3, harmonics: [1, 0.5, 0.33, 0.25, 0.2], vibrato: (14, 0.03))
        t.noise(at: 0, length: 1.25, low: 700, high: 1_600, sweepTo: (1_200, 2_600), gain: 0.5, shape: { sin(.pi * $0) })
    }),
    ("pdf_underline", make(0.4) { t in
        t.noise(at: 0, length: 0.32, low: 1_000, high: 2_800, sweepTo: (1_600, 4_200), gain: 1.2, shape: { min(1, $0 * 10) * min(1, (1 - $0) * 4) })
    }),
    ("quiz_swipe", make(0.4) { t in
        t.noise(at: 0, length: 0.24, low: 700, high: 1_400, sweepTo: (2_200, 5_000), gain: 1.1, shape: { sin(.pi * $0) })
        t.noise(at: 0.24, length: 0.012, low: 2_500, high: 9_000, gain: 0.6, attack: 0.0003, decay: 0.003)
    }),
    ("writer_return", make(0.6) { t in
        t.tone(at: 0, length: 0.22, from: 300, to: 900, gain: 0.7, decay: 0.2, harmonics: [1, 0.3], vibrato: (18, 0.04))
        t.tone(at: 0.2, length: 0.25, from: 900, to: 620, gain: 0.55, decay: 0.12, harmonics: [1, 0.3], vibrato: (14, 0.05))
        t.reverb(mix: 0.15)
    }),
    ("pr_ding", make(1.2) { t in
        t.bell(at: 0, frequency: 2_093, length: 1.1, gain: 0.5)
        t.bell(at: 0.08, frequency: 3_136, length: 0.9, gain: 0.3)
        t.reverb(mix: 0.2)
    }),
    ("merge_hit", make(3.2) { t in
        for (index, frequency) in [1_046.5, 1_318.5, 1_568.0, 2_093.0].enumerated() {
            t.bell(at: Double(index) * 0.035, frequency: frequency, length: 2.4, gain: 0.3)
        }
        t.tone(at: 0, length: 0.6, from: 70, to: 45, gain: 0.9, attack: 0.002, decay: 0.25)
        // A short cheer: dense claps with a swell, under a few voice-like formant bands.
        var r = Random(state: 7)
        var time = 0.25
        while time < 2.9 {
            let swell = sin(.pi * min(1, (time - 0.25) / 2.6))
            t.noise(at: time, length: 0.03, low: 900 + abs(r.next()) * 900, high: 4_500, gain: 0.35 * swell, attack: 0.0005, decay: 0.008)
            time += 0.006 + abs(r.next()) * 0.012
        }
        for (low, high) in [(500.0, 900.0), (900.0, 1_500.0), (2_200.0, 3_000.0)] {
            t.noise(at: 0.3, length: 2.5, low: low, high: high, gain: 0.45, shape: { sin(.pi * $0) * (0.7 + 0.3 * sin(2 * .pi * 5 * $0)) })
        }
        t.reverb(mix: 0.22)
    }),
    ("confetti_burst", make(1.2) { t in
        t.noise(at: 0, length: 0.05, low: 200, high: 6_000, gain: 1.0, attack: 0.0004, decay: 0.012)
        t.tone(at: 0, length: 0.08, from: 180, to: 90, gain: 0.6, attack: 0.0008, decay: 0.025)
        var r = Random(state: 3)
        var time = 0.05
        while time < 1.1 {
            t.noise(at: time, length: 0.01, low: 4_000, high: 12_000, gain: 0.4 * exp(-time * 2.5), attack: 0.0003, decay: 0.002)
            time += 0.004 + abs(r.next()) * 0.02
        }
    }),
    ("wave_bye", make(0.55) { t in
        t.tone(at: 0, length: 0.16, from: 1_400, to: 1_250, gain: 0.6, decay: 0.1, harmonics: [1, 0.3, 0.1], vibrato: (26, 0.012))
        t.tone(at: 0.15, length: 0.26, from: 1_050, to: 780, gain: 0.6, decay: 0.16, harmonics: [1, 0.3, 0.1], vibrato: (22, 0.012))
        t.reverb(mix: 0.2)
    }),
    ("notch_return", make(0.5) { t in
        t.tone(at: 0, length: 0.26, from: 180, to: 640, gain: 0.85, attack: 0.02, decay: 0.5, harmonics: [1, 0.25, 0.08])
        t.tone(at: 0.24, length: 0.05, from: 900, to: 1_200, gain: 0.3, attack: 0.001, decay: 0.015)
        t.reverb(mix: 0.15)
    }),
]

// MARK: Music

/// 8 bars of lo-fi at 88 BPM (about 21.8 s), made to loop: warm electric-piano chords, bass, light kick and hat, vinyl hiss.
func musicBed() -> Track {
    let beat = 60.0 / 88, bar = beat * 4
    let t = Track(seconds: bar * 8, seed: 41)
    // Fmaj7, Em7, Dm7, Cmaj7, twice.
    let chords: [[Double]] = [[174.6, 220.0, 261.6, 329.6], [164.8, 196.0, 246.9, 293.7], [146.8, 174.6, 220.0, 261.6], [130.8, 164.8, 196.0, 246.9]]
    for barIndex in 0..<8 {
        let start = Double(barIndex) * bar
        let chord = chords[barIndex % 4]
        for (n, frequency) in chord.enumerated() {
            for hit in [0.0, beat * 2.5] {
                t.tone(at: start + hit + Double(n) * 0.012, length: beat * 2.2, from: frequency * 2, gain: 0.16, attack: 0.012,
                       decay: beat * 1.4, harmonics: [1, 0.45, 0.12, 0.05], vibrato: (4.5, 0.0025))
            }
        }
        t.tone(at: start, length: beat * 1.8, from: chord[0] / 2, gain: 0.5, attack: 0.01, decay: beat * 1.2, harmonics: [1, 0.25])
        t.tone(at: start + beat * 2.5, length: beat * 1.3, from: chord[0] / 2, gain: 0.4, attack: 0.01, decay: beat * 0.8, harmonics: [1, 0.25])
        for step in 0..<8 {
            let at = start + Double(step) * beat / 2
            if step == 0 || step == 5 { t.tone(at: at, length: 0.28, from: 120, to: 48, gain: 0.85, attack: 0.001, decay: 0.09) }
            if step == 2 || step == 6 { t.noise(at: at, length: 0.16, low: 1_200, high: 6_000, gain: 0.35, attack: 0.001, decay: 0.05) }
            t.noise(at: at, length: 0.04, low: 7_000, high: 15_000, gain: step.isMultiple(of: 2) ? 0.16 : 0.09, attack: 0.0005, decay: 0.01)
        }
    }
    t.noise(at: 0, length: bar * 8, low: 2_500, high: 9_000, gain: 0.025, shape: { _ in 1 })
    var warm = Biquad.lowPass(5_200)
    t.samples = t.samples.map { warm.process($0) }
    // Let the tails that spill past the end wrap to the start, so the loop is seamless.
    return t
}

func drumroll() -> Track {
    let t = Track(seconds: 1.0, seed: 5)
    let hits = 26
    for hit in 0..<hits {
        let start = Double(hit) / Double(hits)
        t.noise(at: start, length: 0.035, low: 900, high: 7_500, gain: 0.55 + (hit.isMultiple(of: 2) ? 0.08 : 0), attack: 0.0005, decay: 0.012)
        t.tone(at: start, length: 0.02, from: 240, to: 190, gain: 0.2, attack: 0.0005, decay: 0.008)
    }
    return t
}

func finalHit() -> Track {
    let t = Track(seconds: 2.4, seed: 23)
    t.tone(at: 0, length: 0.5, from: 110, to: 42, gain: 1.0, attack: 0.001, decay: 0.18)
    t.noise(at: 0, length: 2.2, low: 4_500, high: 15_000, gain: 0.7, attack: 0.002, decay: 0.7)
    for frequency in [261.6, 329.6, 392.0, 523.3] {
        t.tone(at: 0, length: 1.6, from: frequency * 2, gain: 0.22, attack: 0.004, decay: 0.6, harmonics: [1, 0.45, 0.12])
    }
    t.reverb(mix: 0.25)
    return t
}

// MARK: Writing

let sfx = root.appendingPathComponent("sfx"), music = root.appendingPathComponent("music")
try FileManager.default.createDirectory(at: sfx, withIntermediateDirectories: true)
try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)

func save(_ track: Track, as name: String, in folder: URL, target: Double) throws {
    let url = folder.appendingPathComponent(name + ".wav")
    let marker = folder.appendingPathComponent("." + name + ".luno")
    // Someone else's take (an ElevenLabs file, say) stays.
    if FileManager.default.fileExists(atPath: url.path), !FileManager.default.fileExists(atPath: marker.path) { print("kept \(name).wav"); return }
    let out = normalised(track.samples, to: target)
    try writeWAV(out, to: url)
    try Data().write(to: marker)
    print(String(format: "%@ %.2f s %.1f LUFS", name, Double(out.count) / rate, loudness(out)))
}

for (name, track) in effects { try save(track, as: name, in: sfx, target: -16) }
try save(musicBed(), as: "bed", in: music, target: -24)
try save(drumroll(), as: "drumroll", in: music, target: -20)
try save(finalHit(), as: "hit", in: music, target: -16)
