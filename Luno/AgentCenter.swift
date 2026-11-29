//
//  AgentCenter.swift
//  Luno
//
//  Background agents on the slow lane. Each job is one Codex app-server
//  thread on a separate agent app-server process (shell and live web search
//  on, MCP servers off), sandboxed to write only inside its job folder,
//  running Luno's own developer instructions plus two Luno tools:
//
//    render_pdf  self-contained HTML in the job folder → A4 PDF in output/
//    ask_user    a question or approval the job can't continue without
//
//  Codex's own approval requests (commands or file changes outside the
//  sandbox, extra permissions) and ask_user both put a job into "needs you":
//  the HUD pulses, the knock sound plays, and Luno says one line. Many jobs
//  can run at once; each keeps its live plan, latest activity and, when
//  done, the files it delivered.
//

import AppKit
import Combine
import os

@MainActor
final class AgentCenter: ObservableObject {
    struct PlanStep: Equatable {
        enum Status: String { case pending, inProgress, completed }
        let text: String
        let status: Status
    }

    /// A question or approval waiting for the user.
    struct NeedsYou: Equatable {
        enum Kind: Equatable { case approval, question }
        let requestID: CodexAppServer.RequestID
        let method: String
        let kind: Kind
        let title: String
        let detail: String
        let options: [String]
        /// For Codex's request_user_input: which question this answers.
        let questionIDs: [String]
        /// For permission requests: the profile to grant back on approval.
        let requestedPermissionsJSON: Data?
        /// What Luno says aloud: a description, never a raw command or path.
        var spokenSummary = ""

        static func firstSentence(_ text: String, limit: Int = 110) -> String {
            // Split on sentence ends followed by a space, so "example.com" stays whole.
            let sentence = text.components(separatedBy: CharacterSet.newlines).first ?? text
            let end = sentence.range(of: #"[.?!](\s|$)"#, options: .regularExpression).map { String(sentence[..<$0.upperBound]) } ?? sentence
            let trimmed = end.trimmingCharacters(in: .whitespaces)
            return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
        }
    }

    enum Answer: Equatable {
        case approve, decline
        case text(String)
    }

    struct Job: Identifiable, Equatable {
        let id: String
        let title: String
        let task: String
        let folder: URL
        let startedAt: Date
        var status: AgentJobRecord.Status = .working
        var plan: [PlanStep] = []
        var activity = "Starting…"
        var needsYou: NeedsYou?
        var summary = ""
        var outputs: [URL] = []
        var failure: String?
        var finishedAt: Date?
        var threadID: String?
        var turnID: String?

        var isRunning: Bool { status == .working || status == .needsYou }
        var report: URL { folder.appendingPathComponent("report.md") }
    }

    @Published private(set) var jobs: [Job] = []
    let workspace: AgentWorkspace
    /// One line for Luno to say ("Your laptop job needs you: …").
    var speak: (String) -> Void = { _ in }
    /// Every request that leaves the Mac goes to the sent log.
    var recordSentRequest: (_ provider: String, _ instructions: String, _ text: String, _ captures: [CompanionScreenCapture]) -> Void = { _, _, _, _ in }
    var playsSounds = true
    /// Reasoning effort for agent turns; the slow lane can afford to think.
    var effort = "medium"

    private let server: CodexAppServer
    private var threadConfig: [String: Any]?
    private static let logger = Logger(subsystem: "in.luno.app", category: "agent")

    init(workspace: AgentWorkspace = AgentWorkspace(), server: CodexAppServer? = nil) {
        self.workspace = workspace
        self.server = server ?? CodexAppServer(configuration: .agent(directory: workspace.root))
        try? FileManager.default.createDirectory(at: workspace.root, withIntermediateDirectories: true)
        workspace.markInterruptedJobs()
        try? workspace.writeIndex()
        self.server.onNotification = { [weak self] in self?.handleNotification($0, $1) }
        self.server.onServerRequest = { [weak self] in self?.handleServerRequest($0, $1, $2) }
        self.server.onDisconnect = { [weak self] in
            guard let self else { return }
            threadConfig = nil
            for job in jobs where job.isRunning { finish(job.id, status: .failed, failure: "The Codex agent stopped unexpectedly.") }
        }
    }

