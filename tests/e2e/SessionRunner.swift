//
//  SessionRunner.swift
//  Prompt 12H FIX 6: runs the Roblox session and five more, each in a fresh
//  throwaway Chrome, and writes the results for the OJT report.
//

import AppKit

@main
struct SessionRunner {
    static func main() async {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let sessions: [(String, String, @MainActor (SessionKit) async -> Void)] = [
            ("Roblox", "article.html", RobloxSession.run),
            ("Follow-up", "user.html", MoreSessions.followUpSearch),
            ("Correction", "user.html", MoreSessions.correctionMidTask),
            ("Tabs", "user.html", MoreSessions.tabReferences),
            ("Media", "article.html", MoreSessions.mediaRule),
            ("Diagram", "user.html", MoreSessions.diagramFollowUps),
        ]
        let only = CommandLine.arguments.dropFirst().first { !$0.hasPrefix("-") && !$0.hasPrefix("/") }
        var all: [StepResult] = []
        for (name, page, run) in sessions where only == nil || only == name {
            guard let kit = await SessionKit.start(userPage: page) else { exit(1) }
            await run(kit)
            all += kit.results
            kit.stop()
            try? await Task.sleep(for: .milliseconds(500))
        }
        let passed = all.filter(\.passed).count
        print("INFO  \(passed)/\(all.count) steps behaved as expected")
        if let output = CommandLine.arguments.first(where: { $0.hasPrefix("/") && $0 != CommandLine.arguments[0] }) {
            let rows = all.map { "| \($0.session) | \($0.number) | \($0.said) | \($0.expected) | \($0.passed ? "✓" : "✗") | \($0.milliseconds) ms | \($0.notes) |" }
            try? ("| Session | # | Said | Expected | OK | Time | Notes |\n|---|---|---|---|---|---|---|\n" + rows.joined(separator: "\n") + "\n")
                .write(toFile: output, atomically: true, encoding: .utf8)
        }
        print(passed == all.count ? "All session steps passed" : "\(all.count - passed) session step(s) failed")
        exit(passed == all.count ? 0 : 1)
    }
}
