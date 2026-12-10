//
//  LiveTranscript.swift
//  Luno
//
//  Prompt 12I bug 1: the words in the cursor bubble didn't match what the
//  user said until they let go. Sarvam's "fast" partials are guesses that
//  change from one event to the next, and Luno showed each guess as is.
//  Now (LocalAgreement-2) a word is committed only when two partials in a
//  row agree on it, committed words never change, and the unstable tail is
//  shown faint. Each press has an utterance id, so late events from an
//  earlier press can't reach the new bubble. See docs/bugs/live-transcript.md.
//

import Foundation

/// What the bubble shows for one press.
nonisolated struct LiveTranscript: Equatable, Sendable {
    /// One per press of the hotkey; events for any other id are dropped.
    var utteranceID: Int = 0
    /// Agreed on by two partials in a row: shown in full colour and never changed.
    var committed = ""
    /// The newest guess after the committed words: shown faint, in italics.
    var tail = ""
    /// The final transcript replaced the partials (key released).
    var isFinal = false

    var text: String { [committed, tail].filter { !$0.isEmpty }.joined(separator: " ") }
    var isEmpty: Bool { committed.isEmpty && tail.isEmpty }
}

/// LocalAgreement-2 over a stream of partial hypotheses.
nonisolated struct TranscriptStabilizer: Sendable {
    private(set) var committedWords: [String] = []
    private var previousWords: [String] = []
    /// Times a committed word would have changed (a later partial disagreed with it). The display never shows that.
    private(set) var disagreementsWithCommitted = 0

    /// Words compared without case or surrounding punctuation ("Hello," = "hello").
    static func key(_ word: String) -> String {
        word.lowercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.symbols))
    }

    static func words(_ text: String) -> [String] {
        text.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// Feeds the latest whole-utterance partial; returns what to show.
    mutating func ingest(_ hypothesis: String) -> (committed: String, tail: String) {
        let words = Self.words(hypothesis)
        // The new guess must still agree with what's committed; if not, the committed words stay as they are.
        let keepsCommitted = words.count >= committedWords.count
            && zip(committedWords, words).allSatisfy { Self.key($0) == Self.key($1) }
        if !keepsCommitted { disagreementsWithCommitted += 1 }
        if keepsCommitted {
            // Commit the longest prefix this guess and the previous one agree on.
            var agreed = 0
            while agreed < min(words.count, previousWords.count), Self.key(words[agreed]) == Self.key(previousWords[agreed]) { agreed += 1 }
            // Only new words are added: a settled word keeps exactly how it was shown, even when a later
            // guess adds a comma or changes its case ("Explain" stays, not "Explain,"). Live Sarvam, 10 Dec.
            if agreed > committedWords.count { committedWords += words[committedWords.count..<agreed] }
        }
        previousWords = words
        let tailWords = keepsCommitted ? Array(words.dropFirst(committedWords.count)) : Self.tail(after: committedWords, in: words)
        return (committedWords.joined(separator: " "), tailWords.joined(separator: " "))
    }

    /// When a guess rewrote committed words: show only what it adds after the same number of words.
    static func tail(after committed: [String], in words: [String]) -> [String] {
        Array(words.dropFirst(committed.count))
    }

    mutating func reset() { self = TranscriptStabilizer() }

    // MARK: Measures (docs/ojt-report-data.md)

    /// Shown words that later changed on screen, if every partial were shown as is (the old bubble).
    static func rawDisplayChanges(_ hypotheses: [String]) -> Int {
        var changes = 0
        var shown: [String] = []
        for hypothesis in hypotheses {
            let words = Self.words(hypothesis)
            for index in shown.indices where index >= words.count || key(shown[index]) != key(words[index]) { changes += 1 }
            shown = words
        }
        return changes
    }

    /// Committed words that changed on screen (by construction 0) across a stream of partials.
    static func committedChanges(_ hypotheses: [String]) -> Int {
        var stabilizer = TranscriptStabilizer()
        var shown: [String] = []
        var changes = 0
        for hypothesis in hypotheses {
            let committed = words(stabilizer.ingest(hypothesis).committed)
            for index in shown.indices where index >= committed.count || shown[index] != committed[index] { changes += 1 }
            shown = committed
        }
        return changes
    }
}

