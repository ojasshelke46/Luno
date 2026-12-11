//
//  CompanionManager+ExplainChrome.swift
//  Luno
//
//  The small pieces around an answer in Explain Mode (12L): the "× Clear"
//  chip under the notch and the follow-up questions next to it. The notch
//  shows them; this decides what they hold and what a click does.
//

import Foundation

extension CompanionManager {
    /// Suggestions stay this long, or until the next press.
    static let followUpLifetime: Duration = .seconds(20)

    /// Shows up to three next questions under the notch.
    func showFollowUps(_ questions: [String]) {
        let cleaned = Self.cleanFollowUps(questions)
        followUpExpiryTask?.cancel()
        followUpSuggestions = cleaned
        guard !cleaned.isEmpty else { return }
        followUpExpiryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.followUpLifetime)
            guard !Task.isCancelled else { return }
            self?.followUpSuggestions = []
        }
    }

    func clearFollowUps() {
        followUpExpiryTask?.cancel()
        if !followUpSuggestions.isEmpty { followUpSuggestions = [] }
    }

    /// Trimmed, de-duplicated (case-insensitively), short enough for a chip, at most three.
    nonisolated static func cleanFollowUps(_ questions: [String], maximumLength: Int = 48) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for question in questions {
            var text = question.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if text.count > maximumLength {
                text = String(text.prefix(maximumLength - 1)).trimmingCharacters(in: .whitespaces) + "…"
            }
            guard seen.insert(text.lowercased()).inserted else { continue }
            result.append(text)
            if result.count == 3 { break }
        }
        return result
    }

    /// "× Clear": everything Luno or the user drew on screen goes.
    func clearScreenMarks() {
        LunoLog.note(LunoLog.router, "router", "clear chip")
        screenDrawings.clear()
        circles.clearHighlight()
    }

    /// A follow-up chip was clicked: ask it like a spoken question, answered out loud.
    func askFollowUp(_ question: String) {
        clearFollowUps()
        askTyped(question, speak: true, attachment: .screenshot)
    }
}
