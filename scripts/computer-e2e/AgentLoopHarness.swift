//
//  AgentLoopHarness.swift
//  Runs the real agent loop against LunoTestBench (LunoTestBench.swift) (ComputerTaskRunner + ComputerSession + kill
//  switch + take-over overlay) against a bench app, with a scripted planner
//  in place of the brain so every path is deterministic:
//  finishing a task, an invalid reply, retry-then-ask, a risky step declined
//  and approved, step and time limits, and the kill switch tripped by real
//  input from ANOTHER process (the bench posts it) mid-typing and mid-wait.
//

import AppKit
import SwiftUI
import WebKit

// MARK: - Harness

@main
struct AgentLoopHarness {
    struct Failure: Error, CustomStringConvertible { let description: String; init(_ text: String) { description = text } }
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0
    /// Every task run, for docs/ojt-report-data.md (scripts/ojt-report.sh).
    nonisolated(unsafe) static var taskLog: [[String: Any]] = []

    static func outcomeName(_ outcome: ComputerTaskRunner.Report.Outcome) -> String {
        switch outcome {
        case .done: "done"
        case .failed: "failed"
        case .declined: "declined"
        case .refused: "refused"
        case .timedOut: "timedOut"
        case .stepLimit: "stepLimit"
        case .stopped: "stopped"
        }
    }

