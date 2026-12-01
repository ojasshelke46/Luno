//
//  TabTargetPolicy.swift
//  Luno
//
//  Which browser tab a request means, decided in one place (Prompt 12H FIX 2):
//
//    • "this page", "my tab", "the tab I have open", "what's open in my
//      browser", "current window" → the active tab of the front Chrome
//      window. Read through the extension; nothing new is opened, and it stays
//      read only unless the user asks Luno to click, type or scroll there.
//    • A new search or task that names no page → a background agent tab.
//    • Session rules from the user's corrections ("use my current window",
//      "don't open new tabs", "stop playing videos") hold for the rest of the
//      chat until the user lifts them.
//
//  Media: agent tabs are muted and never autoplay unless the request asks to
//  play something.
//

import Foundation

/// A standing instruction from the user for this chat.
nonisolated enum SessionRule: String, Codable, CaseIterable, Sendable, Identifiable {
    /// Work in the user's active tab instead of opening agent tabs.
    case useCurrentTab
    /// Never open new tabs.
    case noNewTabs
    /// Don't play videos or sound.
    case noMedia

    var id: String { rawValue }

    /// The chip in the notch chat.
    var chip: String {
        switch self {
        case .useCurrentTab: "Your tab only"
        case .noNewTabs: "No new tabs"
        case .noMedia: "No videos"
        }
    }

    /// What the planner is told, in the task's context.
    var plannerNote: String {
        switch self {
        case .useCurrentTab: "Work only in the user's current Chrome tab. Never open another tab."
        case .noNewTabs: "Never open new tabs or windows."
        case .noMedia: "Never play videos or audio; pause anything that starts."
        }
    }

    /// Luno's one-line apology when the user had to say it.
    var apology: String {
        switch self {
        case .useCurrentTab: "Sorry about that. I'll use your current tab from now on."
        case .noNewTabs: "Sorry. No more new tabs."
        case .noMedia: "Sorry. I'll keep videos off."
        }
    }
}

/// What the user said about tabs: rules to add, rules to lift.
nonisolated struct SessionRuleChange: Equatable, Sendable {
    var added: Set<SessionRule> = []
    var lifted: Set<SessionRule> = []
    var isEmpty: Bool { added.isEmpty && lifted.isEmpty }
}

nonisolated enum TabTarget: Equatable, Sendable {
    /// Read the user's active tab and answer from it; nothing opens.
    case readActiveTab
    /// Act in the user's active tab (click, type, scroll there), because the user asked.
    case actInActiveTab
    /// A background tab of Luno's own, in its tab group.
    case agentTab
}

