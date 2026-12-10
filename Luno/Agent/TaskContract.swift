//
//  TaskContract.swift
//  Luno
//
//  Prompt 12J phase 1: every task, of any kind, starts with a short contract:
//  what the user wants, what they get back, how Luno knows it's done, and the
//  defaults Luno assumed instead of asking. Code writes a baseline contract so
//  one always exists; the planner may refine it on its first step. Budgets
//  (steps and seconds) scale with the kind of task. Pure, so it's unit tested.
//

import Foundation

/// The general shape of a task. Never a product, site or app: those are slots.
nonisolated enum TaskKind: String, Codable, Sendable, CaseIterable {
    /// One fact from one place.
    case lookup
    /// The same thing across several sources ("cheapest", "compare", "best … under ₹…").
    case compare
    /// Research written up (a topic, a plan).
    case research
    /// Several steps on the web: search, open, extract, fill.
    case browse
    /// Writing into a Mac app (Notes, TextEdit, a doc).
    case writeInApp
    /// Putting text into the focused field or a named app ("paste it", "put it in the chat").
    case insertText
    /// Messaging someone.
    case message
    /// Brightness, volume, Wi-Fi…
    case systemControl
    /// Anything else in a Mac app.
    case appTask

    var title: String {
        switch self {
        case .lookup: "Look up"
        case .compare: "Compare"
        case .research: "Research"
        case .browse: "Web task"
        case .writeInApp: "Write in an app"
        case .insertText: "Insert text"
        case .message: "Message"
        case .systemControl: "System control"
        case .appTask: "App task"
        }
    }
}

/// What the user gets back.
nonisolated enum Deliverable: String, Codable, Sendable {
    case answer, table, file, textInApp, screenChange
}

/// The user's region and currency, from the Mac's locale (India and ₹ for this user).
nonisolated struct RegionDefaults: Equatable, Sendable, Codable {
    var regionCode: String
    var regionName: String
    var currencyCode: String
    var currencySymbol: String

    static func from(_ locale: Locale) -> RegionDefaults {
        let code = locale.region?.identifier ?? "IN"
        let name = Locale(identifier: "en_US").localizedString(forRegionCode: code) ?? code
        let currency = locale.currency?.identifier ?? "INR"
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.currencyCode = currency
        formatter.locale = locale
        return RegionDefaults(regionCode: code, regionName: name, currencyCode: currency, currencySymbol: formatter.currencySymbol ?? currency)
    }

    static var current: RegionDefaults { from(.current) }
    static let india = RegionDefaults(regionCode: "IN", regionName: "India", currencyCode: "INR", currencySymbol: "₹")
}

