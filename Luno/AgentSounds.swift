//
//  AgentSounds.swift
//  Luno
//
//  Luno's own sounds for background jobs, synthesized in code (no assets):
//  launch is a quick rising three-note figure, done a soft bell chord, and
//  "needs you" a gentle two-tone knock played twice. Quiet by design: they
//  sit under whatever the user is doing.
//

import AppKit

enum AgentSound {
    case launch, done, needsYou

    private static var cache: [AgentSound: NSSound] = [:]

    @MainActor
    func play() {
        let sound = Self.cache[self] ?? NSSound(data: wavData)
        Self.cache[self] = sound
        sound?.stop()
        sound?.play()
    }

    /// (frequency Hz, start s, length s, level) for each note.
    var notes: [(frequency: Double, start: Double, length: Double, level: Double)] {
        switch self {
        case .launch:   // C6 → E6 → G6, quick and light
            return [(1046.5, 0.00, 0.12, 0.55), (1318.5, 0.07, 0.12, 0.55), (1568.0, 0.14, 0.22, 0.6)]
        case .done:     // G5 + B5 + D6 struck together, ringing out
            return [(784.0, 0.00, 0.9, 0.45), (987.8, 0.015, 0.85, 0.4), (1174.7, 0.03, 0.8, 0.38)]
        case .needsYou: // A5 → E5, twice: "knock knock"
            return [(880.0, 0.00, 0.16, 0.6), (659.3, 0.14, 0.22, 0.6), (880.0, 0.48, 0.16, 0.5), (659.3, 0.62, 0.24, 0.5)]
        }
    }

    var wavData: Data {
        let sampleRate = 44_100.0
        let duration = (notes.map { $0.start + $0.length }.max() ?? 0.3) + 0.05
        let count = Int(duration * sampleRate)
        var samples = [Double](repeating: 0, count: count)
        for note in notes {
            let first = Int(note.start * sampleRate)
            let length = Int(note.length * sampleRate)
            for offset in 0..<length where first + offset < count {
                let time = Double(offset) / sampleRate
                let attack = min(1, time / 0.006)
                let decay = exp(-time / (note.length * (self == .done ? 0.45 : 0.3)))
                // A touch of the octave and fifth makes it a soft bell, not a beep.
                let tone = sin(2 * .pi * note.frequency * time) + 0.3 * sin(4 * .pi * note.frequency * time)
                    + 0.12 * sin(6 * .pi * note.frequency * time)
                samples[first + offset] += tone * attack * decay * note.level
            }
        }
        let peak = max(samples.map(abs).max() ?? 1, 1)
        var pcm = Data(capacity: count * 2)
        for sample in samples {
            var value = Int16(max(-1, min(1, sample / peak * 0.22)) * Double(Int16.max)).littleEndian
            withUnsafeBytes(of: &value) { pcm.append(contentsOf: $0) }
        }
        var wav = Data()
        func append<Value>(_ value: Value) { withUnsafeBytes(of: value) { wav.append(contentsOf: $0) } }
        wav.append(contentsOf: Array("RIFF".utf8)); append(UInt32(36 + pcm.count).littleEndian)
        wav.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16).littleEndian); append(UInt16(1).littleEndian)
        append(UInt16(1).littleEndian); append(UInt32(sampleRate).littleEndian); append(UInt32(sampleRate * 2).littleEndian)
        append(UInt16(2).littleEndian); append(UInt16(16).littleEndian)
        wav.append(contentsOf: Array("data".utf8)); append(UInt32(pcm.count).littleEndian)
        wav.append(pcm)
        return wav
    }
}
