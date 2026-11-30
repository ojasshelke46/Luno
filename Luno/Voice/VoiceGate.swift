//
//  VoiceGate.swift
//  Luno
//
//  Sits between the microphone tap and the speech-to-text provider, so only
//  the user's own speech reaches Sarvam (or Apple Speech):
//
//   1. Energy gate: quiet audio (room noise, a fan) is dropped. A 250 ms
//      pre-roll and 400 ms hang-over keep the edges of words.
//   2. Speaker check (once the user has taught Luno their voice): audio is
//      held in 0.8 s pieces, each compared with the voiceprint together with
//      the piece before it, and only the user's pieces are sent on. Partials
//      lag by up to 0.8 s; the final transcript doesn't (key-up checks the
//      last piece at once).
//   3. Music: Apple's sound classifier (SoundAnalysis) scores music and
//      singing, so a song in the room can be told from a question.
//
//  Sarvam's own VAD settings don't apply here: Luno uses manual endpointing
//  (the key press decides), and Sarvam ignores VAD tuning in that mode.
//

@preconcurrency import AVFoundation
import Foundation
import SoundAnalysis

/// What the gate heard in one press, for the transcript filter.
nonisolated struct VoiceGateReport: Equatable, Sendable {
    var heardSeconds: Double = 0
    var speechSeconds: Double = 0
    var forwardedSeconds: Double = 0
    /// Speech dropped because it wasn't the enrolled voice.
    var otherSpeakerSeconds: Double = 0
    var speakerCheckActive = false
    var speakerScores: [Float] = []
    /// Share of 1 s windows the classifier called music or singing (0–1).
    var musicShare: Double = 0
    var speechShare: Double = 0

    var heardMostlyMusic: Bool { musicShare >= 0.5 && musicShare > speechShare }
}

nonisolated struct VoiceGateSettings: Sendable {
    /// Below this (dBFS) audio is never speech.
    var floorDecibels: Float = -52
    /// Speech must be this far above the room's noise floor.
    var marginDecibels: Float = 9
    var preRollSeconds = 0.25
    var hangoverSeconds = 0.4
    /// nil: no speaker check (no voiceprint, or turned off).
    var voiceprint: [Float]?
    var speakerThreshold: Float = 0.37
    var pieceSeconds = 0.8
    var detectsMusic = true
}

