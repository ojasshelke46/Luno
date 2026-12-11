//
//  DemoServices.swift
//  Luno
//
//  What the Demo Day run reaches outside itself: GitHub through the local
//  gh CLI (the presenter's own sign-in), Gmail, Calendar and Notion through
//  the Worker's Composio relay (no key in the app), the stage apps (Terminal,
//  Chrome tabs, Preview) and text on screen (Vision OCR). Every call has a
//  deadline; a beat that misses one plays its fallback instead.
//

import AppKit
import Foundation
import ScreenCaptureKit

// MARK: - Deadlines

nonisolated struct DemoTimeout: LocalizedError, Sendable {
    let what: String
    var errorDescription: String? { "\(what) took too long" }
}

/// Runs `operation`, or throws `DemoTimeout` after `seconds`.
nonisolated func withDeadline<T: Sendable>(_ seconds: Double, _ what: String, _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw DemoTimeout(what: what)
        }
        guard let first = try await group.next() else { throw DemoTimeout(what: what) }
        group.cancelAll()
        return first
    }
}

// MARK: - Shell (gh, git, go)

nonisolated enum DemoShell {
    struct Result: Sendable {
        var status: Int32
        var output: String
        var error: String
        var succeeded: Bool { status == 0 }
    }

    /// Apps launched from Finder don't get Homebrew's PATH.
    static let searchPaths = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]

    static func executable(_ name: String) -> String? {
        searchPaths.map { "\($0)/\(name)" }.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func run(_ tool: String, _ arguments: [String], in directory: URL? = nil, timeout: Double = 30) async -> Result {
        guard let path = executable(tool) else { return Result(status: 127, output: "", error: "\(tool) isn't installed") }
        return await run(path: path, arguments, in: directory, timeout: timeout)
    }

    static func run(path: String, _ arguments: [String], in directory: URL? = nil, timeout: Double = 30) async -> Result {
        guard FileManager.default.isExecutableFile(atPath: path) else { return Result(status: 127, output: "", error: "\(path) isn't there") }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Result, Never>) in
            launch(path, arguments, directory: directory, timeout: timeout) { continuation.resume(returning: $0) }
        }
    }

    private static func launch(_ path: String, _ arguments: [String], directory: URL?, timeout: Double, completion: @escaping @Sendable (Result) -> Void) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        if let directory { process.currentDirectoryURL = directory }
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = (searchPaths + [environment["PATH"] ?? ""]).joined(separator: ":")
        environment["GH_PROMPT_DISABLED"] = "1"
        environment["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = environment
        let output = Pipe(), error = Pipe()
        process.standardOutput = output
        process.standardError = error
        let box = DemoOutputBox()
        output.fileHandleForReading.readabilityHandler = { handle in box.append(handle.availableData, error: false) }
        error.fileHandleForReading.readabilityHandler = { handle in box.append(handle.availableData, error: true) }
        process.terminationHandler = { finished in
            output.fileHandleForReading.readabilityHandler = nil
            error.fileHandleForReading.readabilityHandler = nil
            box.append(output.fileHandleForReading.readDataToEndOfFile(), error: false)
            box.append(error.fileHandleForReading.readDataToEndOfFile(), error: true)
            completion(Result(status: finished.terminationStatus, output: box.output, error: box.error))
        }
        do { try process.run() } catch {
            completion(Result(status: 126, output: "", error: error.localizedDescription))
            return
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
            if process.isRunning { process.terminate() }
        }
    }
}

nonisolated final class DemoOutputBox: @unchecked Sendable {
    private let lock = NSLock()
    private var outputData = Data(), errorData = Data()
    func append(_ data: Data, error: Bool) {
        lock.withLock { if error { errorData.append(data) } else { outputData.append(data) } }
    }
    var output: String { lock.withLock { String(decoding: outputData, as: UTF8.self) } }
    var error: String { lock.withLock { String(decoding: errorData, as: UTF8.self) } }
}

