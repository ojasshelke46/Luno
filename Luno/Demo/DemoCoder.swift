//
//  DemoCoder.swift
//  Luno
//
//  Demo Day's Coder: starts silently when the run begins. A Codex thread
//  works in its own git worktree of the bug branch, finds why the notch
//  stutters when three or more helpers launch, and fixes it. Luno then
//  builds the change (compile only, never launched), commits it to a new
//  branch and opens a pull request into the bug branch. It never merges.
//  If no PR exists by the deadline, the backup PR opened at prewarm is used
//  and the closing line says so.
//

import Foundation

@MainActor
final class DemoCoder {
    enum Outcome: Equatable {
        case live(DemoGitHub.PullRequest)
        case backup(DemoGitHub.PullRequest)
        case none(String)
    }

    struct Settings {
        var repoRoot: URL
        var repo: String          // owner/name
        var bugBranch: String
        var backupBranch: String
        var branchPrefix: String
        var title: String
    }

    private(set) var status = "idle"
    private(set) var liveRequest: DemoGitHub.PullRequest?
    private(set) var backupRequest: DemoGitHub.PullRequest?
    private(set) var cause = ""
    private var server: CodexAppServer?
    private var task: Task<Void, Never>?
    var onStatus: (String) -> Void = { _ in }

    var worktree: URL { settings.repoRoot.appendingPathComponent("demo/.work/coder", isDirectory: true) }
    private var derivedData: URL { settings.repoRoot.appendingPathComponent("demo/.work/coder-build", isDirectory: true) }
    let settings: Settings

    init(settings: Settings) { self.settings = settings }

    private func note(_ text: String) {
        status = text
        onStatus(text)
        LunoLog.note(LunoLog.tasks, "demo", "coder: \(text)")
    }

    private func git(_ arguments: [String], in directory: URL? = nil, timeout: Double = 60) async -> DemoShell.Result {
        await DemoShell.run("git", arguments, in: directory ?? settings.repoRoot, timeout: timeout)
    }

    // MARK: Prewarm

    /// A clean worktree on the bug branch, built once so the live build is incremental.
    func prepareWorktree(build: Bool) async throws {
        _ = await git(["fetch", "-q", "origin", settings.bugBranch], timeout: 60)
        if FileManager.default.fileExists(atPath: worktree.path) {
            _ = await git(["checkout", "-q", "--detach", "origin/\(settings.bugBranch)"], in: worktree)
            _ = await git(["reset", "-q", "--hard", "origin/\(settings.bugBranch)"], in: worktree)
            _ = await git(["clean", "-qfd"], in: worktree)
        } else {
            _ = await git(["worktree", "prune"])
            let added = await git(["worktree", "add", "-q", "--detach", worktree.path, "origin/\(settings.bugBranch)"])
            guard added.succeeded else { throw DemoError("couldn't make the Coder's worktree: \(added.error.prefix(160))") }
        }
        if build { _ = try await compile(timeout: 900) }
    }