nonisolated final class VoiceGate: BuddyAudioBufferReceiver, @unchecked Sendable {
    private let downstream: any BuddyAudioBufferReceiver
    private let settings: VoiceGateSettings
    private let verifier: SpeakerVerifier?
    private let queue = DispatchQueue(label: "in.luno.app.voice-gate", qos: .userInteractive)
    private var finished = false

    // Energy gate (queue only).
    private var noiseFloor: Float?
    private var speechUntil = -Double.infinity
    private var clock = 0.0
    private var preRoll: [(AVAudioPCMBuffer, Double)] = []

    // Speaker check (queue only).
    private var converter: AVAudioConverter?
    private var pending: [AVAudioPCMBuffer] = []
    private var pendingSamples: [Float] = []
    private var previousPiece: [Float] = []

    // Music (queue only).
    private var analyzer: SNAudioStreamAnalyzer?
    private var analyzerFormat: AVAudioFormat?
    private let musicObserver = MusicObserver()
    private var analyzedFrames: AVAudioFramePosition = 0

    private var report = VoiceGateReport()
    private static let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(KaldiFbank.sampleRate), channels: 1, interleaved: false)!

    init(downstream: any BuddyAudioBufferReceiver, settings: VoiceGateSettings, verifier: SpeakerVerifier? = SpeakerVerifier.shared) {
        self.downstream = downstream
        self.settings = settings
        self.verifier = settings.voiceprint == nil ? nil : verifier
        report.speakerCheckActive = self.verifier != nil
    }

    func receiveAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        guard let copy = copyAudioBuffer(audioBuffer) else { return }
        queue.async { [self] in process(copy) }
    }

    /// Key-up: decide the last piece now, then report. Call after the tap is removed.
    func finish() -> VoiceGateReport {
        queue.sync {
            guard !finished else { return report }
            finished = true
            if !pendingSamples.isEmpty { decidePiece(final: true) }
            analyzer?.completeAnalysis()
            report.musicShare = musicObserver.musicShare
            report.speechShare = musicObserver.speechShare
            return report
        }
    }

    // MARK: Queue

    private func process(_ buffer: AVAudioPCMBuffer) {
        guard !finished else { return }
        let seconds = Double(buffer.frameLength) / buffer.format.sampleRate
        clock += seconds
        report.heardSeconds += seconds
        if settings.detectsMusic { analyzeMusic(buffer) }

        let level = Self.decibels(of: buffer)
        let floor = noiseFloor ?? level
        let threshold = max(settings.floorDecibels, floor + settings.marginDecibels)
        if level >= threshold { speechUntil = clock + settings.hangoverSeconds }
        let isSpeech = clock <= speechUntil
        if !isSpeech {
            // Track the room: quick to fall, slow to rise.
            noiseFloor = noiseFloor.map { level < $0 ? level : $0 + 0.05 * (level - $0) } ?? level
            preRoll.append((buffer, seconds))
            while preRoll.reduce(0, { $0 + $1.1 }) > settings.preRollSeconds { preRoll.removeFirst() }
            return
        }
        // Speech onset: the pre-roll goes first.
        for (held, heldSeconds) in preRoll { accept(held, seconds: heldSeconds) }
        preRoll.removeAll()
        accept(buffer, seconds: seconds)
    }

    private func accept(_ buffer: AVAudioPCMBuffer, seconds: Double) {
        report.speechSeconds += seconds
        guard verifier != nil else {
            forward(buffer, seconds: seconds)
            return
        }
        pending.append(buffer)
        pendingSamples += resample(buffer)
        if Double(pendingSamples.count) >= settings.pieceSeconds * Double(KaldiFbank.sampleRate) { decidePiece(final: false) }
    }

    private func decidePiece(final: Bool) {
        guard let verifier, let voiceprint = settings.voiceprint else { return }
        let seconds = Double(pendingSamples.count) / Double(KaldiFbank.sampleRate)
        // Judge the piece with the one before it: more voice, better judgement.
        let context = previousPiece + pendingSamples
        let isUser: Bool
        if let embedding = verifier.embedding(of: context) {
            let score = SpeakerVerifier.similarity(embedding, voiceprint)
            report.speakerScores.append(score)
            isUser = score >= settings.speakerThreshold
        } else {
            // Too short to judge (a lone syllable at key-up): keep it if the previous piece was the user.
            isUser = report.speakerScores.last.map { $0 >= settings.speakerThreshold } ?? false
        }
        if isUser {
            for buffer in pending { forward(buffer, seconds: Double(buffer.frameLength) / buffer.format.sampleRate) }
        } else {
            report.otherSpeakerSeconds += seconds
        }
        previousPiece = Array(pendingSamples.suffix(Int(settings.pieceSeconds * Double(KaldiFbank.sampleRate))))
        pending.removeAll()
        pendingSamples.removeAll()
        _ = final
    }

    private func forward(_ buffer: AVAudioPCMBuffer, seconds: Double) {
        report.forwardedSeconds += seconds
        downstream.receiveAudioBuffer(buffer)
    }

    private func resample(_ buffer: AVAudioPCMBuffer) -> [Float] {
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: Self.targetFormat)
        }
        guard let converter else { return [] }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.targetFormat.sampleRate / buffer.format.sampleRate) + 32
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.targetFormat, frameCapacity: capacity) else { return [] }
        let source = OneShotAudioBufferSource(buffer)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in source.nextBuffer(status: status) }
        guard let channel = output.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
    }

    private func analyzeMusic(_ buffer: AVAudioPCMBuffer) {
        if analyzer == nil {
            let analyzer = SNAudioStreamAnalyzer(format: buffer.format)
            if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
                request.windowDuration = CMTime(seconds: 1, preferredTimescale: 1000)
                request.overlapFactor = 0.5
                try? analyzer.add(request, withObserver: musicObserver)
            }
            self.analyzer = analyzer
            analyzerFormat = buffer.format
        }
        guard buffer.format == analyzerFormat else { return }
        analyzer?.analyze(buffer, atAudioFramePosition: analyzedFrames)
        analyzedFrames += AVAudioFramePosition(buffer.frameLength)
    }

    /// Loudness of a buffer in dBFS (first channel).
    static func decibels(of buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return -120 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += channel[index] * channel[index] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        return 20 * log10(max(rms, 1e-6))
    }
}

/// Counts 1 s windows the classifier calls music/singing or speech.
nonisolated final class MusicObserver: NSObject, SNResultsObserving, @unchecked Sendable {
    private let lock = NSLock()
    private var windows = 0
    private var music = 0
    private var speech = 0

    func request(_ request: SNRequest, didProduce result: SNResult) {
        guard let result = result as? SNClassificationResult else { return }
        let musical = ["music", "singing", "choir", "song", "musical_instrument", "guitar", "piano", "drum"].contains {
            (result.classification(forIdentifier: $0)?.confidence ?? 0) > 0.5
        }
        let spoken = (result.classification(forIdentifier: "speech")?.confidence ?? 0) > 0.5
        lock.withLock {
            windows += 1
            if musical { music += 1 }
            if spoken { speech += 1 }
        }
    }

    var musicShare: Double { lock.withLock { windows == 0 ? 0 : Double(music) / Double(windows) } }
    var speechShare: Double { lock.withLock { windows == 0 ? 0 : Double(speech) / Double(windows) } }
}
