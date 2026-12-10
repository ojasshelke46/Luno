//
//  PerfHarness.swift
//  Prompt 12H FIX 4: what a running browser task costs Luno. A task works in
//  a background agent tab (throwaway Chrome for Testing) with its preview
//  visible, reading the page every 2 s like planner steps, for 20 s.
//  Measures Luno's CPU, memory, main-thread stalls and browser action times,
//  then 10 s idle. Budgets: CPU < 10% working and < 2% idle, memory < 400 MB,
//  each browser action < 800 ms.
//
//    scripts/test-performance.sh [--baseline]
//

import AppKit

@main
struct PerfHarness {
    static func main() async {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        exit(await run())
    }

    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    /// Main-thread stalls: a 50 ms timer and how late it fires.
    @MainActor final class StallMeter {
        var worst = 0.0, overHundred = 0
        private var last = Date()
        private var timer: Timer?
        func start() {
            last = Date()
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    let late = Date().timeIntervalSince(self.last) - 0.05
                    self.worst = max(self.worst, late)
                    if late > 0.1 { self.overHundred += 1 }
                    self.last = Date()
                }
            }
        }
        func reset() { worst = 0; overHundred = 0; last = Date() }
    }

    static func run() async -> Int32 {
        // The newest Chrome for Testing Playwright installed (chromium-NNNN; the number changes with every Playwright update).
        let playwrightCache = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Caches/ms-playwright")
        let newestChromium = ((try? FileManager.default.contentsOfDirectory(atPath: playwrightCache.path)) ?? [])
            .filter { $0.hasPrefix("chromium-") }
            .max { (Int($0.dropFirst("chromium-".count)) ?? 0) < (Int($1.dropFirst("chromium-".count)) ?? 0) } ?? "chromium-missing"
        let chrome = playwrightCache.appendingPathComponent("\(newestChromium)/chrome-mac-arm64/Google Chrome for Testing.app/Contents/MacOS/Google Chrome for Testing")
        guard FileManager.default.isExecutableFile(atPath: chrome.path) else { print("SKIP  Chrome for Testing isn't installed"); return 0 }
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-perf-\(UUID().uuidString.prefix(8))")
        let profile = root.appendingPathComponent("profile"), extensionFolder = root.appendingPathComponent("extension")
        try? FileManager.default.createDirectory(at: profile.appendingPathComponent("NativeMessagingHosts"), withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: extensionFolder, withIntermediateDirectories: true)
        for file in BrowserExtensionFiles.all { try? file.contents.write(to: extensionFolder.appendingPathComponent(file.name), atomically: true, encoding: .utf8) }
        let host = BrowserExtensionSetup.hostManifest(executablePath: URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL.path)
        try? JSONSerialization.data(withJSONObject: host).write(to: profile.appendingPathComponent("NativeMessagingHosts/in.luno.browser.json"))
        let socket = "/tmp/luno-perf-\(getpid()).sock"
        let port = 19_000 + Int(getpid() % 1000)
        let server = Process()
        server.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        server.arguments = ["python3", "-m", "http.server", String(port), "--bind", "127.0.0.1", "--directory",
                            URL(fileURLWithPath: "scripts/browser-engine-e2e/fixtures").standardizedFileURL.path]
        server.standardOutput = FileHandle.nullDevice; server.standardError = FileHandle.nullDevice
        try? server.run()
        let bridge = BrowserBridge(socketPath: socket)
        bridge.start()
        let browser = Process()
        browser.executableURL = chrome
        browser.arguments = ["--headless=new", "--user-data-dir=\(profile.path)", "--load-extension=\(extensionFolder.path)",
                             "--disable-extensions-except=\(extensionFolder.path)", "--no-first-run", "--no-default-browser-check",
                             "--window-size=1280,800", "http://127.0.0.1:\(port)/user.html"]
        var environment = ProcessInfo.processInfo.environment
        environment["LUNO_BROWSER_SOCKET"] = socket
        browser.environment = environment
        browser.standardOutput = FileHandle.nullDevice; browser.standardError = FileHandle.nullDevice
        defer { browser.terminate(); server.terminate(); bridge.stop(); try? FileManager.default.removeItem(at: root); try? FileManager.default.removeItem(atPath: socket) }
        try? await Task.sleep(for: .milliseconds(1500))
        try? browser.run()
        let deadline = ContinuousClock.now + .seconds(25)
        while !bridge.isConnected, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(100)) }
        guard bridge.isConnected else { print("FAIL  the extension didn't connect"); return 1 }

        // A running task with its preview visible, like step 4 of the session.
        let scheduler = TaskScheduler { _ in throw BrainFailure("no planner in this harness") }
        scheduler.browser = bridge
        let ghosts = CommandLine.arguments.contains("--no-ghosts") ? nil : GhostCursorController(scheduler: scheduler)
        _ = ghosts
        var actionTimes: [Double] = []
        let workSeconds = 20.0
        let stalls = StallMeter()
        stalls.start()
        var cpuStart = 0.0, wallStart = Date()
        let finished = Task<Void, Never>.detached {}
        _ = finished
        var done = false
        scheduler.start(goal: "research Luau updates", plan: EnginePlan(engine: .browser, appName: "Chrome", kind: .research)) { surface, item in
            guard let tab = surface as? BrowserTabSurface else { return WebSearchRequest.failedReport(item.goal, "no tab") }
            try? await tab.open("http://127.0.0.1:\(port)/article.html")
            let probe = await tab.thumbnail()
            print("INFO  preview picture: \(probe.map { "\(Int($0.size.width))×\(Int($0.size.height))" } ?? "none")")
            stalls.reset(); cpuStart = cpuSeconds(); wallStart = Date()
            let end = ContinuousClock.now + .seconds(workSeconds)
            while ContinuousClock.now < end {
                let started = ContinuousClock.now
                _ = try? await tab.readScreen(includeText: true)  // like a planner step
                let elapsed = ContinuousClock.now - started
                actionTimes.append(Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15)
                try? await Task.sleep(for: .seconds(2))
            }
            done = true
            return WebSearchRequest.failedReport(item.goal, "done")
        }
        while !done { try? await Task.sleep(for: .milliseconds(200)) }
        let workCPU = (cpuSeconds() - cpuStart) / Date().timeIntervalSince(wallStart) * 100
        let workStall = stalls.worst * 1000, workStallCount = stalls.overHundred
        let memory = footprintMB()
        scheduler.stopAll()
        try? await Task.sleep(for: .seconds(2))
        // Idle.
        stalls.reset()
        let idleStart = cpuSeconds(), idleWall = Date()
        try? await Task.sleep(for: .seconds(10))
        let idleCPU = (cpuSeconds() - idleStart) / Date().timeIntervalSince(idleWall) * 100
        let sorted = actionTimes.sorted()
        let p50 = sorted.isEmpty ? 0 : sorted[sorted.count / 2], worstAction = sorted.last ?? 0
        print(String(format: "INFO  working: CPU %.1f%% · memory %.0f MB · main-thread worst stall %.0f ms (%d over 100 ms) · page read p50 %.0f ms, max %.0f ms (%d reads)",
                     workCPU, memory, workStall, workStallCount, p50, worstAction, actionTimes.count))
        print(String(format: "INFO  idle: CPU %.1f%%", idleCPU))
        if CommandLine.arguments.contains("--baseline") { return 0 }
        var failures = 0
        func check(_ ok: Bool, _ what: String) { print(ok ? "PASS  \(what)" : "FAIL  \(what)"); if !ok { failures += 1 } }
        check(workCPU < 10, String(format: "CPU while a browser task runs < 10%% (%.1f%%)", workCPU))
        check(idleCPU < 2, String(format: "CPU idle < 2%% (%.1f%%)", idleCPU))
        check(memory < 400, String(format: "memory < 400 MB (%.0f MB)", memory))
        check(worstAction < 800, String(format: "every browser action < 800 ms (max %.0f ms)", worstAction))
        check(workStall < 250, String(format: "the main thread never stalls for long (worst %.0f ms)", workStall))
        let pictures = ghosts?.thumbnailsTaken ?? 0
        check(ghosts == nil || (3...6).contains(pictures), "the preview kept getting pictures, every 5 s (\(pictures) in \(Int(workSeconds)) s)")
        return failures == 0 ? 0 : 1
    }
}
