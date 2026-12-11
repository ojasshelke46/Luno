//
//  DemoVoice.swift
//  Luno
//
//  Demo Day speech, made before the run, with Sarvam only. A second Sarvam
//  player on the warm authenticated /tts route renders each line into memory
//  (its audio output only records), always with the same model and speaker
//  (demo/config.json "voice"), so the voice never changes mid demo: the
//  Kannada line is the same speaker in kn-IN. Every cached line carries a
//  sidecar saying it came from Sarvam and with which speaker; anything else
//  is deleted. If Sarvam can't make a line, there is no line: never another voice.
//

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

/// The one Sarvam voice the demo speaks with.
nonisolated struct DemoSarvamVoice: Equatable, Sendable {
    var model: SarvamTTSModel
    var speaker: String
    /// v3 speaks every language Sarvam has, so one speaker covers English and Kannada alike.
    static let fallback = DemoSarvamVoice(model: .bulbulV3, speaker: SarvamVoiceCatalog.defaultBulbulV3Speaker)
}

/// What a cached line says about itself, written next to its audio.
nonisolated struct DemoVoiceProvenance: Codable, Equatable, Sendable {
    var provider: String
    var model: String
    var speaker: String
    var language: String
    var text: String
    /// Sarvam's speaking speed the line was made at (nil: 1, from before pacing).
    var pace: Double?
    static let sarvam = "sarvam"
}

@MainActor
final class DemoVoice {
    struct Rendered: Sendable {
        var samples: [Float]
        var provenance: DemoVoiceProvenance
        var seconds: Double { Double(samples.count) / 24_000 }
    }

    private let recorder = RecordingSpeechOutput()
    private let player: SarvamTTSPlayer
    var voice = DemoSarvamVoice.fallback
    /// Sarvam's speaking speed for demo lines (the script's "pace").
    var pace: Double = 1
    /// Sarvam is asked this many more times when a line fails.
    static let retries = 2

    init(backendClient: BackendClient, canAuthenticate: @escaping () -> Bool) {
        player = SarvamTTSPlayer(backendClient: backendClient, audioOutput: recorder, phraseCache: SarvamPhraseCache(cacheDirectoryURL: nil))
        player.canAuthenticate = canAuthenticate
    }