    var runningCount: Int { jobs.filter(\.isRunning).count }

    // MARK: - Starting

    /// Starts a background job and returns its id. `context` is text the user
    /// was looking at (an answer card); `screenCaptures` are already shielded.
    @discardableResult
    func start(task: String, context: String? = nil, screenCaptures: [CompanionScreenCapture] = []) -> String {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = workspace.newJobID(for: task)
        let record = AgentJobRecord(id: id, title: Self.title(for: task), task: task, status: .working,
                                    startedAt: Date(), finishedAt: nil, outputs: [], note: nil)
        let folder = (try? workspace.create(record)) ?? workspace.folder(for: id)
        jobs.append(Job(id: id, title: record.title, task: task, folder: folder, startedAt: record.startedAt))
        if playsSounds { AgentSound.launch.play() }
        Self.logger.info("🚀 agent job \(id, privacy: .public) · \(task, privacy: .public)")
        Task { await run(jobID: id, task: task, context: context, screenCaptures: screenCaptures) }
        return id
    }

    private func run(jobID: String, task: String, context: String?, screenCaptures: [CompanionScreenCapture]) async {
        guard let folder = job(jobID)?.folder else { return }
        do {
            try await server.connect()
            let account = try await server.request("account/read", ["refreshToken": false])
            guard (account["account"] as? [String: Any])?["type"] as? String == "chatgpt" else {
                throw BrainFailure("Connect ChatGPT in Luno's settings to run agents.")
            }
            let instructions = AgentInstructions.developerInstructions(jobFolder: folder)
            let started = try await server.request("thread/start", [
                "modelProvider": "openai", "cwd": folder.path, "sandbox": "workspace-write", "approvalPolicy": "on-request",
                "developerInstructions": instructions, "ephemeral": true, "config": try await agentThreadConfig(),
                "dynamicTools": AgentTools.specs,
            ], timeout: .seconds(45))
            guard let threadID = (started["thread"] as? [String: Any])?["id"] as? String else { throw BrainFailure("Codex returned no thread") }
            update(jobID) { $0.threadID = threadID; $0.activity = "Planning…" }

            let prompt = Self.prompt(task: SensitiveText.redacted(task), context: context.map(SensitiveText.redacted))
            var input: [[String: Any]] = [["type": "text", "text": prompt]]
            for capture in screenCaptures {
                input.append(["type": "text", "text": capture.label])
                input.append(["type": "image", "url": "data:image/jpeg;base64," + capture.imageData.base64EncodedString()])
            }
            recordSentRequest("ChatGPT agent", instructions, prompt, screenCaptures)
            let turn = try await server.request("turn/start", [
                "threadId": threadID, "input": input, "effort": effort,
                "sandboxPolicy": ["type": "workspaceWrite", "writableRoots": [folder.path], "networkAccess": false,
                                  "excludeTmpdirEnvVar": false, "excludeSlashTmp": false],
            ], timeout: .seconds(45))
            if let turnID = (turn["turn"] as? [String: Any])?["id"] as? String { update(jobID) { $0.turnID = turnID } }
        } catch {
            finish(jobID, status: .failed, failure: error.localizedDescription)
        }
    }

