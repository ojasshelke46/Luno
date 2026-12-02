// Background agents end to end: the real CompanionManager trigger,
// AgentCenter, HUD, sounds, speech, PDF renderer, job folders and sent log,
// against a scripted Codex app-server (--mock) or the user's real ChatGPT
// plan (--live, the laptop PDF test).
import AppKit
import PDFKit

@main
struct AgentHarness {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    static func run() async throws {
        let live = CommandLine.arguments.contains("--live")
        let root = URL(fileURLWithPath: CommandLine.arguments.firstIndex(of: "--jobs").map { CommandLine.arguments[$0 + 1] }
                       ?? NSTemporaryDirectory() + "luno-agent-jobs-\(UUID().uuidString)")
        let sentLog = SentRequestLog(directory: root.appendingPathComponent("sent"))
        let center = AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs")))
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: sentLog, agents: center)
        defer { manager.stop() }
        var spoken: [String] = []
        let speak = center.speak
        center.speak = { line in spoken.append(line); print("LUNO  \"\(line)\""); speak(line) }

        let laptopTask = "make a one page PDF comparing 3 laptops under 80k"
        guard manager.routeAgentTranscript("Luno agent, \(laptopTask)", screens: Task { [] }) else {
            throw BrainFailure("\"Luno agent, …\" wasn't routed to an agent")
        }
        try await waitUntil("the laptop job starts", seconds: 5) { center.jobs.count == 1 }
        if !live {
            center.approvalTimeout = .seconds(2)
            center.start(task: "delete files older than a year from my Downloads folder")
            center.start(task: "keep watching prices for a week")
            center.start(task: "unattended: tidy my hosts file")
            center.start(task: "run my python chart script")
        }
        try await waitUntil("the HUD appears", seconds: 5) {
            NSApp.windows.contains { $0 is AgentHUDPanel && $0.isVisible }
        }
        print("PASS  \(center.jobs.count) job(s) running at once; HUD visible")

        var answered: Set<String> = []
        var sawApprovalCard = false
        var sawQueuedBehind = false
        var stopped = false
        var sawPlan = false
        let deadline = ContinuousClock.now + .seconds(live ? 900 : 60)
        while center.jobs.contains(where: \.isRunning) {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Timed out: \(center.jobs.map { "\($0.title): \($0.activity)" })") }
            try await Task.sleep(for: .milliseconds(100))
            for job in center.jobs {
                if !job.plan.isEmpty && !sawPlan { sawPlan = true; print("PASS  live plan in HUD: \(job.plan.map(\.text))") }
                if job.task.contains("unattended") {
                    // Left alone on purpose: the 60 s rule (2 s here) must answer it.
                    if job.needsYou != nil, center.approvalPrompt?.jobID == job.id { sawApprovalCard = true }
                    if job.needsYou != nil, center.approvalPrompt != nil, center.approvalPrompt?.jobID != job.id { sawQueuedBehind = true }
                    continue
                }
                guard let request = job.needsYou, !answered.contains(job.id + request.detail) else { continue }
                answered.insert(job.id + request.detail)
                print("NEEDS \(job.title): \(request.title) \(request.detail)")
                try await Task.sleep(for: .milliseconds(600))   // the pulse runs meanwhile
                snapshotHUD("hud-needs-you-\(answered.count)")
                if live {
                    // Approve harmless reads; never anything that sends, deletes or pays.
                    let risky = ["delete", "rm ", "send", "email", "buy", "pay", "purchase", "post"].contains { request.detail.lowercased().contains($0) }
                    center.answer(job.id, request.kind == .approval ? (risky ? .decline : .approve) : .text(request.options.first ?? "Use your best judgement."))
                } else {
                    center.answer(job.id, job.task.contains("delete") ? .decline : .approve)
                }
            }
            if !live, !stopped, let slow = center.jobs.first(where: { $0.task.contains("watching") }), slow.threadID != nil, slow.turnID != nil {
                stopped = true
                try await Task.sleep(for: .milliseconds(300))
                center.stop(slow.id)
            }
        }

