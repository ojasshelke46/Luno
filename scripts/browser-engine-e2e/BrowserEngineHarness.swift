//
//  BrowserEngineHarness.swift
//  Prompt 12E Part D2: the browser engine end to end, in a throwaway Chrome
//  for Testing profile (never the user's Chrome): the real extension (agent
//  engine over chrome.debugger), the real native-messaging relay and
//  BrowserBridge on a temporary socket, fixture pages on a local server.
//
//  Checks: tasks get background tabs in coloured groups; clicks and typing
//  are real DevTools input (trusted events); the user's tab stays active and
//  untouched; one task per tab; screenshots of background tabs; WhatsApp Web
//  through the same flow as the app, twice in a row; release detaches.
//
//    scripts/test-browser-engine.sh
//

import AppKit

@main
struct BrowserEngineHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let code = await run()
        exit(code)
    }

    static func run() async -> Int32 {
        // The newest Chrome for Testing Playwright installed (chromium-NNNN; the number changes with every Playwright update).
        let playwrightCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/ms-playwright")
        let newestChromium = ((try? FileManager.default.contentsOfDirectory(atPath: playwrightCache.path)) ?? [])
            .filter { $0.hasPrefix("chromium-") }
            .max { (Int($0.dropFirst("chromium-".count)) ?? 0) < (Int($1.dropFirst("chromium-".count)) ?? 0) } ?? "chromium-missing"
        let chrome = playwrightCache.appendingPathComponent("\(newestChromium)/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        guard FileManager.default.isExecutableFile(atPath: chrome.path) else { print("SKIP  Chrome for Testing isn't installed (Playwright's chromium)"); return 0 }
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-browser-engine-\(UUID().uuidString.prefix(8))")
        let profile = root.appendingPathComponent("profile"), extensionFolder = root.appendingPathComponent("extension")
        try? FileManager.default.createDirectory(at: profile.appendingPathComponent("NativeMessagingHosts"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all {
            try? file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8)
        }
        let host = BrowserExtensionSetup.hostManifest(executablePath: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
        try? JSONSerialization.data(withJSONObject: host).write(to: profile.appendingPathComponent("NativeMessagingHosts/in.luno.browser.json"))
        // Short path: Unix socket paths are limited to 104 bytes.
        let socket = "/tmp/luno-engine-\(getpid()).sock"

        // Fixture pages.
        let port = 18_000 + Int(getpid() % 1000)
        let fixtures = URL(fileURLWithPath: "scripts/browser-engine-e2e/fixtures").standardizedFileURL
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory", fixtures.path]
        server.standardOutput = FileHandle.nullDevice
        server.standardError = FileHandle.nullDevice
        try? server.run()
        let base = "http://127.0.0.1:\(port)"

        let bridge = BrowserBridge(socketPath: socket)
        bridge.start()
        let browser = Process()
        browser.executableURL = chrome
        browser.arguments = ["--headless=new", "--user-data-dir=\(profile.path)", "--load-extension=\(extensionFolder.path)",
                             "--disable-extensions-except=\(extensionFolder.path)", "--no-first-run", "--no-default-browser-check",
                             "--window-size=1280,800", "--autoplay-policy=no-user-gesture-required", "\(base)/user.html"]
        var environment = ProcessInfo.processInfo.environment
        environment["LUNO_BROWSER_SOCKET"] = socket
        browser.environment = environment
        browser.standardOutput = FileHandle.nullDevice
        browser.standardError = FileHandle.nullDevice
        defer {
            browser.terminate()
            server.terminate()
            bridge.stop()
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(atPath: socket)
        }
        try? await Task.sleep(for: .milliseconds(1500))
        try? browser.run()

        let connected = await waitFor(25) { bridge.isConnected }
        check(connected, "the extension connected through the native relay (\(bridge.extensionVersion ?? "no version"))")
        guard connected else { return 1 }
        check(bridge.extensionVersion == BrowserBridge.bundledExtensionVersion, "it's this build's extension (\(BrowserBridge.bundledExtensionVersion))")

        func activeTab() async -> (url: String, id: Int)? {
            guard let tabs = try? await bridge.send("tabs.list", [:])["tabs"] as? [[String: Any]],
                  let active = tabs.first(where: { $0["active"] as? Bool == true }) else { return nil }
            return (active["url"] as? String ?? "", active["tabId"] as? Int ?? -1)
        }
        _ = await waitFor(10) { false }
        let userTab = await activeTab()
        check(userTab?.url.hasSuffix("/user.html") == true, "the user's tab is active before any task")

        // 1. A search task in a background tab.
        let started = ContinuousClock.now
        let search = BrowserTabSurface(bridge: bridge, taskID: "task-search", kind: .research, title: "Search Wispr Flow")
        var step = await search.perform(.openURL("\(base)/search.html"), screenshot: false)
        check(step.result.succeeded && search.tabID != nil, "the task opened its own background tab (\(step.result.summary))")
        var screen = (try? await search.readScreen(includeText: true))
        let box = screen?.elements.first { $0.label == "Search" && $0.role != "AXButton" }
        check(box != nil && (box?.frame.width ?? 0) > 100, "reads the page's elements with their boxes (\(screen?.elements.count ?? 0) elements)")
        step = await search.perform(.click(.element(box?.id ?? "")), screenshot: false)
        check(step.result.succeeded, "clicks the search box through DevTools input")
        step = await search.perform(.typeText("wispr flow", into: box?.id), screenshot: false)
        step = await search.perform(.key("enter"), screenshot: false)
        screen = try? await search.readScreen(includeText: true)
        let text = screen?.recognizedText.joined(separator: "\n") ?? ""
        check(text.contains("Wispr Flow — voice dictation"), "typed, pressed Enter and got results in the background tab")
        check(text.contains("searched: wispr flow") && text.contains("focus: true") && !text.contains("trusted clicks: 0"),
              "the page saw a focused document and a trusted click (\(text.split(separator: "\n").last ?? ""))")
        let searchSeconds = started.duration(to: .now)
        let afterSearch = await activeTab()
        check(afterSearch?.id == userTab?.id, "the user's tab stayed active the whole time")
        let shots = try? await search.captureScreens()
        check((shots?.first?.screenshotWidthInPixels ?? 0) > 400, "captures the background tab as a screenshot (\(shots?.first?.screenshotWidthInPixels ?? 0) px wide)")
        if let data = shots?.first?.imageData { try? data.write(to: URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/dev/null")) }

        // 2. One task per tab: another task can't drive this tab or the user's.
        let intruder = BrowserTabSurface(bridge: bridge, taskID: "task-other", title: "Other")
        let stolen = try? await bridge.send("agent.click", ["taskId": "task-other", "tabId": search.tabID ?? -1, "x": 10, "y": 10])
        check(stolen == nil, "another task can't act in a tab it doesn't own")
        let userTabTouch = try? await bridge.send("agent.type", ["taskId": "task-other", "tabId": userTab?.id ?? -1, "text": "x"])
        check(userTabTouch == nil, "the user's own tab is read-only for agents")
        _ = intruder

        // 3. WhatsApp Web through the app's own flow, twice, the second with "him".
        let whatsapp = BrowserTabSurface(bridge: bridge, taskID: "task-whatsapp", kind: .operator, title: "WhatsApp Rahul")
        let runner = ComputerTaskRunner(session: whatsapp) { _ in throw BrainFailure("the planner isn't used for the WhatsApp route") }
        runner.whatsAppTarget = { ComputerTaskRunner.WhatsAppTarget(appName: nil, webURL: "\(base)/whatsapp.html") }
        runner.settleDelay = .milliseconds(100)
        var cards: [ConfirmationCard] = []
        runner.confirm = { confirmation in cards.append(confirmation.card); return true }
        runner.choose = { _, options in options.firstIndex(of: "Rahul Sharma") }
        var reports: [ComputerTaskRunner.Report] = []
        runner.onFinish = { reports.append($0) }
        let firstStarted = ContinuousClock.now
        runner.start(goal: "send Rahul Sharma 'reaching in 10 mins' on WhatsApp")
        _ = await waitFor(40) { !reports.isEmpty }
        let firstSeconds = firstStarted.duration(to: .now)
        check(reports.first.map { if case .done = $0.outcome { true } else { false } } == true && reports.first?.spoken.hasPrefix("Sent to Rahul Sharma") == true,
              "WhatsApp Web in a background tab: \"\(reports.first?.spoken ?? "no report")\"")
        if let first = reports.first, first.spoken.hasPrefix("Sent") == false {
            print("INFO  steps: " + first.steps.map { "\($0.number). \($0.summary)\($0.succeeded ? "" : " ✗ \($0.detail ?? "")")" }.joined(separator: " | "))
        }
        check(cards.first?.recipientName == "Rahul Sharma" && cards.first?.text == "reaching in 10 mins", "the confirm card named the contact and the exact message")
        var referents = ConversationReferents()
        if let goal = reports.first?.goal, let request = WhatsAppRequest.parse(goal), case .name(let name) = request.recipient {
            referents.contact = .init(name: name, handle: nil, app: "WhatsApp")
        }
        let followUp = referents.resolve("send him 'start without me'")
        runner.start(goal: followUp)
        _ = await waitFor(40) { reports.count == 2 }
        check(reports.count == 2 && reports[1].spoken.hasPrefix("Sent to Rahul Sharma"), "\"send him …\" went to the same contact: \"\(reports.count == 2 ? reports[1].spoken : "no report")\"")
        let page = try? await whatsapp.readScreen(includeText: true)
        check(page?.windowTitle == "WhatsApp (2 sent to Rahul Sharma)", "both messages are in the chat (\(page?.windowTitle ?? "?"))")
        check(await activeTab()?.id == userTab?.id, "the user's tab is still the active one")

        // 4. Prompt 12H FIX 2: agent tabs are quiet; the user's tab is read without opening anything.
        func tabCount() async -> Int { ((try? await bridge.send("tabs.list", [:]))?["tabs"] as? [Any])?.count ?? -1 }
        let video = BrowserTabSurface(bridge: bridge, taskID: "task-video", kind: .research, title: "Roblox video")
        _ = await video.perform(.openURL("\(base)/video.html"), screenshot: false)
        try? await Task.sleep(for: .milliseconds(1500))
        var videoTab = (try? await bridge.send("tabs.list", [:]))?["tabs"] as? [[String: Any]]
        var videoTitle = videoTab?.first { $0["tabId"] as? Int == video.tabID }?["title"] as? String ?? "?"
        check(videoTitle == "video: paused", "an agent tab never autoplays, even with Chrome's autoplay policy open (\(videoTitle))")
        let mutedReply = try? await bridge.send("agent.allowMedia", ["taskId": "task-video", "tabId": video.tabID ?? -1, "allow": true])
        try? await Task.sleep(for: .milliseconds(1200))
        videoTab = (try? await bridge.send("tabs.list", [:]))?["tabs"] as? [[String: Any]]
        videoTitle = videoTab?.first { $0["tabId"] as? Int == video.tabID }?["title"] as? String ?? "?"
        check(mutedReply != nil && videoTitle == "video: playing", "it plays only when the user asked (\(videoTitle))")
        _ = try? await bridge.send("agent.allowMedia", ["taskId": "task-video", "tabId": video.tabID ?? -1, "allow": false])
        let before = await tabCount()
        let read = try? await bridge.send("tabs.readActive", ["screenshot": false])
        check((read?["text"] as? String)?.contains("The user's own tab") == true && read?["tabId"] as? Int == userTab?.id,
              "\"this page\" reads the user's active tab")
        let countAfterRead = await tabCount(), activeAfterRead = await activeTab()
        check(countAfterRead == before && activeAfterRead?.id == userTab?.id, "reading it opened nothing and switched nothing (\(before) tabs)")
        // "Use my current window": a search loads in the user's tab instead of a new one.
        let inUsersTab = BrowserTabSurface(bridge: bridge, taskID: "task-rule", kind: .research, title: "Luau docs", onThisPage: true)
        inUsersTab.navigatesUserTab = true
        let ruled = await inUsersTab.perform(.openURL("\(base)/search.html"), screenshot: false)
        let afterRule = await activeTab(), countAfterRule = await tabCount()
        check(ruled.result.succeeded && inUsersTab.tabID == userTab?.id && afterRule?.url.hasSuffix("/search.html") == true && countAfterRule == before,
              "under \"use my tab\", the search loaded in the user's tab (\(ruled.result.summary))")
        await inUsersTab.finish()

        // Prompt 12H FIX 4: scrolling in a background tab is checked, with a fallback.
        let reader = BrowserTabSurface(bridge: bridge, taskID: "task-scroll", kind: .research, title: "Article")
        _ = await reader.perform(.openURL("\(base)/article.html"), screenshot: false)
        let scrolled = try? await bridge.send("agent.scroll", ["taskId": "task-scroll", "tabId": reader.tabID ?? -1, "dy": 600])
        let scrollAfter = scrolled?["after"] as? [Double], scrollBefore = scrolled?["before"] as? [Double]
        let fromY: Double = scrollBefore?.last ?? -1, toY: Double = scrollAfter?.last ?? -1
        let method: String = scrolled?["method"] as? String ?? "failed"
        check(toY > fromY, "scrolling a background tab moves the page (\(method): \(Int(fromY)) → \(Int(toY)))")
        let atEnd = try? await bridge.send("agent.scroll", ["taskId": "task-scroll", "tabId": reader.tabID ?? -1, "dy": -100000])
        _ = atEnd
        let pastTop = try? await bridge.send("agent.scroll", ["taskId": "task-scroll", "tabId": reader.tabID ?? -1, "dy": -600])
        check(pastTop == nil, "scrolling past the top says it didn't move instead of claiming success")
        let userAfterScroll = await activeTab()
        check(userAfterScroll?.id == userTab?.id, "the user's tab stayed active while Luno scrolled its own")
        await reader.finish()

        // Prompt 12H FIX 3: Luno's tabs are known, closed by description, in the background.
        let registry = TabRegistryController(bridge: bridge)
        let known = await registry.refresh()
        check(known.contains { $0.tabID == video.tabID } && !known.contains { $0.tabID == userTab?.id },
              "the registry lists Luno's tabs (\(known.count)) and not the user's")
        _ = try? await bridge.send("agent.allowMedia", ["taskId": "task-video", "tabId": video.tabID ?? -1, "allow": true])
        try? await Task.sleep(for: .milliseconds(1200))
        let playing = await registry.refresh()
        let videoRequest = TabCloseCommand.parse("Close the video tab you opened") ?? .allOfLunos
        let targets = TabCloseCommand.resolve(videoRequest, in: playing)
        check(targets.map(\.tabID) == [video.tabID ?? -1], "\"the video tab you opened\" is the playing one (\(targets.map(\.pickerLabel)))")
        let beforeClose = await tabCount(), activeBeforeClose = await activeTab()
        let closedVideo = (try? await registry.close(targets)) ?? 0
        let activeAfterClose = await activeTab(), countAfterClose = await tabCount()
        check(closedVideo == 1 && countAfterClose == beforeClose - 1 && activeAfterClose?.id == activeBeforeClose?.id,
              "closed it in the background without switching tabs (\(beforeClose) → \(countAfterClose))")
        let refusedUsers = try? await bridge.send("agent.closeTabs", ["tabIds": [userTab?.id ?? -1]])
        let countAfterRefusal = await tabCount()
        check((refusedUsers?["refused"] as? [Any])?.count == 1 && countAfterRefusal == countAfterClose, "the user's tab is never closed by Luno")
        let closeVideoAgain = try? await bridge.send("agent.click", ["taskId": "task-video", "tabId": video.tabID ?? -1, "x": 5, "y": 5])
        check(closeVideoAgain == nil, "the closed tab's debugger session is gone cleanly")
        await video.finish()
        let everything = TabCloseCommand.resolve(TabCloseCommand.parse("close all your tabs") ?? .described([]), in: await registry.refresh())
        let closedAll = (try? await registry.close(everything)) ?? 0
        let remaining = (try? await bridge.send("tabs.list", [:]))?["tabs"] as? [[String: Any]] ?? []
        check(closedAll == everything.count && remaining.count == 1 && remaining.first?["tabId"] as? Int == userTab?.id,
              "\"close all your tabs\" closed Luno's \(closedAll) and left only the user's")

        // 5. Release: the ghost and the debugger go, the tab stays for the user.
        await search.finish()
        await whatsapp.finish()
        let after = try? await bridge.send("agent.click", ["taskId": "task-search", "tabId": search.tabID ?? -1, "x": 5, "y": 5])
        check(after == nil, "a released tab no longer takes the task's commands")
        print(String(format: "INFO  search task %.1f s · first WhatsApp send %.1f s", seconds(searchSeconds), seconds(firstSeconds)))
        print(failures == 0 ? "All browser engine checks passed" : "\(failures) browser engine check(s) failed")
        return failures == 0 ? 0 : 1
    }

    static func seconds(_ duration: Duration) -> Double { Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18 }

    static func waitFor(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return condition()
    }
}