    /// Codex's own MCP servers stay off in agent threads: they could send
    /// messages or spend money without going through Luno's approvals.
    private func agentThreadConfig() async throws -> [String: Any] {
        if let threadConfig { return threadConfig }
        var servers: [String: Any] = [:]
        var cursor: String?
        repeat {
            var params: [String: Any] = ["limit": 100, "detail": "toolsAndAuthOnly"]
            if let cursor { params["cursor"] = cursor }
            let page = try await server.request("mcpServerStatus/list", params)
            for registration in page["data"] as? [[String: Any]] ?? [] {
                if let name = registration["name"] as? String { servers[name] = ["enabled": false] }
            }
            cursor = page["nextCursor"] as? String
        } while cursor != nil
        let config: [String: Any] = ["mcp_servers": servers, "project_doc_max_bytes": 0]
        threadConfig = config
        return config
    }

    static func prompt(task: String, context: String?) -> String {
        var prompt = "Job from the user: \(task)"
        if let context, !context.isEmpty {
            prompt += "\n\nContext: the user started this from an answer Luno gave them:\n\(context.prefix(6000))"
        }
        prompt += "\n\nRead memory.md, make your plan, then do the job. Put deliverables in output/."
        return prompt
    }

    static func title(for task: String) -> String {
        var title = task.trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;!?").union(.whitespacesAndNewlines))
        if let first = title.first { title = first.uppercased() + title.dropFirst() }
        return title.count > 56 ? String(title.prefix(53)).trimmingCharacters(in: .whitespaces) + "…" : title
    }

    // MARK: - User actions

    func answer(_ jobID: String, _ answer: Answer) {
        guard let pending = job(jobID)?.needsYou else { return }
        server.respond(to: pending.requestID, result: Self.response(to: pending, answer: answer))
        Self.logger.info("✅ agent job \(jobID, privacy: .public) answered \(String(describing: answer), privacy: .public)")
        update(jobID) {
            $0.needsYou = nil
            $0.status = .working
            $0.activity = answer == .decline ? "Continuing without that…" : "Continuing…"
        }
        saveRecord(jobID)
    }

    /// The JSON-RPC result for each kind of request.
    static func response(to pending: NeedsYou, answer: Answer) -> [String: Any] {
        let approved = answer != .decline
        switch pending.method {
        case "item/commandExecution/requestApproval", "item/fileChange/requestApproval":
            return ["decision": approved ? "accept" : "decline"]
        case "item/permissions/requestApproval":
            let requested = pending.requestedPermissionsJSON.flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
            return ["permissions": approved ? requested : [:], "scope": "turn"]
        case "item/tool/requestUserInput":
            let text: String
            switch answer {
            case .text(let value): text = value
            case .approve: text = pending.options.first ?? "Yes"
            case .decline: text = "No"
            }
            var answers: [String: Any] = [:]
            for (index, id) in pending.questionIDs.enumerated() { answers[id] = ["answers": index == 0 ? [text] : []] }
            return ["answers": answers]
        default: // ask_user (a Luno dynamic tool)
            let text: String
            switch answer {
            case .text(let value): text = value
            case .approve: text = pending.kind == .approval ? "Approved. Go ahead." : (pending.options.first ?? "Yes")
            case .decline: text = pending.kind == .approval ? "Declined. Do not do it; continue without it or finish." : "No"
            }
            return ["contentItems": [["type": "inputText", "text": "The user answered: \(text)"]], "success": true]
        }
    }

    func stop(_ jobID: String) {
        guard let job = job(jobID), job.isRunning else { return }
        if let pending = job.needsYou { server.respond(to: pending.requestID, result: Self.response(to: pending, answer: .decline)) }
        if let threadID = job.threadID, let turnID = job.turnID {
            Task { _ = try? await server.request("turn/interrupt", ["threadId": threadID, "turnId": turnID]) }
        }
        finish(jobID, status: .stopped, failure: nil)
    }

    /// Removes a finished job's card from the HUD (its folder stays).
    func dismiss(_ jobID: String) {
        jobs.removeAll { $0.id == jobID && !$0.isRunning }
    }

    // MARK: - Codex events

    private func jobID(forThread threadID: String?) -> String? {
        guard let threadID else { return nil }
        return jobs.first { $0.threadID == threadID }?.id
    }

