//
//  DemoScript.swift
//  Luno
//
//  Demo Day mode: the run is data. demo/config.json holds names, accounts,
//  volumes and per-beat switches; demo/demo_day.json holds every beat's
//  lines, cues, sounds and timings. Both are read at prewarm and at the
//  start of a run, so a line or a timing can change the night before
//  without a rebuild. Nothing here names an account, person or product.
//

import Foundation

nonisolated enum DemoPaths {
    /// The repo's demo/ folder: next to the source tree in a development build, or
    /// wherever `LunoDemoFolder` (UserDefaults) points.
    static var folder: URL? {
        if let override = UserDefaults.standard.string(forKey: "LunoDemoFolder"), !override.isEmpty {
            return URL(fileURLWithPath: (override as NSString).expandingTildeInPath, isDirectory: true)
        }
        // #filePath is …/Luno/Demo/DemoScript.swift in a build from source.
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let candidate = source.appendingPathComponent("demo", isDirectory: true)
        return FileManager.default.fileExists(atPath: candidate.appendingPathComponent("demo_day.json").path) ? candidate : nil
    }

    static func file(_ relative: String) -> URL? {
        guard let folder else { return nil }
        if relative.hasPrefix("demo/") { return folder.deletingLastPathComponent().appendingPathComponent(relative) }
        return folder.appendingPathComponent(relative)
    }

    static var cache: URL? { folder?.appendingPathComponent(".cache", isDirectory: true) }
}

/// demo/config.json, read loosely: unknown keys are ignored and missing ones fall back.
nonisolated struct DemoConfig: Sendable {
    let raw: [String: JSONValue]

    init(raw: [String: JSONValue]) { self.raw = raw }

    static func load(from url: URL) throws -> DemoConfig {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard case .object(let object)? = JSONValue.parse(text) else { throw DemoError("demo/config.json isn't a JSON object") }
        return DemoConfig(raw: object)
    }

    /// A dotted path: "github.owner", "senders.deck.spoken_line".
    func value(_ path: String) -> JSONValue? {
        var node: JSONValue? = .object(raw)
        for key in path.split(separator: ".") {
            guard case .object(let object)? = node else { return nil }
            node = object[String(key)]
        }
        return node
    }

    func string(_ path: String, default fallback: String = "") -> String {
        guard let value = value(path) else { return fallback }
        switch value {
        case .string(let text): return text
        case .number(let number): return number == number.rounded() ? String(Int(number)) : String(number)
        default: return fallback
        }
    }

    func number(_ path: String, default fallback: Double) -> Double { value(path)?.double ?? fallback }

    func strings(_ path: String) -> [String] {
        guard case .array(let items)? = value(path) else { return [] }
        return items.compactMap { if case .string(let text) = $0 { text } else { nil } }
    }

    func isBeatEnabled(_ id: String) -> Bool {
        guard case .bool(let enabled)? = value("beats_enabled.\(id)") else { return true }
        return enabled
    }

    /// Values still saying FILL_ME, by path, for the setup checklist.
    var unfilled: [String] {
        var found: [String] = []
        func walk(_ value: JSONValue, _ path: String) {
            switch value {
            case .string(let text) where text.hasPrefix("FILL_ME"): found.append(path)
            case .object(let object): for (key, child) in object where !key.hasPrefix("_") { walk(child, path.isEmpty ? key : path + "." + key) }
            default: break
            }
        }
        walk(.object(raw), "")
        return found.sorted()
    }
}

nonisolated struct DemoError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

