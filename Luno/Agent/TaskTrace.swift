//
//  TaskTrace.swift
//  Luno
//
//  Prompt 12J phase 6: every task leaves a trace (its contract, plan, each
//  step's tool call, what the model saw, why it stopped, and each step's time
//  and estimated cost) so the next bug report can carry the evidence. Traces
//  are saved as JSON under Application Support/Luno/Traces (the last 100),
//  shown under Task details in the hub, and exported with one button. Screen
//  text in a trace has already been through the redaction the planner gets.
//

import AppKit
import Combine
import Foundation

nonisolated struct TaskTrace: Codable, Identifiable, Equatable, Sendable {
    nonisolated struct Step: Codable, Equatable, Sendable {
        var number: Int
        /// Milliseconds from the task's start.
        var atMs: Int
        /// The tool call: "click e12", "open_url https://…", "ask_user (missing_fact): …".
        var call: String
        /// What the model saw this step: the page or window as text (cut), its address, how many screenshots.
        var saw: String
        var url: String?
        var screenshots: Int
        var result: String
        var succeeded: Bool
        var planMs: Int
        var actMs: Int
        var provider: String?
        /// Characters in and out of the brain; tokens ≈ characters / 4, plus about 800 per screenshot.
        var inputChars: Int
        var outputChars: Int
        var estimatedTokens: Int
        var stuck: String?
        var recovery: String?
        var note: String?
    }

    nonisolated struct Ask: Codable, Equatable, Sendable {
        var question: String
        var reason: String?
        var allowed: Bool
        var why: String?
    }

    let id: String
    var goal: String
    var route: String
    var startedAt: Date
    var finishedAt: Date?
    var contract: TaskContract
    var steps: [Step] = []
    var asks: [Ask] = []
    var stopReason = ""
    var outcome = "running"
    var spoken = ""
    var sources: [String] = []

    var totalMs: Int { finishedAt.map { Int($0.timeIntervalSince(startedAt) * 1000) } ?? 0 }
    var estimatedTokens: Int { steps.reduce(0) { $0 + $1.estimatedTokens } }
    var disallowedAsks: Int { asks.filter { !$0.allowed }.count }

    init(id: String = "trace-" + UUID().uuidString.prefix(8).lowercased(), goal: String, route: String, contract: TaskContract, startedAt: Date = Date()) {
        self.id = id
        self.goal = goal
        self.route = route
        self.contract = contract
        self.startedAt = startedAt
    }

    static func estimateTokens(inputChars: Int, outputChars: Int, screenshots: Int) -> Int {
        (inputChars + outputChars) / 4 + screenshots * 800
    }

    /// The trace as readable Markdown, for a bug report.
    var markdown: String {
        var lines = ["# Luno task trace", "", "- Goal: \(goal)", "- Route: \(route)", "- Outcome: \(outcome)", "- Why it stopped: \(stopReason.isEmpty ? "—" : stopReason)",
                     "- Time: \(totalMs) ms · about \(estimatedTokens) tokens", "", "## Contract", "", contract.promptBlock, ""]
        if !asks.isEmpty {
            lines += ["## Questions", ""] + asks.map { "- \($0.allowed ? "asked" : "blocked") (\($0.reason ?? "no reason")): \($0.question)\($0.why.map { " — \($0)" } ?? "")" } + [""]
        }
        lines += ["## Steps", ""]
        for step in steps {
            lines.append("### \(step.number). \(step.call) — \(step.succeeded ? "ok" : "failed") (\(step.planMs) ms plan, \(step.actMs) ms act\(step.provider.map { ", \($0)" } ?? ""))")
            lines.append("")
            lines.append("Result: \(step.result)")
            if let stuck = step.stuck { lines.append("Stuck: \(stuck)") }
            if let recovery = step.recovery { lines.append("Recovery: \(recovery)") }
            if let note = step.note { lines.append("Note to planner: \(note)") }
            if let url = step.url { lines.append("Page: \(url)") }
            lines.append("")
            lines.append("```")
            lines.append(String(step.saw.prefix(1500)))
            lines.append("```")
            lines.append("")
        }
        if !sources.isEmpty { lines += ["## Sources", ""] + sources.map { "- \($0)" } + [""] }
        lines += ["## Spoken", "", spoken]
        return lines.joined(separator: "\n")
    }
}

/// Where traces live; the hub's Task details list reads it.
@MainActor
final class TraceStore: ObservableObject {
    static let shared = TraceStore()

    @Published private(set) var recent: [TaskTrace] = []
    let directory: URL
    var keep = 100

    init(directory: URL? = nil) {
        // Only the real app writes to Application Support; test harnesses (no bundle id) use a temporary folder.
        let isApp = Bundle.main.bundleIdentifier == "in.luno.app"
        self.directory = directory ?? (isApp
            ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Luno/Traces", isDirectory: true)
            : URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-traces-\(getpid())", isDirectory: true))
        try? FileManager.default.createDirectory(at: self.directory, withIntermediateDirectories: true)
        load()
    }

    func save(_ trace: TaskTrace) {
        if let index = recent.firstIndex(where: { $0.id == trace.id }) { recent[index] = trace } else { recent.insert(trace, at: 0) }
        if recent.count > keep { recent.removeLast(recent.count - keep) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(trace) {
            try? data.write(to: directory.appendingPathComponent("\(trace.id).json"), options: .atomic)
        }
        prune()
    }

    func trace(_ id: String) -> TaskTrace? { recent.first { $0.id == id } }

    private func load() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        recent = files.filter { $0.pathExtension == "json" }
            .compactMap { try? decoder.decode(TaskTrace.self, from: Data(contentsOf: $0)) }
            .sorted { $0.startedAt > $1.startedAt }
        if recent.count > keep { recent = Array(recent.prefix(keep)) }
    }

    private func prune() {
        let keepIDs = Set(recent.map(\.id))
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" && !keepIDs.contains(file.deletingPathExtension().lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Writes the trace (JSON and Markdown) to Downloads and shows it in Finder.
    @discardableResult
    func export(_ id: String, to folder: URL? = nil, reveal: Bool = true) -> URL? {
        guard let trace = trace(id) else { return nil }
        let destination = folder ?? FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let stamp = ISO8601DateFormatter().string(from: trace.startedAt).replacingOccurrences(of: ":", with: "-")
        let base = destination.appendingPathComponent("Luno trace \(stamp)")
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(trace) else { return nil }
        do {
            try data.write(to: base.appendingPathExtension("json"), options: .atomic)
            try trace.markdown.write(to: base.appendingPathExtension("md"), atomically: true, encoding: .utf8)
        } catch { return nil }
        if reveal { NSWorkspace.shared.activateFileViewerSelecting([base.appendingPathExtension("md")]) }
        return base.appendingPathExtension("md")
    }
}
