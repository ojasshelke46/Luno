//
//  DemoPacing.swift
//  Luno
//
//  How Demo Day breathes: a line is split into phrases at inline [pause N]
//  marks and at sentence, colon and dash boundaries; each phrase is voiced on
//  its own and played with a gap after it. Default gaps (after a sentence,
//  after a colon or dash, between lines, after a reveal) apply to every line;
//  the script's explicit pauses, holds and settle times add on top. Pure
//  logic, so the rhythm can be tested without audio or windows.
//

import Foundation

/// The default rhythm (demo_day.json "rhythm" overrides any of these).
nonisolated struct DemoRhythm: Equatable, Sendable {
    var afterSentenceMilliseconds: Double = 450
    var afterColonOrDashMilliseconds: Double = 350
    var betweenLinesMilliseconds: Double = 700
    var afterRevealMilliseconds: Double = 1_200
    /// Phrases shorter than this many letters join the next one: Sarvam voices a lone "'fix'." poorly.
    var minimumPhraseLetters = 8
    /// A gate (a visual the speech waits for) never holds the voice longer than this.
    var maximumGateWaitMilliseconds: Double = 6_000

    init() {}

    init(_ value: JSONValue?) {
        guard case .object(let object)? = value else { return }
        afterSentenceMilliseconds = object["after_sentence_ms"]?.double ?? afterSentenceMilliseconds
        afterColonOrDashMilliseconds = object["after_colon_or_dash_ms"]?.double ?? afterColonOrDashMilliseconds
        betweenLinesMilliseconds = object["between_lines_ms"]?.double ?? betweenLinesMilliseconds
        afterRevealMilliseconds = object["after_reveal_ms"]?.double ?? afterRevealMilliseconds
        minimumPhraseLetters = Int(object["minimum_phrase_letters"]?.double ?? Double(minimumPhraseLetters))
        maximumGateWaitMilliseconds = object["maximum_gate_wait_ms"]?.double ?? maximumGateWaitMilliseconds
    }
}

/// A wait for the room: at least `minimum`, at most `maximum`, ended early by the presenter's key.
nonisolated struct DemoHold: Equatable, Sendable {
    var minimumMilliseconds: Double
    var maximumMilliseconds: Double
    /// "presenter": the hidden advance key ends it (after `minimum`).
    var until: String?

    init(minimumMilliseconds: Double, maximumMilliseconds: Double, until: String? = nil) {
        self.minimumMilliseconds = minimumMilliseconds
        self.maximumMilliseconds = max(minimumMilliseconds, maximumMilliseconds)
        self.until = until
    }

    init?(_ value: JSONValue?) {
        guard case .object(let object)? = value else { return nil }
        let minimum = object["min_ms"]?.double ?? 0
        var until: String?
        if case .string(let text)? = object["until"] { until = text }
        self.init(minimumMilliseconds: minimum, maximumMilliseconds: object["max_ms"]?.double ?? minimum, until: until)
    }
}

/// One stretch of speech voiced on its own, and the silence after it.
nonisolated struct DemoPhrase: Equatable, Sendable {
    var text: String
    var gapAfterMilliseconds: Double
    /// A [pause N] follows it: it's never merged into its neighbour (that would lose the pause).
    var hasExplicitPause = false
}

