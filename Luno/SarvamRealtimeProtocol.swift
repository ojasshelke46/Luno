//
//  SarvamRealtimeProtocol.swift
//  Luno
//
//  Pure, dependency-free pieces of the Sarvam realtime speech-to-text
//  protocol (wss://api.sarvam.ai/speech-to-text-realtime/ws, reached through
//  the Worker's /stt relay). Kept separate from the networking so it can be
//  unit tested on its own.
//
//  Luno uses manual endpointing: the app says when an utterance starts and
//  ends (hotkey down/up) instead of letting Sarvam's VAD decide.
//
//    key down → {"event":"speech_start"} then {"event":"audio_input","audio":"<base64 PCM16>"} …
//    key up   → {"event":"speech_end"} then {"event":"flush"}
//    server   → session.begin, transcript.partial, transcript.final, error, pong, session.end
//

import Foundation

// MARK: - Settings

/// How Sarvam returns text. Persisted in UserDefaults.
nonisolated enum SpeechInputMode: String, CaseIterable, Identifiable, Sendable {
    /// Text comes back as spoken: Hindi words in Devanagari, English words in
    /// English (for example "Settings में जाके dark mode on करो").
    case codemix
    /// Any Indian language comes back as English text for the brain; the
    /// spoken language is remembered so replies can go back in it.
    case translate

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .codemix: return "As spoken"
        case .translate: return "Translate to English"
        }
    }

    static let userDefaultsKey = "speechInputMode"

    static var savedPreference: SpeechInputMode {
        UserDefaults.standard.string(forKey: userDefaultsKey).flatMap(SpeechInputMode.init(rawValue:)) ?? .codemix
    }
}

// MARK: - Connection parameters

nonisolated enum SarvamRealtimeConnectionParameters {
    /// 16 kHz mono 16-bit PCM, little-endian: what the app streams.
    static let sampleRate = 16_000

    /// "fast" streams partials continuously. Measured against real Sarvam on
    /// 2026-11-29 ("Settings mein jaake dark mode on karo", saaras:v3-realtime):
    /// first partial ~0.4 s after speech began vs ~1.07 s on "balanced"
    /// (which sends partials in ~1 s bursts); identical final text;
    /// key-up → final 93–203 ms across runs either way.
    static let streamType = "fast"

    /// Batch microphone audio into ~40 ms messages (16 kHz × 2 bytes × 0.04 s).
    static let audioBatchByteCount = 1_280

    static func queryItems(for speechInputMode: SpeechInputMode) -> [URLQueryItem] {
        [
            // Settings → Language: "auto" or a fixed Sarvam language.
            URLQueryItem(name: "language_code", value: UserDefaults.standard.string(forKey: "spokenLanguage") ?? "auto"),
            URLQueryItem(name: "mode", value: speechInputMode.rawValue),
            URLQueryItem(name: "endpointing", value: "manual"),
            URLQueryItem(name: "encoding", value: "linear16"),
            URLQueryItem(name: "sample_rate", value: String(sampleRate)),
            URLQueryItem(name: "stream_type", value: streamType),
        ]
    }
}

// MARK: - Client messages

nonisolated enum SarvamRealtimeClientMessage {
    static let speechStart = #"{"event":"speech_start"}"#
    static let speechEnd = #"{"event":"speech_end"}"#
    static let flush = #"{"event":"flush"}"#
    static let ping = #"{"event":"ping"}"#
    static let end = #"{"event":"end"}"#

    static func audioInput(pcm16AudioData: Data) -> String {
        #"{"event":"audio_input","audio":""# + pcm16AudioData.base64EncodedString() + #""}"#
    }
}

// MARK: - Server events

