//
//  DemoVoice.swift
//  Luno
//
//  Demo Day speech, made before the run. A second Sarvam player on the warm
//  authenticated /tts route renders each line into memory instead of the
//  speakers (its audio output only records), so the stage never waits on
//  synthesis and every cue can be timed against the real audio length.
//  Rendered lines are kept in demo/.cache/tts for the offline run. A line
//  Sarvam can't do is rendered with the macOS voice instead.
//

import AVFoundation
import CryptoKit
import Foundation

/// A speech output that keeps the audio instead of playing it, reporting each chunk as heard at once.
@MainActor
final class RecordingSpeechOutput: SpeechAudioOutput {
    private(set) var pcm = Data()

    func reset() { pcm = Data() }
    func prepare() {}
    func schedulePCM16Audio(_ pcm16AudioData: Data, onStarted: (@MainActor @Sendable () -> Void)?, onPlayed: @escaping @MainActor @Sendable () -> Void) -> Bool {
        pcm.append(pcm16AudioData)
        Task { @MainActor in
            onStarted?()
            onPlayed()
        }
        return true
    }
    func stopImmediately() {}
    func playGotItSound() {}
    func stopGotItSound() {}
}

@MainActor
final class DemoVoice {
    struct Rendered: Sendable {
        var samples: [Float]
        /// "Sarvam <model>", "macOS voice", or "cache".
        var engine: String
        var seconds: Double { Double(samples.count) / 24_000 }
    }

    private let recorder = RecordingSpeechOutput()
    private let player: SarvamTTSPlayer

    init(backendClient: BackendClient, canAuthenticate: @escaping () -> Bool) {
        player = SarvamTTSPlayer(backendClient: backendClient, audioOutput: recorder, phraseCache: SarvamPhraseCache(cacheDirectoryURL: nil))
        player.canAuthenticate = canAuthenticate
    }

    static func cacheKey(text: String, language: String, speaker: String) -> String {
        let digest = SHA256.hash(data: Data("\(language)|\(speaker)|\(text)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static func cacheURL(_ key: String) -> URL? { DemoPaths.cache?.appendingPathComponent("tts/\(key).pcm") }

    /// Speech made earlier for exactly this text and voice, if any.
    static func cached(text: String, language: String, speaker: String) -> Rendered? {
        guard let url = cacheURL(cacheKey(text: text, language: language, speaker: speaker)),
              let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        return Rendered(samples: ExplainSoundtrack.samples(fromPCM16: data), engine: "cache")
    }

    private static func store(_ pcm: Data, key: String) {
        guard let url = cacheURL(key) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? pcm.write(to: url, options: .atomic)
    }

    func warmUp() { player.warmUp() }

    /// Renders `text` (cache first, then Sarvam, then the macOS voice). `speaker` empty: the saved voice.
    func render(_ text: String, language: String, speaker: String, allowNetwork: Bool = true) async -> Rendered? {
        let key = Self.cacheKey(text: text, language: language, speaker: speaker)
        if let cached = Self.cached(text: text, language: language, speaker: speaker) { return cached }
        guard allowNetwork else { return nil }
        if let pcm = await renderWithSarvam(text, language: language, speaker: speaker), !pcm.isEmpty {
            Self.store(pcm, key: key)
            return Rendered(samples: ExplainSoundtrack.samples(fromPCM16: pcm), engine: "Sarvam \(player.activeModelName)")
        }
        guard let samples = await ExplainSoundtrack.systemVoice(text, languageCode: language), !samples.isEmpty else { return nil }
        return Rendered(samples: samples, engine: "macOS voice")
    }

    private func renderWithSarvam(_ text: String, language: String, speaker: String) async -> Data? {
        guard player.unavailabilityReason() == nil else { return nil }
        if !speaker.isEmpty {
            var settings = SarvamVoiceSettings.saved
            settings.bulbulV4FlashSpeaker = speaker
            settings.bulbulV3Speaker = speaker
            player.voiceSettingsDidChange(settings)
        }
        recorder.reset()
        var chunker = SpeechSentenceChunker()
        let sentences = chunker.append(text) + chunker.finish()
        final class Once { var done = false }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            @MainActor func finish(_ result: Data?) {
                guard !once.done else { return }
                once.done = true
                continuation.resume(returning: result)
            }
            player.beginReply(ttsLanguageCode: language, callbacks: .init(
                onFirstAudio: {},
                onFailure: { _, _ in finish(nil) },
                onFinished: { [recorder] in finish(recorder.pcm) }
            ))
            for sentence in sentences { player.enqueueSentence(sentence) }
            player.finishReply()
            // A line that never finishes still lets prewarm move on.
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(30))
                finish(nil)
            }
        }
    }
}
