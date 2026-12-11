//
//  ExplainPhrases.swift
//  Luno
//
//  The few fixed sentences Explain Mode shows on screen, in the language the
//  user last spoke. Sarvam reports codes such as "hi-IN"; anything not
//  listed here falls back to English.
//

import Foundation

nonisolated enum ExplainPhrases {
    /// The base language of a Sarvam or BCP 47 code: "hi-IN" → "hi".
    static func baseLanguage(_ languageCode: String?) -> String {
        guard let languageCode, !languageCode.isEmpty else { return "en" }
        return languageCode.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? "en"
    }

    /// A press too short or too quiet to act on.
    static func notHeard(languageCode: String?) -> String {
        switch baseLanguage(languageCode) {
        case "hi": "मैं सुन नहीं पाया। बोलते समय कीज़ दबाए रखें, फिर छोड़ दें।"
        case "mr": "मला ऐकू आलं नाही. बोलताना कीज दाबून ठेवा, मग सोडा."
        default: "I didn't catch that. Hold the keys while you talk, then let go."
        }
    }
}