// MARK: - GitHub (gh)

nonisolated enum DemoGitHub {
    struct Commit: Equatable, Sendable { var message: String; var date: String }

    static func ping(timeout: Double = 2) async -> Bool {
        await DemoShell.run("gh", ["api", "rate_limit", "--jq", ".rate.remaining"], timeout: timeout).succeeded
    }

    static func headSHA(repo: String, number: Int) async throws -> String {
        let result = await DemoShell.run("gh", ["pr", "view", String(number), "-R", repo, "--json", "headRefOid", "--jq", ".headRefOid"])
        let sha = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard result.succeeded, !sha.isEmpty else { throw DemoError("gh couldn't read PR #\(number): \(result.error.prefix(160))") }
        return sha
    }

    /// A review comment on one line of the PR's diff. Returns the comment's id (for reset).
    static func comment(repo: String, number: Int, path: String, line: Int, body: String) async throws -> String {
        let sha = try await headSHA(repo: repo, number: number)
        let result = await DemoShell.run("gh", ["api", "-X", "POST", "repos/\(repo)/pulls/\(number)/comments",
                                                "-f", "body=\(body)", "-f", "commit_id=\(sha)", "-f", "path=\(path)",
                                                "-F", "line=\(line)", "-f", "side=RIGHT", "--jq", ".id"])
        guard result.succeeded else { throw DemoError("gh couldn't comment: \(result.error.prefix(200))") }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func addLabel(repo: String, number: Int, label: String) async throws {
        let result = await DemoShell.run("gh", ["pr", "edit", String(number), "-R", repo, "--add-label", label])
        guard result.succeeded else { throw DemoError("gh couldn't label: \(result.error.prefix(200))") }
    }

    static func recentCommits(repo: String, count: Int = 10) async throws -> [Commit] {
        let result = await DemoShell.run("gh", ["api", "repos/\(repo)/commits?per_page=\(count)", "--jq",
                                                ".[] | [.commit.message, .commit.committer.date] | @tsv"])
        guard result.succeeded else { throw DemoError("gh couldn't read commits: \(result.error.prefix(200))") }
        return result.output.split(separator: "\n").compactMap { row in
            let fields = row.split(separator: "\t", omittingEmptySubsequences: false)
            guard fields.count >= 2 else { return nil }
            return Commit(message: String(fields[0]).components(separatedBy: "\\n").first ?? "", date: String(fields[1]))
        }
    }

    struct PullRequest: Equatable, Sendable { var number: Int; var url: String; var state: String; var merged: Bool }

    static func pullRequest(repo: String, number: Int) async throws -> PullRequest {
        let result = await DemoShell.run("gh", ["pr", "view", String(number), "-R", repo, "--json", "number,url,state,mergedAt",
                                                "--jq", "[.number, .url, .state, (.mergedAt // \"\")] | @tsv"], timeout: 5)
        let fields = result.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t", omittingEmptySubsequences: false)
        guard result.succeeded, fields.count >= 3, let parsed = Int(fields[0]) else { throw DemoError("gh couldn't read PR #\(number)") }
        return PullRequest(number: parsed, url: String(fields[1]), state: String(fields[2]), merged: fields.count > 3 && !fields[3].isEmpty)
    }

    /// The open PR from `head` (a branch name), if any.
    static func openPullRequest(repo: String, head: String) async -> PullRequest? {
        let result = await DemoShell.run("gh", ["pr", "list", "-R", repo, "--head", head, "--state", "open", "--json", "number,url",
                                                "--jq", ".[0] | [.number, .url] | @tsv"])
        let fields = result.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\t")
        guard result.succeeded, fields.count == 2, let number = Int(fields[0]) else { return nil }
        return PullRequest(number: number, url: String(fields[1]), state: "OPEN", merged: false)
    }

    static func createPullRequest(repo: String, base: String, head: String, title: String, body: String) async throws -> PullRequest {
        let result = await DemoShell.run("gh", ["pr", "create", "-R", repo, "--base", base, "--head", head, "--title", title, "--body", body])
        let url = result.output.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").last.map(String.init) ?? ""
        guard result.succeeded, let number = Int(url.split(separator: "/").last ?? "") else {
            throw DemoError("gh couldn't open the PR: \(result.error.prefix(200))")
        }
        return PullRequest(number: number, url: url, state: "OPEN", merged: false)
    }
}

// MARK: - Composio (through the Worker's /mcp relay)

@MainActor
final class DemoComposio {
    private let backend: BackendClient
    private var sessionID: String?
    private var toolNames: Set<String> = []
    private var nextID = 1
    var multiExecuteTool = "COMPOSIO_MULTI_EXECUTE_TOOL"

    init(backend: BackendClient) { self.backend = backend }

    private func rpc(_ method: String, _ params: [String: Any], timeout: Double) async throws -> [String: Any] {
        var message: [String: Any] = ["jsonrpc": "2.0", "method": method, "params": params]
        let isNotification = method.hasPrefix("notifications/")
        if !isNotification { message["id"] = nextID; nextID += 1 }
        let body = try JSONSerialization.data(withJSONObject: message)
        var headers = ["Accept": "application/json, text/event-stream", "Content-Type": "application/json"]
        if let sessionID { headers["Mcp-Session-Id"] = sessionID }
        let backend = self.backend
        let (data, response) = try await withDeadline(timeout, "Composio") { [headers] in
            try await backend.sendAuthorized(path: "/mcp", method: "POST", jsonBody: body, extraHeaders: headers)
        }
        if let session = response.value(forHTTPHeaderField: "Mcp-Session-Id") { sessionID = session }
        if isNotification { return [:] }
        guard let reply = Self.decode(data) else { throw DemoError("Composio sent an unreadable reply") }
        if let error = reply["error"] as? [String: Any] { throw DemoError("Composio: \(error["message"] as? String ?? "error")") }
        return reply["result"] as? [String: Any] ?? [:]
    }

    /// The JSON-RPC reply, from plain JSON or the last `data:` line of an SSE body.
    nonisolated static func decode(_ data: Data) -> [String: Any]? {
        if let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] { return object }
        let text = String(decoding: data, as: UTF8.self)
        for line in text.split(separator: "\n").reversed() where line.hasPrefix("data:") {
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            if let object = try? JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any] { return object }
        }
        return nil
    }

    /// Opens the MCP session and learns the tool names. Doubles as the 2 s network check.
    func connect(timeout: Double = 6) async throws {
        if sessionID != nil, !toolNames.isEmpty { return }
        _ = try await rpc("initialize", ["protocolVersion": "2025-03-26", "capabilities": [:],
                                         "clientInfo": ["name": "luno-demo", "version": "1"]], timeout: timeout)
        _ = try? await rpc("notifications/initialized", [:], timeout: timeout)
        let listed = try await rpc("tools/list", [:], timeout: timeout)
        toolNames = Set((listed["tools"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String })
    }

    func ping(timeout: Double = 2) async -> Bool {
        do {
            if sessionID == nil { try await connect(timeout: timeout) } else { _ = try await rpc("tools/list", [:], timeout: timeout) }
            return true
        } catch { return false }
    }

    /// Calls one Composio tool by slug and returns its result as JSON (best effort).
    func call(_ slug: String, _ arguments: [String: Any], timeout: Double = 20) async throws -> JSONValue {
        try await connect()
        let result: [String: Any]
        if toolNames.contains(slug) {
            result = try await rpc("tools/call", ["name": slug, "arguments": arguments], timeout: timeout)
        } else {
            result = try await rpc("tools/call", ["name": multiExecuteTool, "arguments": [
                "tools": [["tool_slug": slug, "arguments": arguments]], "sync_response_to_workbench": false,
                "thought": "Luno demo step", "current_step": "DEMO",
            ]], timeout: timeout)
        }
        if (result["isError"] as? Bool) == true { throw DemoError("\(slug) failed: \(DemoJSON.failureReason(in: Self.text(of: result)))") }
        let text = Self.text(of: result)
        return JSONValue.parse(text) ?? .string(text)
    }

    nonisolated static func text(of result: [String: Any]) -> String {
        (result["content"] as? [[String: Any]] ?? []).compactMap { $0["text"] as? String }.joined(separator: "\n")
    }
}

