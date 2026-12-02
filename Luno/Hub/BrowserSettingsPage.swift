//
//  BrowserSettingsPage.swift
//  Luno
//
//  Prompt 12G part 6: Settings → Browser. Live status (extension version,
//  the connection, the last real ping, Luno's open agent tabs and how often
//  Chrome came back by itself) and "Run self test", which runs the browser
//  matrix in the user's Chrome and shows pass or fail for each check.
//

import SwiftUI

struct BrowserSettingsPage: View {
    @ObservedObject var bridge: BrowserBridge
    @ObservedObject var setup: BrowserExtensionSetup
    @ObservedObject var selfTest: BrowserSelfTest
    @State private var agentTabs: [String] = []
    @State private var pingFailed = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Browser", subtitle: "Luno works in Chrome through its extension: background tabs for tasks, and your tab only when you ask.") {
            LunoCard(tab: LunoDS.Colors.browserPurple, padding: LunoDS.Spacing.sm) {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                    SettingRow(title: "Extension", detail: bridge.isExtensionOutdated ? bridge.outdatedExtensionMessage : nil) {
                        Text(bridge.extensionVersion.map { "\($0)\(bridge.isExtensionOutdated ? " (update)" : "")" } ?? "Not connected")
                            .lunoText(.callout).foregroundStyle(palette.text)
                    }
                    SettingRow(title: "Connection") {
                        LunoChip(title: connectionTitle, systemImage: bridge.isAlive && !pingFailed ? "checkmark.circle.fill" : "xmark.circle.fill",
                                 fill: bridge.isAlive && !pingFailed ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                    }
                    SettingRow(title: "Last ping", detail: "A real round trip, every 5 seconds while this page is open (2 s limit).") {
                        Text(pingText).lunoText(.callout).foregroundStyle(palette.text)
                    }
                    SettingRow(title: "Luno's agent tabs", detail: agentTabs.isEmpty ? nil : agentTabs.prefix(4).joined(separator: "\n")) {
                        Text(agentTabs.isEmpty ? "None open" : "\(agentTabs.count) open").lunoText(.callout).foregroundStyle(palette.text)
                    }
                    SettingRow(title: "Came back by itself", detail: "After Chrome restarts, the Mac wakes, or the extension's worker idles.") {
                        Text(reconnectText).lunoText(.callout).foregroundStyle(palette.text)
                    }
                    if !bridge.isConnected {
                        LunoButton(title: setup.isHostRegistered ? "Set up Chrome again" : "Set up Chrome", kind: .primary, size: .small) { setup.setUpChrome() }
                        if !setup.message.isEmpty {
                            Text(setup.message).lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }

            LunoCard(padding: LunoDS.Spacing.sm) {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Self test").lunoText(.headline).foregroundStyle(palette.text)
                            Text("Runs every browser check in your Chrome on Luno's own test pages, in background tabs it closes afterwards. It sends nothing: the form is Luno's, and WhatsApp Web is only checked.")
                                .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: LunoDS.Spacing.sm)
                        LunoButton(title: selfTest.isRunning ? "Running…" : "Run self test", systemImage: "checklist", kind: .primary, size: .small) {
                            Task { await selfTest.run() }
                        }
                        .disabled(selfTest.isRunning)
                    }
                    if selfTest.finishedAt != nil || selfTest.isRunning {
                        if let finished = selfTest.finishedAt, !selfTest.isRunning {
                            Text("\(selfTest.passedCount) passed, \(selfTest.failedCount) failed · \(finished.formatted(date: .omitted, time: .shortened))")
                                .lunoText(.callout).foregroundStyle(palette.text)
                        }
                        ForEach(selfTest.rows) { row in resultRow(row) }
                    }
                }
            }
        }
        .task {
            // Live while the page is open.
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func resultRow(_ row: BrowserSelfTest.Row) -> some View {
        let (icon, color): (String, Color) = switch row.status {
        case .waiting: ("circle", palette.secondaryText)
        case .running: ("arrow.triangle.2.circlepath", LunoDS.Colors.lunoYellow)
        case .passed: ("checkmark.circle.fill", LunoDS.Colors.researchGreen)
        case .failed: ("xmark.circle.fill", LunoDS.Colors.errorRed)
        case .note: ("info.circle.fill", LunoDS.Colors.lunoYellow)
        case .skipped: ("minus.circle", palette.secondaryText)
        }
        return HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
            Image(systemName: icon).foregroundStyle(color).font(.system(size: 14, weight: .semibold)).frame(width: 18)
                .accessibilityLabel(Text(accessibilityStatus(row.status)))
            VStack(alignment: .leading, spacing: 1) {
                Text(row.check.title).lunoText(.callout).foregroundStyle(palette.text)
                if !row.status.detail.isEmpty {
                    Text(row.status.detail).lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func accessibilityStatus(_ status: BrowserSelfTest.Status) -> String {
        switch status {
        case .waiting: "Not run"
        case .running: "Running"
        case .passed: "Passed"
        case .failed: "Failed"
        case .note: "Note"
        case .skipped: "Skipped"
        }
    }

    private var connectionTitle: String {
        guard bridge.isConnected else { return "Not connected" }
        if pingFailed || !bridge.isResponsive { return "Connected but not answering" }
        let since = bridge.connectedSince.map { " · since \($0.formatted(date: .omitted, time: .shortened))" } ?? ""
        return "\(bridge.browserDisplayName ?? "Chrome")\(since)"
    }

    private var pingText: String {
        guard bridge.isConnected, !pingFailed, let milliseconds = bridge.lastPingMilliseconds else { return pingFailed ? "No answer in 2 s" : "—" }
        let ago = bridge.lastHeard.map { RelativeDateTimeFormatter().localizedString(for: $0, relativeTo: Date()) } ?? ""
        return "\(milliseconds) ms · \(ago)"
    }

    private var reconnectText: String {
        guard let last = bridge.reconnects.last else { return "Not yet" }
        return "\(bridge.reconnects.count)× · last after \(Int(last.secondsAway.rounded())) s"
    }

    private func refresh() async {
        guard bridge.isConnected else {
            agentTabs = []
            pingFailed = false
            return
        }
        pingFailed = !(await bridge.ping())
        let tabs = (try? await bridge.send("agent.listTabs", [:], timeout: .seconds(3), waitsForReconnect: false))?["tabs"] as? [[String: Any]] ?? []
        agentTabs = tabs.map { ($0["purpose"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? ($0["title"] as? String ?? "Tab") }
    }
}