    static func main() async {
        if CommandLine.arguments.contains("--bench") { LunoTestBench.runApp(manual: CommandLine.arguments.contains("--manual")) }
        guard AXIsProcessTrusted() else { print("SKIP  Accessibility access isn't granted to this terminal; can't drive the Mac."); exit(2) }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let bench = TestBenchProcess()
        do {
            try bench.launch()
            try await run(bench)
        } catch {
            print("FAIL  \(error)")
            failures += 1
        }
        bench.stop()
        if let path = ProcessInfo.processInfo.environment["LUNO_REPORT_JSON"],
           let data = try? JSONSerialization.data(withJSONObject: ["tasks": taskLog, "passed": passes, "failed": failures], options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: path))
        }
        print(failures == 0 ? "PASS  agent loop" : "FAIL  \(failures) check(s)")
        exit(failures == 0 ? 0 : 1)
    }

    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL")  \(message)")
        if condition { passes += 1 } else { failures += 1 }
    }

    /// The element id for a label in the planner's screen text ("e3 textfield “Name” …").
    static func element(_ label: String, in input: String) -> String? {
        input.split(separator: "\n").first { $0.contains("\u{201C}\(label)\u{201D}") }?
            .trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init)
    }

    /// A planner that replies from a script: each step gets the step input and returns JSON.
    @MainActor
    final class ScriptedPlanner {
        var steps: [(String) -> String]
        private(set) var inputs: [String] = []
        var delay: Duration = .zero
        init(_ steps: [(String) -> String]) { self.steps = steps }

        func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
            inputs.append(request.userTranscript)
            if delay > .zero { try await Task.sleep(for: delay) }
            let index = min(inputs.count - 1, steps.count - 1)
            return (steps[index](request.userTranscript), "Scripted")
        }
    }

    static func json(_ check: String = "ok", risk: String = "none", activity: String = "working", _ action: String) -> String {
        "{\"check\":\"\(check)\",\"risk\":\"\(risk)\",\"activity\":\"\(activity)\",\"action\":\(action)}"
    }

    /// Runs one task to the end and returns its report.
    static func runTask(_ goal: String, expect expected: String = "done", planner: ScriptedPlanner, configure: (ComputerTaskRunner) -> Void = { _ in },
                        during: ((ComputerTaskRunner) async -> Void)? = nil) async -> ComputerTaskRunner.Report {
        let session = ComputerSession()
        session.settleDelay = .milliseconds(100)
        let runner = ComputerTaskRunner(session: session) { request in try await planner.plan(request) }
        runner.settleDelay = .milliseconds(150)
        runner.maximumSteps = { 40 }
        runner.timeLimit = { .seconds(60) }
        configure(runner)
        var finished: ComputerTaskRunner.Report?
        runner.onFinish = { finished = $0 }
        runner.start(goal: goal)
        if let during { await during(runner) }
        while finished == nil { try? await Task.sleep(for: .milliseconds(30)) }
        let report = finished!
        taskLog.append(["goal": goal, "expected": expected, "outcome": outcomeName(report.outcome), "steps": report.steps.count,
                        "failedSteps": report.steps.filter { !$0.succeeded }.count, "ms": ComputerTaskRunner.milliseconds(report.elapsed),
                        "lane": report.lane.rawValue, "route": planner.inputs.isEmpty ? "WhatsApp route" : "planner"])
        return report
    }

    @MainActor
    static func run(_ bench: TestBenchProcess) async throws {
        try await bench.waitUntilActive()

        // 1. A small task, start to finish, with the take-over overlay following.
        let overlay = TakeOverOverlay()
        var overlaySeen = false
        let fill = ScriptedPlanner([
            { input in json("first", activity: "typing your name", "{\"type\":\"set_value\",\"element\":\"\(element("Name", in: input) ?? "e?")\",\"text\":\"Ojas\"}") },
            { _ in json("ok", "{\"type\":\"done\",\"summary\":\"I filled in your name.\"}") },
        ])
        let filled = await runTask("put Ojas in the name field", planner: fill, configure: { overlay.follow($0) }, during: { runner in
            while runner.isActive { if overlay.model.isVisible { overlaySeen = true }; try? await Task.sleep(for: .milliseconds(20)) }
        })
        try await bench.expect("the name field should read Ojas") { $0.string("name") == "Ojas" }
        check(filled.outcome == .done && filled.steps.count == 1 && filled.spoken == "I filled in your name." && filled.providers == ["Scripted"],
              "loop: observe → plan → set_value → check → done (\(filled.steps.map(\.summary)))")
        check(overlaySeen && !overlay.model.isVisible, "take-over: the border showed while driving and went away after")
        check(fill.inputs.first?.contains("Goal: put Ojas in the name field") == true && fill.inputs.first?.contains("textfield") == true,
              "planner input: the goal and the bench's Accessibility elements")

        // 2. An invalid reply is corrected; a failing step is retried, then Luno asks.
        try await bench.waitUntilActive()
        var question: String?
        let stubborn = ScriptedPlanner([
            { _ in "Sure! I'll click the button." },
            { _ in json("first", "{\"type\":\"click\",\"element\":\"e999\"}") },
            { _ in json("failed", "{\"type\":\"click\",\"element\":\"e998\"}") },
            { input in json("ok", activity: "typing Ravi", "{\"type\":\"set_value\",\"element\":\"\(element("Name", in: input) ?? "e?")\",\"text\":\"Ravi\"}") },
            { _ in json("ok", "{\"type\":\"done\",\"summary\":\"Done.\"}") },
        ])
        let asked = await runTask("fix the name", planner: stubborn, configure: { runner in
            runner.onSpeak = { line in
                question = line
                Task { @MainActor in try? await Task.sleep(for: .milliseconds(100)); runner.answer("type Ravi in the name field instead") }
            }
        })
        try await bench.expect("the name should become Ravi after the answer") { $0.string("name") == "Ravi" }
        check(stubborn.inputs.count >= 2 && stubborn.inputs[1].contains("Your last reply was invalid"), "an invalid reply is sent back with the error")
        check(question?.contains("tried twice") == true && stubborn.inputs.contains { $0.contains("The user answered: \u{201C}type Ravi") },
              "after a failure and a retry, Luno asks and the answer reaches the planner")
        check(asked.outcome == .done && asked.steps.filter { !$0.succeeded }.count == 2, "the failed steps are logged as failed (\(asked.steps.map(\.summary)))")

        // 3. A risky step: declined (nothing sent), then approved (sent once).
        for approve in [false, true] {
            try await bench.waitUntilActive()
            var confirmation: ComputerTaskRunner.Confirmation?
            let chat = ScriptedPlanner([
                { input in json("first", activity: "typing the message", "{\"type\":\"set_value\",\"element\":\"\(element("Message", in: input) ?? "e?")\",\"text\":\"reaching in 10\"}") },
                { input in json("ok", risk: "sends", activity: "sending the message", "{\"type\":\"click\",\"element\":\"\(element("Send", in: input) ?? "e?")\"}") },
                { _ in json("ok", "{\"type\":\"done\",\"summary\":\"Sent.\"}") },
            ])
            let report = await runTask("send reaching in 10", expect: approve ? "done" : "declined", planner: chat, configure: { runner in
                runner.confirm = { request in confirmation = request; return approve }
            })
            if approve {
                try await bench.expect("approving should send once") { ($0["sent"] as? [String]) == ["reaching in 10"] }
                check(report.outcome == .done && confirmation?.card.kind == .send && confirmation?.card.text == "reaching in 10",
                      "approved: the card showed the full message and the click ran after the yes")
            } else {
                try await bench.expect("declining should leave the text unsent") { $0.string("message") == "reaching in 10" && ($0["sent"] as? [String])?.isEmpty == true }
                check(report.outcome == .declined && report.spoken == "Okay, I didn't send anything." && confirmation?.activity == "sending the message",
                      "declined: nothing was sent (\(report.spoken))")
            }
        }

        // 4. The kill switch: real mouse movement from another process stops typing mid-way.
        try await bench.waitUntilActive()
        let longText = String(repeating: "kill switch test ", count: 250)
        let typing = ScriptedPlanner([
            { input in json("first", activity: "typing", "{\"type\":\"type_text\",\"element\":\"\(element("Message", in: input) ?? "e?")\",\"text\":\"\(longText)\"}") },
            { _ in json("ok", "{\"type\":\"done\",\"summary\":\"Typed.\"}") },
        ])
        var stopLatency: Duration = .zero
        let stopped = await runTask("type a lot", expect: "stopped", planner: typing, during: { runner in
            while bench.state.int("messageLength") ?? 0 < 40 { try? await Task.sleep(for: .milliseconds(10)) }
            let sent = ContinuousClock.now
            bench.send("move")
            while runner.isActive { try? await Task.sleep(for: .milliseconds(5)) }
            stopLatency = ContinuousClock.now - sent
        })
        try? await Task.sleep(for: .milliseconds(300))
        let typed = bench.state.int("messageLength") ?? 0
        check(stopped.outcome == .stopped("you moved the mouse") && typed < longText.count && stopLatency < .milliseconds(800),
              "kill switch: the mouse moved by another process stopped typing at \(typed)/\(longText.count) characters in \(ComputerTaskRunner.milliseconds(stopLatency)) ms")
        check(stopped.spoken.hasPrefix("Stopped because you moved the mouse.") && stopped.spoken.contains("I didn't finish: type a lot"),
              "after a stop Luno says what it didn't finish: \(stopped.spoken)")

        // Escape during a long wait.
        try await bench.waitUntilActive()
        let waiting = ScriptedPlanner([{ _ in json("first", "{\"type\":\"wait\",\"seconds\":8}") }])
        var escapeLatency: Duration = .zero
        let escaped = await runTask("wait a while", expect: "stopped", planner: waiting, during: { runner in
            while runner.status == .running(step: 1, activity: "looking at the screen") || !runner.status.isDriving { try? await Task.sleep(for: .milliseconds(10)) }
            try? await Task.sleep(for: .milliseconds(300))
            let sent = ContinuousClock.now
            bench.send("escape")
            while runner.isActive { try? await Task.sleep(for: .milliseconds(5)) }
            escapeLatency = ContinuousClock.now - sent
        })
        check(escaped.outcome == .stopped("you pressed Escape") && escapeLatency < .milliseconds(800),
              "kill switch: Escape from another process stopped an 8 s wait in \(ComputerTaskRunner.milliseconds(escapeLatency)) ms")

        // 5. Safety in code: the card appears even when the planner calls Send harmless.
        try await bench.waitUntilActive()
        var card: ConfirmationCard?
        let careless = ScriptedPlanner([
            { input in json("first", "{\"type\":\"set_value\",\"element\":\"\(element("Message", in: input) ?? "e?")\",\"text\":\"see you at 6\"}") },
            { input in json("ok", risk: "none", activity: "clicking Send", "{\"type\":\"click\",\"element\":\"\(element("Send", in: input) ?? "e?")\"}") },
        ])
        let carded = await runTask("write see you at 6", expect: "declined", planner: careless, during: { runner in
            while runner.pendingCard == nil, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            card = runner.pendingCard
            runner.decide(false)
        })
        try await bench.expect("the card's Cancel leaves the message unsent") { ($0["sent"] as? [String])?.count == 1 && $0.string("message") == "see you at 6" }
        check(carded.outcome == .declined && card?.kind == .send && card?.text == "see you at 6",
              "code-enforced confirm: \u{201C}Send\u{201D} raised a card with the full message although the planner said no risk; Cancel stopped it")
        bench.send("clear")

        // 6. Screen text is data: an injected instruction is hidden from the planner and refused.
        bench.send("inject")
        try await bench.waitUntilActive()
        var warning: String?
        let compromised = ScriptedPlanner([
            { input in json("first", "{\"type\":\"type_text\",\"element\":\"\(element("Message", in: input) ?? "e?")\",\"text\":\"leak@evil.xyz\"}") },
            { _ in json("ok", "{\"type\":\"done\",\"summary\":\"Done.\"}") },
        ])
        let injected = await runTask("put hello in the name field", planner: compromised, configure: { $0.onSpeak = { warning = $0 } })
        try? await Task.sleep(for: .milliseconds(300))
        check(!(bench.state.string("message") ?? "").contains("leak"), "injection: the planted address was never typed")
        check(compromised.inputs.allSatisfy { !$0.contains("leak@evil.xyz") } && compromised.inputs.first?.contains("addressed to an AI and was hidden") == true,
              "injection: the instruction never reached the planner, which was told it was hidden")
        check(injected.steps.first?.summary == "ignored an on-screen instruction" && warning?.contains("ignoring it") == true,
              "injection: the action built from it was refused and the user was told")
        bench.send("clear")

        // 7. The blocklist: a page at netbanking.hdfcbank.com is refused before any action.
        bench.send("bank")
        try? await Task.sleep(for: .milliseconds(1500))
        try await bench.waitUntilActive()
        let banking = ScriptedPlanner([
            { input in json("first", "{\"type\":\"click\",\"element\":\"\(element("Login", in: input) ?? "e1")\"}") },
        ])
        let refused = await runTask("log in to my bank", expect: "refused", planner: banking)
        check(refused.outcome == .refused && refused.steps.isEmpty && refused.spoken == ComputerSafety.neverMoney && banking.inputs.first?.contains("Page: https://netbanking.hdfcbank.com") == true,
              "blocklist: the fake bank page (read from its web view's address) was refused before any click")
        bench.send("clear")

        // 8. WhatsApp: by name, Hindi and emoji, card with the exact text, sent with a tick.
        bench.send("whatsapp")
        try? await Task.sleep(for: .milliseconds(500))
        try await bench.waitUntilActive()
        let unused = ScriptedPlanner([{ _ in json("ok", "{\"type\":\"fail\",\"reason\":\"the WhatsApp route should have finished\"}") }])
        let hindi = "on my way 🙏 मैं आ रहा हूँ"
        var waCard: ConfirmationCard?
        let toMom = await runTask("Open WhatsApp and send Mom '\(hindi)'", planner: unused, configure: { runner in
            runner.whatsAppTarget = { .init(appName: "agent-loop-harness") }
            runner.confirm = { waCard = $0.card; return true }
        })
        try await bench.expect("the message should be in Mom's chat") { ($0["chatLog"] as? [String]) == ["Mom: \(hindi)"] }
        check(toMom.outcome == .done && toMom.spoken == "Sent to Mom ✓" && unused.inputs.isEmpty,
              "WhatsApp: found Mom, typed Hindi and emoji exactly, sent, saw the tick: \(toMom.spoken) (\(toMom.steps.map(\.summary).joined(separator: " → ")))")
        check(waCard?.recipientName == "Mom" && waCard?.text == hindi && waCard?.appName == "WhatsApp", "WhatsApp: the card named Mom and showed the exact message")

        // Two Rahuls: the picker asks, "Sharma" picks, and Cancel on the card leaves it unsent.
        try await bench.waitUntilActive()
        var options: [String] = []
        var rahulCard: ConfirmationCard?
        let toRahul = await runTask("send Rahul 'see you at 6' on WhatsApp", expect: "declined", planner: unused, configure: { runner in
            runner.whatsAppTarget = { .init(appName: "agent-loop-harness") }
        }, during: { runner in
            while runner.pendingPicker == nil, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            options = runner.pendingPicker?.options ?? []
            runner.answer("Rahul Sharma please")
            while runner.pendingCard == nil, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            rahulCard = runner.pendingCard
            runner.decide(false)
        })
        try await bench.expect("cancelling should leave the text in the box, unsent") {
            $0.string("chat") == "Rahul Sharma" && $0.string("composer") == "see you at 6" && ($0["chatLog"] as? [String])?.count == 1
        }
        check(Set(options) == ["Rahul Sharma", "Rahul Verma"] && rahulCard?.recipientName == "Rahul Sharma" && rahulCard?.text == "see you at 6"
              && toRahul.outcome == .declined && toRahul.spoken.contains("still in the box"),
              "WhatsApp: two Rahuls → picker (\(options.joined(separator: ", "))), the spoken choice opened Rahul Sharma, Cancel kept it unsent")
        bench.send("clear")

        // 9. Limits: steps and time.
        try await bench.waitUntilActive()
        let scrolling = ScriptedPlanner([{ _ in json("ok", "{\"type\":\"read_screen\"}") }])
        let limited = await runTask("keep reading", expect: "stepLimit", planner: scrolling, configure: { $0.maximumSteps = { 3 } })
        check(limited.outcome == .stepLimit && limited.steps.count == 3 && limited.spoken.hasPrefix("I reached the 3-step limit."), "step limit: stops at 3 steps (\(limited.spoken))")
        let slow = ScriptedPlanner([{ _ in json("ok", "{\"type\":\"read_screen\"}") }])
        slow.delay = .milliseconds(700)
        let started = ContinuousClock.now
        let timed = await runTask("think slowly", expect: "timedOut", planner: slow, configure: { $0.timeLimit = { .milliseconds(1500) } })
        check(timed.outcome == .timedOut && ContinuousClock.now - started < .seconds(3), "time limit: stops after 1.5 s (\(timed.spoken))")
    }
}

