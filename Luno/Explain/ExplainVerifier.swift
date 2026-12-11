//
//  ExplainVerifier.swift
//  Luno
//
//  Explain Mode (12L): checking an explanation before it's kept.
//
//  - Structure (on device): every beat's focus and targets exist, no beat is
//    empty, every label names a part, the narration is short enough to hear.
//  - Facts (one more brain pass, only when the narration makes claims that
//    can be wrong: numbers, dates, records, firsts, names): a checker reads
//    the beats, with web results when the question is about something
//    current, and returns corrections. A correction to a beat not yet spoken
//    replaces it; one already spoken is said at the end ("One correction: …").
//    Saved explanations keep the corrected sentence.
//

import Foundation

nonisolated enum ExplainVerifier {
    struct Fix: Equatable, Sendable {
        /// Zero-based beat index.
        var beat: Int
        var say: String
    }

    struct Report: Equatable, Sendable {
        var fixes: [Fix] = []
        var sources: [SceneSpec.Source] = []
    }

    /// What's still wrong with the structure after repair (empty: fine).
    static func structuralIssues(_ spec: SceneSpec) -> [String] {
        var issues: [String] = []
        let ids = Set(spec.parts.map(\.id)), flows = Set(spec.flows.map(\.id))
        for (index, beat) in spec.beats.enumerated() {
            if beat.say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { issues.append("beat \(index + 1) says nothing") }
            if let focus = beat.focus, spec.visual == .model3d, !ids.contains(focus) { issues.append("beat \(index + 1) focuses on \(focus), which isn't a part") }
            for action in beat.actions where spec.visual == .model3d {
                let known = action.kind == .flow ? flows : ids
                for target in action.targets where !known.contains(target) { issues.append("beat \(index + 1) \(action.kind.rawValue)s \(target), which doesn't exist") }
            }
            if beat.say.split(whereSeparator: \.isWhitespace).count > 45 { issues.append("beat \(index + 1) is too long to follow by ear") }
        }
        for label in spec.labels where !ids.contains(label.part) && spec.visual == .model3d { issues.append("label \(label.text) names no part") }
        return issues
    }

    /// Whether the narration makes claims that are worth a second look.
    static func needsFactCheck(_ spec: SceneSpec) -> Bool {
        let narration = spec.beats.map(\.say).joined(separator: " ")
        let claimPatterns = [
            #"\d"#, #"[०-९]"#, #"\b(percent|million|billion|thousand|lakh|crore|degrees?|kilometres?|kilometers?|km|kg|tonnes?|years?)\b"#,
            #"\b(largest|biggest|smallest|fastest|slowest|highest|lowest|oldest|newest|first|only|most|least|record)\b"#,
            #"\b(invented|discovered|founded|built in|named after)\b"#,
        ]
        return claimPatterns.contains { narration.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    /// Whether the question is about something that changes: check the web too.
    static func needsWebCheck(_ question: String) -> Bool {
        let patterns = [#"\b(latest|newest|current|currently|today|now|this year|recent|recently|new)\b"#, #"\b20[2-9]\d\b"#,
                        #"\b(price|cost|version|release|launched|update)\b"#, #"\b(abhi|aajkal|naya|nayi)\b"#, #"(अभी|आजकल|नया|नई)"#]
        return patterns.contains { question.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }

    static let factCheckInstructions = """
    You check a short spoken explanation for factual errors. You get the question, the numbered sentences \
    that will be spoken, and sometimes web results. Reply with ONE JSON object and nothing else:
    {"fixes": [{"beat": <number>, "say": "<the corrected sentence, same language and length>"}], "sources": [{"title": "...", "url": "..."}]}
    Only fix a sentence that is wrong or misleading; leave simplifications that are still true. Keep the speaker's \
    language and tone. "sources": references that support the facts, from the web results when given; otherwise well-known \
    references you are sure exist, or none. An empty fixes list means everything is right.
    """

    static func factCheckPrompt(question: String, spec: SceneSpec, webEvidence: String?) -> String {
        let beats = spec.beats.enumerated().map { "\($0.offset + 1). \($0.element.say)" }.joined(separator: "\n")
        let evidence = webEvidence.map { "\n\nWeb results:\n\(String($0.prefix(6000)))" } ?? ""
        return "Question: \(question)\nTitle: \(spec.title)\n\nSentences:\n\(beats)\(evidence)"
    }

    /// The checker's reply: fixes (1-based beats in the reply, 0-based here) and sources.
    static func parse(_ reply: String, beatCount: Int) -> Report {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let value = JSONValue.parse(String(reply[start...end])) else { return Report() }
        var report = Report()
        for item in value["fixes"]?.array ?? [] {
            guard let number = item["beat"]?.double, let say = item["say"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !say.isEmpty else { continue }
            let index = Int(number) - 1
            guard (0..<beatCount).contains(index) else { continue }
            report.fixes.append(Fix(beat: index, say: String(say.prefix(400))))
        }
        for item in (value["sources"]?.array ?? []).prefix(4) {
            guard let title = item["title"]?.string, !title.isEmpty else { continue }
            let url = item["url"]?.string.flatMap { URL(string: $0)?.scheme?.hasPrefix("http") == true ? $0 : nil }
            report.sources.append(.init(title: String(title.prefix(80)), url: url))
        }
        return report
    }

    /// The spoken correction for a beat that was already heard.
    static func correction(_ fix: Fix, languageCode: String?) -> String {
        switch ExplainPhrases.baseLanguage(languageCode) {
        case "hi": "एक सुधार: \(fix.say)"
        case "mr": "एक दुरुस्ती: \(fix.say)"
        default: "One correction: \(fix.say)"
        }
    }
}