/// Settings → Language, or (Auto) the language of the first second of
/// speech, locked for the rest of the utterance: Sarvam's auto detection
/// can flip between hi-IN and en-IN mid-sentence, and the reply language
/// shouldn't follow the last flip.
nonisolated struct LanguageLock: Sendable {
    /// "auto" or a Sarvam code ("hi-IN").
    let chosen: String
    static let window: TimeInterval = 1.0
    private(set) var locked: String?
    private var votes: [String: Int] = [:]
    private var firstSeen: [String] = []
    private(set) var flipsIgnored = 0

    init(chosen: String?) {
        let value = (chosen ?? "auto").trimmingCharacters(in: .whitespaces)
        self.chosen = value.isEmpty || value == "unknown" ? "auto" : value
        if self.chosen != "auto" { locked = self.chosen }
    }

    /// A language Sarvam reported `elapsed` seconds after speech began; returns the utterance's language so far.
    mutating func observe(_ code: String, elapsed: TimeInterval) -> String? {
        if let locked {
            if code != locked { flipsIgnored += 1 }
            return locked
        }
        // Only the first second votes; the first report after it locks the language and counts as a flip if it differs.
        if elapsed >= Self.window, !votes.isEmpty {
            lockNow()
            if let locked, code != locked { flipsIgnored += 1 }
            return locked
        }
        if !firstSeen.contains(code) { firstSeen.append(code) }
        votes[code, default: 0] += 1
        if elapsed >= Self.window { lockNow() }
        return locked ?? code
    }

    /// The first second's majority (ties: the first heard).
    mutating func lockNow() {
        guard locked == nil, let best = votes.values.max() else { return }
        locked = firstSeen.first { votes[$0] == best }
    }

    /// The utterance's language: the lock, or the final's own when nothing came earlier.
    mutating func finish(finalCode: String?) -> String? {
        lockNow()
        if locked == nil { locked = finalCode }
        return locked
    }
}

/// Debug: saves exactly the audio sent to Sarvam (16 kHz mono PCM16 WAV) and
/// every partial and final with its time, for the last 10 presses. Off unless
/// "Save what Luno hears" is on in the debug panel (Option-click the menu bar icon).
nonisolated final class ListeningDebugRecorder: @unchecked Sendable {
    static let enabledKey = "LunoSaveListeningAudio"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    static let keep = 10

    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/Listening debug", isDirectory: true)
    }

    private let lock = NSLock()
    private let started = Date()
    private let utteranceID: Int
    private var pcm = Data()
    private var chunkSizes: [Int] = []
    private var events: [[String: Any]] = []
    private let directory: URL

    init(utteranceID: Int, directory: URL = ListeningDebugRecorder.folder) {
        self.utteranceID = utteranceID
        self.directory = directory
    }

    /// Audio thread: one message's PCM, as sent.
    func appendSentAudio(_ data: Data) {
        lock.lock(); defer { lock.unlock() }
        pcm.append(data)
        chunkSizes.append(data.count)
    }

    func note(_ kind: String, text: String? = nil, language: String? = nil, utteranceIndex: Int? = nil) {
        lock.lock(); defer { lock.unlock() }
        var event: [String: Any] = ["t_ms": Int(Date().timeIntervalSince(started) * 1000), "kind": kind]
        if let text { event["text"] = text }
        if let language { event["language"] = language }
        if let utteranceIndex { event["sarvam_utterance"] = utteranceIndex }
        events.append(event)
    }

    /// Writes "<time>-u<id>.wav" and ".json", then keeps only the newest 10 presses.
    @discardableResult
    func save() -> URL? {
        lock.lock()
        let audio = pcm, sizes = chunkSizes, log = events
        lock.unlock()
        guard !audio.isEmpty || !log.isEmpty else { return nil }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Sortable to the millisecond, so pruning keeps the newest presses.
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH-mm-ss.SSS"
        let base = directory.appendingPathComponent("\(formatter.string(from: started))-u\(utteranceID)")
        let wav = BuddyWAVFileBuilder.buildWAVData(fromPCM16MonoAudio: audio, sampleRate: SarvamRealtimeConnectionParameters.sampleRate)
        try? wav.write(to: base.appendingPathExtension("wav"))
        let report = AudioFormatReport.measure(pcm16: audio, sampleRate: SarvamRealtimeConnectionParameters.sampleRate, chunkSizes: sizes)
        let summary: [String: Any] = ["utterance": utteranceID, "audio": report.dictionary, "events": log]
        if let json = try? JSONSerialization.data(withJSONObject: summary, options: [.prettyPrinted, .sortedKeys]) {
            try? json.write(to: base.appendingPathExtension("json"))
        }
        Self.prune(directory)
        return base
    }

    static func prune(_ directory: URL) {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        let bases = Set(files.map { $0.deletingPathExtension().lastPathComponent }).sorted()
        for old in bases.dropLast(keep) {
            for file in files where file.deletingPathExtension().lastPathComponent == old { try? FileManager.default.removeItem(at: file) }
        }
    }
}

