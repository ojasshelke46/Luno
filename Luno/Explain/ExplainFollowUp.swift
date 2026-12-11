//
//  ExplainFollowUp.swift
//  Luno
//
//  Explain Mode (12L) slice L6: what happens after an explanation, as pure
//  logic the tests can reach.
//
//  - Click a part: two or three new beats about it, on the scene already
//    built (the brain writes beats only, with the existing part ids).
//  - Simpler / deeper: the same subject again at another level.
//  - Quiz me: three multiple-choice questions from the narration.
//  - The record kept in the chat, so the explanation can be played again.
//

import Foundation

nonisolated enum ExplainDepth: String, Sendable {
    case simpler, deeper

    /// Added to the original question when asking again.
    func instruction(languageName: String) -> String {
        switch self {
        case .simpler:
            return "Explain it again, simpler: as to a curious ten-year-old, in \(languageName). Fewer parts (the 3 to 5 that matter), "
                + "3 to 5 beats, everyday words, one comparison to something familiar."
        case .deeper:
            return "Explain it again, deeper: as to a student who knows the basics, in \(languageName). More of the inner parts, "
                + "6 to 10 beats, the reason each part works the way it does, the correct terms (each one said plainly once)."
        }
    }
}

nonisolated enum ExplainPartQuestion {
    /// The question the user hears themselves asking, in the explanation's language.
    static func question(partName: String, languageCode: String?) -> String {
        switch ExplainPhrases.baseLanguage(languageCode) {
        case "hi": "\(partName) क्या करता है?"
        case "mr": "\(partName) काय करतो?"
        default: "What does the \(partName) do?"
        }
    }

    static func instructions(languageName: String) -> String {
        """
        You add to an explanation already on screen. The user clicked one part of the 3D model and wants to know what it does.
        Reply with ONE JSON object and nothing else:
        {"beats": [2 or 3 beats], "followUps": [up to 3 short next questions]}
        Each beat: {"say": "one or two short spoken sentences in \(languageName)", "focus": "<part id>",
        "actions": [{"do": "highlight" | "cutaway" | "label" | "flow" | "camera" | "point", "parts": ["<part id>"], "flow": "<flow id>", "pose": "<pose name>"}]}
        Use only the part, flow and pose ids listed. The first beat says what the part is and what it does; the next says how it
        connects to the parts around it. Never state a fact you're unsure of.
        """
    }

    static func prompt(spec: SceneSpec, partID: String) -> String {
        let names = Dictionary(spec.labels.map { ($0.part, $0.text) }, uniquingKeysWith: { first, _ in first })
        let parts = spec.parts.map { part in "- \(part.id)" + (names[part.id].map { " (\($0))" } ?? "") }.joined(separator: "\n")
        let flows = spec.flows.map(\.id).joined(separator: ", ")
        let poses = spec.camera.poses.keys.sorted().joined(separator: ", ")
        let narration = spec.beats.map(\.say).joined(separator: " ")
        return """
        Explanation: \(spec.title)
        What was said: \(narration)
        Parts:
        \(parts)
        Flows: \(flows.isEmpty ? "none" : flows)
        Camera poses: \(poses.isEmpty ? "none" : poses)
        The user clicked: \(partID)\(names[partID].map { " (\($0))" } ?? "")
        """
    }

    /// The new beats on top of the scene's spec: same parts, labels, flows and camera; no screen mark.
    static func merged(_ spec: SceneSpec, reply: String) -> SceneSpec? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let value = JSONValue.parse(String(reply[start...end])), let beatsValue = value["beats"], !(beatsValue.array ?? []).isEmpty else { return nil }
        var assembler = SceneSpecAssembler()
        _ = assembler.apply(.field(key: "beats", value: beatsValue))
        if let followUps = value["followUps"] { _ = assembler.apply(.field(key: "followUps", value: followUps)) }
        let known = Set(spec.parts.map(\.id)), flows = Set(spec.flows.map(\.id))
        var beats = assembler.spec.beats.filter { !$0.say.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        // Keep only what refers to this scene: a stray id would be a no-op at best.
        for index in beats.indices {
            if let focus = beats[index].focus, !known.contains(focus) { beats[index].focus = nil }
            beats[index].actions = beats[index].actions.compactMap { action in
                var kept = action
                kept.targets = action.targets.filter { action.kind == .flow ? flows.contains($0) : known.contains($0) }
                return kept.targets.isEmpty && action.kind != .camera && action.kind != .step ? nil : kept
            }
        }
        guard !beats.isEmpty else { return nil }
        var merged = spec
        merged.beats = Array(beats.prefix(4))
        merged.mark = nil
        merged.followUps = assembler.spec.followUps.isEmpty ? spec.followUps : assembler.spec.followUps
        return merged
    }
}

