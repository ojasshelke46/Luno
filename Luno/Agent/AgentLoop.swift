//
//  AgentLoop.swift
//  Luno
//
//  Prompt 12J phase 1: noticing that a task is stuck, and climbing out of it
//  without asking the user. A task is stuck when the screen or page doesn't
//  change across 3 steps, the same action repeats, nothing new happens for
//  20 seconds, a step fails twice, or the model says it doesn't know (or asks
//  a question it isn't allowed to). Each time, the next rung of the recovery
//  ladder runs; the last rung finishes with the best partial result.
//  Pure, so every rule is unit tested.
//

import Foundation

nonisolated struct StuckDetector: Sendable {
    enum Reason: String, Codable, Equatable, Sendable {
        case unchangedScreen = "the screen didn't change across 3 steps"
        case repeatedAction = "the same action repeated"
        case noProgress = "no progress for 20 seconds"
        case modelUnsure = "the model said it doesn't know"
        case disallowedAsk = "the model asked something it may not ask"
        case failedTwice = "a step failed twice"
        /// Prompt 12K: the hard watchdog. Nothing may wait silently for more than 30 seconds.
        case stepTimedOut = "a step took over 30 seconds"
    }

    var unchangedLimit = 3
    var noProgressSeconds: TimeInterval = 20
    private(set) var fingerprints: [Int] = []
    private var seen: Set<Int> = []
    private(set) var lastAction: String?
    private var lastActionFingerprint: Int?
    private(set) var lastProgressAt: Date

    init(now: Date = Date()) { lastProgressAt = now }

    /// A screen the loop just read. New states count as progress; a loop between old ones doesn't.
    mutating func observe(screen fingerprint: Int, now: Date = Date()) -> Reason? {
        fingerprints.append(fingerprint)
        if seen.insert(fingerprint).inserted { lastProgressAt = now }
        if fingerprints.count >= unchangedLimit, Set(fingerprints.suffix(unchangedLimit)).count == 1 { return .unchangedScreen }
        if now.timeIntervalSince(lastProgressAt) >= noProgressSeconds { return .noProgress }
        return nil
    }

    /// The action about to run. The same action twice in a row on the same screen is a loop
    /// (scrolling or waiting again is fine while the page keeps changing).
    mutating func observe(action signature: String) -> Reason? {
        defer {
            lastAction = signature
            lastActionFingerprint = fingerprints.last
        }
        guard signature == lastAction else { return nil }
        let movesOn = signature.hasPrefix("scroll") || signature.hasPrefix("wait") || signature.hasPrefix("pause") || signature.hasPrefix("read_screen")
        if movesOn, fingerprints.last != lastActionFingerprint { return nil }
        return .repeatedAction
    }

    /// Something new happened that the screen summary may not show (text typed, a setting changed,
    /// a record found): the unchanged-screen count starts again.
    mutating func noteProgress(now: Date = Date()) {
        lastProgressAt = now
        fingerprints = []
    }

    /// After a recovery rung: give the new approach a clean slate.
    mutating func reset(now: Date = Date()) {
        fingerprints = []
        lastAction = nil
        lastActionFingerprint = nil
        lastProgressAt = now
    }

    /// A screen's identity: the page or window, what's in it and what's typed, not where it's scrolled.
    static func fingerprint(of screen: ScreenSummary?) -> Int {
        guard let screen else { return 0 }
        var hasher = Hasher()
        hasher.combine(screen.url ?? "")
        hasher.combine(screen.windowTitle ?? "")
        for element in screen.elements.prefix(200) {
            hasher.combine(element.role)
            hasher.combine(element.label)
            hasher.combine(element.value ?? "")
        }
        for line in screen.recognizedText.prefix(80) { hasher.combine(line) }
        hasher.combine(screen.focusedText ?? "")
        return hasher.finalize()
    }
}

/// Where to go when stuck, in order. Never "ask the user what to do".
nonisolated enum RecoveryRung: Int, Codable, CaseIterable, Sendable {
    case readAsText = 1
    case scrollOrExpand
    case searchInstead
    case goBack
    case otherSource
    case webSearch
    case finishPartial

    var title: String {
        switch self {
        case .readAsText: "read the page as text"
        case .scrollOrExpand: "scroll and expand sections"
        case .searchInstead: "use the site's search or a URL query instead of filters"
        case .goBack: "go back and take another path"
        case .otherSource: "try a different source"
        case .webSearch: "web search without the browser"
        case .finishPartial: "finish with the best partial result"
        }
    }

    /// What the planner is told when this rung runs.
    func note(goal: String) -> String {
        switch self {
        case .readAsText:
            "You were stuck. The page or window is now given to you as full text below the elements: read it instead of relying on the screenshot. Prices, results and buttons may be in that text."
        case .scrollOrExpand:
            "Still stuck. Luno scrolled down. Look for collapsed sections, \u{201C}more\u{201D}, \u{201C}show all\u{201D}, \u{201C}see details\u{201D} or lazy-loaded results and expand them."
        case .searchInstead:
            "Still stuck. Stop using filters and menus. Use the site's own search box with the exact thing you need, or open a URL with the query in it (most sites accept /search?q=…, ?k=…, ?query=… or ?s=…)."
        case .goBack:
            "Still stuck. Luno went back a page. Take a different path from there than the one that failed."
        case .otherSource:
            "This source isn't working. Leave it: Luno opened a web search for the goal. Open a different site or result that has what's needed and continue there."
        case .webSearch:
            "Luno searched the web without the browser; what it found is below. Use it to finish (cite the URLs), or finish with what you have."
        case .finishPartial:
            "Finish now with the best result so far."
        }
    }
}

nonisolated struct RecoveryLadder: Sendable {
    private(set) var climbed: [RecoveryRung] = []

    /// The next rung; after the last real rung it's always finishPartial.
    mutating func next(skipping skipped: Set<RecoveryRung> = []) -> RecoveryRung {
        let rung = RecoveryRung.allCases.first { !climbed.contains($0) && !skipped.contains($0) } ?? .finishPartial
        climbed.append(rung)
        return rung
    }

    var isExhausted: Bool { climbed.contains(.finishPartial) }
}

/// What a task found and couldn't do when it finished early, in one honest line.
nonisolated enum PartialResult {
    static func line(goal: String, found: [String], failure: String?, stuck: StuckDetector.Reason?) -> String {
        var parts: [String] = []
        if found.isEmpty { parts.append("I couldn't finish: \(goal).") } else { parts.append("Here's what I got: \(found.joined(separator: "; ")).") }
        if let failure, !failure.isEmpty { parts.append("What failed: \(failure).") }
        else if let stuck { parts.append("I stopped because \(stuck.rawValue), and the other approaches didn't work either.") }
        return parts.joined(separator: " ")
    }
}
