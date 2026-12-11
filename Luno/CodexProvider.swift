import AppKit
import Combine

@MainActor
final class CodexProvider: ObservableObject, LLMProvider {
    let displayName = BrainProviderID.codex.rawValue
    var onSend: (String, LunoBrainRequest) -> Void = { _, _ in }
    @Published private(set) var accountStatus = "Connect ChatGPT"
    @Published private(set) var connecting = false
    private let server = CodexAppServer()
    private var prepared: Task<String, Error>?
    private var preparationID = UUID()
    private var voiceModel: String?
    /// The strongest vision model in the catalog: planning, acting and writing documents (Prompt 12K).
    /// Before 12K every computer-task step ran on the fast voice model.
    private var strongModel: String?
    @Published private(set) var loginID: String?
    private var threadConfig: [String: Any]?
    private var streams: [String: AsyncThrowingStream<String, Error>.Continuation] = [:]
    private var commentaryItems: [String: String] = [:]
    private var activeTurns: [String: String] = [:]
    private var watchdogs: [String: Task<Void, Never>] = [:]

    private let openLoginURL: (URL) -> Bool

    init(openLoginURL: @escaping (URL) -> Bool = { NSWorkspace.shared.open($0) }) {
        self.openLoginURL = openLoginURL
        server.onNotification = { [weak self] in self?.handle($0, $1) }
        server.onDisconnect = { [weak self] in
            guard let self else { return }
            prepared?.cancel()
            prepared = nil
            voiceModel = nil
            strongModel = nil
            threadConfig = nil
            loginID = nil
            connecting = false
            accountStatus = "Connect ChatGPT"
            for thread in Array(streams.keys) { finish(thread, error: BrainFailure("Codex disconnected")) }
        }
        server.onUnexpectedExit = { [weak self] in self?.superviseRestart() }
    }

    /// Unexpected Codex exits, for the restart policy and the debug panel.
    private(set) var helperDeaths: [Date] = []
    private var restartTask: Task<Void, Never>?
    let restartPolicy = HelperRestartPolicy()

