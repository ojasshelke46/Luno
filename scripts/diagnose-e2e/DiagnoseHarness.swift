//
//  DiagnoseHarness.swift
//  Part A of prompt 12E: replays the five reported bugs through Luno's real
//  routing, prompt, sandbox, history and kill switch code and prints which
//  cause (a)–(g) each one comes from. No network, no input, no real data.
//
//    scripts/diagnose.sh
//

import AppKit
import CoreGraphics

@main
struct DiagnoseHarness {
    static var findings: [(bug: String, cause: String, proof: String)] = []

    static func main() async {
        UserDefaults.standard.set(true, forKey: "LunoVerboseLogging")
        let voice = LunoBrainRequest.voiceInstructions

        // The real transcripts, from the app's Sent requests log on 30 Nov.
        let whisper = "हे Luno, can you search on Chrome about Whisper Flow?"
        let whisperRetry = "Okay, but Chrome is connected by extension, so use the extension and do it."
        let pdf = "Collaborator mein daal do. Hey Luno. Can you do one research about which is the best laptop under 80k and make a PDF of it?"
        for (bug, transcript) in [("1 Google search", whisper), ("1 Google search (retry)", whisperRetry), ("2 make a PDF", pdf), ("2 make a PDF (short)", "make a PDF about black holes")] {
            let route = routeName(transcript)
            print("ROUTE  bug \(bug): \"\(transcript)\" → before: \(route) · now: \(IntentRouter.classify(transcript).name)")
            if route == "brain, voice lane (no tools)" {
                findings.append((bug, "(a)", "routed to the voice lane, which has no tools"))
            }
        }
        let forbids = voice.contains("Never use tools") && voice.contains("Answer using the supplied images and conversation only")
        print("PROMPT voice lane says \"Never use tools\" and \"supplied images and conversation only\": \(forbids)")
        let listsAbilities = ["browser", "extension", "pdf", "whatsapp", "file"].contains { voice.lowercased().contains($0) }
        print("PROMPT voice lane lists what Luno can do right now: \(listsAbilities)")
        if forbids && !listsAbilities { findings.append(("1, 2", "(b)", "voice prompt forbids tools and lists no capabilities, so the model refuses")) }
        let plannerKnowsBrowser = ComputerPlanner.instructions.lowercased().contains("extension")
        print("PROMPT computer planner mentions the Chrome extension: \(plannerKnowsBrowser)")
        if !plannerKnowsBrowser { findings.append(("1", "(f)", "extension tools are registered only in 'Luno agent' Codex threads, never in the voice lane or the planner")) }
        let agentTrigger = AgentTrigger.task(in: pdf)
        print("ROUTE  agent jobs only start on a \"Luno agent …\" prefix: PDF request → \(agentTrigger ?? "nil")")

        // (c) + (d): the agent thread's sandbox and approval handling, read from the source that builds it.
        let source = (try? String(contentsOfFile: "Luno/AgentCenter.swift", encoding: .utf8)) ?? ""
        let networkOff = source.contains("\"networkAccess\": false")
        let rootsOnlyJob = source.contains("\"writableRoots\": [folder.path]")
        print("CODEX  agent turn sandbox: networkAccess false = \(networkOff), writable roots = job folder only = \(rootsOnlyJob)")
        if networkOff { findings.append(("2", "(c)", "agent jobs run workspace-write with network off and can write only their job folder (not ~/Desktop)")) }
        let approvalTimeout = source.contains("approvalTimeout") || source.range(of: #"needsYou.*timeout"#, options: .regularExpression) != nil
        print("CODEX  approval requests wait in \"needs you\" with a timeout: \(approvalTimeout)")
        if !approvalTimeout { findings.append(("2", "(d)", "command/file/permission approvals wait forever in \"needs you\"; nothing answers them if the user misses the HUD")) }

        // Bug 3: "send another to him" in the same chat.
        let followUp = "send another to him"
        print("ROUTE  bug 3: \"\(followUp)\" → before: \(routeName(followUp)) · now: \(IntentRouter.classify(followUp).name); WhatsApp parser: \(WhatsAppRequest.parse(followUp).map { "\($0)" } ?? "nil")")
        var referents = ConversationReferents()
        referents.contact = .init(name: "Rahul", handle: nil, app: "WhatsApp")
        print("NOW    with Rahul as the chat's last contact, \"\(followUp)\" resolves to \"\(referents.resolve(followUp))\"")
        let plannerInput = ComputerPlanner.stepInput(goal: followUp, stepNumber: 1, maximumSteps: 40, history: [], userAnswers: [], screen: nil, note: nil)
        let knowsRecipient = plannerInput.lowercased().contains("rahul")
        print("PLAN   planner input carries the last contact: \(knowsRecipient)\n\(plannerInput.split(separator: "\n").map { "         | \($0)" }.joined(separator: "\n"))")
        if !knowsRecipient { findings.append(("3", "(e)", "a new task starts from the bare goal: no chat context, so \"him\" is unknown")) }
        let stopped = ComputerTaskRunner.closingLine(outcome: .stopped(KillSwitchMonitor.Reason.mouse.spoken), closing: "", goal: followUp, history: [], maximumSteps: 40)
        print("CHAT   a stopped task is saved to chat as Luno's answer: \"\(stopped)\" (recordComputerTask → MemoryService history → next brain turn)")
        findings.append(("3", "(e)", "the stop is saved into chat history, so the next turn sees Luno saying it didn't finish"))
        print("TASKS  only one task at a time: a second request while one runs gets \"I'm still working on the last task\"")

        // Bug 4: moving the mouse.
        let decision = KillSwitchMonitor.decide(type: .mouseMoved, keyCode: 0, userData: 0, sourcePID: 0, ownPID: 1, deltaX: 4, deltaY: 3)
        print("KILL   a 7 pt mouse move → \(decision) (stop after \(KillSwitchMonitor.movementThreshold) pt within \(KillSwitchMonitor.movementWindow) s)")
        if case .move = decision { findings.append(("4", "(g)", "the kill switch treats any real mouse travel over 6 pt as taking over")) }
        let typing = KillSwitchMonitor.decide(type: .keyDown, keyCode: 0, userData: 0, sourcePID: 0, ownPID: 1, deltaX: 0, deltaY: 0)
        print("KILL   a key press → \(typing)")

        // Bug 5: how input reaches apps.
        let controller = (try? String(contentsOfFile: "Luno/ComputerControl/ComputerController.swift", encoding: .utf8)) ?? ""
        let session = (try? String(contentsOfFile: "Luno/ComputerControl/ComputerSession.swift", encoding: .utf8)) ?? ""
        let globalTap = controller.contains("post(tap: .cghidEventTap)")
        let activates = session.contains("app.activate()")
        let perPid = controller.contains("postToPid")
        print("INPUT  events posted to the system HID tap (moves the real cursor): \(globalTap); apps activated (steals focus): \(activates); per-process posting: \(perPid)")
        if globalTap && !perPid { findings.append(("5", "(g)", "every click and key goes to the global HID tap and the target app is activated, so the user's cursor and focus are taken")) }

        print("\nDIAGNOSIS")
        for finding in findings { print("  bug \(finding.bug.padding(toLength: 8, withPad: " ", startingAt: 0)) \(finding.cause)  \(finding.proof)") }
    }

    /// The voice router's order before 12E (CompanionManager), with only its pure predicates.
    static func routeName(_ transcript: String) -> String {
        if SystemCommandParser.parse(transcript) != nil { return "system command" }
        if AgentTrigger.task(in: transcript) != nil { return "agent job (slow lane, tools)" }
        if ComputerTaskTrigger.isTask(transcript) { return WhatsAppRequest.parse(transcript) != nil ? "computer task (WhatsApp flow)" : "computer task (planner)" }
        return "brain, voice lane (no tools)"
    }
}