nonisolated enum DemoPacing {
    static let pauseMark = #"\[pause\s+(\d+)\]"#

    /// The line as phrases. `[pause N]` adds N ms at that spot; sentence ends, colons and dashes add the
    /// rhythm's gaps. The last phrase's gap is 0: the line's own pauses come after it.
    static func phrases(of text: String, rhythm: DemoRhythm = DemoRhythm()) -> [DemoPhrase] {
        // 1. Cut at the pause marks, keeping the extra silence each mark asks for.
        var segments: [(text: String, extra: Double)] = []
        var rest = Substring(text)
        while let range = rest.range(of: pauseMark, options: .regularExpression) {
            let mark = rest[range]
            let digits = mark.filter(\.isNumber)
            segments.append((String(rest[..<range.lowerBound]), Double(digits) ?? 0))
            rest = rest[range.upperBound...]
        }
        segments.append((String(rest), 0))

        // 2. Cut each segment after sentence ends, colons and dashes.
        var pieces: [DemoPhrase] = []
        for (segmentIndex, segment) in segments.enumerated() {
            let parts = splitAtBoundaries(segment.text, rhythm: rhythm)
            for (partIndex, part) in parts.enumerated() {
                var phrase = part
                if partIndex == parts.count - 1 {
                    // The mark's pause follows the segment's last piece (on top of its punctuation's gap).
                    phrase.gapAfterMilliseconds += segment.extra
                    phrase.hasExplicitPause = segment.extra > 0
                    if segmentIndex == segments.count - 1 { phrase.gapAfterMilliseconds = segment.extra }
                }
                pieces.append(phrase)
            }
            if parts.isEmpty, segment.extra > 0, !pieces.isEmpty { pieces[pieces.count - 1].gapAfterMilliseconds += segment.extra }
        }

        // 3. Very short phrases join the next (their gap is kept only if it was asked for explicitly).
        var merged: [DemoPhrase] = []
        var carry: DemoPhrase?
        for piece in pieces {
            var current = piece
            if let previous = carry {
                current.text = previous.text + " " + current.text
                carry = nil
            }
            if letters(current.text) < rhythm.minimumPhraseLetters, !current.hasExplicitPause, piece != pieces.last {
                carry = current
                continue
            }
            merged.append(current)
        }
        if let carry {
            if merged.isEmpty { merged.append(carry) } else { merged[merged.count - 1].text += " " + carry.text }
        }
        return merged.filter { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }
    }

    static func letters(_ text: String) -> Int { text.filter(\.isLetter).count }

    /// The line's words without pause marks, as Luno says it.
    static func spoken(_ text: String) -> String {
        text.replacingOccurrences(of: pauseMark, with: " ", options: .regularExpression)
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    private static func splitAtBoundaries(_ text: String, rhythm: DemoRhythm) -> [DemoPhrase] {
        var result: [DemoPhrase] = []
        var current = ""
        let characters = Array(text)
        var index = 0
        while index < characters.count {
            let character = characters[index]
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            var gap: Double?
            // A sentence end: ".", "!", "?" (and a closing quote right after) followed by a space.
            if ".!?".contains(character) {
                var end = index + 1
                while end < characters.count, "'\"’”)".contains(characters[end]) {
                    current.append(characters[end])
                    end += 1
                }
                if end >= characters.count || characters[end] == " " {
                    gap = rhythm.afterSentenceMilliseconds
                    index = end - 1
                }
            } else if character == ":" && next == " " {
                gap = rhythm.afterColonOrDashMilliseconds
            } else if (character == "—" || character == "–" || (character == "-" && index > 0 && characters[index - 1] == " ")) && next == " " {
                gap = rhythm.afterColonOrDashMilliseconds
            }
            if let gap {
                let trimmed = current.trimmingCharacters(in: .whitespaces)
                if !trimmed.isEmpty { result.append(DemoPhrase(text: trimmed, gapAfterMilliseconds: gap)) }
                current = ""
            }
            index += 1
        }
        let trimmed = current.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { result.append(DemoPhrase(text: trimmed, gapAfterMilliseconds: 0)) }
        return result
    }

    /// Where `word` is first said among `phrases`: (phrase index, seconds into that phrase), given each phrase's length.
    static func locate(_ word: String, in phrases: [DemoPhrase], durations: [Double]) -> (phrase: Int, seconds: Double)? {
        for (index, phrase) in phrases.enumerated() {
            let duration = index < durations.count ? durations[index] : estimatedSeconds(phrase.text, pace: 1)
            if let at = DemoText.wordTime(word, in: phrase.text, duration: duration) { return (index, at) }
        }
        return nil
    }

    /// Sarvam speaks about 2.7 words a second at pace 1.
    static func estimatedSeconds(_ text: String, pace: Double) -> Double {
        max(0.6, Double(text.split(whereSeparator: \.isWhitespace).count) / (2.7 * max(pace, 0.3)))
    }

    /// What a beat needs: its speech, every pause and hold at its longest, and its slowest settle, plus a margin.
    static func budgetSeconds(lines: [(text: String, pauseBefore: Double, pauseAfter: Double, hold: DemoHold?)],
                              speechSeconds: (String) -> Double, extraSeconds: Double = 0, rhythm: DemoRhythm = DemoRhythm(),
                              margin: Double = 0.15) -> Double {
        var total = 0.0
        for (index, line) in lines.enumerated() {
            total += line.pauseBefore / 1000
            for phrase in phrases(of: line.text, rhythm: rhythm) {
                total += speechSeconds(phrase.text) + phrase.gapAfterMilliseconds / 1000
            }
            total += line.pauseAfter / 1000
            if index < lines.count - 1 { total += rhythm.betweenLinesMilliseconds / 1000 }
            if let hold = line.hold { total += hold.maximumMilliseconds / 1000 }
        }
        return (total + extraSeconds) * (1 + margin)
    }
}
