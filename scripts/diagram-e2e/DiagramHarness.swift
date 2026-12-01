//
//  DiagramHarness.swift
//  Prompt 12H FIX 1: "give me details and explain me through a diagram"
//  after a Roblox Studio answer, through the real CompanionManager with a
//  scripted brain: the diagram stays on the topic, renders offline in the
//  card, and each step's boxes appear as its sentence is spoken.
//
//    scripts/test-diagrams.sh
//

import AppKit

final class DiagramBrain: LLMProvider {
    let displayName = "Diagram stub"
    var replies: [String] = []
    private(set) var requests: [LunoBrainRequest] = []
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let reply = replies.isEmpty ? "[POINT:none] Okay." : replies.removeFirst()
        return AsyncThrowingStream { continuation in
            continuation.yield(reply)
            continuation.finish()
        }
    }
}

@main
struct DiagramHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static let roblox = """
    {"title":"Roblox Studio development","kind":"flowchart","direction":"TD",
     "nodes":[{"id":"studio","label":"Roblox Studio","group":0},{"id":"explorer","label":"Explorer & Properties","group":4},
      {"id":"server","label":"Server Script","group":1},{"id":"local","label":"Local Script","group":2},{"id":"module","label":"Module Script","group":3},
      {"id":"remote","label":"RemoteEvents","group":5},{"id":"test","label":"Play / Run test","group":0},{"id":"publish","label":"Publish","group":1},
      {"id":"money","label":"Monetization","group":3}],
     "edges":[{"from":"studio","to":"explorer","label":"build"},{"from":"explorer","to":"server"},{"from":"explorer","to":"local"},{"from":"explorer","to":"module"},
      {"from":"server","to":"remote","label":"server side"},{"from":"local","to":"remote","label":"client side"},{"from":"module","to":"server","label":"require"},
      {"from":"remote","to":"test"},{"from":"test","to":"publish"},{"from":"publish","to":"money"}],
     "steps":[{"say":"You build everything in Roblox Studio.","show":["studio"]},
      {"say":"The Explorer lists every object, and Properties sets how each behaves.","show":["explorer"]},
      {"say":"Code is Luau: server scripts, local scripts and shared module scripts.","show":["server","local","module"]},
      {"say":"RemoteEvents carry messages between client and server.","show":["remote"]},
      {"say":"Then you play test, publish, and earn through passes and items.","show":["test","publish","money"]}],
     "details":"- **Server Script**: runs on Roblox's servers\\n- **Local Script**: runs on the player's device"}
    """

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luno-diagram-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: root) }
        let output = URL(fileURLWithPath: CommandLine.arguments.dropFirst().first ?? NSTemporaryDirectory())
        let brain = DiagramBrain()
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [brain], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        var spoken: [(line: String, step: Int)] = []
        manager.spokenLineObserver = { line in spoken.append((line, manager.diagramCards.step)) }

        // Step 1 of the session happened: a Roblox Studio answer.
        manager.conversationHistory.append(("Give me details about Roblox Studio development",
                                            "Roblox Studio is where Roblox games are built: Explorer, Properties, Luau scripts, testing and publishing."))
        manager.updateReferents(for: nil) { $0.lastTopic = ConversationReferents.topic(from: "Give me details about Roblox Studio development") }

        // Step 2: the follow-up.
        brain.replies = [roblox]
        let started = ContinuousClock.now
        manager.askTyped("Give me details and explain me through a diagram", speak: false)
        _ = await waitFor(8) { spoken.count >= 6 }
        let seconds = Double((ContinuousClock.now - started).components.attoseconds) / 1e18 + Double((ContinuousClock.now - started).components.seconds)
        let request = brain.requests.last
        check(request?.plannerInstructions == DiagramSpec.instructions, "the planner sent it to the diagram maker, not a text answer")
        check(request?.userTranscript.contains("Roblox Studio development") == true, "the follow-up carried the topic (Roblox Studio development)")
        check(manager.diagramCards.isShowing && manager.diagramCards.spec?.title == "Roblox Studio development", "a DiagramCard is on screen")
        check(spoken.first?.line == "Let me draw that out.", "Luno said it's drawing")
        let steps = spoken.dropFirst().map(\.step)
        check(steps == [0, 1, 2, 3, 4], "each step's boxes were revealed as its sentence was spoken (\(steps))")
        check(manager.diagramCards.renderedAt != nil, "the card drew the diagram offline")
        print(String(format: "INFO  request to last step %.2f s (stub brain, no audio)", seconds))

        // Exports.
        try? await Task.sleep(for: .milliseconds(300))
        let png = await manager.diagramCards.renderer.pngData()
        if let png { try? png.write(to: output.appendingPathComponent("12h-diagram-card.png")) }
        check(distinctColours(png) > 6, "the PNG export has the diagram in it (\(distinctColours(png)) colours)")
        let pdf = await manager.diagramCards.renderer.pdfData()
        check((pdf?.count ?? 0) > 5_000, "the PDF export is a real page (\(pdf?.count ?? 0) bytes)")

        // "Again", "slower" and "next" at the end.
        spoken.removeAll()
        check(manager.routeTeachingCommand("again", screens: Task { [] }) && spoken.map(\.step) == [0, 1, 2, 3, 4], "\"again\" re-teaches from the first box")
        spoken.removeAll()
        check(manager.routeTeachingCommand("next", screens: Task { [] }) && spoken.first?.line.hasPrefix("That's the whole diagram") == true, "\"next\" at the end says it's complete")

        // Pin, save to chat.
        manager.diagramCards.togglePin()
        manager.diagramCards.beginQuestion()
        check(manager.diagramCards.isShowing, "a pinned diagram stays through the next question")
        manager.diagramCards.saveToChat()
        _ = await waitFor(3) { manager.diagramCards.savedToChat }
        let chat = manager.chatStore.flatMap { store in store.currentChatID.map(store.messages(in:)) } ?? []
        check(chat.contains { $0.text.contains("Roblox Studio") } && chat.contains { !$0.attachments.isEmpty }, "the diagram and its picture are in the chat (\(chat.count) messages)")
        manager.diagramCards.togglePin()
        manager.diagramCards.beginQuestion()
        check(!manager.diagramCards.isShowing, "an unpinned diagram closes on the next question")

        // A broken spec never leaves the user with nothing.
        spoken.removeAll()
        brain.replies = ["not json at all", "[POINT:none] Photosynthesis turns light into sugar. [CARD]\n- **Light**: …"]
        manager.askTyped("make a flowchart of photosynthesis", speak: false)
        _ = await waitFor(6) { brain.requests.count >= 3 }
        check(brain.requests.count >= 3 && brain.requests.last?.plannerInstructions == nil, "an unusable spec falls back to a spoken answer with a card")

        print(failures == 0 ? "All diagram checks passed" : "\(failures) diagram check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func distinctColours(_ png: Data?) -> Int {
        guard let png, let bitmap = NSBitmapImageRep(data: png) else { return 0 }
        var colours = Set<UInt32>()
        for y in stride(from: 0, to: bitmap.pixelsHigh, by: 7) {
            for x in stride(from: 0, to: bitmap.pixelsWide, by: 7) {
                guard let colour = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                colours.insert(UInt32(colour.redComponent * 15) << 8 | UInt32(colour.greenComponent * 15) << 4 | UInt32(colour.blueComponent * 15))
            }
        }
        return colours.count
    }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}