/// Is this what Sarvam expects (16 kHz mono PCM16 in ~40 ms messages), and is it clean?
nonisolated struct AudioFormatReport: Equatable, Sendable {
    var sampleRate: Int
    var seconds: Double
    var medianChunkMilliseconds: Double
    var peak: Double
    var rms: Double
    /// Samples at full scale: clipping.
    var clippedShare: Double

    var dictionary: [String: Any] {
        ["sample_rate": sampleRate, "channels": 1, "bits": 16, "seconds": seconds, "median_chunk_ms": medianChunkMilliseconds,
         "peak": peak, "rms": rms, "clipped_share": clippedShare]
    }

    /// Chunks of 20–60 ms, some signal, almost no clipping.
    var isHealthy: Bool { (20...60).contains(medianChunkMilliseconds) && rms > 0.001 && clippedShare < 0.001 }

    static func measure(pcm16 data: Data, sampleRate: Int, chunkSizes: [Int]) -> AudioFormatReport {
        let samples: [Int16] = data.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        var peak = 0.0, sumSquares = 0.0, clipped = 0
        for sample in samples {
            let value = Double(sample) / 32768
            peak = max(peak, abs(value))
            sumSquares += value * value
            if sample == .max || sample == .min { clipped += 1 }
        }
        let sorted = chunkSizes.sorted()
        let median = sorted.isEmpty ? 0 : Double(sorted[sorted.count / 2]) / 2 / Double(sampleRate) * 1000
        return AudioFormatReport(sampleRate: sampleRate, seconds: Double(samples.count) / Double(sampleRate), medianChunkMilliseconds: median,
                                 peak: peak, rms: samples.isEmpty ? 0 : (sumSquares / Double(samples.count)).squareRoot(),
                                 clippedShare: samples.isEmpty ? 0 : Double(clipped) / Double(samples.count))
    }
}

/// Word error rate (edit distance over words, case and punctuation ignored).
nonisolated enum WordErrorRate {
    /// Formatting isn't an error: "step-by-step" = "step by step", "50%" = "fifty percent".
    static func normalized(_ text: String) -> [String] {
        let spelled = NumberFormatter()
        spelled.numberStyle = .spellOut
        spelled.locale = Locale(identifier: "en_US")
        let spaced = text.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "%", with: " percent")
        return TranscriptStabilizer.words(spaced).flatMap { word -> [String] in
            let key = TranscriptStabilizer.key(word)
            if let number = Int(key), let words = spelled.string(from: NSNumber(value: number)) {
                return words.replacingOccurrences(of: "-", with: " ").split(separator: " ").map(String.init)
            }
            return key.isEmpty ? [] : [key]
        }
    }

    static func compute(reference: String, hypothesis: String) -> (errors: Int, words: Int) {
        let ref = normalized(reference)
        let hyp = normalized(hypothesis)
        guard !ref.isEmpty else { return (hyp.count, 0) }
        var previous = Array(0...hyp.count)
        for (row, refWord) in ref.enumerated() {
            var current = [row + 1] + Array(repeating: 0, count: hyp.count)
            for (column, hypWord) in hyp.enumerated() {
                current[column + 1] = min(previous[column + 1] + 1, current[column] + 1, previous[column] + (refWord == hypWord ? 0 : 1))
            }
            previous = current
        }
        return (previous[hyp.count], ref.count)
    }
}
