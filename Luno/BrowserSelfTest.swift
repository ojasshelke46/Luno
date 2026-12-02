//
//  BrowserSelfTest.swift
//  Luno
//
//  Prompt 12G part 6: Settings → Browser → "Run self test" runs the browser
//  test matrix in the user's Chrome, through the same agent-tab code real
//  tasks use, and shows pass or fail for each check. Luno serves its own test
//  pages on 127.0.0.1, so nothing is sent anywhere: the form is Luno's own,
//  WhatsApp Web is only checked (never sent to), and every tab the test opens
//  is closed at the end.
//

import AppKit
import Combine
import Network

@MainActor
final class BrowserSelfTest: ObservableObject {
    enum Check: String, CaseIterable, Identifiable, Sendable {
        case connection, openBackgroundTab, readPage, readCurrentTab, clickLinkAndButton, formWithConfirm, twoTabs, framesAndShadow,
             offLimits, googleSearch, whatsAppWeb, reconnects

        var id: String { rawValue }

        var title: String {
            switch self {
            case .connection: "Connected (a real ping, 2 s)"
            case .openBackgroundTab: "Open a page in a background agent tab"
            case .readPage: "Read the page"
            case .readCurrentTab: "Read your current tab (\u{201C}summarise this page\u{201D})"
            case .clickLinkAndButton: "Click a link and a button by description"
            case .formWithConfirm: "Fill and submit a form, asking first"
            case .twoTabs: "Two agent tabs at once"
            case .framesAndShadow: "Pages with iframes and shadow DOM"
            case .offLimits: "A plain message on pages Chrome keeps extensions out of"
            case .googleSearch: "Google search and read the results"
            case .whatsAppWeb: "WhatsApp Web (checked, nothing sent)"
            case .reconnects: "Reconnects after a Chrome restart, sleep or an idle extension"
            }
        }

        /// Needs the internet (the rest use Luno's own pages).
        var usesInternet: Bool { [.googleSearch, .whatsAppWeb].contains(self) }
    }

    enum Status: Equatable, Sendable {
        case waiting, running
        case passed(String)
        case failed(String)
        /// Not a failure: something to know ("not logged in", "not seen yet").
        case note(String)
        case skipped(String)

        var detail: String {
            switch self {
            case .waiting: ""
            case .running: "Running…"
            case .passed(let text), .failed(let text), .note(let text), .skipped(let text): text
            }
        }
    }

    struct Row: Identifiable, Equatable, Sendable {
        let check: Check
        var status: Status
        var id: String { check.id }
    }

    @Published private(set) var rows: [Row] = Check.allCases.map { Row(check: $0, status: .waiting) }
    @Published private(set) var isRunning = false
    @Published private(set) var finishedAt: Date?

    var passedCount: Int { rows.filter { if case .passed = $0.status { true } else { false } }.count }
    var failedCount: Int { rows.filter { if case .failed = $0.status { true } else { false } }.count }

    private let bridge: BrowserBridge
    /// The test harness turns the internet checks off (they depend on Google and WhatsApp).
    var includesInternetChecks = true

    init(bridge: BrowserBridge) {
        self.bridge = bridge
    }

    private func set(_ check: Check, _ status: Status) {
        guard let index = rows.firstIndex(where: { $0.check == check }) else { return }
        rows[index].status = status
    }

    // MARK: Running

