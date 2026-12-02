//
//  AgentRoles.swift
//  Luno
//
//  Prompt 12I bug 3: each kind of helper gets only its own tools, enforced in
//  code. On 1 Dec the Browser helper researching on Chrome ran shell commands
//  ("Running /bin/zsh"), because every Codex agent thread had Codex's built-in
//  shell. Now the shell is switched off in the thread's config for every
//  helper but the Coder, Luno's dynamic tools are filtered per helper, and any
//  call outside the list is blocked and logged.
//

import Foundation

nonisolated enum AgentToolPolicy {
    static let browserRead: Set<String> = ["browser_tabs", "browser_open", "browser_read", "browser_scroll"]
    static let browserAct: Set<String> = ["browser_click", "browser_type", "browser_fill"]
    static let files: Set<String> = ["make_file", "render_pdf"]
    static let ask: Set<String> = ["ask_user"]
    /// Codex's own shell (`commandExecution` items), named "shell" here.
    static let shell = "shell"

    /// Every tool a helper may use.
    static func tools(for kind: SubagentKind) -> Set<String> {
        switch kind {
        // Chrome through the extension, files from structured content; no shell.
        case .browser: browserRead.union(browserAct).union(files).union(ask)
        // The browser tools and summarising into files; files are saved with make_file / render_pdf, not the shell.
        case .research, .workflow: browserRead.union(browserAct).union(files).union(ask)
        // Files, and the browser read-only.
        case .writer: files.union(browserRead).union(ask)
        // The shell, inside the job folder's sandbox.
        case .coder: files.union(ask).union([shell])
        // Computer control runs on the task runner, not a Codex thread.
        case .operator: ["computer"]
        }
    }

    static func allowsShell(_ kind: SubagentKind) -> Bool { tools(for: kind).contains(shell) }

    static func allows(_ tool: String, for kind: SubagentKind) -> Bool { tools(for: kind).contains(tool) }

    /// Codex config for the thread: the built-in shell off unless the helper may use it.
    static func threadConfig(_ base: [String: Any], for kind: SubagentKind) -> [String: Any] {
        var config = base
        guard !allowsShell(kind) else { return config }
        var features = config["features"] as? [String: Any] ?? [:]
        features["shell_tool"] = false
        features["unified_exec"] = false
        config["features"] = features
        return config
    }

    /// The dynamic tools the thread is offered.
    static func dynamicTools(_ specs: [[String: Any]], for kind: SubagentKind) -> [[String: Any]] {
        specs.filter { ($0["name"] as? String).map { allows($0, for: kind) } ?? false }
    }

    /// The helper's own rules, added to the developer instructions.
    static func instructions(for kind: SubagentKind) -> String {
        let tools = tools(for: kind).subtracting([shell, "computer"]).sorted().joined(separator: ", ")
        var lines = ["You are Luno's \(kind.title) helper. Your tools: \(tools)\(allowsShell(kind) ? ", and the shell inside the job folder" : ""). Any other tool is blocked."]
        if !allowsShell(kind) {
            lines.append("You have no shell: never try to run commands. Save files with make_file or render_pdf.")
        }
        if [.browser, .research, .workflow].contains(kind) {
            lines.append("Work in the user's Chrome through the browser tools (open, read, click, type, scroll). Before acting on a multi-step task, write a plan of 2 to 4 steps.")
            lines.append("Cite where every number and fact came from: the tab's URL right after it. End your final message and every file with a \"Sources\" list of the URLs you used. Never state a price, time or figure you didn't read on a page.")
        }
        return lines.joined(separator: "\n")
    }

    /// URLs a finished job cited ("Sources"), for its result card.
    static func sources(in text: String) -> [URL] {
        let pattern = #"https?://[^\s\)\]\>"'“”]+"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        var seen: Set<String> = []
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let range = Range(match.range, in: text) else { return nil }
            let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,;:"))
            guard !seen.contains(raw), let url = URL(string: raw), url.host != nil else { return nil }
            seen.insert(raw)
            return url
        }
    }

    /// A research or browser result with figures but no sources: flagged on the card.
    static func needsSources(_ text: String, kind: SubagentKind) -> Bool {
        guard [.browser, .research].contains(kind) else { return false }
        let hasFigures = text.range(of: #"(₹|\$|€|£|rs\.?\s?)\s?\d|\d+(\.\d+)?\s?(%|percent|km|hours|mins?)"#, options: [.regularExpression, .caseInsensitive]) != nil
        return hasFigures && sources(in: text).isEmpty
    }
}

/// How hard the brain thinks, per role (Settings → Brain). Quick spoken answers
/// and pointing stay on the fast setting; routing help, planning and helpers
/// default to medium reasoning on the user's ChatGPT plan.
nonisolated enum BrainRole: String, CaseIterable, Sendable {
    case quickAnswers, planning, helpers

    var title: String {
        switch self {
        case .quickAnswers: "Spoken answers and pointing"
        case .planning: "Planning computer tasks"
        case .helpers: "Helpers (background jobs)"
        }
    }

    var defaultEffort: String { self == .quickAnswers ? "low" : "medium" }
    static let efforts = ["low", "medium", "high"]

    var key: String { "brainEffort." + rawValue }

    func effort(defaults: UserDefaults = .standard) -> String {
        let saved = defaults.string(forKey: key) ?? defaultEffort
        return Self.efforts.contains(saved) ? saved : defaultEffort
    }
}