    static func cacheKey(text: String, language: String, voice: DemoSarvamVoice, pace: Double = 1) -> String {
        let paceTag = pace == 1 ? "" : String(format: "|pace %.2f", pace)
        let digest = SHA256.hash(data: Data("\(voice.model.rawValue)|\(voice.speaker)|\(language)|\(text)\(paceTag)".utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    private static var cacheFolder: URL? { DemoPaths.cache?.appendingPathComponent("tts", isDirectory: true) }

    /// Speech made earlier for exactly this text, language and voice, and only if it came from Sarvam.
    static func cached(text: String, language: String, voice: DemoSarvamVoice, pace: Double = 1) -> Rendered? {
        guard let folder = cacheFolder else { return nil }
        let key = cacheKey(text: text, language: language, voice: voice, pace: pace)
        guard let audio = try? Data(contentsOf: folder.appendingPathComponent("\(key).pcm")), !audio.isEmpty,
              let sidecar = try? Data(contentsOf: folder.appendingPathComponent("\(key).json")),
              let provenance = try? JSONDecoder().decode(DemoVoiceProvenance.self, from: sidecar),
              provenance.provider == DemoVoiceProvenance.sarvam, provenance.speaker == voice.speaker,
              provenance.model == voice.model.rawValue else { return nil }
        return Rendered(samples: ExplainSoundtrack.samples(fromPCM16: audio), provenance: provenance)
    }

    private static func store(_ pcm: Data, provenance: DemoVoiceProvenance, key: String) {
        guard let folder = cacheFolder else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? pcm.write(to: folder.appendingPathComponent("\(key).pcm"), options: .atomic)
        if let sidecar = try? JSONEncoder().encode(provenance) { try? sidecar.write(to: folder.appendingPathComponent("\(key).json"), options: .atomic) }
    }

    /// Deletes cached audio that doesn't prove it came from Sarvam in `voice` (no sidecar, another
    /// provider or speaker). Returns how many lines went.
    @discardableResult
    static func purgeCache(keeping voice: DemoSarvamVoice, all: Bool = false) -> Int {
        guard let folder = cacheFolder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return 0 }
        var removed = 0
        for audio in files where audio.pathExtension == "pcm" {
            let sidecar = audio.deletingPathExtension().appendingPathExtension("json")
            let provenance = (try? Data(contentsOf: sidecar)).flatMap { try? JSONDecoder().decode(DemoVoiceProvenance.self, from: $0) }
            let isSarvam = provenance?.provider == DemoVoiceProvenance.sarvam && provenance?.speaker == voice.speaker && provenance?.model == voice.model.rawValue
            if all || !isSarvam {
                try? FileManager.default.removeItem(at: audio)
                try? FileManager.default.removeItem(at: sidecar)
                removed += 1
            }
        }
        return removed
    }

    func warmUp() { player.warmUp() }

    /// What goes to Sarvam for one line: the whole line, or for a long one, sentences packed into chunks of
    /// up to `limit` characters. Tiny sentences ("'fix'.") sent alone came back with no audio and stalled the socket.
    nonisolated static func chunks(of text: String, limit: Int = 450) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed.isEmpty ? [] : [trimmed] }
        var chunker = SpeechSentenceChunker()
        var result: [String] = []
        var current = ""
        for sentence in chunker.append(trimmed) + chunker.finish() {
            if !current.isEmpty && current.count + sentence.count + 1 > limit {
                result.append(current)
                current = sentence
            } else {
                current = current.isEmpty ? sentence : current + " " + sentence
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    /// The line from the cache, else from Sarvam (asked up to 1 + `retries` times). Nil when Sarvam can't:
    /// the caller then shows the words and stays silent. `fresh` skips the cache (prewarm regenerates).
    func render(_ text: String, language: String, allowNetwork: Bool = true, fresh: Bool = false) async -> Rendered? {
        if !fresh, let cached = Self.cached(text: text, language: language, voice: voice, pace: pace) { return cached }
        guard allowNetwork else { return nil }
        for attempt in 0...Self.retries {
            if attempt > 0 { try? await Task.sleep(for: .milliseconds(400)) }
            if let pcm = await renderWithSarvam(text, language: language), !pcm.isEmpty {
                let provenance = DemoVoiceProvenance(provider: DemoVoiceProvenance.sarvam, model: voice.model.rawValue,
                                                     speaker: voice.speaker, language: language, text: text, pace: pace)
                Self.store(pcm, provenance: provenance, key: Self.cacheKey(text: text, language: language, voice: voice, pace: pace))
                return Rendered(samples: ExplainSoundtrack.samples(fromPCM16: pcm), provenance: provenance)
            }
        }
        LunoLog.note(LunoLog.tasks, "demo", "Sarvam couldn't make a line after \(Self.retries) retries; it will be a caption", detail: text)
        return nil
    }

    private func renderWithSarvam(_ text: String, language: String) async -> Data? {
        guard player.unavailabilityReason() == nil else { return nil }
        // One model and one speaker for every line and language.
        var settings = SarvamVoiceSettings.saved
        settings.model = voice.model
        settings.bulbulV3Speaker = voice.speaker
        settings.bulbulV4FlashSpeaker = voice.speaker
        player.voiceSettingsDidChange(settings)
        recorder.reset()
        let sentences = Self.chunks(of: text)
        final class Once { var done = false }
        let once = Once()
        return await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            @MainActor func finish(_ result: Data?) {
                guard !once.done else { return }
                once.done = true
                continuation.resume(returning: result)
            }
            player.beginReply(ttsLanguageCode: language, pace: pace, callbacks: .init(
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