/// One timed thing in a beat: a stage step, a sound, or both.
nonisolated struct DemoCue: Equatable, Sendable {
    var atMilliseconds: Double?
    var word: String?
    var line: Int = 0
    var offsetMilliseconds: Double = 0
    var step: String?
    var sound: String?
    /// Everything else the step reads (space, pattern, node, index, db, seconds…).
    var parameters: [String: JSONValue] = [:]

    func string(_ key: String) -> String? { if case .string(let text)? = parameters[key] { text } else { nil } }
    /// Speech after this cue waits until its step has finished, plus this long (the audience sees it first).
    var settleMilliseconds: Double? { parameters["settle_ms"]?.double }
    func number(_ key: String) -> Double? { parameters[key]?.double }

    init(atMilliseconds: Double? = nil, word: String? = nil, line: Int = 0, offsetMilliseconds: Double = 0, step: String? = nil, sound: String? = nil,
         parameters: [String: JSONValue] = [:]) {
        self.atMilliseconds = atMilliseconds
        self.word = word
        self.line = line
        self.offsetMilliseconds = offsetMilliseconds
        self.step = step
        self.sound = sound
        self.parameters = parameters
    }

    init?(_ value: JSONValue) {
        guard case .object(let object) = value else { return nil }
        var parameters = object
        for key in ["at_ms", "word", "line", "offset_ms", "step", "sound"] { parameters.removeValue(forKey: key) }
        self.init(atMilliseconds: object["at_ms"]?.double, word: object["word"].flatMap { if case .string(let text) = $0 { text } else { nil } },
                  line: Int(object["line"]?.double ?? 0), offsetMilliseconds: object["offset_ms"]?.double ?? 0,
                  step: object["step"].flatMap { if case .string(let text) = $0 { text } else { nil } },
                  sound: object["sound"].flatMap { if case .string(let text) = $0 { text } else { nil } }, parameters: parameters)
        guard step != nil || sound != nil else { return nil }
    }
}

nonisolated struct DemoLine: Equatable, Sendable {
    var text: String
    /// The language Sarvam speaks this line in ("kn-IN"); empty: config voice.language. The speaker never changes.
    var language = ""
    var pauseBeforeMilliseconds: Double = 0
    /// Silence after the line (on top of the rhythm's gap between lines).
    var pauseAfterMilliseconds: Double = 0
    /// A wait for the room after the line ("hands off the keyboard").
    var hold: DemoHold?
    /// Only spoken when this condition holds (writer_done, writer_running, coder_live, coder_backup).
    var when: String?
}

nonisolated struct DemoBeat: Equatable, Sendable {
    var id: String
    var start: Double
    var maxDuration: Double
    var isLive: Bool
    var lines: [DemoLine]
    var cues: [DemoCue]
    var closing: String?
    /// After the closing line, everything holds this long before the finale moves.
    var holdAfterClosingMilliseconds: Double = 0
}

nonisolated struct DemoScript: Sendable {
    var beats: [DemoBeat]
    var mergeMoment: [DemoCue]
    var finale: [DemoCue]
    var fallbackLine: String
    var targetTotalSeconds: Double
    /// A breath between beats, so the show doesn't feel rushed.
    var gapBetweenBeatsMilliseconds: Double = 1_600
    /// Sarvam's speaking speed for every line (1 is its normal pace).
    var pace: Double = 0.9
    var rhythm = DemoRhythm()

    static func load(from url: URL) throws -> DemoScript {
        let text = try String(contentsOf: url, encoding: .utf8)
        guard let parsed = parse(text) else { throw DemoError("demo/demo_day.json couldn't be read") }
        return parsed
    }

    static func parse(_ json: String) -> DemoScript? {
        guard case .object(let root)? = JSONValue.parse(json), case .array(let beatValues)? = root["beats"] else { return nil }
        func cues(_ value: JSONValue?) -> [DemoCue] {
            guard case .array(let items)? = value else { return [] }
            return items.compactMap(DemoCue.init)
        }
        func string(_ value: JSONValue?) -> String? { if case .string(let text)? = value { text } else { nil } }
        let beats: [DemoBeat] = beatValues.compactMap { value in
            guard case .object(let beat) = value, let id = string(beat["id"]) else { return nil }
            var lines: [DemoLine] = []
            if case .array(let lineValues)? = beat["lines"] {
                for lineValue in lineValues {
                    guard case .object(let line) = lineValue, let spoken = string(line["text"]) else { continue }
                    lines.append(DemoLine(text: spoken, language: string(line["language"]) ?? "",
                                          pauseBeforeMilliseconds: line["pause_before_ms"]?.double ?? 0,
                                          pauseAfterMilliseconds: line["pause_after_ms"]?.double ?? 0,
                                          hold: DemoHold(line["hold"]), when: string(line["when"])))
                }
            }
            var isLive = false
            if case .bool(let live)? = beat["live"] { isLive = live }
            return DemoBeat(id: id, start: beat["start"]?.double ?? 0, maxDuration: beat["max_duration"]?.double ?? 30, isLive: isLive,
                            lines: lines, cues: cues(beat["cues"]), closing: string(beat["closing"]),
                            holdAfterClosingMilliseconds: beat["hold_after_closing_ms"]?.double ?? 0)
        }
        return DemoScript(beats: beats, mergeMoment: cues(root["merge_moment"]), finale: cues(root["finale"]),
                          fallbackLine: string(root["fallback_line"]) ?? "Let me show you the one I made earlier.",
                          targetTotalSeconds: root["target_total_seconds"]?.double ?? 240,
                          gapBetweenBeatsMilliseconds: root["gap_between_beats_ms"]?.double ?? 1_600,
                          pace: root["pace"]?.double ?? 0.9, rhythm: DemoRhythm(root["rhythm"]))
    }
}