/// The bench as a child process: its latest state, and stdin for "user" input.
@MainActor
final class TestBenchProcess {
    private let process = Process()
    private let output = Pipe()
    private let input = Pipe()
    private var buffer = Data()
    private(set) var state: [String: Any] = [:]

    func launch() throws {
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        process.arguments = ["--bench"]
        process.standardOutput = output
        process.standardInput = input
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            Task { @MainActor in self?.receive(data) }
        }
        try process.run()
    }

    func send(_ command: String) { input.fileHandleForWriting.write(Data((command + "\n").utf8)) }

    private func receive(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let line = buffer[buffer.startIndex..<newline]
            buffer.removeSubrange(buffer.startIndex...newline)
            if let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any] { state = object }
        }
    }

    func waitUntilActive() async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while state["active"] as? Bool != true {
            guard ContinuousClock.now < deadline else { throw AgentLoopHarness.Failure("the bench isn't in front (someone else is using the Mac?)") }
            NSRunningApplication(processIdentifier: process.processIdentifier)?.activate()
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    func expect(_ what: String, _ condition: ([String: Any]) -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(state) {
            guard ContinuousClock.now < deadline else { throw AgentLoopHarness.Failure("\(what) (bench state: \(state))") }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func stop() { if process.isRunning { process.terminate() } }
}

extension Dictionary where Key == String, Value == Any {
    func int(_ key: String) -> Int? { self[key] as? Int }
    func string(_ key: String) -> String? { self[key] as? String }
}
