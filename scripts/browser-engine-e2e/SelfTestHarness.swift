//
//  SelfTestHarness.swift
//  Prompt 12G part 6: Settings → Browser's self test, run against a throwaway
//  Chrome for Testing profile (headless) with this build's extension. Never the
//  user's Chrome. The internet checks (Google, WhatsApp Web) are off here; the
//  rest run on Luno's own pages. Chrome is then quit and reopened, and the
//  second run must show the extension came back by itself.
//
//    scripts/test-browser-selftest.sh
//

import AppKit

@main
struct SelfTestHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        exit(await run())
    }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }

    static func run() async -> Int32 {
        // The newest Chrome for Testing Playwright installed (chromium-NNNN; the number changes with every Playwright update).
        let playwrightCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/ms-playwright")
        let newestChromium = ((try? FileManager.default.contentsOfDirectory(atPath: playwrightCache.path)) ?? [])
            .filter { $0.hasPrefix("chromium-") }
            .max { (Int($0.dropFirst("chromium-".count)) ?? 0) < (Int($1.dropFirst("chromium-".count)) ?? 0) } ?? "chromium-missing"
        let chrome = playwrightCache.appendingPathComponent("\(newestChromium)/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        guard FileManager.default.isExecutableFile(atPath: chrome.path) else { print("SKIP  Chrome for Testing isn't installed (Playwright's chromium)"); return 0 }
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-selftest-\(UUID().uuidString.prefix(8))")
        let profile = root.appendingPathComponent("profile"), extensionFolder = root.appendingPathComponent("extension")
        try? FileManager.default.createDirectory(at: profile.appendingPathComponent("NativeMessagingHosts"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all {
            try? file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
        }
        let host = BrowserExtensionSetup.hostManifest(executablePath: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
        try? JSONSerialization.data(withJSONObject: host).write(to: profile.appendingPathComponent("NativeMessagingHosts/in.luno.browser.json"))
        let socket = "/tmp/luno-selftest-\(getpid()).sock"
        let bridge = BrowserBridge(socketPath: socket)
        bridge.start()

        func launchChrome() -> Process {
            let browser = Process()
            browser.executableURL = chrome
            browser.arguments = ["--headless=new", "--user-data-dir=\(profile.path)", "--load-extension=\(extensionFolder.path)",
                                 "--disable-extensions-except=\(extensionFolder.path)", "--no-first-run", "--no-default-browser-check",
                                 "--window-size=1280,800", "about:blank"]
            var environment = ProcessInfo.processInfo.environment
            environment["LUNO_BROWSER_SOCKET"] = socket
            browser.environment = environment
            browser.standardOutput = FileHandle.nullDevice
            browser.standardError = FileHandle.nullDevice
            try? browser.run()
            return browser
        }
        var browser = launchChrome()
        defer {
            browser.terminate()
            bridge.stop()
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(atPath: socket)
        }
        let connected = await waitFor(25) { bridge.isConnected }
        check(connected, "this build's extension connected (\(bridge.extensionVersion ?? "none"))")
        guard connected else { return 1 }

        let selfTest = BrowserSelfTest(bridge: bridge)
        // LUNO_SELFTEST_INTERNET=1 adds Google, WhatsApp Web (never logged in here) and the Web Store.
        selfTest.includesInternetChecks = ProcessInfo.processInfo.environment["LUNO_SELFTEST_INTERNET"] == "1"
        await selfTest.run()
        for row in selfTest.rows {
            switch row.status {
            case .passed(let detail): check(true, "\(row.check.title): \(detail)")
            case .failed(let detail): check(false, "\(row.check.title): \(detail)")
            case .note(let detail), .skipped(let detail): print("INFO  \(row.check.title): \(detail)")
            case .waiting, .running: check(false, "\(row.check.title) never finished")
            }
        }
        let leftOpen = ((try? await bridge.send("agent.listTabs", [:]))?["tabs"] as? [Any])?.count ?? -1
        check(leftOpen == 0, "every tab the self test opened is closed (\(leftOpen) left)")

        // Quit Chrome and reopen it: the extension must come back by itself.
        browser.terminate()
        browser.waitUntilExit()
        let quitAt = Date()
        let noticed = await waitFor(10) { !bridge.isConnected }
        print("INFO  Chrome quit; Luno \(noticed ? "noticed in \(String(format: "%.1f", Date().timeIntervalSince(quitAt))) s" : "still showed it connected after 10 s")")
        browser = launchChrome()
        let back = await waitFor(30) { bridge.isConnected }
        check(back && bridge.reconnects.count == 1, "after Chrome restarted, the extension reconnected by itself (\(bridge.reconnects.count) reconnect)")
        await selfTest.run()
        let reconnectRow = selfTest.rows.first { $0.check == .reconnects }
        if case .passed(let detail)? = reconnectRow?.status { check(true, "the self test reports it: \(detail)") }
        else { check(false, "the self test didn't report the reconnect (\(reconnectRow?.status.detail ?? "missing"))") }
        check(selfTest.failedCount == 0, "the second run passes too (\(selfTest.passedCount) passed)")

        // A frozen Chrome: the socket stays open, but real pings go unanswered.
        bridge.livenessSilence = 1
        bridge.livenessInterval = .milliseconds(500)
        kill(browser.processIdentifier, SIGSTOP)
        let flagged = await waitFor(15) { !bridge.isAlive }
        check(flagged && bridge.isConnected, "a frozen Chrome is flagged as not answering though its socket is open (alive: \(bridge.isAlive))")
        kill(browser.processIdentifier, SIGCONT)
        let recovered = await waitFor(15) { bridge.isAlive }
        check(recovered, "and is answering again once Chrome resumes")
        print(failures == 0 ? "All browser self-test checks passed" : "FAIL  \(failures) browser self-test check(s)")
        return failures == 0 ? 0 : 1
    }
}