    private func handleNotification(_ method: String, _ params: [String: Any]) {
        guard let jobID = jobID(forThread: params["threadId"] as? String), job(jobID)?.isRunning == true else { return }
        switch method {
        case "turn/started":
            if let turnID = (params["turn"] as? [String: Any])?["id"] as? String { update(jobID) { $0.turnID = turnID } }
        case "turn/plan/updated":
            let steps = (params["plan"] as? [[String: Any]] ?? []).compactMap { step -> PlanStep? in
                guard let text = step["step"] as? String else { return nil }
                return PlanStep(text: text, status: PlanStep.Status(rawValue: step["status"] as? String ?? "") ?? .pending)
            }
            update(jobID) { $0.plan = steps }
        case "item/started":
            if let item = params["item"] as? [String: Any], let activity = Self.activity(for: item) {
                update(jobID) { $0.activity = activity }
            }
        case "item/completed":
            if let item = params["item"] as? [String: Any], item["type"] as? String == "agentMessage",
               let text = item["text"] as? String, !text.isEmpty {
                update(jobID) { $0.summary = text }
            }
        case "turn/completed":
            let turn = params["turn"] as? [String: Any]
            switch turn?["status"] as? String {
            case "completed": finish(jobID, status: .finished, failure: nil)
            case "interrupted": finish(jobID, status: .stopped, failure: nil)
            default:
                let message = (turn?["error"] as? [String: Any])?["message"] as? String
                finish(jobID, status: .failed, failure: message ?? "The agent couldn't finish.")
            }
        case "error" where params["willRetry"] as? Bool != true:
            let message = (params["error"] as? [String: Any])?["message"] as? String
            finish(jobID, status: .failed, failure: message ?? "ChatGPT returned an error or reached a limit.")
        default:
            break
        }
    }