    func run() async {
        guard !isRunning else { return }
        isRunning = true
        finishedAt = nil
        rows = Check.allCases.map { Row(check: $0, status: .waiting) }
        LunoLog.note(LunoLog.browser, "browser", "self test started")
        defer {
            isRunning = false
            finishedAt = Date()
            LunoLog.note(LunoLog.browser, "browser", "self test: \(passedCount) passed, \(failedCount) failed",
                         detail: rows.map { "\($0.check.rawValue): \($0.status)" }.joined(separator: "\n"))
        }

        set(.connection, .running)
        guard await bridge.ping() else {
            set(.connection, .failed("Chrome didn't answer. Open Chrome with the Luno extension (Settings → Integrations → Set up Chrome)."))
            for check in Check.allCases where check != .connection { set(check, .skipped("Needs Chrome connected")) }
            return
        }
        let outdated = bridge.isExtensionOutdated ? " The extension is older than this Luno: reload it in chrome://extensions." : ""
        set(.connection, outdated.isEmpty ? .passed("Answered in \(bridge.lastPingMilliseconds ?? 0) ms · extension \(bridge.extensionVersion ?? "?")")
                                           : .failed("Answered, but the extension is \(bridge.extensionVersion ?? "?").\(outdated)"))

        let server = SelfTestPageServer()
        guard let port = await server.start() else {
            for check in Check.allCases where check != .connection && check != .reconnects { set(check, .skipped("Luno couldn't start its test pages")) }
            reportReconnects()
            return
        }
        defer { server.stop() }
        let base = "http://127.0.0.1:\(port)"
        let userTabBefore = await activeTabID()

        // One agent tab for the page checks.
        let main = surface("selftest-main", title: "Luno self-test")
        await step(.openBackgroundTab) {
            let opened = await main.perform(.openURL("\(base)/"), screenshot: false)
            guard opened.result.succeeded, main.pageTitle == SelfTestPages.mainTitle else { return .failed(opened.result.detail ?? "The page didn't open (\(main.pageTitle)).") }
            let userTabAfter = await self.activeTabID()
            return userTabAfter == userTabBefore ? .passed("Opened in its own tab; your tab stayed in front")
                                                 : .failed("The agent tab came to the front")
        }
        var screen: ScreenSummary?
        await step(.readPage) {
            screen = try await main.readScreen(includeText: true)
            let text = screen?.text ?? ""
            return text.contains("Luno self-test page") && (screen?.elements.count ?? 0) >= 4
                ? .passed("\(screen?.elements.count ?? 0) elements and the page text") : .failed("Read \(screen?.elements.count ?? 0) elements; the page text was missing")
        }
        await step(.readCurrentTab) {
            do {
                let reply = try await self.bridge.send("tabs.readActive", ["maxChars": 4000, "screenshot": false], timeout: .seconds(10))
                let characters = (reply["text"] as? String)?.count ?? 0
                return .passed("Read \(characters) characters of \u{201C}\((reply["title"] as? String ?? "your tab").prefix(40))\u{201D}, without switching tabs")
            } catch let error as BrowserError where error.code == "unsupported_page" {
                return .passed("Your tab is one of Chrome's own pages, and Luno said so plainly")
            }
        }
        await step(.clickLinkAndButton) {
            guard let button = try await main.readScreen(includeText: false).elements(matching: "Show the answer").first else { return .failed("No \u{201C}Show the answer\u{201D} button") }
            _ = await main.perform(.click(.element(button.id)), screenshot: false)
            let answered = try await main.readScreen(includeText: true).text.contains("The answer is 42")
            guard let link = try await main.readScreen(includeText: false).elements(matching: "Go to page two").first else { return .failed("No \u{201C}Go to page two\u{201D} link") }
            _ = await main.perform(.click(.element(link.id)), screenshot: false)
            let navigated = main.pageTitle == SelfTestPages.pageTwoTitle
            return answered && navigated ? .passed("The button showed the answer; the link opened page two")
                                         : .failed(answered ? "The link didn't open page two" : "The button click didn't work")
        }
        await step(.formWithConfirm) {
            _ = await main.perform(.openURL("\(base)/"), screenshot: false)
            let form = try await main.readScreen(includeText: false)
            guard let name = form.elements(matching: "Your name").first, let email = form.elements(matching: "Email").first,
                  let submit = form.elements(matching: "Submit").first else { return .failed("The form's fields weren't found") }
            _ = await main.perform(.setValue(element: name.id, text: "Luno Test"), screenshot: false)
            _ = await main.perform(.setValue(element: email.id, text: "test@example.invalid"), screenshot: false)
            // What a real task would do: the submit click needs the user's OK.
            let verdict = ComputerSafety.review(.click(.element(submit.id)), plannerRisk: .none, screen: try await main.readScreen(includeText: false),
                                                goal: "fill in the form and submit it", policy: SafetyPolicy())
            guard case .confirm = verdict else { return .failed("Submitting didn't ask first (\(verdict))") }
            _ = await main.perform(.click(.element(submit.id)), screenshot: false)
            let thanked = try await main.readScreen(includeText: true).text.contains("Thanks, Luno Test")
            return thanked ? .passed("Filled, the confirm card was asked for (approved here: it's Luno's own page), and it was sent")
                           : .failed("Asked first, but the form didn't submit")
        }
        await step(.twoTabs) {
            let first = self.surface("selftest-one", title: "Self-test 1"), second = self.surface("selftest-two", title: "Self-test 2")
            async let openFirst = first.perform(.openURL("\(base)/two?tab=1"), screenshot: false)
            async let openSecond = second.perform(.openURL("\(base)/two?tab=2"), screenshot: false)
            _ = await (openFirst, openSecond)
            let firstText = try await first.readScreen(includeText: true).text, secondText = try await second.readScreen(includeText: true).text
            let separate = first.tabID != nil && first.tabID != second.tabID
            return separate && firstText.contains("This is tab 1") && secondText.contains("This is tab 2")
                ? .passed("Each read its own page in its own tab") : .failed("The two tabs got mixed up")
        }
        await step(.framesAndShadow) {
            _ = await main.perform(.openURL("\(base)/"), screenshot: false)
            let page = try await main.readScreen(includeText: true)
            guard let shadow = page.elements(matching: "Shadow button").first else { return .failed("The button inside the shadow DOM wasn't seen") }
            guard let frame = page.elements(matching: "Frame button").first else { return .failed("The button inside the iframe wasn't seen") }
            _ = await main.perform(.click(.element(shadow.id)), screenshot: false)
            _ = await main.perform(.click(.element(frame.id)), screenshot: false)
            let text = try await main.readScreen(includeText: true).text
            let both = text.contains("Shadow button clicked") && text.contains("Frame button clicked")
            return both ? .passed("Read and clicked inside both") : .failed(text.contains("Shadow button clicked") ? "The iframe click didn't land" : "The shadow DOM click didn't land")
        }
        await step(.offLimits) {
            let probe = self.surface("selftest-limits", title: "Self-test limits")
            let chromePage = await probe.perform(.openURL("chrome://settings"), screenshot: false)
            let refused = !chromePage.result.succeeded && (chromePage.result.detail ?? chromePage.result.summary).contains("http")
            var storeMessage = ""
            if self.includesInternetChecks {
                let opened = await probe.perform(.openURL("https://chromewebstore.google.com/"), screenshot: false)
                do {
                    let store = try await probe.readScreen(includeText: true)
                    storeMessage = "it was readable (\(store.windowTitle ?? "no title") · \(store.url ?? "no address"))"
                } catch let error as BrowserError {
                    storeMessage = error.code == "unsupported_page" ? "plain" : error.message
                } catch {
                    storeMessage = error.localizedDescription
                }
                // Refused when opening or when reading: either way the words must be Luno's plain ones.
                if !opened.result.succeeded {
                    let detail = opened.result.detail ?? opened.result.summary
                    storeMessage = detail.contains("off limits") ? "plain" : "it didn't open: \(detail)"
                }
            }
            guard refused else { return .failed("chrome:// pages weren't refused plainly") }
            if !self.includesInternetChecks { return .passed("chrome:// pages are refused with a plain message") }
            return storeMessage == "plain" ? .passed("chrome:// pages and the Web Store get a plain message")
                                           : .failed("The Web Store didn't get the plain message: \(storeMessage)")
        }
        if includesInternetChecks {
            await step(.googleSearch) {
                let search = self.surface("selftest-search", title: "Self-test search")
                _ = await search.perform(.openURL("https://www.google.com/search?q=Luno+macOS+voice+assistant&hl=en"), screenshot: false)
                let text = try await search.readScreen(includeText: true).text
                let lowered = text.lowercased()
                if lowered.contains("unusual traffic") || lowered.contains("not a robot") { return .failed("Google asked for a CAPTCHA") }
                if lowered.contains("before you continue") { return .note("Google showed its cookie page first: accept it once in Chrome") }
                return text.count > 400 ? .passed("Read \(text.count) characters of results (summarising uses the brain and isn't run here)")
                                        : .failed("The results page came back nearly empty")
            }
            await step(.whatsAppWeb) { await self.checkWhatsAppWeb() }
        } else {
            set(.googleSearch, .skipped("Internet checks are off"))
            set(.whatsAppWeb, .skipped("Internet checks are off"))
        }
        reportReconnects()
        await closeOpenedTabs()
    }

