//
//  WebSearch.swift
//  Luno
//
//  "Search Wispr Flow on Google": the query, a background research tab that
//  opens the results (the user's tab is never touched), and a summary card
//  written only from what the page says.
//

import AppKit
import Foundation

nonisolated enum WebSearchRequest {
    /// Words around the query: "search on Chrome about X", "google X", "look up X on the web".
    static let lead: Set<String> = ["search", "searching", "google", "look", "up", "lookup", "find", "for", "about", "on", "the", "in", "web", "internet",
                                    "online", "chrome", "browser", "of", "what", "is", "a", "an", "information", "info", "results", "dhundo", "karo", "pe", "par",
                                    "me", "mein", "please", "and", "tell", "me", "show", "it", "do", "can", "you"]
    /// Signs of a bigger browser task (sign up, buy, fill a form): not a plain search.
    static let actions: Set<String> = ["fill", "submit", "buy", "order", "book", "sign", "login", "log", "apply", "register", "click", "download", "post", "reply", "send",
                                       "add", "cart", "checkout", "pay", "compare", "and"]

    /// The query when the request is a plain web search; nil otherwise.
    static func query(in request: String) -> String? {
        let words = IntentRouter.content(request)
        guard let index = words.firstIndex(where: { ["search", "google", "look", "lookup", "dhundo", "find"].contains($0) }) else { return nil }
        let after = words[(index + 1)...]
        if after.contains(where: { actions.contains($0) && $0 != "and" }) { return nil }
        var query = Array(after)
        while let first = query.first, lead.contains(first) { query.removeFirst() }
        while let last = query.last, lead.contains(last) { query.removeLast() }
        // "… on Google" at the end.
        if let on = query.lastIndex(of: "on"), query[(on + 1)...].allSatisfy({ ["google", "chrome", "the", "web", "internet"].contains($0) }) { query = Array(query[..<on]) }
        let text = query.joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return text.count >= 2 ? text : nil
    }

    /// Where searches go (tests point it at a local results page).
    nonisolated(unsafe) static var searchBase = "https://www.google.com/search"

    static func url(for query: String) -> String {
        var components = URLComponents(string: searchBase) ?? URLComponents(string: "https://www.google.com/search") ?? URLComponents()
        components.queryItems = [URLQueryItem(name: "q", value: query), URLQueryItem(name: "hl", value: "en")]
        return components.url?.absoluteString ?? searchBase
    }

    static let summaryInstructions = """
    You summarise web search results for Luno, a voice assistant. Reply in Markdown: first one or two plain sentences that answer the search (they're spoken aloud), then a blank line and up to five bullets "**Title**: one line (site)". Use only the results text you're given; if it doesn't answer, say what the results show instead. Never invent facts, prices or links.
    """

    static func failedReport(_ goal: String, _ reason: String) -> ComputerTaskRunner.Report {
        ComputerTaskRunner.Report(goal: goal, outcome: .failed, spoken: reason, steps: [], thumbnails: [:], lane: .fast, providers: [], elapsed: .zero)
    }

    /// The opening sentences, without Markdown, for speaking.
    static func spokenPart(of markdown: String) -> String {
        let first = markdown.components(separatedBy: "\n\n").first ?? markdown
        return first.replacingOccurrences(of: #"[*_`#>]"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension CompanionManager {
    func runWebSearch(_ query: String, surface: any ComputerSurface, item: TaskScheduler.TaskItem) async -> ComputerTaskRunner.Report {
        let started = ContinuousClock.now
        var steps: [ComputerStepRecord] = []
        computerTasks.progress(item.id, step: 1, activity: "searching for \(query)", action: .openURL(WebSearchRequest.url(for: query)))
        let opened = await surface.perform(.openURL(WebSearchRequest.url(for: query)), screenshot: false)
        steps.append(ComputerStepRecord(number: 1, action: "open_url", summary: opened.result.summary, succeeded: opened.result.succeeded, detail: nil))
        guard opened.result.succeeded else { return WebSearchRequest.failedReport(item.goal, "I couldn't open the search: \(opened.result.detail ?? opened.result.summary)") }

        computerTasks.progress(item.id, step: 2, activity: "reading the results", action: .scroll(dx: 0, dy: 400, at: nil))
        guard let screen = try? await surface.readScreen(includeText: true) else { return WebSearchRequest.failedReport(item.goal, "I couldn't read the results page.") }
        let text = InjectionGuard.sanitize(screen).0.recognizedText.joined(separator: "\n")
        steps.append(ComputerStepRecord(number: 2, action: "read_screen", summary: "read the results", succeeded: !text.isEmpty, detail: nil))

        computerTasks.progress(item.id, step: 3, activity: "summarising")
        var request = LunoBrainRequest(userTranscript: "Search: \(query)\n\nResults page text:\n\(text.prefix(9000))", screenCaptures: [], conversationHistory: [])
        request.plannerInstructions = WebSearchRequest.summaryInstructions
        request.effort = "low"
        guard let (markdown, provider) = try? await brainRouter.complete(request) else {
            return WebSearchRequest.failedReport(item.goal, "I searched, but couldn't summarise the results just now.")
        }
        steps.append(ComputerStepRecord(number: 3, action: "summarise", summary: "summarised the results", succeeded: true, detail: nil))
        let card = "## \(query)\n\n" + markdown.trimmingCharacters(in: .whitespacesAndNewlines)
        if let handler = webSearchSummaryHandlers.removeValue(forKey: item.id) { handler(card) } else { responseCards.show(question: item.goal, markdown: card) }
        chatStore?.recordTurn(question: item.goal, source: computerTaskOrigins[item.id]?.source ?? .voice, answer: WebSearchRequest.spokenPart(of: markdown),
                              card: card, chips: ["searched in a background tab"], screenshots: [], into: computerTaskOrigins[item.id]?.chatID)
        updateReferents(for: computerTaskOrigins[item.id]?.chatID) { $0.lastURL = URL(string: WebSearchRequest.url(for: query)) }
        return ComputerTaskRunner.Report(goal: item.goal, outcome: .done, spoken: WebSearchRequest.spokenPart(of: markdown), steps: steps, thumbnails: [:],
                                         lane: .fast, providers: [provider], elapsed: ContinuousClock.now - started)
    }
}
