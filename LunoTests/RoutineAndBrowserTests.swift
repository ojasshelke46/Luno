import Foundation
import Testing
@testable import Luno

@MainActor
struct RoutineAndBrowserTests {
    let india = TimeZone(identifier: "Asia/Kolkata")!

    func date(_ text: String) -> Date {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        formatter.timeZone = india
        return formatter.date(from: text)!
    }

    @Test func cronFindsNextAndPreviousRuns() throws {
        let daily = try #require(CronSchedule("0 9 * * *"))
        #expect(daily.nextFire(after: date("2026-11-29 08:59"), in: india) == date("2026-11-29 09:00"))
        #expect(daily.nextFire(after: date("2026-11-29 09:00"), in: india) == date("2026-11-30 09:00"))
        #expect(daily.previousFire(atOrBefore: date("2026-11-30 08:00"), in: india) == date("2026-11-29 09:00"))
        let weekdays = try #require(CronSchedule("30 18 * * 1-5"))
        // 2026-11-28 is a Saturday.
        #expect(weekdays.nextFire(after: date("2026-11-28 10:00"), in: india) == date("2026-11-30 18:30"))
        let steps = try #require(CronSchedule("*/15 * * * *"))
        #expect(steps.nextFire(after: date("2026-11-29 10:07"), in: india) == date("2026-11-29 10:15"))
        // Both day fields restricted: either matches (1st of the month or a Monday).
        let either = try #require(CronSchedule("0 8 1 * 1"))
        #expect(either.nextFire(after: date("2026-11-29 09:00"), in: india) == date("2026-11-30 08:00"))
        #expect(either.nextFire(after: date("2026-11-30 09:00"), in: india) == date("2026-12-01 08:00"))
        for bad in ["", "0 9 * *", "60 9 * * *", "0 24 * * *", "0 9 * * 8", "a b c d e", "*/0 * * * *"] {
            #expect(CronSchedule(bad) == nil)
        }
        #expect(daily.summary.hasPrefix("Every day at"))
        #expect(weekdays.summary.hasPrefix("Weekdays at"))
        #expect(CronSchedule("0 * * * *")?.summary == "Every hour")
    }

    @Test func spokenSchedulesBecomeCron() {
        func parse(_ text: String) -> RoutineRequest.Parsed? { RoutineRequest.parse(text) }
        #expect(parse("every morning at 9 summarise my unread Gmail") == .init(cron: "0 9 * * *", task: "summarise my unread Gmail"))
        #expect(parse("Every weekday at 6:30 pm, check my GitHub notifications") == .init(cron: "30 18 * * 1-5", task: "check my GitHub notifications"))
        #expect(parse("every Monday at 10am plan my week in Notion")?.cron == "0 10 * * 1")
        #expect(parse("every evening at 7 summarise Linear issues assigned to me")?.cron == "0 19 * * *")
        #expect(parse("every 2 hours check the build")?.cron == "0 */2 * * *")
        #expect(parse("daily at noon remind me of today's meetings")?.cron == "0 12 * * *")
        #expect(parse("0 9 * * 1-5 summarise Gmail")?.cron == "0 9 * * 1-5")
        #expect(parse("every month on the 1st at 9 summarise last month's invoices")?.cron == "0 9 1 * *")
        #expect(parse("summarise my unread Gmail") == nil)
        #expect(parse("make a one page PDF comparing 3 laptops under 80k") == nil)
        #expect(RoutineRequest.clock("12am", context: nil)! == (0, 0))
        #expect(RoutineRequest.clock("9", context: "night")! == (21, 0))
    }

    @Test func missedRunsRunOnceAndPausesDontReplay() {
        let created = date("2026-11-27 12:00")
        var routine = Routine(id: "r1", title: "Gmail", instructions: "summarise", scheduleCron: "0 9 * * *", timezone: india.identifier,
                              enabled: true, lastRunAt: nil, nextRunAt: nil, createdAt: created)
        #expect(routine.dueRun(at: date("2026-11-27 13:00")) == nil)               // new routine: nothing owed yet
        #expect(routine.dueRun(at: date("2026-11-29 09:42")) == date("2026-11-29 09:00")) // asleep for two runs: owes one
        routine.lastRunAt = date("2026-11-29 09:42")
        #expect(routine.dueRun(at: date("2026-11-29 18:00")) == nil)
        #expect(routine.dueRun(at: date("2026-11-30 09:00")) == date("2026-11-30 09:00"))
        routine.enabled = false
        #expect(routine.dueRun(at: date("2026-12-05 09:00")) == nil)
    }

