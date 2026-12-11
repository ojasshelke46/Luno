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
    case bulbulV4Flash = "bulbul:v4-flash"

    var displayName: String {
        switch self {
        case .bulbulV4Flash: return "Bulbul v4 Flash"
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
    /// Female and fluent in every language Bulbul speaks; used when a reply
    /// isn't in Hindi or English.
    static let defaultBulbulV3Speaker = "ishita"

    /// bulbul:v4-flash personas made for English + Hindi code-mixed speech.
    /// "companion" is the warm, conversational style that suits Luno.
    static let bulbulV4FlashSpeakers = [
        "ishita_enhi_companion", "simran_enhi_companion", "shalini_enhi_companion", "sanchita_enhi_companion",
        "ishita_enhi_customer", "simran_enhi_customer", "shalini_enhi_customer", "shubh_enhi_companion",
    ]
    static let defaultBulbulV4FlashSpeaker = "ishita_enhi_companion"

    /// "ishita_enhi_companion" → "Ishita · companion"; "priya" → "Priya".
    static func displayName(forSpeaker speaker: String) -> String {
        let parts = speaker.split(separator: "_").map(String.init)
        guard let name = parts.first?.capitalized else { return speaker }
        return parts.count >= 3 ? "\(name) · \(parts[2])" : name
    }
    /// The v4 Flash personas above are built for these languages; other
    /// replies use Bulbul v3, whose voices speak every supported language.
    static let bulbulV4FlashLanguageCodes: Set<String> = ["hi-IN", "en-IN"]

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
    var bulbulV4FlashSpeaker: String = SarvamVoiceCatalog.defaultBulbulV4FlashSpeaker

    static var saved: SarvamVoiceSettings {
        let defaults = UserDefaults.standard
        func speaker(_ key: String, allowed: [String], defaultSpeaker: String) -> String {
            guard let stored = defaults.string(forKey: key), allowed.contains(stored) else { return defaultSpeaker }
            return stored
        }
        return SarvamVoiceSettings(
            // Luno speaks with Bulbul v4 Flash (Sarvam rejects v2 as deprecated, and
            // an earlier saved v2 or v3 choice would only sound less natural).
            model: .bulbulV4Flash,
            bulbulV2Speaker: speaker("sarvamTTSBulbulV2Speaker", allowed: SarvamVoiceCatalog.bulbulV2Speakers, defaultSpeaker: "anushka"),
            bulbulV3Speaker: speaker("sarvamTTSBulbulV3Speaker", allowed: SarvamVoiceCatalog.bulbulV3Speakers, defaultSpeaker: SarvamVoiceCatalog.defaultBulbulV3Speaker),
            bulbulV4FlashSpeaker: speaker("sarvamTTSBulbulV4FlashSpeaker", allowed: SarvamVoiceCatalog.bulbulV4FlashSpeakers,
                                          defaultSpeaker: SarvamVoiceCatalog.defaultBulbulV4FlashSpeaker)
        )
    }

    func save() {
        let defaults = UserDefaults.standard
        defaults.set(model.rawValue, forKey: "sarvamTTSModel")
        defaults.set(bulbulV2Speaker, forKey: "sarvamTTSBulbulV2Speaker")
        defaults.set(bulbulV3Speaker, forKey: "sarvamTTSBulbulV3Speaker")
        defaults.set(bulbulV4FlashSpeaker, forKey: "sarvamTTSBulbulV4FlashSpeaker")
    }

    var selectedVoiceName: String {
        get {
            switch model {
            case .bulbulV2: return bulbulV2Speaker
            case .bulbulV3: return bulbulV3Speaker
            case .bulbulV4Flash: return bulbulV4FlashSpeaker
            }
        }
        set {
            switch model {
            case .bulbulV2: bulbulV2Speaker = newValue
            case .bulbulV3: bulbulV3Speaker = newValue
            case .bulbulV4Flash: bulbulV4FlashSpeaker = newValue
            }
        }
    }

    var availableVoiceNames: [String] {
        switch model {
        case .bulbulV2: return SarvamVoiceCatalog.bulbulV2Speakers.sorted()
        case .bulbulV3: return SarvamVoiceCatalog.bulbulV3Speakers.sorted()
        case .bulbulV4Flash: return SarvamVoiceCatalog.bulbulV4FlashSpeakers
        }
    }

    /// The model and speaker for one reply. v4 Flash personas speak Hindi and
    /// English; replies in other languages use v3, with the same person where
    /// v3 has them ("ishita_enhi_companion" → "ishita"), so the voice stays one speaker.
    func voice(forTTSLanguageCode ttsLanguageCode: String) -> (model: SarvamTTSModel, speaker: String) {
        if model == .bulbulV4Flash && !SarvamVoiceCatalog.bulbulV4FlashLanguageCodes.contains(ttsLanguageCode) {
            let person = bulbulV4FlashSpeaker.split(separator: "_").first.map(String.init) ?? ""
            return (.bulbulV3, SarvamVoiceCatalog.bulbulV3Speakers.contains(person) ? person : bulbulV3Speaker)
        }
        return (model, selectedVoiceName)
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

    static func configMessage(ttsLanguageCode: String, speaker: String, paceMultiplier: Double = 1) -> String {
        let configObject: [String: Any] = [
            "type": "config",
            "data": [
                "language_code": ttsLanguageCode,
                "speaker": speaker,
                "output_audio_codec": "linear16",
                "speech_sample_rate": sampleRate,
                "min_buffer_size": 30,
                // Settings → Voice speed (Sarvam accepts 0.5–2.0).
                // "Slower" in teaching mode multiplies it for one reply.
                "pace": min(2.0, max(0.5, (UserDefaults.standard.object(forKey: "voicePace") as? Double ?? 1.0) * paceMultiplier)),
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
