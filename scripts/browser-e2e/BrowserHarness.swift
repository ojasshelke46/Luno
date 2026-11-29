// Browser control end to end without Chrome's UI:
//  1. The extension's page actions (page-actions.js, as embedded in the app)
//     run in a real WebKit page: read, type, fill, click, password refusal.
//  2. The real relay: this binary is re-launched exactly as Chrome launches
//     the Luno host ("chrome-extension://…" argument), BrowserBridge listens
//     on a Unix socket, and this process plays Chrome on the host's stdio.
//  3. A scripted Codex agent drives AgentCenter's browser_* tools through
//     that chain, including the approval for "Buy now".
//  4. Luno restarting: the host reconnects and re-sends the hello.
import AppKit
import WebKit

@main
struct BrowserHarness {
    static func main() {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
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
        let page = try await FixturePage.load()

        // 1. Page actions in WebKit.
        let read = try await page.action("read", [:])
        let elements = read["elements"] as? [[String: Any]] ?? []
        func ref(_ label: String) throws -> String {
            guard let ref = elements.first(where: { $0["label"] as? String == label })?["ref"] as? String else { throw BrainFailure("No element \(label) in \(elements.map { $0["label"] ?? "" })") }
            return ref
        }
        let password = try ref("Password"), otp = try ref("One-time code"), email = try ref("Email")
        try check(elements.first { $0["ref"] as? String == password }?["secret"] as? Bool == true && elements.first { $0["ref"] as? String == otp }?["secret"] as? Bool == true,
                  "Password and one-time code fields must be marked secret")
        try await page.run("document.getElementById('password').value = 'UserTypedSecret!'; true")
        let reread = try await page.action("read", [:])
        let reread_text = String(describing: reread)
        try check(!reread_text.contains("UserTypedSecret"), "A typed password leaked into page.read")
        let refusal = try await page.action("type", ["ref": password, "text": "hunter2"])
        try check((refusal["error"] as? [String: Any])?["code"] as? String == "password_field", "Typing into the password field wasn't refused")
        try check((try await page.action("type", ["ref": otp, "text": "123456"])["error"] as? [String: Any])?["code"] as? String == "password_field", "OTP field wasn't refused")
        let mixed = try await page.action("fill", ["fields": [["ref": email, "value": "x@y.z"], ["ref": password, "value": "nope"]]])
        try check(mixed["error"] != nil, "A fill including the password field must be refused")
        try check(try await page.value("email") == "", "A refused fill must leave the form untouched")
        try check(try await page.value("password") == "UserTypedSecret!", "Luno changed the user's password field")
        print("PASS  page actions: read marks password/OTP secret, typed passwords never appear in reads, type/fill into them refused, form untouched")

        // 2. The relay chain: bridge ⇄ socket ⇄ host process ⇄ "Chrome" (this process).
        let socketPath = "/tmp/luno-browser-\(getpid()).sock"
        defer { unlink(socketPath) }
        let bridge = BrowserBridge(socketPath: socketPath)
        bridge.start()
        let chrome = try FakeChrome(socketPath: socketPath, page: page)
        try await chrome.sayHello()
        try await waitUntil("the extension's hello reaches Luno") { bridge.isConnected }
        let relayed = try await bridge.send("page.read", [:])
        try check((relayed["elements"] as? [[String: Any]])?.count == elements.count, "page.read through the relay returned different elements")
        print("PASS  relay: Luno ⇄ Unix socket ⇄ native host (relaunched like Chrome does) ⇄ extension, \(elements.count) elements")

        // 3. An agent uses the browser tools.
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-browser-jobs-\(UUID().uuidString)")
        let center = AgentCenter(workspace: AgentWorkspace(root: root))
        center.playsSounds = false
        center.browser = bridge
        let jobID = center.start(task: "use the browser to buy the blue mug from the shop page")
        var approved: [String] = []
        let deadline = ContinuousClock.now + .seconds(60)
        while center.job(jobID)?.isRunning == true {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Agent timed out: \(center.job(jobID)?.activity ?? "")") }
            if let request = center.job(jobID)?.needsYou {
                approved.append(request.title)
                center.answer(jobID, .approve)
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        let job = try require(center.job(jobID))
        try check(job.status == .finished, "Agent ended \(job.status): \(job.failure ?? "")")
        try check(approved == ["Click \u{201C}Buy now\u{201D}?", "Submit \u{201C}Subscribe\u{201D}?"],
                  "Only Buy now and the newsletter form should have needed approval (search submits freely), got \(approved)")
        try check(try await page.run("document.body.dataset.subscribed") as? String == "yes", "The approved newsletter submit didn't happen")
        let filledEmail = try await page.value("email"), filledSearch = try await page.value("search")
        try check(filledEmail == "ada@example.com" && filledSearch == "blue mug", "Agent's fill didn't land")
        try check(try await page.value("password") == "UserTypedSecret!", "The agent changed the password field")
        let order = try await page.run("document.body.dataset.order") as? String
        let readMore = try await page.run("document.body.dataset.readMore") as? String
        try check(order == "placed" && readMore == "yes", "The approved Buy now (and Read more) clicks didn't happen")
        let inputEvents = try await page.run("window.inputEvents") as? Int ?? 0
        try check(inputEvents >= 2, "Typing must fire input events for web frameworks (got \(inputEvents))")
        print("PASS  agent: read, password refused, form filled (input events fired), Read more clicked, Buy now clicked and a form submitted only after approval, search submitted freely")

        // 4. Luno restarts: the host reconnects by itself and re-sends the hello.
        bridge.stop()
        try check(!bridge.isConnected, "Bridge should be disconnected after stop")
        bridge.start()
        try await waitUntil("the host to reconnect after Luno restarts", seconds: 8) { bridge.isConnected }
        _ = try await bridge.send("page.describe", ["ref": email])
        print("PASS  restart: the native host reconnected and re-sent the hello; commands flow again")
        bridge.stop()
        chrome.close()
        try? FileManager.default.removeItem(at: root)
    }

    static func waitUntil(_ what: String, seconds: Int = 5, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Timed out waiting for \(what)") }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    static func require<Value>(_ value: Value?) throws -> Value {
        guard let value else { throw BrainFailure("missing value") }
        return value
    }
}

/// A small shop page with a login form, in WebKit, with the extension's page actions loaded.
@MainActor
final class FixturePage {
    let webView: WKWebView
    private let window: NSWindow

    private init(webView: WKWebView, window: NSWindow) {
        self.webView = webView
        self.window = window
    }

    static func load() async throws -> FixturePage {
        let window = NSWindow(contentRect: CGRect(x: -20_000, y: -20_000, width: 900, height: 900), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 900, height: 900))
        window.contentView = webView
        window.orderBack(nil)
        webView.loadHTMLString("""
            <html><body><h1>Mug shop</h1>
            <form id="login"><label for="email">Email</label><input id="email" name="email">
            <label for="password">Password</label><input id="password" type="password">
            <input id="otp" name="otp" placeholder="One-time code"></form>
            <input id="search" type="search" placeholder="Search the shop">
            <label><input id="remember" type="checkbox"> Remember me</label>
            <p>The blue mug holds 350 ml. <a href="#more" onclick="document.body.dataset.readMore='yes'; return false;">Read more</a></p>
            <button onclick="document.body.dataset.order='placed'">Buy now</button>
            <form id="news" onsubmit="document.body.dataset.subscribed='yes'; return false;"><label for="news-email">Newsletter email</label>
            <input id="news-email" name="newsletter"><button type="submit">Subscribe</button></form>
            <div style="display:none"><button>Hidden button</button></div>
            <script>window.inputEvents = 0; document.addEventListener('input', () => window.inputEvents++);</script>
            </body></html>
            """, baseURL: URL(string: "https://shop.example/"))
        let deadline = ContinuousClock.now + .seconds(10)
        while true {
            if !webView.isLoading, (try? await webView.evaluateJavaScript("document.readyState") as? String) == "complete" { break }
            guard ContinuousClock.now < deadline else { throw BrainFailure("Fixture page didn't load") }
            try await Task.sleep(for: .milliseconds(30))
        }
        // The exact script the app ships to Chrome, as a page global.
        let source = try BrowserHarness.require(BrowserExtensionFiles.all.first { $0.name == "page-actions.js" }?.contents)
        _ = try await webView.evaluateJavaScript(source.replacingOccurrences(of: "export function lunoPage", with: "window.lunoPage = function lunoPage") + "\ntrue;")
        return FixturePage(webView: webView, window: window)
    }

    func action(_ action: String, _ args: [String: Any]) async throws -> [String: Any] {
        let result = try await webView.callAsyncJavaScript("return lunoPage(action, args)", arguments: ["action": action, "args": args], contentWorld: .page)
        return result as? [String: Any] ?? [:]
    }

    @discardableResult
    func run(_ script: String) async throws -> Any? {
        try await webView.evaluateJavaScript(script)
    }

    func value(_ id: String) async throws -> String {
        try await webView.evaluateJavaScript("document.getElementById('\(id)').value") as? String ?? ""
    }
}

/// Plays Chrome: launches the host exactly as Chrome does and answers its commands.
@MainActor
final class FakeChrome {
    private let host = Process()
    private let toHost = Pipe()
    private let fromHost = Pipe()
    private let page: FixturePage

