//
//  SessionKit.swift
//  Prompt 12H FIX 6: what the session tests share. A throwaway Chrome for
//  Testing (headless, own profile, the real Luno extension, autoplay allowed so
//  muting is really tested) with the user's tab already open on a local page;
//  the real CompanionManager with a scripted brain, a throwaway chat database
//  and no audio; step timing, CPU, tab counts and "never switched the user's tab".
//
//    scripts/test-sessions.sh
//

import AppKit

/// Answers each kind of request the way a good model would, and records them.
final class SessionBrain: LLMProvider {
    let displayName = "Session stub"
    private(set) var requests: [LunoBrainRequest] = []
    var plannerCalls: Int { requests.filter { $0.plannerInstructions == ComputerPlanner.instructions }.count }

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let reply = answer(request)
        return AsyncThrowingStream { continuation in
            continuation.yield(reply)
            continuation.finish()
        }
    }

    private func answer(_ request: LunoBrainRequest) -> String {
        let text = request.userTranscript
        let lowered = text.lowercased()
        if request.plannerInstructions == DiagramSpec.instructions {
            return lowered.contains("photosynthesis") ? Self.photosynthesisDiagram : Self.robloxDiagram
        }
        if request.plannerInstructions == WebSearchRequest.summaryInstructions {
            let topic = text.split(separator: "\n").first.map(String.init)?.replacingOccurrences(of: "Search: ", with: "") ?? "that"
            return "Here's what the results say about \(topic).\n\n- **Result one**: a summary (example.com)"
        }
        if request.plannerInstructions == ComputerPlanner.instructions {
            return #"{"thought":"done","action":{"type":"done","summary":"Done."},"activity":"finishing","risk":"low"}"#
        }
        if text.contains("Page text:") {
            let title = text.components(separatedBy: "Title: ").dropFirst().first?.split(separator: "\n").first.map(String.init) ?? "your page"
            return "[POINT:none] Your tab is \(title). It walks through Studio, Luau scripts, RemoteEvents, testing and publishing. [CARD]\n# \(title)\n- Studio\n- Luau scripts\n- RemoteEvents"
        }
        if lowered.contains("roblox") {
            return "[POINT:none] Roblox Studio is where Roblox games are built. [CARD]\n# Roblox Studio development\n- **Explorer and Properties**\n- **Luau scripts**\n- **Testing and publishing**"
        }
        if lowered.contains("black hole") {
            return "[POINT:none] A black hole is a region where gravity is so strong that nothing escapes. [CARD]\n# Black holes\n- Event horizon\n- Singularity"
        }
        if lowered.contains("photosynthesis") {
            return "[POINT:none] Photosynthesis turns light, water and carbon dioxide into sugar and oxygen."
        }
        return "[POINT:none] Okay."
    }

    static let robloxDiagram = """
    {"title":"Roblox Studio development","kind":"flowchart","direction":"TD",
     "nodes":[{"id":"studio","label":"Roblox Studio","group":0},{"id":"explorer","label":"Explorer & Properties","group":4},
      {"id":"server","label":"Server Script","group":1},{"id":"local","label":"Local Script","group":2},{"id":"module","label":"Module Script","group":3},
      {"id":"remote","label":"RemoteEvents","group":5},{"id":"test","label":"Play / Run test","group":0},{"id":"publish","label":"Publish","group":1},
      {"id":"money","label":"Monetization","group":3}],
     "edges":[{"from":"studio","to":"explorer"},{"from":"explorer","to":"server"},{"from":"explorer","to":"local"},{"from":"explorer","to":"module"},
      {"from":"server","to":"remote","label":"server side"},{"from":"local","to":"remote","label":"client side"},{"from":"module","to":"server","label":"require"},
      {"from":"remote","to":"test"},{"from":"test","to":"publish"},{"from":"publish","to":"money"}],
     "steps":[{"say":"You build everything in Roblox Studio.","show":["studio"]},{"say":"Explorer and Properties shape every object.","show":["explorer"]},
      {"say":"Luau code runs as server, local and module scripts.","show":["server","local","module"]},
      {"say":"RemoteEvents carry messages between client and server.","show":["remote"]},
      {"say":"Then you play test, publish and earn.","show":["test","publish","money"]}]}
    """
    static let photosynthesisDiagram = """
    {"title":"Photosynthesis","kind":"mindmap","nodes":[{"id":"photo","label":"Photosynthesis"},{"id":"light","label":"Light"},{"id":"water","label":"Water"},
     {"id":"co","label":"Carbon dioxide"},{"id":"sugar","label":"Sugar"},{"id":"oxygen","label":"Oxygen"}],
     "edges":[{"from":"photo","to":"light"},{"from":"photo","to":"water"},{"from":"photo","to":"co"},{"from":"photo","to":"sugar"},{"from":"photo","to":"oxygen"}],
     "steps":[{"say":"Photosynthesis needs three things.","show":["photo","light","water","co"]},{"say":"It makes sugar and oxygen.","show":["sugar","oxygen"]}]}
    """
}

/// One step's result for the report.
struct StepResult {
    let session: String
    let number: Int
    let said: String
    let expected: String
    var passed: Bool
    var milliseconds: Int
    var notes: String
}