nonisolated struct TaskContract: Codable, Equatable, Sendable {
    var goal: String
    var kind: TaskKind
    var deliverable: Deliverable
    /// Checkable conditions, each one short.
    var doneCriteria: [String]
    /// What Luno assumed instead of asking.
    var defaults: [String]
    /// True once the planner wrote or confirmed the criteria (then "done" is checked against them).
    var plannerWritten = false

    // MARK: Kind

    /// The task's general kind from its words (English, Hinglish, Devanagari).
    static func classify(_ goal: String) -> TaskKind {
        let words = IntentRouter.content(goal)
        let all = Set(words)
        if SystemCommandParser.parse(goal) != nil { return .systemControl }
        if InsertRequest.parse(goal) != nil { return .insertText }
        if ResearchRequest.parse(goal)?.kind == .compare { return .compare }
        if !all.isDisjoint(with: ["research", "investigate", "analyse", "analyze", "report", "plan", "itinerary"]) { return .research }
        // The router decides what a message is (any app, quoted words); the contract follows it.
        if WhatsAppRequest.parse(goal) != nil || IntentRouter.classify(goal) == .message { return .message }
        let writes: Set<String> = ["write", "note", "notes", "jot", "type", "likho", "लिखो", "draft", "document", "doc"]
        if !all.isDisjoint(with: writes), IntentRouter.classify(goal) != .browserTask { return .writeInApp }
        let lookups: Set<String> = ["what", "what's", "whats", "who", "when", "how", "find", "check", "look", "lookup", "kya", "kitna", "kab"]
        if IntentRouter.classify(goal) == .browserTask {
            return (words.first.map(lookups.contains) ?? false) && words.count <= 12 ? .lookup : .browse
        }
        return .appTask
    }

    // MARK: Baseline

    /// The contract code writes before the first step; the planner may refine it.
    static func make(goal: String, kind incoming: TaskKind? = nil, region: RegionDefaults = .current) -> TaskContract {
        let kind = incoming ?? classify(goal)
        let money = "prices in \(region.currencySymbol) (\(region.currencyCode))"
        switch kind {
        case .lookup:
            return TaskContract(goal: goal, kind: kind, deliverable: .answer,
                                doneCriteria: ["The answer is read from a page, not guessed", "The source is named"],
                                defaults: ["Region \(region.regionName)", money])
        case .compare:
            let minimum = ResearchRequest.parse(goal)?.minimumSources ?? 5
            return TaskContract(goal: goal, kind: kind, deliverable: .table,
                                doneCriteria: ["At least \(minimum) sources checked", "Like is compared with like (variants flagged)",
                                               "The cheapest available option is named with its link"],
                                defaults: ["Region \(region.regionName)", money, "New, not used or refurbished", "Sellers that deliver in \(region.regionName)"])
        case .research:
            return TaskContract(goal: goal, kind: kind, deliverable: .file,
                                doneCriteria: ["Every fact has a source", "The deliverable is saved"],
                                defaults: ["Region \(region.regionName)", money])
        case .browse:
            return TaskContract(goal: goal, kind: kind, deliverable: .screenChange,
                                doneCriteria: ["The page shows the goal is complete"], defaults: ["Region \(region.regionName)"])
        case .writeInApp:
            return TaskContract(goal: goal, kind: kind, deliverable: .textInApp,
                                doneCriteria: ["The text is in the app", "Nothing was sent or shared"], defaults: ["A new note or document"])
        case .insertText:
            return TaskContract(goal: goal, kind: kind, deliverable: .textInApp,
                                doneCriteria: ["The text is in the target field", "Nothing was submitted"], defaults: ["The latest draft, if \u{201C}it\u{201D} is used"])
        case .message:
            return TaskContract(goal: goal, kind: kind, deliverable: .screenChange,
                                doneCriteria: ["The right person's chat is open", "The exact words are in the box", "Sent only after a yes"],
                                defaults: [])
        case .systemControl:
            return TaskContract(goal: goal, kind: kind, deliverable: .screenChange, doneCriteria: ["The setting has the new value"], defaults: [])
        case .appTask:
            return TaskContract(goal: goal, kind: kind, deliverable: .screenChange,
                                doneCriteria: ["The screen shows the goal is complete"], defaults: [])
        }
    }

    // MARK: Planner refinement

    /// The planner's first reply may carry {"contract": {"goal", "deliverable", "done_criteria": [], "defaults": []}}.
    mutating func merge(plannerContract object: [String: Any]) {
        if let goal = (object["goal"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !goal.isEmpty {
            self.goal = String(goal.prefix(240))
        }
        if let raw = object["deliverable"] as? String, let deliverable = Deliverable(rawValue: raw) { self.deliverable = deliverable }
        let criteria = (object["done_criteria"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if (1...6).contains(criteria.count) {
            // Code's own criteria for compares stay (the 5-source floor isn't the planner's to drop).
            doneCriteria = kind == .compare ? Self.merged(doneCriteria, criteria) : criteria.map { String($0.prefix(140)) }
            plannerWritten = true
        }
        let assumed = (object["defaults"] as? [String] ?? []).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        defaults = Self.merged(defaults, assumed.map { String($0.prefix(100)) })
    }

    /// The planner's restatement (step 1). Its deliverable uses snake case ("text_in_app").
    mutating func merge(_ update: PlannerContractUpdate) {
        var object: [String: Any] = ["done_criteria": update.doneCriteria, "defaults": update.defaults]
        if let goal = update.goal { object["goal"] = goal }
        if let deliverable = update.deliverable {
            object["deliverable"] = deliverable.split(separator: "_").enumerated()
                .map { $0.offset == 0 ? String($0.element) : $0.element.capitalized }.joined()
        }
        merge(plannerContract: object)
    }

    private static func merged(_ first: [String], _ second: [String]) -> [String] {
        var seen = Set(first.map { $0.lowercased() })
        return first + second.filter { seen.insert($0.lowercased()).inserted }
    }

    // MARK: Showing it

    /// 2 to 4 short lines for the notch.
    var notchLines: [String] {
        var lines = ["Goal: " + Self.short(goal, 60)]
        if let first = doneCriteria.first { lines.append("Done when: " + Self.short(first, 60)) }
        if doneCriteria.count > 1 { lines.append("Also: " + Self.short(doneCriteria[1], 60)) }
        if !defaults.isEmpty { lines.append("Assuming: " + Self.short(defaults.prefix(3).joined(separator: ", "), 60)) }
        return Array(lines.prefix(4))
    }

    /// For the planner's step input.
    var promptBlock: String {
        var lines = ["Task contract (\(kind.rawValue), deliverable: \(deliverable.rawValue)):"]
        lines += doneCriteria.enumerated().map { "  done when \($0.offset + 1): \($0.element)" }
        if !defaults.isEmpty { lines.append("  defaults (assume these, don't ask): " + defaults.joined(separator: "; ")) }
        return lines.joined(separator: "\n")
    }

    static func short(_ text: String, _ limit: Int) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
    }
}

/// Steps and time a task may use, by kind. When either runs out Luno returns
/// the best result so far; it never hangs and never just stops.
nonisolated struct TaskBudget: Equatable, Sendable {
    var steps: Int
    var seconds: Int

    static func forKind(_ kind: TaskKind) -> TaskBudget {
        switch kind {
        case .systemControl: TaskBudget(steps: 6, seconds: 60)
        case .insertText: TaskBudget(steps: 10, seconds: 60)
        case .lookup: TaskBudget(steps: 15, seconds: 150)
        case .message: TaskBudget(steps: 20, seconds: 180)
        case .browse, .appTask: TaskBudget(steps: 25, seconds: 240)
        case .writeInApp: TaskBudget(steps: 30, seconds: 300)
        case .compare: TaskBudget(steps: 40, seconds: 360)
        case .research: TaskBudget(steps: 40, seconds: 480)
        }
    }

    /// Never above the user's own limits (Settings → Computer Control).
    func capped(steps maximumSteps: Int, seconds maximumSeconds: Int) -> TaskBudget {
        TaskBudget(steps: max(1, min(steps, maximumSteps)), seconds: max(1, min(seconds, maximumSeconds)))
    }
}