/// Three questions about what was just explained.
nonisolated struct ExplainQuiz: Equatable, Sendable {
    struct Question: Equatable, Sendable {
        var prompt: String
        var choices: [String]
        var answer: Int
        var why: String
        /// The part to point at while it's asked (3D only).
        var part: String?
    }

    var questions: [Question]

    static func instructions(languageName: String) -> String {
        """
        You write a short quiz about an explanation the user just heard. Reply with ONE JSON object and nothing else:
        {"questions": [{"q": "question", "choices": ["...", "...", "..."], "answer": <index of the right choice, from 0>, "why": "one sentence", "part": "<part id, optional>"}]}
        Exactly 3 questions in \(languageName), each about something that was said, from easy to harder. 3 choices each,
        one clearly right, the others plausible. Keep choices under 6 words. "part" is the part the question is about, if any.
        """
    }

    static func prompt(spec: SceneSpec) -> String {
        let parts = spec.parts.map(\.id).joined(separator: ", ")
        return "Explanation: \(spec.title)\nWhat was said:\n" + spec.beats.map { "- \($0.say)" }.joined(separator: "\n")
            + (parts.isEmpty ? "" : "\nPart ids: \(parts)")
    }

    /// The quiz, or nil when the reply holds no usable question. Choices beyond four and questions beyond five are dropped.
    static func parse(_ reply: String, partIDs: Set<String> = []) -> ExplainQuiz? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let value = JSONValue.parse(String(reply[start...end])) else { return nil }
        var questions: [Question] = []
        for item in value["questions"]?.array ?? [] {
            guard let prompt = (item["q"] ?? item["question"])?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty,
                  let choices = item["choices"]?.strings?.map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) }).filter({ !$0.isEmpty }),
                  choices.count >= 2,
                  let answerNumber = item["answer"]?.double else { continue }
            let kept = Array(choices.prefix(4))
            let answer = Int(answerNumber)
            guard kept.indices.contains(answer), Set(kept.map { $0.lowercased() }).count == kept.count else { continue }
            let part = item["part"]?.string.flatMap { partIDs.contains($0) ? $0 : nil }
            questions.append(Question(prompt: prompt, choices: kept, answer: answer, why: item["why"]?.string ?? "", part: part))
        }
        return questions.isEmpty ? nil : ExplainQuiz(questions: Array(questions.prefix(5)))
    }
}

/// Where the user is in a quiz.
nonisolated struct ExplainQuizProgress: Equatable, Sendable {
    var quiz: ExplainQuiz
    var index = 0
    var chosen: Int?
    var score = 0

    var current: ExplainQuiz.Question? { quiz.questions.indices.contains(index) ? quiz.questions[index] : nil }
    var isFinished: Bool { index >= quiz.questions.count }

    /// Records a choice (once per question); true when it's right.
    @discardableResult
    mutating func choose(_ choice: Int) -> Bool {
        guard chosen == nil, let current else { return false }
        chosen = choice
        let right = choice == current.answer
        if right { score += 1 }
        return right
    }

    mutating func advance() {
        guard chosen != nil else { return }
        index += 1
        chosen = nil
    }

    static func feedback(right: Bool, why: String, languageCode: String?) -> String {
        let lead: String = switch (ExplainPhrases.baseLanguage(languageCode), right) {
        case ("hi", true): "सही!"
        case ("hi", false): "नहीं, पर कोई बात नहीं।"
        case ("mr", true): "बरोबर!"
        case ("mr", false): "नाही, पण हरकत नाही."
        case (_, true): "Right!"
        case (_, false): "Not quite."
        }
        return why.isEmpty ? lead : "\(lead) \(why)"
    }

    static func summary(score: Int, of total: Int, languageCode: String?) -> String {
        switch ExplainPhrases.baseLanguage(languageCode) {
        case "hi": "\(total) में से \(score) सही।"
        case "mr": "\(total) पैकी \(score) बरोबर."
        default: "\(score) of \(total) right."
        }
    }
}

/// An explanation as kept in the chat: the brain's reply and the checker's fixes, enough to play it again.
nonisolated struct ExplainRecord: Codable, Equatable, Sendable {
    struct Fix: Codable, Equatable, Sendable {
        var beat: Int
        var say: String
    }

    var reply: String
    var fixes: [Fix] = []
    var languageCode: String?

    /// The spec, with the fixes applied.
    func spec() -> SceneSpec? {
        guard var spec = SceneSpec.parse(reply), !spec.beats.isEmpty else { return nil }
        for fix in fixes where spec.beats.indices.contains(fix.beat) { spec.beats[fix.beat].say = fix.say }
        return spec
    }
}
