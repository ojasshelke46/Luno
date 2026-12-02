//
//  MessageSafetyHarness.swift
//  Prompt 12I bug 2 against a fake WhatsApp (LunoTestBench), with the real
//  task runner, real Accessibility reads and real keyboard input:
//   · 15 draft requests: each types the exact words and never sends.
//   · 15 send requests + one Hinglish: each shows the card with the exact
//     words, and only then sends exactly those words.
//   · The 1 Dec replay: a long complaint said while the card waits never
//     approves; "hmm" asks again; "yes, send it" sends.
//   · Read-back: the box changed after approval → not sent.
//   · The general planner: a draft's Enter is refused in code; changed words
//     are held back until they match.
//  Nothing real is sent: the bench is this binary in another process.
//
//    scripts/test-message-safety.sh   (needs Accessibility; don't touch the Mac for ~2 min)
//

import AppKit

@main
struct MessageSafetyHarness {
    nonisolated(unsafe) static var failures = 0
    nonisolated(unsafe) static var passes = 0

    static func main() async {
        if CommandLine.arguments.contains("--bench") { LunoTestBench.runApp(manual: false) }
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
        print(failures == 0 ? "All message safety checks passed (\(passes))" : "FAIL  \(failures) message safety check(s)")
        exit(failures == 0 ? 0 : 1)
    }

    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL")  \(message)")
        if condition { passes += 1 } else { failures += 1 }
    }

    @MainActor
    final class ScriptedPlanner {
        var steps: [(String) -> String]
        private(set) var inputs: [String] = []
        init(_ steps: [(String) -> String]) { self.steps = steps }
        func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
            inputs.append(request.userTranscript)
            return (steps[min(inputs.count - 1, steps.count - 1)](request.userTranscript), "Scripted")
        }
    }

    static func json(_ action: String, risk: String = "none", message: String? = nil) -> String {
        let extra = message.map { ",\"message\":\"\($0)\",\"recipient\":{\"name\":\"Mom\",\"handle\":\"\"}" } ?? ""
        return "{\"check\":\"ok\",\"risk\":\"\(risk)\",\"activity\":\"working\",\"action\":\(action)\(extra)}"
    }

    /// The chat row for a contact in the planner's screen text (not the search field or the header).
    static func chatRow(_ name: String, in input: String) -> String {
        let line = input.split(separator: "\n").first { $0.contains("\u{201C}\(name),") || ($0.contains(name) && $0.contains("button")) }
        if line == nil { print("DEBUG no row for \(name): " + input.split(separator: "\n").filter { $0.contains(name) }.joined(separator: " | ")) }
        return line?.trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "e?"
    }

    static func element(_ label: String, in input: String) -> String {
        input.split(separator: "\n").first { $0.contains("\u{201C}\(label)") }?
            .trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init) ?? "e?"
    }

    @MainActor
    static func runTask(_ goal: String, planner: ScriptedPlanner? = nil, builtIn: Bool = true, configure: (ComputerTaskRunner) -> Void = { _ in },
                        during: ((ComputerTaskRunner) async -> Void)? = nil) async -> ComputerTaskRunner.Report {
        let session = ComputerSession()
        session.settleDelay = .milliseconds(100)
        let unused = ScriptedPlanner([{ _ in json("{\"type\":\"fail\",\"reason\":\"the WhatsApp route should have finished\"}") }])
        let brain = planner ?? unused
        let runner = ComputerTaskRunner(session: session) { request in try await brain.plan(request) }
        runner.settleDelay = .milliseconds(150)
        runner.maximumSteps = { 12 }
        runner.timeLimit = { .seconds(40) }
        runner.usesBuiltInFlows = builtIn
        runner.whatsAppTarget = { .init(appName: "whatsapp-safety-harness") }
        configure(runner)
        var finished: ComputerTaskRunner.Report?
        runner.onFinish = { finished = $0 }
        runner.start(goal: goal)
        if let during { await during(runner) }
        while finished == nil { try? await Task.sleep(for: .milliseconds(30)) }
        return finished!
    }

    @MainActor
    static func run(_ bench: TestBenchProcess) async throws {
        try await bench.waitUntilActive()
        bench.send("whatsapp")
        try? await Task.sleep(for: .milliseconds(600))
        try await bench.waitUntilActive()
        let names = ["Mom", "Rahul Sharma"]
        func log() -> [String] { bench.state["chatLog"] as? [String] ?? [] }

        // 1. Fifteen drafts: typed exactly, never sent, no card.
        var draftsTyped = 0
        for (request, contact, text) in MessagePhrasings.drafts {
            guard let slots = MessageSlots.parse(request, knownNames: names), slots.mode == .draft else {
                check(false, "draft not understood as a draft: \(request)")
                continue
            }
            var cardShown = false
            let report = await runTask(slots.goal, configure: { $0.confirm = { _ in cardShown = true; return true } })
            try? await Task.sleep(for: .milliseconds(200))
            let ok = report.outcome == .done && !cardShown && log().isEmpty && bench.state.string("chat") == contact
                && bench.state.string("composer") == text && report.spoken.contains("didn't send")
            if ok { draftsTyped += 1 } else { print("      \(request) → \(report.outcome) · \(report.spoken) · box \(bench.state.string("composer") ?? "-") · sent \(log())") }
        }
        check(draftsTyped == 15 && log().isEmpty, "\(draftsTyped)/15 draft requests typed the exact words and sent nothing (no card, chat log empty)")

        // 2. Fifteen sends and one Hinglish: the card shows the exact words, then exactly those are sent.
        var sendsRight = 0
        for (request, contact, text) in MessagePhrasings.sends + [MessagePhrasings.hinglish] {
            guard let slots = MessageSlots.parse(request, knownNames: names), slots.mode == .send else {
                check(false, "send not understood as a send: \(request)")
                continue
            }
            var card: ConfirmationCard?
            let before = log().count
            let report = await runTask(slots.goal, configure: { $0.confirm = { card = $0.card; return true } })
            try? await Task.sleep(for: .milliseconds(200))
            let ok = report.outcome == .done && card?.text == text && card?.recipientName == contact && card?.writtenByLuno == false
                && log().count == before + 1 && log().last == "\(contact): \(text)" && report.sentMessage?.text == text
            if ok { sendsRight += 1 } else { print("      \(request) → \(report.outcome) · card \(card?.text ?? "none") · last \(log().last ?? "-")") }
        }
        check(sendsRight == 16, "\(sendsRight)/16 send requests (15 + Hinglish) showed the card with the exact words and sent exactly them")

        // 3. The 1 Dec replay: a long complaint while the card waits never approves.
        bench.send("resetchat")
        try? await Task.sleep(for: .milliseconds(300))
        var asked: [String] = []
        let complained = await runTask(MessageIntent.goal(contact: "Mom", text: "hello there", service: "WhatsApp", mode: .send, source: .dictated),
                                       configure: { $0.onSpeak = { asked.append($0) } }, during: { runner in
            while runner.pendingCard == nil, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            runner.answer(MessagePhrasings.complaint)
        })
        try? await Task.sleep(for: .milliseconds(200))
        check(complained.outcome == .declined && log().isEmpty && bench.state.string("composer") == "hello there",
              "1 Dec replay: the complaint (\(MessagePhrasings.complaint.count) chars, contains \"send\" and \"okay\") declined the card; nothing sent")
        asked.removeAll()
        let clarified = await runTask(MessageIntent.goal(contact: "Mom", text: "hello there", service: "WhatsApp", mode: .send, source: .dictated),
                                      configure: { $0.onSpeak = { asked.append($0) } }, during: { runner in
            while runner.pendingCard == nil, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            runner.answer("hmm, what does it say")
            while asked.count < 2, runner.isActive { try? await Task.sleep(for: .milliseconds(20)) }
            runner.answer("yes, send it")
        })
        try? await Task.sleep(for: .milliseconds(200))
        check(clarified.outcome == .done && log() == ["Mom: hello there"] && asked.contains { $0.contains("clear yes") },
              "an unclear answer asked again (\(asked.last ?? "-")); \"yes, send it\" then sent")

        // 4. Read-back: the box changed after approval → not sent, and Luno says what differs.
        bench.send("resetchat")
        try? await Task.sleep(for: .milliseconds(300))
        let changed = await runTask(MessageIntent.goal(contact: "Mom", text: "see you at 6", service: "WhatsApp", mode: .send, source: .dictated),
                                    configure: { runner in
            runner.confirm = { _ in
                bench.send("composer:see you at 9")
                try? await Task.sleep(for: .milliseconds(400))
                return true
            }
        })
        try? await Task.sleep(for: .milliseconds(200))
        check(changed.outcome == .failed && log().isEmpty && changed.spoken.contains("see you at 9") && changed.spoken.contains("didn't send"),
              "read-back: the box changed after approval, so nothing was sent (\(changed.spoken))")

        // 5. The general planner (no fixed route): a draft's Enter is refused in code.
        bench.send("resetchat")
        try? await Task.sleep(for: .milliseconds(300))
        let draftPlanner = ScriptedPlanner([
            { json("{\"type\":\"click\",\"element\":\"\(chatRow("Mom", in: $0))\"}") },
            { json("{\"type\":\"type_text\",\"text\":\"hi mom\",\"element\":\"\(element("Type a message", in: $0))\"}") },
            { _ in json("{\"type\":\"key\",\"combo\":\"enter\"}", risk: "sends", message: "hi mom") },
            { _ in json("{\"type\":\"done\",\"summary\":\"Sent.\"}") },
        ])
        let plannerDraft = await runTask(MessageIntent.goal(contact: "Mom", text: "hi mom", service: "WhatsApp", mode: .draft, source: .dictated),
                                         planner: draftPlanner, builtIn: false, configure: { $0.confirm = { _ in true } })
        try? await Task.sleep(for: .milliseconds(200))
        check(plannerDraft.outcome == .done && log().isEmpty && bench.state.string("composer") == "hi mom" && plannerDraft.spoken.contains("didn't send"),
              "planner draft: typed, and the planner's Enter was refused in code (\(plannerDraft.spoken))")

        // 6. The general planner may not change the user's words: held back until the box matches.
        bench.send("resetchat")
        try? await Task.sleep(for: .milliseconds(300))
        var plannerCard: ConfirmationCard?
        let rewording = ScriptedPlanner([
            { json("{\"type\":\"click\",\"element\":\"\(chatRow("Mom", in: $0))\"}") },
            { json("{\"type\":\"type_text\",\"text\":\"See you soon!\",\"element\":\"\(element("Type a message", in: $0))\"}") },
            { _ in json("{\"type\":\"key\",\"combo\":\"enter\"}", risk: "sends", message: "see you") },
            { _ in json("{\"type\":\"key\",\"combo\":\"cmd+a\"}") },
            { _ in json("{\"type\":\"type_text\",\"text\":\"see you\"}") },
            { _ in json("{\"type\":\"key\",\"combo\":\"enter\"}", risk: "sends", message: "see you") },
            { _ in json("{\"type\":\"done\",\"summary\":\"Sent to Mom.\"}") },
        ])
        let reworded = await runTask(MessageIntent.goal(contact: "Mom", text: "see you", service: "WhatsApp", mode: .send, source: .dictated),
                                     planner: rewording, builtIn: false, configure: { $0.confirm = { plannerCard = $0.card; return true } })
        try? await Task.sleep(for: .milliseconds(200))
        let heldBack = reworded.steps.contains { $0.summary.contains("didn't match your words") }
        check(heldBack && plannerCard?.text == "see you" && log() == ["Mom: see you"] && reworded.outcome == .done,
              "planner reworded the message: held back until the box said exactly \"see you\", then the card and the send (\(log()))"
              + (heldBack && log() == ["Mom: see you"] ? "" : " [\(reworded.outcome) · \(reworded.spoken) · card \(plannerCard?.text ?? "none") · box \(bench.state.string("composer") ?? "-") · steps \(reworded.steps.map(\.summary))]"))
    }
}