// MARK: - Reading Composio results

nonisolated enum DemoJSON {
    /// What a failed tool call actually said. Composio nests the reason (`message` or `error`) a few levels
    /// down in a JSON envelope, and the checklist only has room for a line, so the envelope is dropped.
    static func failureReason(in text: String) -> String {
        if let parsed = JSONValue.parse(text) {
            for key in ["message", "error"] {
                let reasons = all(key, in: parsed).compactMap { value -> String? in
                    if case .string(let reason) = value, !reason.isEmpty { return reason }
                    return nil
                }
                if let reason = reasons.first { return String(reason.prefix(300)) }
            }
        }
        return String(text.prefix(200))
    }

    /// Every value under `key`, anywhere in the tree (Composio wraps results differently per tool).
    static func all(_ key: String, in value: JSONValue) -> [JSONValue] {
        switch value {
        case .object(let object):
            return (object[key].map { [$0] } ?? []) + object.values.flatMap { all(key, in: $0) }
        case .array(let items):
            return items.flatMap { all(key, in: $0) }
        default:
            return []
        }
    }

    static func firstString(_ key: String, in value: JSONValue) -> String? {
        for found in all(key, in: value) { if case .string(let text) = found, !text.isEmpty { return text } }
        return nil
    }

    static func firstNumber(_ key: String, in value: JSONValue) -> Double? { all(key, in: value).compactMap(\.double).first }

    /// The message objects in a Gmail fetch result.
    static func messages(in value: JSONValue) -> [[String: JSONValue]] {
        for key in ["messages", "emails", "data"] {
            for found in all(key, in: value) {
                if case .array(let items) = found {
                    let objects = items.compactMap { if case .object(let object) = $0 { object } else { nil } }
                    if !objects.isEmpty { return objects }
                }
            }
        }
        return []
    }
}