// MARK: - Pure helpers

nonisolated enum DemoText {
    /// Fills {{name}} from `values`; unknown names stay visible as "{{name}}" so prewarm flags them.
    static func fill(_ template: String, _ values: [String: String]) -> String {
        var result = template
        for (name, value) in values { result = result.replacingOccurrences(of: "{{\(name)}}", with: value) }
        return result
    }

    static func unfilledVariables(in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\{\{([a-z_]+)\}\}"#) else { return [] }
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            Range(match.range(at: 1), in: text).map { String(text[$0]) }
        }
    }

    /// The words of a transcript, for {{ojas_words}}.
    static func wordCount(_ transcript: String) -> Int {
        transcript.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation && $0 != "'" }).filter { !$0.isEmpty }.count
    }

    /// Whether the presenter's line asks what Luno can do. Loose on purpose: "what all can you do",
    /// "show them what you can do", "Hey Luno, what can you do?".
    static func isTrigger(_ transcript: String, phrases: [String]) -> Bool {
        let normalised = " " + transcript.lowercased().replacingOccurrences(of: "’", with: "'")
            .components(separatedBy: CharacterSet.letters.union(.whitespaces).inverted).joined(separator: " ")
            .split(separator: " ").joined(separator: " ") + " "
        if phrases.contains(where: { normalised.contains(" " + $0.lowercased() + " ") }) { return true }
        // "what … can you do", "tell me what you can do", "show … what you can", with a word or two between.
        // Speech recognition often drops the last word when the key comes up early, so a line that
        // ends on "what can you" or "what you can" counts too.
        let loose = [#"\bwhat\b(\s+\w+){0,2}\s+can\s+you\s+do\b"#, #"\bwhat\s+you\s+can\s+do\b"#,
                     #"\b(tell|show)\b(\s+\w+){0,2}\s+what\s+you\s+can\b"#, #"\bwhat\b(\s+\w+){0,2}\s+(can\s+you|you\s+can)\s*$"#,
                     #"\bwhat\s+are\s+you\s+capable\s+of\b"#]
        return loose.contains { normalised.range(of: $0, options: .regularExpression) != nil }
    }

    /// When `word` is said in `text` whose audio lasts `duration` seconds: by its character position,
    /// weighted so punctuation pauses count a little. Nil when the word isn't there.
    static func wordTime(_ word: String, in text: String, duration: Double) -> Double? {
        guard duration > 0 else { return nil }
        let lowered = text.lowercased()
        let target = word.lowercased()
        var searchStart = lowered.startIndex
        var found: Range<String.Index>?
        while let range = lowered.range(of: target, range: searchStart..<lowered.endIndex) {
            let before = range.lowerBound == lowered.startIndex ? " " : lowered[lowered.index(before: range.lowerBound)]
            let after = range.upperBound == lowered.endIndex ? " " : lowered[range.upperBound]
            if !before.isLetter && !after.isLetter { found = range; break }
            searchStart = range.upperBound
        }
        guard let found else { return nil }
        func weight(_ slice: Substring) -> Double {
            slice.reduce(0) { total, character in
                total + (".!?".contains(character) ? 6 : ",:;".contains(character) ? 3 : 1)
            }
        }
        let total = weight(lowered[...])
        guard total > 0 else { return nil }
        return duration * weight(lowered[..<found.lowerBound]) / total
    }

    /// The fix for a nil read: what goes on the clipboard once the panic line is read.
    static func nilCheckFix(variable: String = "user") -> String {
        """
        \(variable), ok := users[currentUserID(r)]
        if !ok || \(variable) == nil {
        \thttp.Error(w, "user not found", http.StatusNotFound)
        \treturn
        }
        """
    }
}