    init(socketPath: String, page: FixturePage) throws {
        self.page = page
        host.executableURL = URL(fileURLWithPath: CommandLine.arguments[0])
        host.arguments = ["chrome-extension://\(BrowserNativeHost.extensionID)/", "--parent-window=0"]
        host.environment = ProcessInfo.processInfo.environment.merging(["LUNO_BROWSER_SOCKET": socketPath]) { $1 }
        host.standardInput = toHost
        host.standardOutput = fromHost
        try host.run()
        let output = fromHost.fileHandleForReading.fileDescriptor
        Thread { [weak self] in
            while let frame = BrowserNativeHost.readFrame(output) {
                DispatchQueue.main.async { MainActor.assumeIsolated { self?.handle(frame) } }
            }
        }.start()
    }

    func sayHello() async throws {
        send(["type": "hello", "version": "1.0.0", "browser": "FakeChrome/158 (harness)"])
    }

    private func send(_ message: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: message) else { return }
        BrowserNativeHost.writeFrame(toHost.fileHandleForWriting.fileDescriptor, data)
    }

    private func handle(_ frame: Data) {
        guard let message = try? JSONSerialization.jsonObject(with: frame) as? [String: Any], let id = message["id"] as? Int,
              let command = message["command"] as? String else { return }
        let params = message["params"] as? [String: Any] ?? [:]
        Task {
            let action = ["page.read": "read", "page.describe": "describe", "page.click": "click", "page.type": "type",
                          "page.fill": "fill", "page.scroll": "scroll"][command]
            guard let action else {
                send(["type": "response", "id": id, "ok": command == "tabs.list", "result": ["tabs": [["tabId": 1, "url": "https://shop.example/", "title": "Mug shop"]]],
                      "error": ["code": "unknown_command", "message": command]])
                return
            }
            do {
                let result = try await page.action(action, params)
                if let error = result["error"] as? [String: Any] {
                    send(["type": "response", "id": id, "ok": false, "error": error])
                } else {
                    send(["type": "response", "id": id, "ok": true, "result": result.merging(["tabId": 1]) { $1 }])
                }
            } catch {
                send(["type": "response", "id": id, "ok": false, "error": ["code": "script_failed", "message": error.localizedDescription]])
            }
        }
    }

    func close() {
        try? toHost.fileHandleForWriting.close()
        host.waitUntilExit()
    }
}