// MARK: - Stage apps

@MainActor
enum DemoStageApps {
    @discardableResult
    static func runAppleScript(_ source: String) -> String? {
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        if let error { LunoLog.note(LunoLog.controller, "demo", "AppleScript failed", detail: "\(error)") }
        return error == nil ? (result?.stringValue ?? "") : nil
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }

    /// AppleScript through osascript, off the main thread (NSAppleScript blocked it for 100 ms and more mid-beat).
    static func runAppleScriptOffMain(_ source: String, timeout: Double = 8) async -> String? {
        let result = await DemoShell.run(path: "/usr/bin/osascript", ["-e", source], timeout: timeout)
        return result.succeeded ? result.output.trimmingCharacters(in: .whitespacesAndNewlines) : nil
    }

    /// Brings Chrome forward on the tab whose URL starts with `prefix`, opening `url` in a new tab if there's none.
    @discardableResult
    static func showChromeTab(url: String, matching prefix: String? = nil) async -> Bool {
        let match = escaped(prefix ?? url)
        let script = """
        tell application "Google Chrome"
            activate
            if (count of windows) is 0 then make new window
            repeat with w in windows
                set i to 0
                repeat with t in tabs of w
                    set i to i + 1
                    if URL of t starts with "\(match)" then
                        set active tab index of w to i
                        set index of w to 1
                        return "found"
                    end if
                end repeat
            end repeat
            tell front window to make new tab with properties {URL:"\(escaped(url))"}
            return "opened"
        end tell
        """
        if await runAppleScriptOffMain(script) != nil { return true }
        // No Automation permission for Chrome: open the page the plain way (a new tab), which needs none.
        guard let page = URL(string: url) else { return false }
        open([page], with: "/Applications/Google Chrome.app")
        return true
    }

