//
//  AgentWorkspace.swift
//  Luno
//
//  Every background job gets its own folder:
//
//    ~/Library/Application Support/Luno/jobs/<id>/
//      output/     deliverables (the only files shown on the result card)
//      tmp/        scratch work, drafts, HTML for PDFs
//      report.md   what was done, findings, sources (the agent writes it)
//      memory.md   a few lines of notes the agent keeps while working
//      job.json    Luno's own record of the job (status, times, files)
//
//  and jobs/WORK.md indexes every job, newest first. The sandbox lets an
//  agent write only inside its own folder.
//

import Foundation

struct AgentJobRecord: Codable, Equatable {
    enum Status: String, Codable {
        case working, needsYou = "needs_you", finished, failed, stopped
    }

    var id: String
    var title: String
    var task: String
    var status: Status
    var startedAt: Date
    var finishedAt: Date?
    var outputs: [String]
    var note: String?
}

struct AgentWorkspace {
    let root: URL

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/jobs", isDirectory: true)
    }

    init(root: URL = AgentWorkspace.defaultRoot) {
        self.root = root
    }

    func folder(for id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }
    func outputFolder(for id: String) -> URL { folder(for: id).appendingPathComponent("output", isDirectory: true) }

    /// "20261129-1412-laptops-under-80k": sortable, readable, unique.
    func newJobID(for task: String, now: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        let words = task.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty && $0.allSatisfy(\.isASCII) && !Self.slugStopWords.contains($0) }
        let slug = words.prefix(4).joined(separator: "-")
        let base = formatter.string(from: now) + (slug.isEmpty ? "" : "-" + slug)
        var candidate = base
        var suffix = 2
        while FileManager.default.fileExists(atPath: folder(for: candidate).path) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    private static let slugStopWords: Set<String> = ["a", "an", "the", "make", "create", "please", "me", "my", "for", "of", "to", "and", "one", "page", "with", "luno", "agent"]

    /// Creates the folder, output/, tmp/, a starting report.md and memory.md.
    func create(_ record: AgentJobRecord) throws -> URL {
        let folder = folder(for: record.id)
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder.appendingPathComponent("output"), withIntermediateDirectories: true)
        try fileManager.createDirectory(at: folder.appendingPathComponent("tmp"), withIntermediateDirectories: true)
        try Self.reportPlaceholder.write(to: folder.appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
        let memory = """
        # Memory

        Task: \(record.task)
        Started: \(ISO8601DateFormatter().string(from: record.startedAt))

        """
        try memory.write(to: folder.appendingPathComponent("memory.md"), atomically: true, encoding: .utf8)
        try save(record)
        return folder
    }

    static let reportPlaceholder = "# Report\n\n_In progress._\n"

    func save(_ record: AgentJobRecord) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: folder(for: record.id).appendingPathComponent("job.json"), options: .atomic)
        try writeIndex()
    }

    func records() -> [AgentJobRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return folders.compactMap { folder in
            (try? Data(contentsOf: folder.appendingPathComponent("job.json"))).flatMap { try? decoder.decode(AgentJobRecord.self, from: $0) }
        }.sorted { $0.startedAt > $1.startedAt }
    }

    /// Deliverables, relative to output/, skipping hidden files.
    func outputs(for id: String) -> [URL] {
        let output = outputFolder(for: id)
        guard let enumerator = FileManager.default.enumerator(at: output, includingPropertiesForKeys: [.isRegularFileKey],
                                                              options: [.skipsHiddenFiles]) else { return [] }
        return enumerator.compactMap { $0 as? URL }
            .filter { (try? $0.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true }
            .sorted { $0.path < $1.path }
    }

    /// Jobs left "working" by a previous run of Luno can't resume.
    func markInterruptedJobs() {
        for var record in records() where record.status == .working || record.status == .needsYou {
            record.status = .stopped
            record.note = "Luno quit while this job was running."
            try? save(record)
        }
    }

    func writeIndex() throws {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        var lines = [
            "# Luno work", "",
            "Every background job, newest first. Each folder holds `output/` (deliverables), `report.md` and `memory.md`.", "",
            "| Job | Status | Started | Finished | Deliverables |", "| --- | --- | --- | --- | --- |",
        ]
        for record in records() {
            let deliverables = record.outputs.isEmpty ? "—" : record.outputs.map { "[\($0)](\(record.id)/output/\($0.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? $0))" }.joined(separator: ", ")
            let title = "[\(record.title.replacingOccurrences(of: "|", with: "/"))](\(record.id)/report.md)"
            lines.append("| \(title) | \(record.status.rawValue.replacingOccurrences(of: "_", with: " ")) | \(formatter.string(from: record.startedAt)) | \(record.finishedAt.map(formatter.string) ?? "—") | \(deliverables) |")
        }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try (lines.joined(separator: "\n") + "\n").write(to: root.appendingPathComponent("WORK.md"), atomically: true, encoding: .utf8)
    }
}