    /// Builds the worktree (compile only, never launched), then unregisters and removes the app so it can't claim luno:// links.
    func compile(timeout: Double) async throws -> Bool {
        let result = await DemoShell.run("xcodebuild", ["-project", "Luno.xcodeproj", "-scheme", "Luno", "-configuration", "Debug",
                                                        "-derivedDataPath", derivedData.path, "CODE_SIGNING_ALLOWED=NO", "build"],
                                         in: worktree, timeout: timeout)
        let app = derivedData.appendingPathComponent("Build/Products/Debug/Luno.app")
        let lsregister = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        if FileManager.default.isExecutableFile(atPath: lsregister) {
            _ = await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let process = Process()
                process.executableURL = URL(fileURLWithPath: lsregister)
                process.arguments = ["-u", app.path]
                process.terminationHandler = { _ in continuation.resume() }
                if (try? process.run()) == nil { continuation.resume() }
            }
        }
        try? FileManager.default.removeItem(at: app)
        return result.succeeded && result.output.contains("BUILD SUCCEEDED")
    }

    /// The backup PR: the bug branch with the stutter fixed, opened once and left open.
    func ensureBackupPR(fix: (URL) throws -> Void) async throws -> DemoGitHub.PullRequest {
        if let open = await DemoGitHub.openPullRequest(repo: settings.repo, head: settings.backupBranch) {
            backupRequest = open
            return open
        }
        let folder = settings.repoRoot.appendingPathComponent("demo/.work/backup", isDirectory: true)
        _ = await git(["fetch", "-q", "origin", settings.bugBranch])
        if !FileManager.default.fileExists(atPath: folder.path) {
            _ = await git(["worktree", "prune"])
            let added = await git(["worktree", "add", "-q", "--detach", folder.path, "origin/\(settings.bugBranch)"])
            guard added.succeeded else { throw DemoError("couldn't make the backup worktree: \(added.error.prefix(160))") }
        } else {
            _ = await git(["reset", "-q", "--hard", "origin/\(settings.bugBranch)"], in: folder)
        }
        try fix(folder)
        _ = await git(["commit", "-qam", settings.title], in: folder)
        let pushed = await git(["push", "-q", "-f", "origin", "HEAD:refs/heads/\(settings.backupBranch)"], in: folder)
        guard pushed.succeeded else { throw DemoError("couldn't push the backup branch: \(pushed.error.prefix(160))") }
        let request = try await DemoGitHub.createPullRequest(repo: settings.repo, base: settings.bugBranch, head: settings.backupBranch,
                                                             title: settings.title, body: Self.backupBody)
        backupRequest = request
        return request
    }

    static let backupBody = """
    Opened during rehearsal as a fallback for the live run.

    Cause: the notch controller bumped the mascot's squish trigger on every jobs update whenever three or more helpers were running, not only when a helper launched. Helpers update constantly while they work, so the squish keyframe animation restarted from its first frame many times a second and the mascot jumped.

    Fix: bump the trigger only when a new helper starts.
    """

    // MARK: Live

    /// Starts the live fix in the background. Doesn't wait.
    func startLive(deadline: Double) {
        task?.cancel()
        liveRequest = nil
        task = Task { [weak self] in
            guard let self else { return }
            do {
                try await withDeadline(deadline, "the Coder") { @MainActor in try await self.runLive() }
            } catch {
                self.note("didn't finish: \(error.localizedDescription)")
            }
            self.server?.close()
            self.server = nil
        }
    }

    func cancel() {
        task?.cancel()
        server?.close()
        server = nil
    }

    private func runLive() async throws {
        note("preparing")
        try await prepareWorktree(build: false)
        let server = CodexAppServer(configuration: .agent(directory: worktree))
        self.server = server
        /// The turn's last message and its completion, shared with Codex's callbacks (all on the main actor).
        final class Turn {
            var finalMessage = ""
            var completed: CheckedContinuation<Bool, Never>?
            func finish(_ done: Bool) {
                completed?.resume(returning: done)
                completed = nil
            }
        }
        let turn = Turn()
        server.onNotification = { method, params in
            if method == "item/completed", let item = params["item"] as? [String: Any], item["type"] as? String == "agentMessage",
               let text = item["text"] as? String { turn.finalMessage = text }
            if method == "turn/completed" {
                turn.finish(((params["turn"] as? [String: Any])?["status"] as? String) == "completed")
            }
        }
        // Nothing should need approval in "never" mode; anything that asks is declined.
        server.onServerRequest = { [weak server] id, _, _ in server?.respond(to: id, result: ["decision": "decline"]) }
        try await server.connect()
        note("reading the notch code")
        let started = try await server.request("thread/start", [
            "modelProvider": "openai", "cwd": worktree.path, "sandbox": "workspace-write", "approvalPolicy": "never",
            "ephemeral": true, "developerInstructions": Self.instructions,
        ], timeout: .seconds(45))
        guard let threadID = (started["thread"] as? [String: Any])?["id"] as? String else { throw DemoError("Codex returned no thread") }
        let worktreePath = worktree.path
        let succeeded = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            turn.completed = continuation
            Task { @MainActor in
                do {
                    _ = try await server.request("turn/start", [
                        "threadId": threadID, "input": [["type": "text", "text": Self.task]], "effort": "medium",
                        "sandboxPolicy": ["type": "workspaceWrite", "writableRoots": [worktreePath], "networkAccess": false],
                    ], timeout: .seconds(45))
                } catch {
                    turn.finish(false)
                }
            }
        }
        let finalMessage = turn.finalMessage
        guard succeeded else { throw DemoError("the Codex turn didn't complete") }
        let diff = await git(["diff", "--stat"], in: worktree)
        guard !diff.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DemoError("Codex changed nothing") }
        cause = finalMessage
        note("building the fix")
        guard try await compile(timeout: 170) else { throw DemoError("the fix didn't build") }
        let branch = settings.branchPrefix + "-" + Self.stamp()
        _ = await git(["switch", "-q", "-c", branch], in: worktree)
        _ = await git(["commit", "-qam", settings.title], in: worktree)
        let pushed = await git(["push", "-q", "origin", "HEAD:refs/heads/\(branch)"], in: worktree)
        guard pushed.succeeded else { throw DemoError("couldn't push: \(pushed.error.prefix(160))") }
        note("opening the pull request")
        let body = "Found and fixed by Luno's Coder helper during the demo.\n\n" + (finalMessage.isEmpty ? Self.backupBody : finalMessage)
        liveRequest = try await DemoGitHub.createPullRequest(repo: settings.repo, base: settings.bugBranch, head: branch, title: settings.title, body: body)
        note("PR #\(liveRequest?.number ?? 0) is open")
    }

    static func stamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMdd-HHmmss"
        return formatter.string(from: Date())
    }

    static let instructions = """
    You are Luno's Coder helper, working in a git worktree of Luno, a native macOS app in Swift 6 and SwiftUI. \
    Make the smallest correct change. Don't run xcodebuild, don't commit, don't touch git. \
    Finish with two short paragraphs: "Cause:" and "Fix:".
    """

    static let task = """
    Users see the notch mascot's animation stutter and jump when three or more helper agents launch at the same time. \
    Find what causes it in this codebase (start with how the notch reacts to agent jobs) and fix it.
    """

    /// What the run uses at the end: the live PR, else the backup.
    var outcome: Outcome {
        if let liveRequest { return .live(liveRequest) }
        if let backupRequest { return .backup(backupRequest) }
        return .none(status)
    }
}
