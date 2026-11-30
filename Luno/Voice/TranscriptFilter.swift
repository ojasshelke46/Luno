//
//  TranscriptFilter.swift
//  Luno
//
//  Decides whether a press's transcript is something the user said to Luno,
//  before anything acts on it: empty, too short with too little speech, a
//  song playing, someone else's voice, or the stock phrases speech
//  recognisers produce from noise ("thanks for watching") are dropped, and
//  Luno shows a small "didn't catch that" instead.
//

import Foundation

nonisolated enum TranscriptFilter {
    enum Verdict: Equatable, Sendable {
        case accept
        case reject(Reason)
    }

    enum Reason: String, Equatable, Sendable {
        case empty, tooShort, music, otherSpeaker, noise
        var log: String {
            switch self {
            case .empty: "nothing was said"
            case .tooShort: "too short and too little speech"
            case .music: "a song, not a request"
            case .otherSpeaker: "not the enrolled voice"
            case .noise: "a phrase recognisers produce from noise"
            }
        }
    }

    /// Phrases a recogniser makes up from noise or music. Lowercased, without punctuation.
    static let noisePhrases: Set<String> = [
        "thank you", "thanks", "thank you so much", "thanks for watching", "thank you for watching", "please subscribe",
        "subscribe", "like and subscribe", "music", "applause", "laughter", "silence", "you", "bye", "uh", "um", "hmm", "mm",
        "ah", "oh", "okay", "ok", "the", "so", "and", "हम्म", "धन्यवाद",
    ]

    static func normalised(_ text: String) -> String {
        let kept = text.lowercased().unicodeScalars.map { CharacterSet.letters.union(.decimalDigits).union(.nonBaseCharacters).contains($0) ? Character($0) : " " }
        return String(kept).split(separator: " ").joined(separator: " ")
    }

    /// A question, a command, or something addressed to Luno.
    static func looksLikeRequest(_ transcript: String) -> Bool {
        // "what's" → "what", "where's" → "where".
        let words = IntentRouter.content(transcript).map { String($0.split(separator: "'").first ?? Substring($0)) }
        guard let first = words.first else { return false }
        if transcript.contains("?") || IntentRouter.words(transcript).contains(where: { ["luno", "luna", "लूनो"].contains($0) }) { return true }
        if IntentRouter.questionStarts.contains(first) || IntentRouter.appVerbs.contains(first) { return true }
        if ["tell", "show", "explain", "search", "draw", "remind", "set", "call", "text", "message", "write", "read", "help", "can", "please", "give", "find"].contains(first) { return true }
        return IntentRouter.classify(transcript) != .answer
    }

    /// `report` is nil when the audio wasn't gated (a harness, or a typed question).
    static func verdict(_ transcript: String, report: VoiceGateReport?) -> Verdict {
        let text = normalised(transcript.replacingOccurrences(of: "♪", with: " "))
        let words = text.split(separator: " ")
        if words.isEmpty { return .reject(.empty) }
        if let report {
            // The speaker check dropped (nearly) everything: someone else was talking.
            if report.speakerCheckActive, report.forwardedSeconds < 0.3, report.otherSpeakerSeconds > 0 { return .reject(.otherSpeaker) }
            // A song, and the user's voice wasn't confirmed over it.
            let userConfirmed = report.speakerCheckActive && report.forwardedSeconds >= 0.6
            // Without a confirmed voice, a question over music still counts ("what's the weather");
            // lyrics ("dancing all night under the city lights") don't.
            if report.heardMostlyMusic, !userConfirmed, !looksLikeRequest(transcript) { return .reject(.music) }
            if words.count < 2, report.speechSeconds < 0.35 { return .reject(.tooShort) }
        }
        if noisePhrases.contains(text) { return .reject(.noise) }
        return .accept
    }
}

/// Always-on listening (not built yet; push to talk is the only way in): a
/// request needs the wake phrase at its start and a speaker check pass.
nonisolated enum WakePhrase {
    static let variants = ["hey luno", "hi luno", "hey luna", "hey loona", "hey lunar", "हे लूनो", "हे लूना"]

    /// The request after the wake phrase, or nil when it doesn't start with one.
    static func request(in transcript: String, speakerVerified: Bool) -> String? {
        guard speakerVerified else { return nil }
        let original = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = original.lowercased()
        for variant in variants where lowered.hasPrefix(variant) {
            let rest = original.dropFirst(variant.count).trimmingCharacters(in: CharacterSet(charactersIn: " ,.!?"))
            return rest.isEmpty ? nil : rest
        }
        return nil
    }
}