/// Luno's own rules for background agents, sent as developer instructions on
/// top of Codex's built-in tool instructions.
enum AgentInstructions {
    static func developerInstructions(jobFolder: URL, now: Date = Date(), locale: Locale = .current) -> String {
        let date = DateFormatter.localizedString(from: now, dateStyle: .full, timeStyle: .none)
        let region = locale.region.flatMap { Locale.current.localizedString(forRegionCode: $0.identifier) } ?? "unknown"
        let currency = locale.currency?.identifier ?? "unknown"
        return """
        You are a Luno background agent. You work on one job on the user's Mac while they keep using it, and they will see your result later.

        Your job folder is the current directory: \(jobFolder.path)
        - output/ holds every deliverable (PDFs, documents, images, data). Only files in output/ are shown to the user. Give them clear names.
        - tmp/ is for scratch work, drafts and HTML that you turn into PDFs.
        - memory.md: read it first. Keep at most 20 short lines of notes there: decisions, facts with their source, open questions.
        - report.md: before you finish, replace it with a short report: what you delivered, key findings, the sources you used (with URLs), and anything you could not verify.

        Rules:
        1. Never invent facts. Every price, specification, date, name or number must come from a source you actually searched or opened in this job, and report.md must cite it. If you cannot verify something, write "not verified" instead of guessing, or leave it out.
        2. Ask before deleting anything you did not create in this job, before sending any message, email or post, and before spending money (purchases, subscriptions, paid APIs). Use ask_user with reason "confirmation" and wait for the answer.
        3. Finish the job without asking. ask_user is only for a confirmation (rule 2), a sign-in only the user can do (reason "sign_in"), or a fact only the user knows that can't be defaulted or found (reason "missing_fact"). Anything else you decide: use the user's region and currency, new not used, the usual variant, and note each assumption in report.md. If something fails, change approach (another source, the site's search instead of filters, a web search) and if nothing works, deliver the best partial result and say what failed. Never stop to ask what to do.
        3a. Comparing prices, products or options means at least 5 independent sources (8 or more for "everywhere"), each with its link and the time you checked; compare like with like and flag different variants; list sources that were unavailable separately.
        3b. Work fast: aim to finish within 8 minutes. When time is nearly up, deliver what you have.
        3c. Asked to write something whose words aren't given, write it yourself from the task, the situation and the conversation; use [placeholders] for specifics nobody gave. Never ask the user for the content.
        4. Keep a plan of 3 to 7 short steps with the plan tool and update it as you go.
        5. To make a PDF, write a self-contained HTML file (inline CSS, no scripts, no external images or fonts) in tmp/, then call render_pdf. Set one_page to true when a single page was asked for, and keep that HTML short enough to stay readable on one A4 page. Otherwise write as much as the request needs: the pages it names (\"a 5-page report\" is five full A4 pages, about 440 words each), or 4 to 8 pages for a report and 2 to 4 for notes; render_pdf tells you the page count, so expand and render again when it is short. For Word, PowerPoint, Excel, CSV, chart or Markdown files (or a PDF from structured content), call make_file with the content as JSON; Luno renders it with Hindi and Marathi fonts, tables and charts.
        6. Stay inside this folder unless the user asked for something else. Do not install software system-wide.
        7. End with two sentences: what you delivered and where it is.

        Today is \(date). The user is in \(region); their currency is \(currency). Read amounts like "80k" in that currency.
        """
    }

    /// What this job can reach beyond the web search and its folder.
    static func capabilities(connectedApps: [String], browserConnected: Bool) -> String {
        var lines: [String] = []
        if !connectedApps.isEmpty {
            lines.append("\nConnected apps: \(connectedApps.joined(separator: ", ")), through the luno_apps tools (search for the right tool, then run it). Reading is fine. Ask with ask_user before sending email or messages, creating, changing or deleting events, pages, issues or files, unless the user's request already said exactly that.")
        }
        if browserConnected {
            lines.append("\nThe user's Chrome is connected (browser_* tools). Use it for sites the user is signed in to or when web search isn't enough. Read the page first and use element refs. Never type passwords or security codes: ask the user to type them. Risky clicks ask the user automatically.")
        }
        return lines.joined()
    }
}
