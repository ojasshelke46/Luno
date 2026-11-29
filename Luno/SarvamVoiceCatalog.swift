//
//  SarvamVoiceCatalog.swift
//  Luno
//
//  Sarvam Bulbul text-to-speech: models, voices, settings, language mapping
//  and the streaming wire messages. Pure (no audio or networking) so it can
//  be unit tested on its own.
//
import CryptoKit
import Foundation

// MARK: - Models

nonisolated enum SarvamTTSModel: String, Sendable {
    case bulbulV2 = "bulbul:v2"
    case bulbulV3 = "bulbul:v3"

    var displayName: String {
        switch self {
        case .bulbulV3: return "Bulbul v3"
        case .bulbulV2: return "Bulbul v2"
        }
    }
}

// MARK: - Voices

nonisolated enum SarvamVoiceCatalog {
    /// bulbul:v3 voices speak every supported language.
    static let bulbulV3Speakers = [
        "aditya", "ritu", "ashutosh", "priya", "neha", "rahul", "pooja", "rohan", "simran", "kavya",
        "amit", "dev", "ishita", "shreya", "ratan", "varun", "manan", "sumit", "roopa", "kabir",
        "aayan", "shubh", "advait", "anand", "tanya", "tarun", "sunny", "mani", "gokul", "vijay",
        "shruti", "suhani", "mohit", "kavitha", "rehan", "soham", "rupali",
    ]
    static let defaultBulbulV3Speaker = "shubh"

    static let bulbulV2Speakers = ["anushka", "abhilash", "manisha", "vidya", "arya", "karun", "hitesh"]

    // MARK: Languages

    /// Languages Bulbul speaks (Sarvam's codes).
    static let supportedTTSLanguageCodes: Set<String> = [
        "bn-IN", "en-IN", "gu-IN", "hi-IN", "kn-IN", "ml-IN", "mr-IN", "od-IN", "pa-IN", "ta-IN", "te-IN",
    ]

    /// STT returns BCP-47 identifiers. Bulbul uses the Indian regional
    /// variant of each language and spells Odia "od" instead of "or".
    static func ttsLanguageCode(forSpokenLanguageCode spokenLanguageCode: String?) -> String? {
        guard let spokenLanguageCode else { return "en-IN" }
        let language = Locale(identifier: spokenLanguageCode).language.languageCode?.identifier
        let code = "\(language == "or" ? "od" : language ?? "")-IN"
        return supportedTTSLanguageCodes.contains(code) ? code : nil
    }
}

// MARK: - Settings

nonisolated struct SarvamVoiceSettings: Equatable, Sendable {
    var model: SarvamTTSModel
    var bulbulV2Speaker: String
    var bulbulV3Speaker: String

    static var saved: SarvamVoiceSettings {
        let defaults = UserDefaults.standard
        func speaker(_ key: String, allowed: [String], defaultSpeaker: String) -> String {
            guard let stored = defaults.string(forKey: key), allowed.contains(stored) else { return defaultSpeaker }
            return stored
        }
        return SarvamVoiceSettings(
            // Luno speaks with Bulbul v3: Sarvam rejects v2 as deprecated, and an
            // earlier saved v2 choice would only drop the reply to the macOS voice.
            model: .bulbulV3,
            bulbulV2Speaker: speaker("sarvamTTSBulbulV2Speaker", allowed: SarvamVoiceCatalog.bulbulV2Speakers, defaultSpeaker: "anushka"),
            bulbulV3Speaker: speaker("sarvamTTSBulbulV3Speaker", allowed: SarvamVoiceCatalog.bulbulV3Speakers, defaultSpeaker: SarvamVoiceCatalog.defaultBulbulV3Speaker)
        )
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(model.rawValue, forKey: "sarvamTTSModel")
        defaults.set(bulbulV2Speaker, forKey: "sarvamTTSBulbulV2Speaker")
        defaults.set(bulbulV3Speaker, forKey: "sarvamTTSBulbulV3Speaker")
    }

    var selectedVoiceName: String {
        get { model == .bulbulV2 ? bulbulV2Speaker : bulbulV3Speaker }
        set {
            if model == .bulbulV2 { bulbulV2Speaker = newValue } else { bulbulV3Speaker = newValue }
        }
    }

    var availableVoiceNames: [String] {
        (model == .bulbulV2 ? SarvamVoiceCatalog.bulbulV2Speakers : SarvamVoiceCatalog.bulbulV3Speakers).sorted()
    }
}

// MARK: - Wire protocol (wss://api.sarvam.ai/text-to-speech/ws via the Worker's /tts)

nonisolated enum SarvamTTSWireFormat {
    /// Raw 16-bit little-endian mono PCM at this rate: played without decoding.
    static let sampleRate = 24_000

    static func queryItems(for model: SarvamTTSModel) -> [URLQueryItem] {
        [
            URLQueryItem(name: "model", value: model.rawValue),
            // A "final" event after each flush's audio marks where a sentence ends.
            URLQueryItem(name: "send_completion_event", value: "true"),
        ]
    }

    static func configMessage(ttsLanguageCode: String, speaker: String) -> String {
        let configObject: [String: Any] = [
            "type": "config",
            "data": [
                "language_code": ttsLanguageCode,
                "speaker": speaker,
                "output_audio_codec": "linear16",
                "speech_sample_rate": sampleRate,
                "min_buffer_size": 30,
                // Normalizes numbers, dates and English words for speech.
                "enable_preprocessing": true,
            ] as [String: Any],
        ]
        return jsonString(configObject)
    }

    static func textMessage(_ text: String) -> String {
        jsonString(["type": "text", "data": ["text": text]])
    }

    static let flushMessage = #"{"type":"flush"}"#
    static let pingMessage = #"{"type":"ping"}"#

    private static func jsonString(_ object: [String: Any]) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data()
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

nonisolated enum SarvamTTSServerEvent: Equatable, Sendable {
    case audio(pcm16AudioData: Data)
    case sentenceAudioComplete
    case error(code: Int, message: String)
    case unrecognized(type: String)

    static func decode(_ messageData: Data) -> SarvamTTSServerEvent? {
        guard let messageObject = try? JSONSerialization.jsonObject(with: messageData) as? [String: Any],
              let messageType = messageObject["type"] as? String else {
            return nil
        }
        let payload = messageObject["data"] as? [String: Any] ?? [:]

        switch messageType {
        case "audio":
            guard let base64Audio = payload["audio"] as? String, let audioData = Data(base64Encoded: base64Audio) else { return nil }
            return .audio(pcm16AudioData: audioData)
        case "event":
            return (payload["event_type"] as? String) == "final" ? .sentenceAudioComplete : .unrecognized(type: "event")
        case "error":
            let code = (payload["code"] as? Int) ?? Int(payload["code"] as? String ?? "") ?? 0
            return .error(code: code, message: payload["message"] as? String ?? "Sarvam TTS error")
        default:
            return .unrecognized(type: messageType)
        }
    }
}

// MARK: - Phrase cache key

nonisolated enum SarvamPhraseCacheKey {
    /// Phrases up to this length are cached (short, frequently repeated ones).
    static let maximumCachedPhraseLength = 80

    static func key(for text: String, model: SarvamTTSModel, speaker: String, ttsLanguageCode: String) -> String? {
        let normalizedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedText.isEmpty, normalizedText.count <= maximumCachedPhraseLength else { return nil }
        let identity = [model.rawValue, speaker, ttsLanguageCode, String(SarvamTTSWireFormat.sampleRate), normalizedText].joined(separator: "|")
        return SHA256.hash(data: Data(identity.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