    static func activity(for item: [String: Any]) -> String? {
        switch item["type"] as? String {
        case "commandExecution":
            let command = (item["command"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
            return "Running " + (command.count > 70 ? String(command.prefix(67)) + "…" : command)
        case "webSearch":
            let query = (item["query"] as? String) ?? ((item["action"] as? [String: Any])?["query"] as? String)
            return query.map { "Searching the web: \($0)" } ?? "Searching the web"
        case "fileChange": return "Writing files"
        case "dynamicToolCall":
            return (item["tool"] as? String) == "render_pdf" ? "Making the PDF" : nil
        case "reasoning": return "Thinking"
        case "agentMessage": return "Writing up"
        default: return nil
        }
    }

    private func handleServerRequest(_ id: CodexAppServer.RequestID, _ method: String, _ params: [String: Any]) {
        guard let jobID = jobID(forThread: params["threadId"] as? String), job(jobID)?.isRunning == true else {
            server.respond(to: id, errorMessage: "No running Luno job for this request")
            return
        }
        switch method {
        case "item/tool/call":
            let tool = params["tool"] as? String
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            if tool == "render_pdf" {
                renderPDF(jobID, requestID: id, arguments: arguments)
            } else if tool == "ask_user" {
                let question = arguments["question"] as? String ?? "The agent has a question."
                let isApproval = (arguments["kind"] as? String) == "approval"
                needUser(jobID, NeedsYou(requestID: id, method: method, kind: isApproval ? .approval : .question,
                                         title: isApproval ? "Approve?" : "Question", detail: question,
                                         options: arguments["options"] as? [String] ?? [], questionIDs: [], requestedPermissionsJSON: nil,
                                         spokenSummary: NeedsYou.firstSentence(question)))
            } else {
                server.respond(to: id, result: ["contentItems": [["type": "inputText", "text": "Unknown tool"]], "success": false])
            }
        case "item/commandExecution/requestApproval":
            let command = params["command"] as? String ?? "a command"
            let reason = (params["reason"] as? String).map { "\n\($0)" } ?? ""
            needUser(jobID, NeedsYou(requestID: id, method: method, kind: .approval, title: "Run this outside the job folder?",
                                     detail: command + reason, options: [], questionIDs: [], requestedPermissionsJSON: nil,
                                     spokenSummary: "it wants to run a command outside its folder" +
                                        ((params["reason"] as? String).map { ": " + NeedsYou.firstSentence($0, limit: 80) } ?? ".")))
        case "item/fileChange/requestApproval":
            let reason = params["reason"] as? String ?? "The agent wants to change files outside its job folder."
            needUser(jobID, NeedsYou(requestID: id, method: method, kind: .approval, title: "Allow file changes?",
                                     detail: reason, options: [], questionIDs: [], requestedPermissionsJSON: nil,
                                     spokenSummary: "it wants to change files outside its folder."))
        case "item/permissions/requestApproval":
            let reason = params["reason"] as? String ?? "The agent asks for more access (network or files)."
            let requested = (params["permissions"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
            needUser(jobID, NeedsYou(requestID: id, method: method, kind: .approval, title: "Allow more access?",
                                     detail: reason, options: [], questionIDs: [], requestedPermissionsJSON: requested,
                                     spokenSummary: "it asks for more access: " + NeedsYou.firstSentence(reason, limit: 80)))
        case "item/tool/requestUserInput":
            let questions = params["questions"] as? [[String: Any]] ?? []
            let first = questions.first ?? [:]
            needUser(jobID, NeedsYou(requestID: id, method: method, kind: .question, title: first["header"] as? String ?? "Question",
                                     detail: first["question"] as? String ?? "The agent has a question.",
                                     options: (first["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String },
                                     questionIDs: questions.compactMap { $0["id"] as? String }, requestedPermissionsJSON: nil,
                                     spokenSummary: NeedsYou.firstSentence(first["question"] as? String ?? "it has a question.")))
        case "mcpServer/elicitation/request":
            server.respond(to: id, result: ["action": "decline", "content": NSNull(), "_meta": NSNull()])
        default:
            server.respond(to: id, errorMessage: "Luno doesn't support \(method) for agents")
        }
    }

    private func needUser(_ jobID: String, _ request: NeedsYou) {
        update(jobID) {
            $0.needsYou = request
            $0.status = .needsYou
            $0.activity = "Waiting for you"
        }
        saveRecord(jobID)
        if playsSounds { AgentSound.needsYou.play() }
        let title = job(jobID)?.title ?? "A job"
        speak("\(Self.spokenName(title)) needs you: \(request.spokenSummary)")
        Self.logger.info("🙋 agent job \(jobID, privacy: .public) needs you · \(request.title, privacy: .public): \(request.detail, privacy: .public)")
    }

    /// A short spoken handle for a job ("Your laptop comparison").
    static func spokenName(_ title: String) -> String {
        let words = title.split(separator: " ").prefix(9).joined(separator: " ")
        return "Your job \u{201C}\(words)\u{201D}"
    }

    private func renderPDF(_ jobID: String, requestID: CodexAppServer.RequestID, arguments: [String: Any]) {
        guard let folder = job(jobID)?.folder else { return }
        update(jobID) { $0.activity = "Making the PDF" }
        Task {
            do {
                let html = try Self.resolve(arguments["html_path"] as? String, in: folder)
                let pdf = try Self.resolve(arguments["pdf_path"] as? String, in: folder)
                let output = folder.appendingPathComponent("output", isDirectory: true).standardizedFileURL.resolvingSymlinksInPath()
                guard pdf.path.hasPrefix(output.path + "/"), pdf.pathExtension.lowercased() == "pdf" else {
                    throw BrainFailure("pdf_path must be a .pdf file inside output/")
                }
                guard FileManager.default.fileExists(atPath: html.path) else { throw BrainFailure("No HTML file at \(arguments["html_path"] ?? "")") }
                // Same normalization as the resolved paths ("/private/tmp" → "/tmp"),
                // or WebKit treats the file as outside its read access.
                let base = folder.standardizedFileURL.resolvingSymlinksInPath()
                let rendered = try await AgentPDFRenderer.render(html: html, readAccess: base, to: pdf, onePage: arguments["one_page"] as? Bool ?? false)
                let relative = String(pdf.path.dropFirst(base.path.count + 1))
                let fit = rendered.scaledToFit ? " The content was scaled down to fit; if it is too small to read, shorten the HTML and render again." : ""
                server.respond(to: requestID, result: ["contentItems": [["type": "inputText",
                    "text": "Wrote \(relative): \(rendered.pageCount) A4 page\(rendered.pageCount == 1 ? "" : "s").\(fit)"]], "success": true])
            } catch {
                server.respond(to: requestID, result: ["contentItems": [["type": "inputText", "text": "render_pdf failed: \(error.localizedDescription)"]],
                                                       "success": false])
            }
        }
    }

    /// A path the agent gave, resolved inside its job folder (no escaping it).
    static func resolve(_ path: String?, in folder: URL) throws -> URL {
        guard let path, !path.isEmpty else { throw BrainFailure("Missing path") }
        let base = folder.standardizedFileURL.resolvingSymlinksInPath()
        let url = (path.hasPrefix("/") ? URL(fileURLWithPath: path) : base.appendingPathComponent(path)).standardizedFileURL.resolvingSymlinksInPath()
        guard url.path.hasPrefix(base.path + "/") else { throw BrainFailure("Paths must stay inside the job folder") }
        return url
    }

    // MARK: - Finishing

    private func finish(_ jobID: String, status: AgentJobRecord.Status, failure: String?) {
        guard let job = job(jobID), job.isRunning else { return }
        let outputs = workspace.outputs(for: jobID)
        update(jobID) {
            $0.status = status
            $0.failure = failure
            $0.needsYou = nil
            $0.outputs = outputs
            $0.finishedAt = Date()
            $0.activity = status == .finished ? "Done" : (status == .stopped ? "Stopped" : "Couldn't finish")
            $0.plan = $0.plan.map { status == .finished ? PlanStep(text: $0.text, status: .completed) : $0 }
        }
        ensureReport(jobID)
        saveRecord(jobID)
        if let threadID = job.threadID { Task { _ = try? await server.request("thread/unsubscribe", ["threadId": threadID]) } }
        Self.logger.info("🏁 agent job \(jobID, privacy: .public) \(status.rawValue, privacy: .public) · \(outputs.count) file(s) \(failure ?? "", privacy: .public)")
        switch status {
        case .finished:
            if playsSounds { AgentSound.done.play() }
            let files = outputs.count == 1 ? "Your file is ready." : (outputs.isEmpty ? "It's finished." : "\(outputs.count) files are ready.")
            speak("\(Self.spokenName(job.title)) is done. \(files)")
        case .failed:
            speak("\(Self.spokenName(job.title)) couldn't finish.")
        default:
            break
        }
    }

    /// The agent writes report.md; if it didn't, Luno writes what it knows.
    private func ensureReport(_ jobID: String) {
        guard let job = job(jobID) else { return }
        let existing = (try? String(contentsOf: job.report, encoding: .utf8)) ?? ""
        guard existing == AgentWorkspace.reportPlaceholder || existing.isEmpty else { return }
        var lines = ["# Report", "", "Task: \(job.task)", "", "Status: \(job.status.rawValue)"]
        if let failure = job.failure { lines += ["", "Problem: \(failure)"] }
        if !job.summary.isEmpty { lines += ["", "## Agent's summary", "", job.summary] }
        if !job.outputs.isEmpty { lines += ["", "## Files", ""] + job.outputs.map { "- output/\($0.lastPathComponent)" } }
        lines += ["", "_Written by Luno because the agent didn't write a report._"]
        try? (lines.joined(separator: "\n") + "\n").write(to: job.report, atomically: true, encoding: .utf8)
    }

    private func saveRecord(_ jobID: String) {
        guard let job = job(jobID) else { return }
        let outputRoot = workspace.outputFolder(for: jobID).standardizedFileURL.resolvingSymlinksInPath().path
        let record = AgentJobRecord(
            id: job.id, title: job.title, task: job.task, status: job.status, startedAt: job.startedAt, finishedAt: job.finishedAt,
            outputs: job.outputs.map { url in
                let path = url.standardizedFileURL.resolvingSymlinksInPath().path
                return path.hasPrefix(outputRoot + "/") ? String(path.dropFirst(outputRoot.count + 1)) : url.lastPathComponent
            },
            note: job.failure
        )
        try? workspace.save(record)
    }

    // MARK: - Helpers

    func job(_ id: String) -> Job? { jobs.first { $0.id == id } }

    private func update(_ id: String, _ change: (inout Job) -> Void) {
        guard let index = jobs.firstIndex(where: { $0.id == id }) else { return }
        change(&jobs[index])
    }

    func close() { server.close() }
}

/// Luno's tools for agents, declared as Codex dynamic tools.
enum AgentTools {
    static let specs: [[String: Any]] = [
        [
            "type": "function",
            "name": "render_pdf",
            "description": "Render a self-contained HTML file from the job folder into an A4 PDF in output/. Use inline CSS only; no scripts or external resources. Returns the page count.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "html_path": ["type": "string", "description": "HTML file, relative to the job folder, e.g. tmp/report.html"],
                    "pdf_path": ["type": "string", "description": "PDF to write, inside output/, e.g. output/Laptop comparison.pdf"],
                    "one_page": ["type": "boolean", "description": "Scale the whole document onto a single A4 page"],
                ],
                "required": ["html_path", "pdf_path"],
                "additionalProperties": false,
            ],
        ],
        [
            "type": "function",
            "name": "ask_user",
            "description": "Ask the user a question or for approval and wait for the answer. Required before deleting files you didn't create, sending any message or email, or spending money. Keep it to one short sentence.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "question": ["type": "string", "description": "One short sentence the user can answer quickly"],
                    "kind": ["type": "string", "enum": ["question", "approval"]],
                    "options": ["type": "array", "items": ["type": "string"], "description": "Up to 4 suggested answers"],
                ],
                "required": ["question", "kind"],
                "additionalProperties": false,
            ],
        ],
    ]
}

/// "Luno agent, make a one page PDF …" → "make a one page PDF …".
/// Speech engines also hear "Luna agent", "Loona agent" or just "Agent, …".
enum AgentTrigger {
    /// Jobs about what's on screen get the (shielded) screenshot.
    static func refersToScreen(_ task: String) -> Bool {
        let text = " " + PointSnapper.normalizedWords(task).joined(separator: " ") + " "
        return [" this ", " these ", " here ", " screen ", " on my screen ", " open tab ", " this page ", " ye ", " yeh "].contains { text.contains($0) }
    }

    static func task(in transcript: String) -> String? {
        let words = transcript.split(whereSeparator: \.isWhitespace)
        guard !words.isEmpty else { return nil }
        let normalized = words.prefix(4).map { PointSnapper.normalizedWords(String($0)).joined() }
        guard let agentIndex = normalized.firstIndex(where: { $0 == "agent" || $0 == "agents" || $0 == "एजेंट" }) else { return nil }
        let lead = normalized[..<agentIndex]
        let allowedLead: Set<String> = ["luno", "luna", "loona", "lunar", "luno's", "hey", "ok", "okay", "lunu", "लूनो", "लूना"]
        guard lead.allSatisfy({ allowedLead.contains($0) }), lead.count <= 2 else { return nil }
        let task = words.dropFirst(agentIndex + 1).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-–—").union(.whitespacesAndNewlines))
        return task.count >= 3 ? task : nil
    }
}