    /// NSWorkspace calls its completion on a background queue, so the call is made outside the main actor.
    nonisolated static func open(_ items: [URL], with appPath: String) {
        guard FileManager.default.fileExists(atPath: appPath) else {
            for item in items { NSWorkspace.shared.open(item) }
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.open(items, withApplicationAt: URL(fileURLWithPath: appPath), configuration: configuration, completionHandler: nil)
    }

    /// The Terminal window running crashy_api, in front.
    /// The crash on screen: the existing crashy_api Terminal window, else a new one running the crash
    /// (opening crash.sh with Terminal needs no Automation permission).
    @discardableResult
    static func showTerminal(title: String = "crashy_api") async -> Bool {
        if await findTerminal(title: title) == "found" { return true }
        guard let script = DemoPaths.folder?.appendingPathComponent("fixtures/crashy_api/crash.sh"),
              FileManager.default.fileExists(atPath: script.path) else { return false }
        open([script], with: "/System/Applications/Utilities/Terminal.app")
        return true
    }

    private static func findTerminal(title: String) async -> String? {
        await runAppleScriptOffMain("""
        tell application "Terminal"
            activate
            repeat with w in windows
                if custom title of w is "\(escaped(title))" or name of w contains "\(escaped(title))" then
                    set index of w to 1
                    return "found"
                end if
            end repeat
            return "none"
        end tell
        """)
    }

    @discardableResult
    static func showInPreview(_ file: URL) -> Bool {
        guard FileManager.default.fileExists(atPath: file.path) else { return false }
        openInPreview(file)
        return true
    }

    /// NSWorkspace calls the completion on a background queue, so the call is made outside the main actor.
    nonisolated private static func openInPreview(_ file: URL) {
        NSWorkspace.shared.open([file], withApplicationAt: URL(fileURLWithPath: "/System/Applications/Preview.app"),
                                configuration: NSWorkspace.OpenConfiguration(), completionHandler: nil)
    }

    /// Scrolls the front window down a little at a time (the Notion notes).
    static func scrollSlowly(steps: Int = 12, pixels: Int32 = -60, interval: Duration = .milliseconds(220)) async {
        for _ in 0..<steps {
            if let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: pixels, wheel2: 0, wheel3: 0) {
                event.location = CGPoint(x: (NSScreen.main?.frame.midX ?? 600), y: (NSScreen.main?.frame.midY ?? 400))
                event.post(tap: .cghidEventTap)
            }
            try? await Task.sleep(for: interval)
        }
    }
}

// MARK: - Text on screen

@MainActor
enum DemoScreenText {
    /// Where `pattern` (a regular expression) appears on the main screen, in AppKit global coordinates
    /// (bottom-left origin). The stage overlay is left out of the capture.
    static func find(_ pattern: String, excludingWindowNumbers: [Int] = []) async -> CGRect? {
        guard let screen = NSScreen.screens.first,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first(where: { $0.displayID == (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) }) ?? content.displays.first
        else { return nil }
        let excluded = content.windows.filter { excludingWindowNumbers.contains(Int($0.windowID)) || $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingWindows: excluded)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        configuration.showsCursor = false
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }
        // Vision takes 100 ms and more: off the main thread, so the stage keeps moving.
        let size = screen.frame.size
        let candidates = await Task.detached(priority: .userInitiated) { () -> [PointingCandidate] in
            (try? ScreenTextLocator.candidates(in: image, imageFrame: CGRect(origin: .zero, size: size))) ?? []
        }.value
        guard let hit = candidates.first(where: { candidate in candidate.texts.contains { $0.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil } }) else { return nil }
        // Top-left display points → AppKit global (bottom-left origin).
        return CGRect(x: screen.frame.minX + hit.frame.minX, y: screen.frame.maxY - hit.frame.maxY, width: hit.frame.width, height: hit.frame.height)
    }
}
