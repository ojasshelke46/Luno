//
//  RefusalGuardHarness.swift
//  Prompt 12E Part B: the voice pipeline with a brain that refuses. The real
//  CompanionManager streams the reply, the refusal guard holds it back
//  (nothing spoken, shown or saved) and retries on the tool lane; when the
//  capability is missing, Luno says the specific reason instead.
//
//    scripts/test-refusal-guard.sh
//

import AppKit

@MainActor
final class RefusingBrain: LLMProvider {
    let displayName = "Refusing stub"
    var reply: String
    private(set) var requests: [LunoBrainRequest] = []
    init(reply: String) { self.reply = reply }

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let words = reply.split(separator: " ", omittingEmptySubsequences: false).map { String($0) + " " }
        return AsyncThrowingStream { continuation in
            Task {
                for word in words {
                    try? await Task.sleep(for: .milliseconds(8))
                    continuation.yield(word)
                }
                continuation.finish()
            }
        }
    }
}

@main
struct RefusalGuardHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-refusal-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let brain = RefusingBrain(reply: "[POINT:none] I can't browse the web or search Google from here. You'll need to type it yourself.")
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [brain], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        manager.capabilities.sources.browserName = { "Chrome" }
        manager.capabilities.sources.brains = { [("Refusing stub", true)] }
        var dispatched: [(Intent, String)] = []
        var spoken: [String] = []
        manager.toolLaneObserver = { dispatched.append(($0, $1)) }
        manager.spokenLineObserver = { spoken.append($0) }

        // 1. A forced "I can't" on the voice lane.
        let question = "what is wispr flow? look it up on google"
        manager.sendTranscriptToBrainWithScreenshot(transcript: question, screens: Task { [] }, speaks: false)
        let deadline = ContinuousClock.now + .seconds(5)
        while dispatched.isEmpty && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        check(brain.requests.count == 1 && brain.requests[0].capabilities?.contains("Chrome through the Luno extension") == true,
              "the voice lane got the live \"What you can do right now\" block")
        check(dispatched.first?.0 == .browserTask, "the refusal was retried on the browser tool lane (\(dispatched.first.map { $0.0.name } ?? "none"))")
        check(manager.streamingAnswer.isEmpty, "the refusal never reached the screen")
        check(!(manager.chatStore?.exchanges(in: manager.chatStore?.currentChatID ?? "").contains { $0.answer.contains("can't") } ?? false),
              "the refusal was not saved to the chat")

        // 2. The capability really is missing: the specific reason, not a vague refusal.
        dispatched.removeAll()
        manager.capabilities.sources.browserName = { nil }
        manager.capabilities.sources.brains = { [] }
        manager.sendTranscriptToBrainWithScreenshot(transcript: "search whisper flow on google", screens: Task { [] }, speaks: false)
        let second = ContinuousClock.now + .seconds(5)
        while spoken.isEmpty && ContinuousClock.now < second { try? await Task.sleep(for: .milliseconds(20)) }
        check(dispatched.isEmpty, "nothing started without the capability")
        check(spoken.last?.contains("Chrome isn't connected to Luno") == true, "said the real reason: \"\(spoken.last ?? "")\"")

        // 3. An ordinary answer is spoken as usual.
        brain.reply = "[POINT:none] Wispr Flow is a dictation app for the Mac."
        spoken.removeAll()
        dispatched.removeAll()
        manager.sendTranscriptToBrainWithScreenshot(transcript: "what is wispr flow", screens: Task { [] }, speaks: false)
        let third = ContinuousClock.now + .seconds(5)
        while manager.streamingAnswer.isEmpty && ContinuousClock.now < third { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(300))
        check(manager.streamingAnswer.contains("dictation app") && dispatched.isEmpty, "a normal answer goes through untouched")

        // 4. The router itself: the reported requests reach tool lanes.
        dispatched.removeAll()
        manager.capabilities.sources.browserName = { "Chrome" }
        manager.capabilities.sources.brains = { [("Refusing stub", true)] }
        manager.capabilities.sources.accessibility = { true }
        manager.capabilities.sources.whatsAppInstalled = { true }
        for transcript in ["हे Luno, can you search on Chrome about Whisper Flow?", "make a PDF about black holes"] {
            _ = manager.routeIntent(transcript, source: .voice)
        }
        check(dispatched.map(\.0) == [.browserTask, .makeFile(.pdf)], "search → browser lane, PDF → file maker")

        print(failures == 0 ? "All refusal guard checks passed" : "\(failures) refusal guard check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