    /// Runs one check; a thrown error is its failure.
    private func step(_ check: Check, _ body: () async throws -> Status) async {
        set(check, .running)
        do { set(check, try await body()) } catch { set(check, .failed((error as? BrowserError)?.message ?? error.localizedDescription)) }
    }

    private func surface(_ taskID: String, title: String) -> BrowserTabSurface {
        let surface = BrowserTabSurface(bridge: bridge, taskID: taskID + "-" + UUID().uuidString.prefix(6).lowercased(), kind: .browser, title: title)
        surfaces.append(surface)
        return surface
    }
    private var surfaces: [BrowserTabSurface] = []

    private func activeTabID() async -> Int? {
        guard let tabs = try? await bridge.send("tabs.list", [:], timeout: .seconds(5))["tabs"] as? [[String: Any]] else { return nil }
        return tabs.first { $0["active"] as? Bool == true }?["tabId"] as? Int
    }

    /// Never opens a second WhatsApp Web tab next to the user's (that would ask them to "Use here").
    private func checkWhatsAppWeb() async -> Status {
        if let tabs = try? await bridge.send("tabs.list", [:], timeout: .seconds(5))["tabs"] as? [[String: Any]],
           tabs.contains(where: { ($0["url"] as? String ?? "").contains("web.whatsapp.com") }) {
            return .passed("WhatsApp Web is open in your Chrome, so Luno can send there (nothing was sent)")
        }
        let whatsApp = surface("selftest-whatsapp", title: "Self-test WhatsApp")
        _ = await whatsApp.perform(.openURL("https://web.whatsapp.com/"), screenshot: false)
        for _ in 0..<10 {
            let text = ((try? await whatsApp.readScreen(includeText: true))?.text ?? "").lowercased()
            if text.contains("search or start") || text.contains("chats") { return .passed("Logged in: Luno can send in a background tab (nothing was sent)") }
            if text.contains("log in") || text.contains("scan") { return .note("Not logged in to WhatsApp Web: Luno uses the WhatsApp app instead") }
            try? await Task.sleep(for: .seconds(1.5))
        }
        return .note("WhatsApp Web didn't finish loading in 15 s")
    }