@MainActor
final class SessionKit {
    let manager: CompanionManager
    let brain = SessionBrain()
    let bridge: BrowserBridge
    let base: String
    var spoken: [String] = []
    var results: [StepResult] = []
    private(set) var userTabID = -1
    private let browser: Process
    private let server: Process
    private let root: URL
    private let socket: String

    static let chromePath = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Caches/ms-playwright/chromium-1243/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")

    /// nil when Chrome for Testing isn't installed or the extension didn't connect.
    static func start(userPage: String) async -> SessionKit? {
        guard FileManager.default.isExecutableFile(atPath: chromePath.path) else { print("SKIP  Chrome for Testing isn't installed"); return nil }
        let kit = SessionKit(userPage: userPage)
        let deadline = ContinuousClock.now + .seconds(25)
        while !kit.bridge.isConnected, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        guard kit.bridge.isConnected else { print("FAIL  the extension didn't connect"); kit.stop(); return nil }
        try? await Task.sleep(for: .milliseconds(800))
        kit.userTabID = await kit.activeTab()?.id ?? -1
        return kit
    }

    private init(userPage: String) {
        root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-session-\(UUID().uuidString.prefix(8))")
        let profile = root.appendingPathComponent("profile"), extensionFolder = root.appendingPathComponent("extension")
        try? FileManager.default.createDirectory(at: profile.appendingPathComponent("NativeMessagingHosts"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all { try? file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8) }
        let host = BrowserExtensionSetup.hostManifest(executablePath: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
        try? JSONSerialization.data(withJSONObject: host).write(to: profile.appendingPathComponent("NativeMessagingHosts/in.luno.browser.json"))
        socket = "/tmp/luno-session-\(getpid()).sock"
        let port = 20_000 + Int(getpid() % 1000)
        base = "http://127.0.0.1:\(port)"
        server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory",
                            URL(fileURLWithPath: "scripts/browser-engine-e2e/fixtures").standardizedFileURL.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try? server.run()
        bridge = BrowserBridge(socketPath: socket)
        bridge.start()
        browser = Process()
        browser.executableURL = Self.chromePath
        browser.arguments = ["--headless=new", "--user-data-dir=\(profile.path)", "--load-extension=\(extensionFolder.path)",
                             "--disable-extensions-except=\(extensionFolder.path)", "--no-first-run", "--no-default-browser-check",
                             "--window-size=1280,800", "--autoplay-policy=no-user-gesture-required", "\(base)/\(userPage)"]
        var environment = ProcessInfo.processInfo.environment
        environment["LUNO_BROWSER_SOCKET"] = socket
        browser.environment = environment
        browser.standardOutput = FileHandle.nullDevice; browser.standardError = FileHandle.nullDevice
        manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                   brainProviders: [brain], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))),
                                   browserBridge: bridge)
        manager.configureCapabilities()
        // Web searches go to the local results page, never Google.
        WebSearchRequest.searchBase = "\(base)/google.html"
        manager.spokenLineObserver = { [weak self] line in self?.spoken.append(line) }
        Thread.sleep(forTimeInterval: 1.2)
        try? browser.run()
    }

    func stop() {
        manager.computerTasks.stopAll()
        manager.diagramCards.close(force: true)
        browser.terminate()
        server.terminate()
        bridge.stop()
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(atPath: socket)
    }

    // MARK: Chrome state

    func tabs() async -> [[String: Any]] { ((try? await bridge.send("tabs.list", [:], timeout: .seconds(4)))?["tabs"] as? [[String: Any]]) ?? [] }

    func activeTab() async -> (id: Int, url: String)? {
        guard let active = await tabs().first(where: { $0["active"] as? Bool == true }) else { return nil }
        return (active["tabId"] as? Int ?? -1, active["url"] as? String ?? "")
    }

    /// Luno's own tab playing sound (never allowed unless asked).
    func lunoTabsAudible() async -> Bool {
        let luno = ((try? await bridge.send("agent.listTabs", [:]))?["tabs"] as? [[String: Any]]) ?? []
        return luno.contains { $0["audible"] as? Bool == true }
    }

    // MARK: Steps

    /// Types one step (the same routing as speech, without a microphone) and waits for `done`.
    func step(_ session: String, _ number: Int, said: String, expected: String, timeout: Double = 10,
              done: @escaping () -> Bool, check: () async -> (Bool, String)) async {
        spoken.removeAll()
        let started = ContinuousClock.now
        manager.askTyped(said, speak: false)
        let finished = await waitFor(timeout, done)
        let elapsed = ContinuousClock.now - started
        let milliseconds = Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
        try? await Task.sleep(for: .milliseconds(250))
        var (passed, notes) = await check()
        if !finished { passed = false; notes = "didn't finish in \(Int(timeout)) s · " + notes }
        let activeNow = await activeTab()?.id
        if activeNow != userTabID { passed = false; notes += " · switched the user's tab" }
        results.append(StepResult(session: session, number: number, said: said, expected: expected, passed: passed, milliseconds: milliseconds, notes: notes))
        print("\(passed ? "PASS" : "FAIL")  [\(session) \(number)] \"\(said)\" → \(expected) (\(milliseconds) ms)\(notes.isEmpty ? "" : " · \(notes)")")
    }

    func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return condition()
    }
}