nonisolated enum SarvamRealtimeServerEvent: Equatable, Sendable {
    case sessionBegan
    case partialTranscript(utteranceIndex: Int, text: String, languageCode: String?)
    case finalTranscript(utteranceIndex: Int, text: String, languageCode: String?)
    case speechStarted(utteranceIndex: Int)
    case speechEnded(utteranceIndex: Int)
    case pong
    case sessionEnded
    case error(code: String, message: String, isFatal: Bool)
    case unrecognized(eventName: String)

    static func decode(_ messageData: Data) -> SarvamRealtimeServerEvent? {
        guard let messageObject = try? JSONSerialization.jsonObject(with: messageData) as? [String: Any],
              let eventName = messageObject["event"] as? String else {
            return nil
        }

        func integer(_ key: String) -> Int {
            if let number = messageObject[key] as? Int { return number }
            if let text = messageObject[key] as? String, let number = Int(text) { return number }
            return 0
        }
        func string(_ key: String) -> String? {
            let value = messageObject[key] as? String
            return (value?.isEmpty ?? true) ? nil : value
        }

        switch eventName {
        case "session.begin":
            return .sessionBegan
        case "transcript.partial":
            return .partialTranscript(utteranceIndex: integer("utterance_idx"), text: string("text") ?? "", languageCode: string("language"))
        case "transcript.final":
            return .finalTranscript(utteranceIndex: integer("utterance_idx"), text: string("text") ?? "", languageCode: string("language"))
        case "vad.speech_start":
            return .speechStarted(utteranceIndex: integer("utterance_idx"))
        case "vad.speech_end":
            return .speechEnded(utteranceIndex: integer("utterance_idx"))
        case "pong":
            return .pong
        case "session.end":
            return .sessionEnded
        case "error":
            let isFatal = (messageObject["is_fatal"] as? Bool) ?? false
            return .error(code: string("code") ?? "unknown", message: string("message") ?? "Sarvam returned an error.", isFatal: isFatal)
        default:
            return .unrecognized(eventName: eventName)
        }
    }
}

// MARK: - Transcript assembly

/// Builds the text for one push-to-talk press from Sarvam's events.
///
/// Events for utterances at or below `ignoreUtterancesUpToIndex` belong to an
/// earlier press on the same warm connection and are ignored. The final
/// transcript is delivered on the first `transcript.final` after the press
/// ends (key up); any finals before that (should the server split an
/// utterance) are kept and prefixed.
nonisolated struct SarvamTranscriptAssembler: Sendable {
    enum Outcome: Equatable {
        case ignored
        case textUpdated(String)
        case finalTextReady(String)
    }

    let ignoreUtterancesUpToIndex: Int
    private(set) var finalizedTextsByUtteranceIndex: [Int: String] = [:]
    private(set) var currentPartialText = ""
    private(set) var detectedLanguageCode: String?
    private(set) var hasRequestedFinal = false
    private(set) var hasDeliveredFinal = false

    init(ignoreUtterancesUpToIndex: Int) {
        self.ignoreUtterancesUpToIndex = ignoreUtterancesUpToIndex
    }

    var assembledText: String {
        let finalizedText = finalizedTextsByUtteranceIndex.keys.sorted()
            .compactMap { finalizedTextsByUtteranceIndex[$0] }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return [finalizedText, currentPartialText]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    mutating func requestFinal() {
        hasRequestedFinal = true
    }

    mutating func ingest(_ event: SarvamRealtimeServerEvent) -> Outcome {
        guard !hasDeliveredFinal else { return .ignored }

        switch event {
        case .partialTranscript(let utteranceIndex, let text, let languageCode):
            guard utteranceIndex > ignoreUtterancesUpToIndex else { return .ignored }
            currentPartialText = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if let languageCode { detectedLanguageCode = languageCode }
            return .textUpdated(assembledText)

        case .finalTranscript(let utteranceIndex, let text, let languageCode):
            guard utteranceIndex > ignoreUtterancesUpToIndex else { return .ignored }
            finalizedTextsByUtteranceIndex[utteranceIndex] = text.trimmingCharacters(in: .whitespacesAndNewlines)
            currentPartialText = ""
            if let languageCode { detectedLanguageCode = languageCode }
            if hasRequestedFinal {
                hasDeliveredFinal = true
                return .finalTextReady(assembledText)
            }
            return .textUpdated(assembledText)

        default:
            return .ignored
        }
    }
}

// MARK: - Reconnect backoff

nonisolated enum SarvamReconnectBackoff {
    static let initialDelaySeconds = 0.5
    static let maximumDelaySeconds = 30.0

    /// Exponential backoff (0.5, 1, 2, 4 … capped at 30 s) with ±20% jitter so
    /// many clients don't reconnect in lockstep. `randomUnit` is in 0…1.
    static func delaySeconds(forAttempt attempt: Int, randomUnit: Double) -> Double {
        let exponentialDelay = initialDelaySeconds * pow(2, Double(max(0, attempt)))
        let cappedDelay = min(maximumDelaySeconds, exponentialDelay)
        let jitterFactor = 0.8 + 0.4 * min(max(randomUnit, 0), 1)
        return cappedDelay * jitterFactor
    }
}