    /// The helper died by itself: bring it back in the background so the next
    /// question doesn't pay for the cold start, without touching the app.
    private func superviseRestart() {
        let now = Date()
        helperDeaths = helperDeaths.filter { now.timeIntervalSince($0) < restartPolicy.window } + [now]
        guard let delay = restartPolicy.delay(afterDeaths: helperDeaths, now: now) else {
            LunoLog.note(LunoLog.codex, "codex-rpc", "Codex keeps exiting; not restarting it until the next question")
            return
        }
        LunoLog.note(LunoLog.codex, "codex-rpc", "Codex exited unexpectedly; restarting in \(delay)")
        restartTask?.cancel()
        restartTask = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, !Task.isCancelled else { return }
            try? await server.connect()
        }
    }

    func connectChatGPT() async {
        guard !connecting else { return }
        connecting = true
        do {
            try await server.connect()
            if try await hasChatGPTAccount() { connecting = false; return }
            let login = try await server.request("account/login/start", ["type": "chatgpt"])
            guard let id = login["loginId"] as? String, let address = login["authUrl"] as? String,
                  let url = URL(string: address), url.scheme == "https" else { throw BrainFailure("Invalid Codex sign-in response") }
            loginID = id
            guard openLoginURL(url) else {
                await cancelLogin()
                throw BrainFailure("Could not open the sign-in page")
            }
            accountStatus = "Waiting for browser sign-in"
        } catch {
            accountStatus = error.localizedDescription
            connecting = false
        }
    }

    func cancelLogin() async {
        guard let loginID else { return }
        do {
            _ = try await server.request("account/login/cancel", ["loginId": loginID])
            if self.loginID == loginID {
                self.loginID = nil
                connecting = false
                accountStatus = "Connect ChatGPT"
            }
        } catch {
            self.loginID = nil
            connecting = false
            accountStatus = error.localizedDescription
        }
    }

    private func hasChatGPTAccount() async throws -> Bool {
        let result = try await server.request("account/read", ["refreshToken": false])
        let signedIn = (result["account"] as? [String: Any])?["type"] as? String == "chatgpt"
        if !connecting || signedIn { accountStatus = signedIn ? "ChatGPT connected" : "Connect ChatGPT" }
        return signedIn
    }

    private func prepareThread(instructions: String = LunoBrainRequest.voiceInstructions, strongest: Bool = false) async throws -> String {
        try await server.connect()
        guard try await hasChatGPTAccount() else { throw BrainFailure("Connect ChatGPT in Settings") }
        if voiceModel == nil || strongModel == nil {
            let catalog = try await server.request("model/list", ["limit": 100])
            let entries = (catalog["data"] as? [[String: Any]] ?? []).filter { model in
                let vision = model["inputModalities"] as? [String] ?? []
                let efforts = model["supportedReasoningEfforts"] as? [[String: Any]] ?? []
                return vision.contains("image") && efforts.contains { $0["reasoningEffort"] as? String == "low" }
            }
            let models = entries.compactMap { $0["model"] as? String }
            let preferred = ["gpt-6.2-sol", "gpt-5.4-mini", "gpt-5.3-codex"]
            guard let selected = preferred.first(where: models.contains) ?? models.first else { throw BrainFailure("No vision model with low reasoning effort is available") }
            voiceModel = selected
            strongModel = Self.strongest(in: entries) ?? selected
            LunoLog.note(LunoLog.lane, "lane", "codex models · voice \(selected) · planning and documents \(strongModel ?? selected)")
        }
        if threadConfig == nil {
            // Inherit Codex's managed login while removing configured MCP tools
            // from the voice thread. The app never reads the user's config or tokens.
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
            threadConfig = ["mcp_servers": servers, "project_doc_max_bytes": 0]
        }
        guard let voiceModel else { throw BrainFailure("Codex has no voice model yet") }
        let model = strongest ? (strongModel ?? voiceModel) : voiceModel
        let result = try await server.request("thread/start", ["model": model, "modelProvider": "openai",
            "baseInstructions": instructions, "cwd": server.directory.path,
            "ephemeral": true, "sandbox": "read-only", "approvalPolicy": "never", "environments": [],
            "selectedCapabilityRoots": [], "config": threadConfig ?? [:]])
        guard let thread = (result["thread"] as? [String: Any])?["id"] as? String else { throw BrainFailure("Codex returned no thread") }
        return thread
    }

    /// The catalog's default model when it reads images, else the first that isn't a small variant.
    nonisolated static func strongest(in entries: [[String: Any]]) -> String? {
        let small = ["mini", "nano", "lite", "spark", "flash"]
        let names = entries.compactMap { $0["model"] as? String }
        if let preferredDefault = entries.first(where: { $0["isDefault"] as? Bool == true })?["model"] as? String { return preferredDefault }
        return names.first { name in !small.contains { name.lowercased().contains($0) } } ?? names.first
    }

    private func preparation() -> Task<String, Error> {
        if let prepared { return prepared }
        preparationID = UUID()
        let task = Task { try await prepareThread() }
        prepared = task
        return task
    }

    func warmUp() async throws {
        let task = preparation()
        let id = preparationID
        do { _ = try await task.value } catch {
            if preparationID == id { prepared = nil }
            throw error
        }
    }

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { output in
            let task = Task {
                do {
                    let thread: String
                    if request.usesCustomInstructions || request.wantsStrongestModel {
                        thread = try await prepareThread(instructions: request.instructions, strongest: request.wantsStrongestModel)
                    } else {
                        let preparation = preparation()
                        prepared = nil
                        thread = try await preparation.value
                    }
                    defer {
                        commentaryItems.removeValue(forKey: thread)
                        streams.removeValue(forKey: thread)
                        watchdogs.removeValue(forKey: thread)?.cancel()
                        let turn = activeTurns.removeValue(forKey: thread)
                        Task {
                            if let turn { _ = try? await server.request("turn/interrupt", ["threadId": thread, "turnId": turn]) }
                            _ = try? await server.request("thread/unsubscribe", ["threadId": thread])
                        }
                    }
                    try Task.checkCancellation()
                    // Subscribe before turn/start: stdout may deliver deltas or
                    // even turn/completed before the request's caller resumes.
                    let (events, continuation) = AsyncThrowingStream<String, Error>.makeStream()
                    streams[thread] = continuation
                    armWatchdog(thread)
                    // Wait for the start acknowledgment even on barge-in so
                    // cleanup has a turn ID to interrupt on the server.
                    let model = request.wantsStrongestModel ? (strongModel ?? voiceModel ?? "?") : (voiceModel ?? "?")
                    LunoLog.note(LunoLog.lane, "lane", "codex turn · \(request.limitsSummary(model: model))")
                    let start = Task {
                        onSend(displayName, request)
                        let result = try await server.request("turn/start", ["threadId": thread, "effort": request.effort, "input": input(for: request)])
                        return (result["turn"] as? [String: Any])?["id"] as? String
                    }
                    let startedTurn = try await start.value
                    if streams[thread] != nil, let startedTurn { activeTurns[thread] = startedTurn }
                    for try await delta in events { try Task.checkCancellation(); output.yield(delta) }
                    try Task.checkCancellation()
                    output.finish()
                } catch { output.finish(throwing: error) }
            }
            output.onTermination = { _ in task.cancel() }
        }
    }

    private func input(for request: LunoBrainRequest) -> [[String: Any]] {
        var items: [[String: Any]] = []
        if !request.conversationHistory.isEmpty {
            let exchanges = request.conversationHistory.map { ["question": $0.userTranscript, "answer": $0.assistantResponse] }
            if let history = try? JSONSerialization.data(withJSONObject: exchanges) {
                items.append(["type": "text", "text": "Previous conversation:\n" + String(decoding: history, as: UTF8.self)])
            }
        }
        for capture in request.screenCaptures {
            items.append(["type": "text", "text": capture.label])
            items.append(["type": "image", "url": "data:image/jpeg;base64," + capture.imageData.base64EncodedString()])
        }
        items.append(["type": "text", "text": request.question])
        return items
    }

    private func handle(_ method: String, _ params: [String: Any]) {
        if method == "account/login/completed", let id = params["loginId"] as? String, id == loginID {
            loginID = nil
            connecting = false
            accountStatus = params["success"] as? Bool == true ? "ChatGPT connected" : "Sign-in did not finish"
            return
        }
        if method == "account/updated" {
            accountStatus = params["authMode"] as? String == "chatgpt" ? "ChatGPT connected" : "Connect ChatGPT"
            return
        }
        guard let thread = params["threadId"] as? String, let stream = streams[thread] else { return }
        switch method {
        case "turn/started":
            activeTurns[thread] = (params["turn"] as? [String: Any])?["id"] as? String
        case "item/started":
            if let item = params["item"] as? [String: Any], item["phase"] as? String == "commentary" {
                commentaryItems[thread] = item["id"] as? String
            }
        case "item/agentMessage/delta":
            if let ignored = commentaryItems[thread], ignored == params["itemId"] as? String { return }
            if let delta = params["delta"] as? String { armWatchdog(thread); stream.yield(delta) }
        case "turn/completed":
            let turn = params["turn"] as? [String: Any]
            activeTurns.removeValue(forKey: thread)
            finish(thread, error: turn?["status"] as? String == "completed" ? nil : BrainFailure("ChatGPT could not finish the turn"))
        case "error" where params["willRetry"] as? Bool != true:
            finish(thread, error: BrainFailure("ChatGPT returned an error or reached a limit"))
        default: break
        }
    }

    private func armWatchdog(_ thread: String) {
        watchdogs[thread]?.cancel()
        watchdogs[thread] = Task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { finish(thread, error: BrainFailure("ChatGPT stopped streaming")) }
        }
    }

    private func finish(_ thread: String, error: Error?) {
        watchdogs.removeValue(forKey: thread)?.cancel()
        streams.removeValue(forKey: thread)?.finish(throwing: error)
    }

    func close() { server.close() }
}