nonisolated enum TabTargetPolicy {
    /// Phrases that point at the tab the user already has open.
    static let activeTabPhrases = [
        "this page", "this tab", "this site", "this website", "this article", "my tab", "my page", "current tab", "current page",
        "current window", "current browser", "main window", "main tab", "front tab", "active tab", "open tab", "opened tab",
        "tab i have open", "tab i've open", "tab i have opened", "page i have open", "page i'm on", "page im on", "tab i'm on",
        "what's open", "whats open", "what is open", "opened on my browser", "open on my browser", "opened in my browser",
        "open in my browser", "on my browser's tab", "my browser's tab", "browser tab i have", "i have opened my browser",
        "i've opened my browser", "already open", "already opened", "is page", "isi page", "is tab", "jo khula hai", "jo tab khula",
        "jo page khula", "मेरा टैब", "इस पेज",
    ]

    /// Verbs that ask Luno to do something on the page rather than read it.
    static let actingWords: Set<String> = ["click", "press", "tap", "type", "fill", "enter", "submit", "scroll", "select", "choose",
                                           "check", "tick", "play", "pause", "follow", "dabao", "likho", "bharo"]

    static func normalized(_ text: String) -> String {
        " " + text.lowercased().replacingOccurrences(of: "’", with: "'").components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "' ")).inverted)
            .joined(separator: " ").split(separator: " ").joined(separator: " ") + " "
    }

    static func referencesActiveTab(_ text: String) -> Bool {
        let lowered = normalized(text)
        return activeTabPhrases.contains { lowered.contains(" " + $0 + " ") || lowered.contains(" " + $0 + "s ") }
    }

    /// The request names the browser or a tab, so it means Chrome whatever app is in front.
    static func namesBrowser(_ text: String) -> Bool {
        let lowered = normalized(text)
        return [" browser", " tab ", " tabs ", " tab's ", " chrome ", " website ", " site "].contains { lowered.contains($0) }
    }

    static let chromiumBundleIDs: Set<String> = ["com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.brave.Browser",
                                                 "com.microsoft.edgemac", "company.thebrowser.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera"]

    /// "This page" means the Chrome tab when Chrome is in front, or when the words say browser or tab.
    static func meansChromeTab(_ text: String, frontmostBundleID: String?) -> Bool {
        referencesActiveTab(text) && (namesBrowser(text) || frontmostBundleID.map(chromiumBundleIDs.contains) == true)
    }

    /// The words ask Luno to act on the page (not just read it).
    static func asksToAct(_ text: String) -> Bool {
        let words = normalized(text).split(separator: " ").map(String.init)
        // "check what this page says" reads; "check the box" acts.
        if words.first == "check" && words.dropFirst().first.map({ ["what", "this", "my", "the"].contains($0) && !text.lowercased().contains("box") }) == true { return false }
        return words.contains(where: actingWords.contains)
    }

    /// The tab a browser request should use. `isBrowserWork`: the router
    /// already decided this is web work (a search, a site, a task in Chrome).
    static func target(for request: String, rules: Set<SessionRule>, isBrowserWork: Bool) -> TabTarget? {
        let pointsAtUsersTab = referencesActiveTab(request)
        if pointsAtUsersTab { return asksToAct(request) ? .actInActiveTab : .readActiveTab }
        guard isBrowserWork else { return nil }
        if rules.contains(.useCurrentTab) || rules.contains(.noNewTabs) {
            // Searching or researching after "use my tab": the work happens in that tab.
            return .actInActiveTab
        }
        return .agentTab
    }

    /// Whether a task may play media in its tab.
    static func allowsMedia(_ request: String, rules: Set<SessionRule>) -> Bool {
        guard !rules.contains(.noMedia) else { return false }
        let lowered = normalized(request)
        return [" play ", " watch ", " listen ", " chalao ", " bajao ", " unmute "].contains { lowered.contains($0) }
    }

    /// A correction or a lifted rule in what the user said; empty when there's neither.
    static func ruleChange(in text: String) -> SessionRuleChange {
        let lowered = normalized(text)
        var change = SessionRuleChange()
        func has(_ phrases: [String]) -> Bool { phrases.contains { lowered.contains(" " + $0 + " ") } }

        // Lifting first: "you can open new tabs again", "forget the tab rule".
        if has(["you can open new tabs", "you can open tabs", "open new tabs again", "new tabs are fine", "new tabs are ok",
                "stop using my tab", "don't use my tab", "dont use my tab", "use your own tab", "use a new tab", "forget the tab rule"]) {
            change.lifted.formUnion([.useCurrentTab, .noNewTabs])
        }
        if has(["you can play videos", "videos are fine", "play videos again", "you can play the video", "forget the video rule"]) {
            change.lifted.insert(.noMedia)
        }
        if has(["forget the rules", "forget those rules", "clear the rules", "reset the rules"]) {
            change.lifted.formUnion(SessionRule.allCases)
        }
        guard change.lifted.isEmpty else { return change }

        let correcting = has(["i said", "i told you", "i meant", "i asked", "no use", "not a new", "instead of", "why did you", "you opened",
                              "maine kaha", "maine bola", "i mean", "please use", "just use", "only use", "always use", "keep using", "use the"])
        let usesTab = has(["use my current", "use the current", "use my tab", "use my active", "use my open", "use the tab i",
                           "use this tab", "use my browser", "current browser main window", "current window", "main window", "main tab",
                           "the tab i have open", "my current tab", "my current window", "mera tab", "isi tab", "same tab"])
        if usesTab && (correcting || lowered.hasPrefix(" use ") || has(["from now on", "keep using", "always"])) { change.added.insert(.useCurrentTab) }
        if has(["don't open new tabs", "dont open new tabs", "don't open a new tab", "dont open a new tab", "do not open new tabs",
                "stop opening tabs", "stop opening new tabs", "no new tabs", "no more tabs", "naya tab mat", "new tab mat"]) {
            change.added.insert(.noNewTabs)
        }
        if has(["stop playing videos", "stop playing the video", "don't play videos", "dont play videos", "don't autoplay", "no videos",
                "stop the video", "why is a video playing", "mute it", "video mat chalao", "video band karo", "stop autoplay"]) {
            change.added.insert(.noMedia)
        }
        return change
    }
}
