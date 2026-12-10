//
//  BrainEvalHarness.swift
//  Prompt 12I bug 3: tests/brain_eval.jsonl (60 real and representative
//  requests) through Luno's real routing code: the intent, which agent type
//  runs it, which tools that agent is allowed (shell included), draft or
//  send and the exact words for messages, tab commands, the planner's
//  diagram, and stop. Deterministic (no model calls). Prints accuracy per
//  intent; LUNO_EVAL_RESULTS=<file> writes every case.
//
//    scripts/test-brain-eval.sh
//

import Foundation

@main
struct BrainEvalHarness {
    static func intentKey(_ intent: Intent) -> String {
        switch intent {
        case .answer: "answer"
        case .point: "point"
        case .systemSetting: "system"
        case .makeFile: "file"
        case .browserTask: "browser"
        case .appTask: "app"
        case .message: "message"
        case .job: "job"
        case .circleQuery: "circle"
        case .compare: "compare"
        case .insertText: "insertText"
        }
    }

    static func main() {
        let path = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tests/brain_eval.jsonl"
        let lines = (try? String(contentsOfFile: path, encoding: .utf8))?.split(separator: "\n") ?? []
        var byIntent: [String: (right: Int, total: Int)] = [:]
        var rows: [[String: Any]] = []
        var right = 0
        for line in lines {
            guard let data = line.data(using: .utf8), let item = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let utterance = item["utterance"] as? String, let id = item["id"] as? String else { continue }
            var problems: [String] = []
            // "Luno agent, …" is routed to a background job before intent classification, as in the app.
            let intent = AgentTrigger.task(in: utterance) != nil ? Intent.job : IntentRouter.classify(utterance)
            let got = intentKey(intent)
            let group = (item["intent"] as? String) ?? (item["tab"] != nil ? "tab" : item["stop"] != nil ? "stop" : "other")
            if let expected = item["intent"] as? String {
                if !expected.split(separator: "|").map(String.init).contains(got) { problems.append("intent \(got), expected \(expected)") }
            }
            if let expectedAgent = item["agent"] as? String {
                let agent = EvalAdapter.agent(for: intent, transcript: utterance)
                if agent != expectedAgent { problems.append("agent \(agent), expected \(expectedAgent)") }
                let tools = EvalAdapter.tools(for: agent)
                for tool in item["tools_required"] as? [String] ?? [] where !tools.contains(tool) { problems.append("\(agent) lacks \(tool)") }
                for tool in item["tools_forbidden"] as? [String] ?? [] where tools.contains(tool) { problems.append("\(agent) may use \(tool)") }
            }
            if item.keys.contains("message_mode") || item.keys.contains("message_text") || item.keys.contains("luno_writes") {
                let slots = MessageSlots.parse(utterance, knownNames: ["Rahul", "Mom", "Rahul Sharma"])
                let mode = EvalAdapter.messageMode(slots)
                if let expected = item["message_mode"] as? String, mode != expected { problems.append("message \(mode), expected \(expected)") }
                if item.keys.contains("message_text") {
                    let expected = item["message_text"] as? String
                    if slots?.text != expected { problems.append("text \(slots?.text ?? "nil"), expected \(expected ?? "nil")") }
                }
                if item["luno_writes"] as? Bool == true, !EvalAdapter.lunoWrites(slots) { problems.append("Luno-writes not detected") }
            }
            if let tab = item["tab"] as? String {
                let ok: Bool
                switch tab {
                case "close": ok = TabCloseCommand.parse(utterance) != nil
                case "rule": ok = !TabTargetPolicy.ruleChange(in: utterance).isEmpty
                default: ok = TabTargetPolicy.referencesActiveTab(utterance)
                }
                if !ok { problems.append("tab \(tab) not recognised") }
            }
            if item["stop"] as? Bool == true, TaskStopCommand.parse(utterance) != .all { problems.append("stop not recognised") }
            if item["planner"] as? String == "diagram", !ResponsePlanner.plan(utterance, screen: .appUI).modalities.contains(.diagram) {
                problems.append("planner chose no diagram")
            }
            let passed = problems.isEmpty
            if passed { right += 1 }
            byIntent[group, default: (0, 0)].total += 1
            if passed { byIntent[group, default: (0, 0)].right += 1 }
            rows.append(["id": id, "intent": group, "passed": passed, "problems": problems])
            if !passed { print("MISS  \(id): \(utterance.prefix(70)) → \(problems.joined(separator: "; "))") }
        }
        for (group, score) in byIntent.sorted(by: { $0.key < $1.key }) {
            print(String(format: "INFO  %-8@ %2d/%2d", group as NSString, score.right, score.total))
        }
        let accuracy = Double(right) / Double(max(lines.count, 1))
        print(String(format: "%@  %d/%d cases (%.0f%%)", accuracy >= 0.9 ? "PASS" : "FAIL", right, lines.count, accuracy * 100))
        if let output = ProcessInfo.processInfo.environment["LUNO_EVAL_RESULTS"],
           let data = try? JSONSerialization.data(withJSONObject: ["right": right, "total": lines.count, "cases": rows], options: [.prettyPrinted]) {
            try? data.write(to: URL(fileURLWithPath: output))
        }
        exit(accuracy >= 0.9 ? 0 : 1)
    }
}