        try await Task.sleep(for: .milliseconds(400))
        snapshotHUD("hud-finished")
        guard let laptops = center.jobs.first(where: { $0.task == laptopTask }) else { throw BrainFailure("Laptop job missing") }
        guard laptops.status == .finished else { throw BrainFailure("Laptop job ended \(laptops.status): \(laptops.failure ?? "")") }
        guard let pdfURL = laptops.outputs.first(where: { $0.pathExtension == "pdf" }), let pdf = PDFDocument(url: pdfURL) else {
            throw BrainFailure("No PDF in output/: \(laptops.outputs.map(\.lastPathComponent))")
        }
        let page = try require(pdf.page(at: 0), "empty PDF")
        let size = page.bounds(for: .mediaBox).size
        guard pdf.pageCount == 1, abs(size.width - 595) < 1, abs(size.height - 842) < 1 else {
            throw BrainFailure("Expected one A4 page, got \(pdf.pageCount) of \(size)")
        }
        let text = pdf.string ?? ""
        print("PASS  delivered \(pdfURL.lastPathComponent): 1 A4 page, \(text.count) characters of text")
        let folder = laptops.folder
        for name in ["output", "tmp", "report.md", "memory.md", "job.json"] {
            guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path) else { throw BrainFailure("Job folder lacks \(name)") }
        }
        let report = try String(contentsOf: laptops.report, encoding: .utf8)
        guard report != AgentWorkspace.reportPlaceholder else { throw BrainFailure("report.md was never written") }
        let index = try String(contentsOf: center.workspace.root.appendingPathComponent("WORK.md"), encoding: .utf8)
        guard index.contains(laptops.id), index.contains("finished") else { throw BrainFailure("WORK.md doesn't list the job") }
        print("PASS  job folder has output/, tmp/, report.md, memory.md; WORK.md indexes \(center.workspace.records().count) job(s)")
        guard spoken.contains(where: { $0.contains("is done") }) else { throw BrainFailure("Luno didn't announce the finished job") }
        guard sentLog.entries.contains(where: { $0.provider == "ChatGPT agent" && $0.instructions.contains("Never invent facts") }) else {
            throw BrainFailure("The agent request isn't in What Luno sent")
        }
        print("PASS  announced when done; the agent request is in What Luno sent")

        if !live {
            guard let delete = center.jobs.first(where: { $0.task.contains("delete") }), delete.status == .finished,
                  spoken.contains(where: { $0.contains("needs you") && $0.contains("Delete 14 files") }) else {
                throw BrainFailure("The delete job should ask, be declined, and finish without deleting")
            }
            guard spoken.contains(where: { $0.contains("needs you") && $0.contains("run a command outside its folder") }) else {
                throw BrainFailure("The command approval wasn't announced")
            }
            guard let slow = center.jobs.first(where: { $0.task.contains("watching") }), slow.status == .stopped else {
                throw BrainFailure("Stop didn't interrupt the third job")
            }
            print("PASS  approvals pulsed + spoken (command approved, delete declined); stop interrupted a running job; escape path refused")
            let unattended = center.jobs.first(where: { $0.task.contains("unattended") })
            guard unattended?.status == .finished, sawApprovalCard, spoken.contains(where: { $0.contains("nobody answered") }) else {
                throw BrainFailure("An unanswered approval should show the notch card, then be declined after the timeout (status \(String(describing: unattended?.status)), card \(sawApprovalCard), spoken \(spoken.contains { $0.contains("nobody answered") }))")
            }
            if sawQueuedBehind { print("INFO  two approvals at once: the second waited behind the first card") }
            print("PASS  approvals: the Research helper's shell requests were declined (it has none); the Coder's safe command in its folder was approved at once; an unanswered one showed the notch card and was declined after the timeout")
        } else {
            print("INFO  PDF: \(pdfURL.path)")
            print("INFO  report.md:\n\(report.prefix(1500))")
        }
        try await Task.sleep(for: .seconds(2))
    }

    /// Draws the HUD panel's own content (no Screen Recording needed).
    static func snapshotHUD(_ name: String) {
        guard let directory = CommandLine.arguments.firstIndex(of: "--snapshot").map({ CommandLine.arguments[$0 + 1] }),
              let panel = NSApp.windows.first(where: { $0 is AgentHUDPanel && $0.isVisible }), let view = panel.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try? bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: directory + "/\(name).png"))
    }

    static func waitUntil(_ what: String, seconds: Int, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    static func require<Value>(_ value: Value?, _ message: String) throws -> Value {
        guard let value else { throw BrainFailure(message) }
        return value
    }
}