    private func reportReconnects() {
        guard let last = bridge.reconnects.last else {
            set(.reconnects, .note("Not seen yet. Quit and reopen Chrome, then run the self test again to see it reconnect"))
            return
        }
        let ago = RelativeDateTimeFormatter().localizedString(for: last.at, relativeTo: Date())
        let away = last.secondsAway < 10 ? String(format: "%.1f", last.secondsAway) : String(Int(last.secondsAway.rounded()))
        set(.reconnects, .passed("Came back by itself \(bridge.reconnects.count) time\(bridge.reconnects.count == 1 ? "" : "s"); last \(ago), after \(away) s away"))
    }

    /// Every tab the test opened is closed; the user's tabs are never touched.
    private func closeOpenedTabs() async {
        var ids = Set(surfaces.compactMap(\.tabID))
        for surface in surfaces { await surface.finish() }
        surfaces.removeAll()
        // A tab whose opening timed out has no id on Luno's side yet: find it by its task.
        let listed = (try? await bridge.send("agent.listTabs", [:], timeout: .seconds(5)))?["tabs"] as? [[String: Any]] ?? []
        for tab in listed where (tab["taskId"] as? String ?? "").hasPrefix("selftest-") { if let id = tab["tabId"] as? Int { ids.insert(id) } }
        guard !ids.isEmpty else { return }
        _ = try? await bridge.send("agent.closeTabs", ["tabIds": Array(ids)], timeout: .seconds(10))
    }
}

// MARK: - The test pages

