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
    /// An agent approval waiting on the notch confirm card.
    struct ApprovalPrompt: Equatable {
        let jobID: String
        let card: ConfirmationCard
    }
    /// The card on show: the oldest waiting approval (others queue behind it).
    @Published private(set) var approvalPrompt: ApprovalPrompt?
    private var approvalQueue: [ApprovalPrompt] = [] {
        didSet { if approvalPrompt != approvalQueue.first { approvalPrompt = approvalQueue.first } }
    }
    /// Every approval gets an answer: the user's, or "no" after this long.
    var approvalTimeout: Duration = .seconds(60)
    private var approvalTimers: [String: Task<Void, Never>] = [:]
    /// The live "What you can do right now" block for each job's prompt.
    var capabilityBlock: () -> String? = { nil }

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
        /// Set when a routine started this job: its result becomes a card.
        var routineID: String?
        /// Background housekeeping (morning ideas): no sounds, no speech,
        /// not shown in the HUD or saved into chats.
        var isQuiet = false
        /// Which helper mascot runs it (research, browser, writer, coder, workflow).
        var helper: SubagentKind = .research
        /// The helper whose tools the thread was given at start (Prompt 12I bug 3); fixed for the job.
        var toolRole: SubagentKind = .research
        /// URLs the result cites, for its card.
        var sources: [URL] = []
        /// Tool calls refused because this helper doesn't have that tool.
        var blockedTools: [String] = []

        var helperPhase: SubagentPhase {
            switch status {
            case .working: .working
            case .needsYou: .needsYou
            case .finished: .done
            case .failed, .stopped: .failed
            }
        }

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
    /// Chrome, when the Luno extension is connected.
    var browser: BrowserBridge?
    /// The luno_apps MCP server config (Composio through the Worker), when signed in.
    var appsMCPServer: () async -> [String: Any]? = { nil }
    /// Names of the apps the user connected, for the agent's instructions.
    var connectedAppNames: () -> [String] = { [] }
    /// Demo Day only: approvals this returns true for are given without asking (one job, one page).
    var preApproved: ((_ jobID: String, _ question: String) -> Bool)?
    /// Called once a job finishes, fails or stops.
    var onJobFinished: (Job) -> Void = { _ in }
    var onJobStarted: (() -> Void)?
    /// Reasoning effort for agent turns; the slow lane can afford to think.
    /// Settings → Brain → Helpers (medium by default).
    var effort: String { BrainRole.helpers.effort() }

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
    func start(task: String, context: String? = nil, situation: String? = nil, screenCaptures: [CompanionScreenCapture] = [], routineID: String? = nil, quiet: Bool = false) -> String {
        let task = task.trimmingCharacters(in: .whitespacesAndNewlines)
        let id = workspace.newJobID(for: task)
        let record = AgentJobRecord(id: id, title: Self.title(for: task), task: task, status: .working,
                                    startedAt: Date(), finishedAt: nil, outputs: [], note: nil)
        let folder = (try? workspace.create(record)) ?? workspace.folder(for: id)
        var job = Job(id: id, title: record.title, task: task, folder: folder, startedAt: record.startedAt)
        job.routineID = routineID
        job.helper = SubagentKind.classify(task: task, isRoutine: routineID != nil)
        job.toolRole = job.helper
        job.isQuiet = quiet
        jobs.append(job)
        if !quiet {
            onJobStarted?()
            if playsSounds { AgentSound.launch.play() }
        }
        Self.logger.info("🚀 agent job \(id, privacy: .public) · \(task, privacy: .public)")
        Task { await run(jobID: id, task: task, context: context, situation: situation, screenCaptures: screenCaptures) }
        return id
    }

    private func run(jobID: String, task: String, context: String?, situation: String? = nil, screenCaptures: [CompanionScreenCapture]) async {
        guard let folder = job(jobID)?.folder else { return }
        do {
            try await server.connect()
            let account = try await server.request("account/read", ["refreshToken": false])
            guard (account["account"] as? [String: Any])?["type"] as? String == "chatgpt" else {
                throw BrainFailure("Connect ChatGPT in Luno's settings to run agents.")
            }
            var config = try await agentThreadConfig()
            if let apps = await appsMCPServer() {
                var servers = config["mcp_servers"] as? [String: Any] ?? [:]
                servers["luno_apps"] = apps
                config["mcp_servers"] = servers
            }
            let role = job(jobID)?.toolRole ?? .research
            config = AgentToolPolicy.threadConfig(config, for: role)
            let instructions = AgentToolPolicy.instructions(for: role) + "\n\n" + AgentInstructions.developerInstructions(jobFolder: folder)
                + AgentInstructions.capabilities(connectedApps: config["mcp_servers"].flatMap { ($0 as? [String: Any])?["luno_apps"] } == nil ? [] : connectedAppNames(),
                                                 browserConnected: browser?.isConnected == true)
            let offered = AgentToolPolicy.dynamicTools(AgentTools.specs + (browser?.isConnected == true ? AgentTools.browserSpecs : []), for: role)
            let toolNames = offered.compactMap { $0["name"] as? String } + (AgentToolPolicy.allowsShell(role) ? ["shell (sandboxed)"] : [])
            let roots = AgentApprovalPolicy.safeRoots(jobFolder: folder)
            LunoLog.note(LunoLog.tools, "tools", "agent thread · sandbox workspace-write · approval on-request · network on · roots \(roots.map(\.lastPathComponent)) · tools: \(toolNames.joined(separator: ", "))")
            let started = try await server.request("thread/start", [
                "modelProvider": "openai", "cwd": folder.path, "sandbox": "workspace-write", "approvalPolicy": "on-request",
                "developerInstructions": instructions, "ephemeral": true, "config": config,
                "dynamicTools": offered,
            ], timeout: .seconds(45))
            guard let threadID = (started["thread"] as? [String: Any])?["id"] as? String else { throw BrainFailure("Codex returned no thread") }
            update(jobID) { $0.threadID = threadID; $0.activity = "Planning…" }

            var prompt = Self.prompt(task: SensitiveText.redacted(task), context: context.map(SensitiveText.redacted))
            if let abilities = capabilityBlock() { prompt = abilities + "\n\n" + prompt }
            if let situation, !situation.isEmpty { prompt = SensitiveText.redacted(situation) + "\n\n" + prompt }
            var input: [[String: Any]] = [["type": "text", "text": prompt]]
            for capture in screenCaptures {
                input.append(["type": "text", "text": capture.label])
                input.append(["type": "image", "url": "data:image/jpeg;base64," + capture.imageData.base64EncodedString()])
            }
            recordSentRequest("ChatGPT agent", instructions, prompt, screenCaptures)
            let turn = try await server.request("turn/start", [
                "threadId": threadID, "input": input, "effort": effort,
                // Network on for jobs; the user's Desktop, Documents and Downloads
                // are writable so a file can land where they asked for it.
                "sandboxPolicy": ["type": "workspaceWrite", "writableRoots": roots.map(\.path), "networkAccess": true,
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
        approvalQueue.removeAll { $0.jobID == jobID }
        approvalTimers.removeValue(forKey: jobID)?.cancel()
        if pending.method == Self.browserClickApproval {
            confirmBrowserClick(jobID, pending, approved: answer != .decline)
        } else {
            server.respond(to: pending.requestID, result: Self.response(to: pending, answer: answer))
        }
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
        approvalQueue.removeAll { $0.jobID == jobID }
        approvalTimers.removeValue(forKey: jobID)?.cancel()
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
            if let item = params["item"] as? [String: Any], item["type"] as? String == "commandExecution",
               let role = job(jobID)?.toolRole, !AgentToolPolicy.allowsShell(role) {
                // Shouldn't happen (the shell is switched off for this thread); if it does, it's logged and stopped.
                blockTool(jobID, AgentToolPolicy.shell, role: role, detail: item["command"] as? String)
                if let threadID = job(jobID)?.threadID, let turnID = job(jobID)?.turnID {
                    Task { _ = try? await server.request("turn/interrupt", ["threadId": threadID, "turnId": turnID]) }
                }
            } else if let item = params["item"] as? [String: Any], let activity = Self.activity(for: item) {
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
        let role = job(jobID)?.toolRole ?? .research
        // A shell command from a helper that has no shell: declined, whatever it is (Prompt 12I bug 3).
        if method == "item/commandExecution/requestApproval", !AgentToolPolicy.allowsShell(role) {
            blockTool(jobID, AgentToolPolicy.shell, role: role, detail: params["command"] as? String)
            server.respond(to: id, result: ["decision": "decline"])
            return
        }
        if ["item/commandExecution/requestApproval", "item/fileChange/requestApproval", "item/permissions/requestApproval"].contains(method),
           autoApprove(jobID, id, method, params) {
            return
        }
        switch method {
        case "item/tool/call":
            let tool = params["tool"] as? String
            let arguments = params["arguments"] as? [String: Any] ?? [:]
            // Only this helper's tools: anything else is refused and logged.
            if let tool, !AgentToolPolicy.allows(tool, for: role) {
                blockTool(jobID, tool, role: role, detail: nil)
                toolText(id, "Blocked: Luno's \(role.title) helper can't use \(tool). Use only your own tools.", success: false)
                return
            }
            if let tool, tool.hasPrefix("browser_") {
                runBrowserTool(jobID, requestID: id, tool: tool, arguments: arguments)
            } else if tool == "render_pdf" {
                renderPDF(jobID, requestID: id, arguments: arguments)
            } else if tool == "make_file" {
                makeFile(jobID, requestID: id, arguments: arguments)
            } else if tool == "ask_user" {
                let question = arguments["question"] as? String ?? "The agent has a question."
                let isApproval = (arguments["kind"] as? String) == "approval"
                // Prompt 12J: only a confirmation, a sign-in or a missing fact reaches the user; anything else goes back to the agent.
                let reason = (arguments["reason"] as? String) ?? (isApproval ? AskReason.confirmation.rawValue : nil)
                if case .rejected(let why) = AutonomyPolicy.review(reason: reason, question: question) {
                    LunoLog.note(LunoLog.tools, "tools", "agent ask refused: \(why)", detail: question)
                    update(jobID) { $0.activity = "Deciding without asking" }
                    toolText(id, "Not asked: \(why) \(AutonomyPolicy.replanNote) Note your choice in report.md.", success: false)
                    return
                }
                let pending = NeedsYou(requestID: id, method: method, kind: isApproval ? .approval : .question,
                                       title: isApproval ? "Approve?" : "Question", detail: question,
                                       options: arguments["options"] as? [String] ?? [], questionIDs: [], requestedPermissionsJSON: nil)
                // Demo Day: the presenter approved this one job's writes ahead of time (never sending, merging or deleting).
                if isApproval, let preApproved, preApproved(jobID, question) {
                    LunoLog.note(LunoLog.tools, "tools", "agent ask pre-approved for the demo", detail: question)
                    server.respond(to: id, result: Self.response(to: pending, answer: .approve))
                    return
                }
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
            // Codex's own question tool has no reason field: infer it, and answer "decide yourself" unless it's a sign-in or a confirmation.
            let asked = (first["question"] as? String) ?? ""
            if case .rejected = AutonomyPolicy.review(reason: AutonomyPolicy.inferredReason(for: asked)?.rawValue, question: asked) {
                var answers: [String: Any] = [:]
                for questionID in questions.compactMap({ $0["id"] as? String }) {
                    answers[questionID] = ["answers": ["Decide yourself with sensible defaults (the user's region and currency, new not used, the usual variant) and note what you assumed in report.md."]]
                }
                LunoLog.note(LunoLog.tools, "tools", "agent question answered with defaults", detail: asked)
                server.respond(to: id, result: ["answers": answers])
                return
            }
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

    /// Approvals inside the job's safe roots are answered at once; the rest
    /// get a notch card and an answer within `approvalTimeout` either way.
    private func autoApprove(_ jobID: String, _ id: CodexAppServer.RequestID, _ method: String, _ params: [String: Any]) -> Bool {
        guard let folder = job(jobID)?.folder,
              AgentApprovalPolicy.decide(method: method, params: params, roots: AgentApprovalPolicy.safeRoots(jobFolder: folder)) == .approve else { return false }
        let requested = (params["permissions"]).flatMap { try? JSONSerialization.data(withJSONObject: $0) }
        let pending = NeedsYou(requestID: id, method: method, kind: .approval, title: "", detail: "", options: [], questionIDs: [],
                               requestedPermissionsJSON: requested)
        server.respond(to: id, result: Self.response(to: pending, answer: .approve))
        LunoLog.note(LunoLog.tools, "tools", "auto-approved \(method) inside the safe folders")
        update(jobID) { $0.activity = "Allowed inside your folders" }
        return true
    }

    private func needUser(_ jobID: String, _ request: NeedsYou) {
        if request.kind == .approval { showApprovalCard(jobID, request) }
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
                // Prompt 12K: the agent hears whether the PDF is as long as the request asked (a "report" came back as one page).
                let target = LengthTarget.parse(job(jobID)?.task ?? "")
                let onePage = arguments["one_page"] as? Bool ?? false
                let short = !onePage && rendered.pageCount < target.minimumPages
                    ? " That is shorter than the request needs (\(target.reason): at least \(target.minimumPages) pages). Expand the HTML with more real substance (full paragraphs per section, tables where they help) and call render_pdf again."
                    : ""
                LunoLog.note(LunoLog.tools, "tools", "render_pdf · \(rendered.pageCount) pages · target \(target.minimumPages)–\(target.maximumPages) (\(target.reason))\(short.isEmpty ? "" : " · asked the agent to expand")")
                server.respond(to: requestID, result: ["contentItems": [["type": "inputText",
                    "text": "Wrote \(relative): \(rendered.pageCount) A4 page\(rendered.pageCount == 1 ? "" : "s").\(fit)\(short)"]], "success": true])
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

    /// A tool this helper doesn't have: refused, logged, shown on its card.
    func blockTool(_ jobID: String, _ tool: String, role: SubagentKind, detail: String?) {
        LunoLog.note(LunoLog.tools, "tools", "blocked \(tool) for the \(role.title) helper (job \(jobID))", detail: detail)
        update(jobID) {
            $0.blockedTools.append(tool)
            $0.activity = "Blocked \(tool == AgentToolPolicy.shell ? "a shell command" : tool): not a \(role.title) tool"
        }
    }

    private func finish(_ jobID: String, status: AgentJobRecord.Status, failure: String?) {
        guard let job = job(jobID), job.isRunning else { return }
        let outputs = workspace.outputs(for: jobID)
        // Where the numbers came from: the URLs the result cites.
        let cited = AgentToolPolicy.sources(in: job.summary + "\n" + ((try? String(contentsOf: job.report, encoding: .utf8)) ?? ""))
        update(jobID) {
            $0.sources = Array(cited.prefix(8))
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
        if let finished = self.job(jobID) { onJobFinished(finished) }
        Self.logger.info("🏁 agent job \(jobID, privacy: .public) \(status.rawValue, privacy: .public) · \(outputs.count) file(s) \(failure ?? "", privacy: .public)")
        if job.isQuiet { return }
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
    private static func tool(_ name: String, _ description: String, _ properties: [String: Any], required: [String] = []) -> [String: Any] {
        ["type": "function", "name": name, "description": description,
         "inputSchema": ["type": "object", "properties": properties, "required": required, "additionalProperties": false]]
    }

    private static let tabID: [String: Any] = ["type": "integer", "description": "Tab from browser_tabs or browser_open; omit for the active tab"]

    /// Chrome control through the Luno extension (declared only while it's connected).
    static let browserSpecs: [[String: Any]] = [
        tool("browser_tabs", "List the user's open Chrome tabs (tab_id, url, title).", [:]),
        tool("browser_open", "Open an http(s) URL in a new Chrome tab and wait for it to load.",
             ["url": ["type": "string"], "background": ["type": "boolean", "description": "Open without switching to it"]], required: ["url"]),
        tool("browser_read", "Read a tab as text plus its interactive elements, each with a ref like e12 to click or type into. Password fields show only that they're secret.",
             ["tab_id": tabID, "max_chars": ["type": "integer"]]),
        tool("browser_click", "Click an element by ref from the latest browser_read. Buttons that buy, send, post, delete or submit ask the user first.",
             ["tab_id": tabID, "ref": ["type": "string"]], required: ["ref"]),
        tool("browser_type", "Type text into a field by ref (replaces its contents). Never for passwords or security codes: ask the user to type those.",
             ["tab_id": tabID, "ref": ["type": "string"], "text": ["type": "string"], "submit": ["type": "boolean", "description": "Press Enter / submit the form afterwards"]],
             required: ["ref", "text"]),
        tool("browser_fill", "Fill several form fields at once. Values for checkboxes are true/false. Password fields are refused.",
             ["tab_id": tabID, "fields": ["type": "array", "items": ["type": "object", "properties": ["ref": ["type": "string"], "value": ["type": "string"]],
                                                                     "required": ["ref", "value"], "additionalProperties": false]]], required: ["fields"]),
        tool("browser_scroll", "Scroll the page.", ["tab_id": tabID, "direction": ["type": "string", "enum": ["down", "up", "top", "bottom"]]], required: ["direction"]),
    ]

    static let makeFileSpec: [String: Any] = [
        "type": "function",
        "name": "make_file",
        "description": "Write a finished file into output/ from structured content: pdf, docx (Word), pptx (PowerPoint), xlsx (Excel), csv, png (chart) or markdown. Luno renders it natively, with Hindi and Marathi fonts, tables and charts.",
        "inputSchema": [
            "type": "object",
            "properties": [
                "format": ["type": "string", "enum": FileFormat.allCases.map(\.rawValue)],
                "document_json": ["type": "string", "description": "A JSON object: {title, subtitle?, sections: [{heading?, paragraphs?, bullets?, table?: {columns, rows}}], slides?: [{title, bullets?, table?, showsChart?}], table?, chart?: {kind: bar|line|pie, title?, labels, series: [{name, values}]}, sources?}"],
                "file_name": ["type": "string", "description": "Optional file name without extension; defaults to the title"],
            ],
            "required": ["format", "document_json"],
            "additionalProperties": false,
        ],
    ]

    static let specs: [[String: Any]] = [makeFileSpec,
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
            "description": "Ask the user and wait for the answer. Allowed only for: confirmation (just before deleting files you didn't create, sending any message or email, or spending money), sign_in (a login, password or code only the user can enter), missing_fact (a fact only the user knows that can't be defaulted or found). Any other question is refused: decide yourself. One short sentence.",
            "inputSchema": [
                "type": "object",
                "properties": [
                    "reason": ["type": "string", "enum": ["confirmation", "sign_in", "missing_fact"]],
                    "question": ["type": "string", "description": "One short sentence the user can answer quickly"],
                    "kind": ["type": "string", "enum": ["question", "approval"]],
                    "options": ["type": "array", "items": ["type": "string"], "description": "Up to 4 suggested answers"],
                ],
                "required": ["reason", "question", "kind"],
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
        // "Luno routine, every morning at 9 …" works too.
        guard let agentIndex = normalized.firstIndex(where: { ["agent", "agents", "एजेंट", "routine", "routines"].contains($0) }) else { return nil }
        let lead = normalized[..<agentIndex]
        let allowedLead: Set<String> = ["luno", "luna", "loona", "lunar", "luno's", "hey", "ok", "okay", "lunu", "लूनो", "लूना"]
        guard lead.allSatisfy({ allowedLead.contains($0) }), lead.count <= 2 else { return nil }
        let task = words.dropFirst(agentIndex + 1).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: " ,.:;-–—").union(.whitespacesAndNewlines))
        return task.count >= 3 ? task : nil
    }
}

// MARK: - Browser tools

extension AgentCenter {
    static let browserClickApproval = "luno/browserClick"
    /// Clicking something that sends, pays, deletes or publishes waits for the user.
    static let riskyClickWords = #"\b(buy|pay|purchase|order|checkout|check out|place order|subscribe|donate|send|submit|post|publish|tweet|reply|delete|remove|cancel subscription|transfer|confirm|book now|sign up|unsubscribe)\b"#

    static func isRiskyClick(_ label: String) -> Bool {
        label.range(of: riskyClickWords, options: [.regularExpression, .caseInsensitive]) != nil
    }

    private func toolText(_ requestID: CodexAppServer.RequestID, _ text: String, success: Bool = true) {
        let limited = text.count > 60_000 ? String(text.prefix(60_000)) + "\n[truncated]" : text
        server.respond(to: requestID, result: ["contentItems": [["type": "inputText", "text": limited]], "success": success])
    }

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    func runBrowserTool(_ jobID: String, requestID: CodexAppServer.RequestID, tool: String, arguments: [String: Any]) {
        update(jobID) { if $0.helper != .workflow { $0.helper = .browser } }
        guard let browser, browser.isConnected else {
            toolText(requestID, "Chrome isn't connected to Luno. Tell the user to set up the Luno extension in Luno's Settings, or do the job without the browser.", success: false)
            return
        }
        let tabID = arguments["tab_id"] as? Int
        var params: [String: Any] = [:]
        if let tabID { params["tabId"] = tabID }
        let command: String
        switch tool {
        case "browser_tabs": command = "tabs.list"
        case "browser_open":
            command = "tabs.open"
            params["url"] = arguments["url"] as? String ?? ""
            params["active"] = !(arguments["background"] as? Bool ?? false)
        case "browser_read":
            command = "page.read"
            params["maxChars"] = arguments["max_chars"] as? Int ?? 20_000
        case "browser_click":
            command = "page.click"
            params["ref"] = arguments["ref"] as? String ?? ""
        case "browser_type":
            command = "page.type"
            params["ref"] = arguments["ref"] as? String ?? ""
            params["text"] = arguments["text"] as? String ?? ""
            params["submit"] = arguments["submit"] as? Bool ?? false
        case "browser_fill":
            command = "page.fill"
            params["fields"] = arguments["fields"] as? [[String: Any]] ?? []
        case "browser_scroll":
            command = "page.scroll"
            params["direction"] = arguments["direction"] as? String ?? "down"
        default:
            toolText(requestID, "Unknown browser tool \(tool)", success: false)
            return
        }
        update(jobID) { $0.activity = Self.browserActivity(tool, arguments) }
        Task {
            do {
                // Look before acting: clicks on risky buttons and form
                // submissions (other than search boxes) need the user's OK.
                if command == "page.click" {
                    let described = try await browser.send("page.describe", params)
                    let label = described["label"] as? String ?? ""
                    if Self.isRiskyClick(label) {
                        askBeforeBrowserAction(jobID, requestID: requestID, command: command, params: params,
                                               title: "Click \u{201C}\(label)\u{201D}?",
                                               detail: "The agent wants to click \u{201C}\(label)\u{201D} on \(described["url"] as? String ?? "the page"). This may send, buy, post or delete something.",
                                               spoken: "it wants to click \(label) in Chrome.")
                        return
                    }
                } else if command == "page.type", params["submit"] as? Bool == true {
                    let described = try await browser.send("page.describe", params)
                    let submit = described["submit"] as? [String: Any]
                    if submit?["search"] as? Bool != true {
                        let field = described["label"] as? String ?? "a field"
                        let button = (submit?["button"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "the form"
                        askBeforeBrowserAction(jobID, requestID: requestID, command: command, params: params,
                                               title: "Submit \u{201C}\(button)\u{201D}?",
                                               detail: "The agent typed into \u{201C}\(field)\u{201D} on \(described["url"] as? String ?? "the page") and wants to submit the form. This may send something.",
                                               spoken: "it wants to submit a form in Chrome.")
                        return
                    }
                }
                let result = try await browser.send(command, params, timeout: command == "tabs.open" ? .seconds(40) : .seconds(30))
                toolText(requestID, Self.json(result))
            } catch let error as BrowserError {
                toolText(requestID, "\(error.code): \(error.message)", success: false)
            } catch {
                toolText(requestID, error.localizedDescription, success: false)
            }
        }
    }

    private func askBeforeBrowserAction(_ jobID: String, requestID: CodexAppServer.RequestID, command: String, params: [String: Any],
                                        title: String, detail: String, spoken: String) {
        let stored = try? JSONSerialization.data(withJSONObject: ["command": command, "params": params])
        needUser(jobID, NeedsYou(requestID: requestID, method: Self.browserClickApproval, kind: .approval, title: title, detail: detail,
                                 options: [], questionIDs: [], requestedPermissionsJSON: stored, spokenSummary: spoken))
    }

    private func confirmBrowserClick(_ jobID: String, _ pending: NeedsYou, approved: Bool) {
        update(jobID) { $0.needsYou = nil; $0.status = .working; $0.activity = approved ? "Continuing in Chrome" : "Continuing without that step" }
        Task {
            let stored = pending.requestedPermissionsJSON.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            guard approved, let browser, let command = stored?["command"] as? String, let params = stored?["params"] as? [String: Any] else {
                toolText(pending.requestID, "The user said no. Don't do that; continue without it or finish and explain.", success: false)
                return
            }
            do { toolText(pending.requestID, Self.json(try await browser.send(command, params))) }
            catch { toolText(pending.requestID, error.localizedDescription, success: false) }
        }
    }

    static func browserActivity(_ tool: String, _ arguments: [String: Any]) -> String {
        switch tool {
        case "browser_open": return "Opening \(URL(string: arguments["url"] as? String ?? "")?.host ?? "a page") in Chrome"
        case "browser_read": return "Reading the page in Chrome"
        case "browser_click": return "Clicking in Chrome"
        case "browser_type", "browser_fill": return "Typing in Chrome"
        default: return "Using Chrome"
        }
    }
}

// MARK: - Approvals

extension AgentCenter {
    /// The notch card's buttons.
    func decideApproval(_ approved: Bool) {
        guard let prompt = approvalPrompt else { return }
        answer(prompt.jobID, approved ? .approve : .decline)
    }

    fileprivate func showApprovalCard(_ jobID: String, _ request: NeedsYou) {
        let title = job(jobID)?.title ?? "A background job"
        approvalQueue.removeAll { $0.jobID == jobID }
        approvalQueue.append(ApprovalPrompt(jobID: jobID, card: ConfirmationCard(
            kind: .run, appName: "Luno helper", recipientName: nil, recipientHandle: nil,
            text: String(request.detail.prefix(400)),
            detail: "\(title): \(request.title) It's outside your Desktop, Documents and Downloads.")))
        let timeout = approvalTimeout
        approvalTimers[jobID]?.cancel()
        approvalTimers[jobID] = Task { [weak self] in
            try? await Task.sleep(for: timeout)
            guard let self, !Task.isCancelled, self.job(jobID)?.needsYou?.requestID == request.requestID else { return }
            let seconds = Int(timeout.components.seconds)
            LunoLog.note(LunoLog.tools, "tools", "approval timed out after \(seconds) s: \(request.method)")
            self.answer(jobID, .decline)
            self.update(jobID) { $0.activity = "No answer in \(seconds) s, so I skipped: \(request.title)" }
            self.speak("\(Self.spokenName(title)): nobody answered in \(seconds) seconds, so I skipped that and carried on.")
        }
    }
}

/// Which Codex approval requests are safe to answer without asking.
nonisolated enum AgentApprovalPolicy {
    enum Decision: Equatable { case approve, ask }

    /// The job folder plus the user's Desktop, Documents and Downloads.
    static func safeRoots(jobFolder: URL, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        [jobFolder] + ["Desktop", "Documents", "Downloads"].map { home.appendingPathComponent($0, isDirectory: true) }
    }

    static func isInside(_ path: String, roots: [URL]) -> Bool {
        let expanded = (path as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return false }
        let target = URL(fileURLWithPath: expanded).standardizedFileURL.path
        return roots.contains { root in
            let base = root.standardizedFileURL.path
            return target == base || target.hasPrefix(base.hasSuffix("/") ? base : base + "/")
        }
    }

    /// Commands that are never waved through, wherever they run.
    static let riskyCommand = #"(^|[\s;&|(])(sudo|su|chmod|chown|launchctl|defaults\s+write|ssh|scp|rsync|git\s+push|osascript|killall|kill|shutdown|reboot|diskutil|mkfs|dd|security|networksetup|pmset|crontab|open)\b|rm\s+-[a-z]*r[a-z]*\s+(/|~|\$HOME)(\s|$)|curl[^|]*\|\s*(ba|z)?sh|wget[^|]*\|\s*(ba|z)?sh"#

    static func decide(method: String, params: [String: Any], roots: [URL]) -> Decision {
        switch method {
        case "item/commandExecution/requestApproval":
            let command = (params["command"] as? String) ?? (params["command"] as? [String])?.joined(separator: " ")
            guard let command, let cwd = params["cwd"] as? String, isInside(cwd, roots: roots),
                  command.range(of: riskyCommand, options: [.regularExpression, .caseInsensitive]) == nil else { return .ask }
            // Absolute paths in the command must stay inside the safe folders too.
            let paths = command.split(whereSeparator: { $0 == " " || $0 == "\"" || $0 == "'" || $0 == "=" })
                .map(String.init).filter { $0.hasPrefix("/") || $0.hasPrefix("~") }
            return paths.allSatisfy { isInside($0, roots: roots) || ["/dev/null", "/tmp", "/usr/bin/env"].contains($0) } ? .approve : .ask
        case "item/fileChange/requestApproval":
            guard let root = params["grantRoot"] as? String else { return .ask }
            return isInside(root, roots: roots) ? .approve : .ask
        case "item/permissions/requestApproval":
            guard let permissions = params["permissions"] as? [String: Any] else { return .ask }
            // Network is on for jobs anyway; file access only inside the safe folders.
            let paths = strings(in: permissions).filter { $0.hasPrefix("/") || $0.hasPrefix("~") }
            let onlyNetworkOrFiles = Set(permissions.keys).isSubset(of: ["network", "fileSystem", "filesystem", "file_system"])
            return onlyNetworkOrFiles && paths.allSatisfy { isInside($0, roots: roots) } ? .approve : .ask
        default:
            return .ask
        }
    }

    private static func strings(in value: Any) -> [String] {
        if let text = value as? String { return [text] }
        if let list = value as? [Any] { return list.flatMap(strings(in:)) }
        if let object = value as? [String: Any] { return object.values.flatMap(strings(in:)) }
        return []
    }
}

// MARK: - make_file

extension AgentCenter {
    fileprivate func makeFile(_ jobID: String, requestID: CodexAppServer.RequestID, arguments: [String: Any]) {
        guard let folder = job(jobID)?.folder else { return }
        update(jobID) { $0.activity = "Making the file" }
        Task {
            do {
                guard let format = (arguments["format"] as? String).flatMap(FileFormat.init(rawValue:)) else { throw BrainFailure("Unknown format") }
                let document = try LunoDocument.parse(arguments["document_json"] as? String ?? "")
                let output = folder.appendingPathComponent("output", isDirectory: true)
                try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
                let name = (arguments["file_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? document.title
                let url = FileMaker.uniqueURL(in: output, name: name, fileExtension: format.fileExtension)
                try await FileMaker.write(document, format: format, to: url)
                server.respond(to: requestID, result: ["contentItems": [["type": "inputText", "text": "Wrote output/\(url.lastPathComponent)"]], "success": true])
            } catch {
                server.respond(to: requestID, result: ["contentItems": [["type": "inputText", "text": "make_file failed: \(error.localizedDescription)"]], "success": false])
            }
        }
    }
}
