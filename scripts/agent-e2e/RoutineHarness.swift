// The routine test: "Luno routine, every morning at 9 summarise my unread
// Gmail" is saved to Supabase through the Worker; the Mac "sleeps" through
// 9:00 and wakes at 9:42; the scheduler catches up on wake and runs the job;
// the agent reads Gmail through the luno_apps MCP relay; a card shows the
// summary. Started by worker/test/routine-e2e.mjs (scripts/test-routines.sh).
import AppKit

@main
struct RoutineHarness {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    static func check(_ condition: Bool, _ message: String) throws {
        guard condition else { throw BrainFailure(message) }
    }

    static func run() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let base = environment["LUNO_E2E_BASE_URL"].flatMap(URL.init(string:)), let token = environment["LUNO_E2E_ACCESS_TOKEN"] else {
            throw BrainFailure("Run through scripts/test-routines.sh")
        }
        let scratch = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-routine-e2e-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        let backend = BackendClient(baseURL: base)
        backend.accessTokenProvider = { _ in token }

        let store = RoutineStore(cacheURL: scratch.appendingPathComponent("routines.json"),
                                 remote: WorkerRoutineRemote(backendClient: backend, isSignedIn: { true }))
        let center = AgentCenter(workspace: AgentWorkspace(root: scratch.appendingPathComponent("jobs")))
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: scratch.appendingPathComponent("sent")),
                                       agents: center, routines: store)
        defer { manager.stop() }

        // Apps through the local Worker (Composio fake: Gmail connected).
        let apps = AppConnections(backendClient: backend, isSignedIn: { true }, accessToken: { token })
        await apps.refresh()
        try check(apps.connectedApps.map(\.name) == ["Gmail"], "Expected Gmail connected, got \(apps.apps) \(apps.message)")
        center.appsMCPServer = { await apps.agentMCPServer() }
        center.connectedAppNames = { apps.connectedApps.map(\.name) }
        print("PASS  Connections: Gmail connected through the Worker (Composio key stays on the Worker)")

        // 1. Said aloud.
        guard manager.routeAgentTranscript("Luno routine, every morning at 9 summarise my unread Gmail", screens: Task { [] }) else {
            throw BrainFailure("The routine request wasn't recognized")
        }
        try await waitUntil("the routine is saved to the account", seconds: 10) { store.routines.contains { !$0.isLocalOnly } }
        let routine = try require(store.routines.first)
        try check(routine.scheduleCron == "0 9 * * *" && routine.instructions == "summarise my unread Gmail" && routine.enabled,
                  "Routine parsed wrong: \(routine)")
        print("PASS  \"\(routine.title)\" saved to Supabase: \(routine.schedule?.summary ?? routine.scheduleCron)")

        // 2. The Mac sleeps through 9:00 and wakes at 9:42.
        var clock = Date()
        let scheduler = RoutineScheduler(store: store, now: { clock }) { manager.runRoutine($0) }
        scheduler.start()
        try await Task.sleep(for: .milliseconds(500))
        try check(center.jobs.isEmpty, "Nothing should run before 9:00")
        let nine = try require(routine.nextRun(after: Date()))
        clock = nine.addingTimeInterval(42 * 60)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didWakeNotification, object: nil)
        try await waitUntil("the missed 9:00 run starts after wake", seconds: 20) { !center.jobs.isEmpty }
        print("PASS  slept through \(nine.formatted(date: .omitted, time: .shortened)); the missed run started on wake")

        // 3. The job reads Gmail and a card appears.
        try await waitUntil("the routine job finishes", seconds: 60) { center.jobs.first?.isRunning == false }
        let job = try require(center.jobs.first)
        try check(job.status == .finished && job.routineID == routine.id, "Job ended \(job.status): \(job.failure ?? "")")
        try check(job.outputs.map(\.lastPathComponent) == ["Unread Gmail.md"], "Expected the digest file, got \(job.outputs)")
        try await waitUntil("the result card", seconds: 5) { manager.responseCards.currentCard != nil }
        let card = try require(manager.responseCards.currentCard)
        let cardText = card.markdown
        try check(card.question.contains(routine.title) && cardText.contains("3 unread") && cardText.contains("Invoice #4821"),
                  "Card shows the wrong thing: \(card.question) / \(cardText)")
        print("PASS  card \"\(card.question)\": \(cardText.split(separator: "\n").first ?? "")")
        try await waitUntil("the run is saved to the account", seconds: 10) { store.routines.first?.lastRunAt != nil }
        try check(scheduler.checkDue().isEmpty, "The caught-up run must not run again")
        print("PASS  last run saved; the same 9:00 doesn't run twice")
        scheduler.stop()
    }

    static func waitUntil(_ what: String, seconds: Int, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    static func require<Value>(_ value: Value?) throws -> Value {
        guard let value else { throw BrainFailure("missing value") }
        return value
    }
}