    @Test func schedulerRunsDueRoutinesOnce() async throws {
        let cache = FileManager.default.temporaryDirectory.appendingPathComponent("luno-routines-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: cache) }
        let store = RoutineStore(cacheURL: cache, remote: nil)
        let created = try #require(await store.create(title: "Gmail", instructions: "summarise my unread Gmail", cron: "0 9 * * *", timezone: india.identifier))
        var clock = Date().addingTimeInterval(2 * 86_400)
        var ran: [String] = []
        let scheduler = RoutineScheduler(store: store, now: { clock }) { ran.append($0.id) }
        #expect(scheduler.checkDue().map(\.id) == [created.id])
        #expect(scheduler.checkDue().isEmpty)   // same scheduled time: not again
        try await Task.sleep(for: .milliseconds(50))
        #expect(store.routines.first?.lastRunAt == clock)
        clock = clock.addingTimeInterval(3600)
        #expect(scheduler.checkDue().isEmpty)
        #expect(ran == [created.id])
        #expect(RoutineStore(cacheURL: cache, remote: nil).routines.first?.title == "Gmail")   // cached on disk
    }

    @Test func agentTriggerAcceptsRoutineAndRiskyClicksAreCaught() {
        #expect(AgentTrigger.task(in: "Luno routine, every morning at 9 summarise my unread Gmail") == "every morning at 9 summarise my unread Gmail")
        for label in ["Buy now", "Place order", "Send", "Delete repository", "Submit", "Pay ₹499"] { #expect(AgentCenter.isRiskyClick(label)) }
        for label in ["Next", "Search", "Sign in", "Read more", "Compose", "Show details"] { #expect(!AgentCenter.isRiskyClick(label)) }
        #expect(BrowserNativeHost.isHostLaunch(["/Applications/Luno.app/Contents/MacOS/Luno", "chrome-extension://kmnjblgfmdnmgpephacmkaiefcidkimk/"]))
        #expect(!BrowserNativeHost.isHostLaunch(["/Applications/Luno.app/Contents/MacOS/Luno"]))
        let manifest = BrowserExtensionSetup.hostManifest(executablePath: "/Applications/Luno.app/Contents/MacOS/Luno")
        #expect(manifest["name"] as? String == "in.luno.browser" && (manifest["allowed_origins"] as? [String]) == ["chrome-extension://kmnjblgfmdnmgpephacmkaiefcidkimk/"])
        #expect(BrowserExtensionFiles.all.map(\.name) == ["manifest.json", "background.js", "page-actions.js", "agent-engine.js"])
        let rules = AgentInstructions.capabilities(connectedApps: ["Gmail"], browserConnected: true)
        #expect(rules.contains("Gmail") && rules.contains("Ask with ask_user before sending email") && rules.contains("Never type passwords"))
    }

    @Test func mcpConfigAndRoutineCards() async throws {
        let apps = AppConnections(backendClient: BackendClient(baseURL: URL(string: "https://worker.example")!), isSignedIn: { true }, accessToken: { "token-1" })
        let server = try #require(await apps.agentMCPServer())
        #expect(server["url"] as? String == "https://worker.example/mcp")
        #expect((server["http_headers"] as? [String: String])?["Authorization"] == "Bearer token-1")
        let signedOut = AppConnections(backendClient: BackendClient(baseURL: URL(string: "https://worker.example")!), isSignedIn: { false }, accessToken: { "x" })
        #expect(await signedOut.agentMCPServer() == nil)
        var job = AgentCenter.Job(id: "j", title: "Gmail", task: "summarise", folder: URL(fileURLWithPath: "/tmp/j"), startedAt: Date())
        job.status = .finished
        job.summary = "3 unread: invoice from Acme, standup notes, a newsletter."
        job.outputs = [URL(fileURLWithPath: "/tmp/j/output/digest.md")]
        let card = CompanionManager.routineCardMarkdown(job)
        #expect(card.contains("3 unread") && card.contains("[digest.md](file:///tmp/j/output/digest.md)") && card.contains("[Report]"))
    }
}