nonisolated enum SelfTestPages {
    static let mainTitle = "Luno self-test"
    static let pageTwoTitle = "Luno self-test · page two"

    /// (status, content type, body) for a request path and query.
    static func response(path: String, query: [String: String]) -> (status: Int, body: String) {
        switch path {
        case "/": (200, main)
        case "/two-page": (200, page(pageTwoTitle, "<h1>Page two</h1><p>The link worked.</p>"))
        case "/two": (200, page("Self-test tab \(query["tab"].flatMap(Int.init) ?? 0)", "<h1>This is tab \(query["tab"].flatMap(Int.init) ?? 0)</h1>"))
        case "/frame": (200, page("Frame", "<p>Inside the iframe.</p><button id=fb onclick=\"document.getElementById('fo').textContent='Frame button clicked'\">Frame button</button><p id=fo></p>"))
        case "/submitted":
            (200, page("Sent", "<h1>Thanks, \(escape(query["name"] ?? ""))</h1><p>The form was submitted.</p>"))
        default: (404, page("Not found", "<p>Not found</p>"))
        }
    }

    static func page(_ title: String, _ body: String) -> String {
        "<!doctype html><html><head><meta charset=utf-8><title>\(escape(title))</title></head><body style=\"font:15px -apple-system,sans-serif;padding:24px\">\(body)</body></html>"
    }

    static let main = page(mainTitle, """
    <h1>Luno self-test page</h1>
    <p>Luno opened this page in its own tab to check that it can work in Chrome. It closes it when it's done.</p>
    <button onclick="document.getElementById('answer').textContent='The answer is 42'">Show the answer</button>
    <p id=answer></p>
    <p><a href="/two-page">Go to page two</a></p>
    <form action="/submitted" method="get">
      <label>Your name <input name=name></label>
      <label>Email <input name=email type=email></label>
      <button type=submit>Submit</button>
    </form>
    <luno-shadow></luno-shadow>
    <p id=shadowout></p>
    <iframe src="/frame" title="Test frame" style="width:420px;height:140px;border:1px solid #999"></iframe>
    <script>
      customElements.define("luno-shadow", class extends HTMLElement {
        connectedCallback() {
          const root = this.attachShadow({ mode: "open" });
          root.innerHTML = "<p>Inside the shadow DOM.</p><button>Shadow button</button>";
          root.querySelector("button").addEventListener("click", () => { document.getElementById("shadowout").textContent = "Shadow button clicked"; });
        }
      });
    </script>
    """)

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    /// "/two?tab=1" → ("/two", ["tab": "1"]).
    static func parse(_ target: String) -> (path: String, query: [String: String]) {
        let components = URLComponents(string: "http://127.0.0.1" + target)
        var query: [String: String] = [:]
        // A form sends spaces as "+", which URLComponents leaves alone.
        for item in components?.queryItems ?? [] { query[item.name] = (item.value ?? "").replacingOccurrences(of: "+", with: " ") }
        return (components?.path.isEmpty == false ? components!.path : "/", query)
    }
}

/// A tiny HTTP server on 127.0.0.1 for the self-test pages, only while the test runs.
nonisolated final class SelfTestPageServer: @unchecked Sendable {
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "in.luno.browser.selftest")

    /// The port it's listening on; nil if it couldn't start.
    func start() async -> Int? {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: .any)
        guard let listener = try? NWListener(using: parameters) else { return nil }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Int?, Never>) in
            let resumed = ResumeOnce(continuation)
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: resumed.resume(listener.port.map { Int($0.rawValue) })
                case .failed, .cancelled: resumed.resume(nil)
                default: break
                }
            }
            listener.start(queue: queue)
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { data, _, _, _ in
            let request = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let target = request.split(separator: "\r\n").first?.split(separator: " ").dropFirst().first.map(String.init) ?? "/"
            let (path, query) = SelfTestPages.parse(target)
            let (status, body) = SelfTestPages.response(path: path, query: query)
            let bytes = Data(body.utf8)
            let header = "HTTP/1.1 \(status) \(status == 200 ? "OK" : "Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(bytes.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
            connection.send(content: Data(header.utf8) + bytes, completion: .contentProcessed { _ in connection.cancel() })
        }
    }

    /// The listener reports several states; the caller waits for the first answer only.
    private final class ResumeOnce: @unchecked Sendable {
        private var continuation: CheckedContinuation<Int?, Never>?
        private let lock = NSLock()
        init(_ continuation: CheckedContinuation<Int?, Never>) { self.continuation = continuation }
        func resume(_ value: Int?) {
            lock.lock()
            let pending = continuation
            continuation = nil
            lock.unlock()
            pending?.resume(returning: value)
        }
    }
}
