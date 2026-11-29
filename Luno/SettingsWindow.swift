//
//  SettingsWindow.swift
//  Luno
//
//  Luno's Settings window: Connections (apps through Composio, and Chrome)
//  and Routines (scheduled agent jobs: list, add, edit, pause, run now).
//  Opened from the panel's Settings button or a luno://connections link.
//

import AppKit
import Combine
import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case connections = "Connections"
    case routines = "Routines"
    var id: String { rawValue }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    private let selection = SettingsSelection()
    private let manager: CompanionManager

    init(manager: CompanionManager) {
        self.manager = manager
    }

    func show(tab: SettingsTab) {
        selection.tab = tab
        if window == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 620, height: 560), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Luno Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView(selection: selection, manager: manager, connections: manager.connections,
                                                                      browser: manager.browserBridge, browserSetup: manager.browserSetup, routines: manager.routines))
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class SettingsSelection: ObservableObject {
    @Published var tab: SettingsTab = .connections
}

struct SettingsView: View {
    @ObservedObject var selection: SettingsSelection
    let manager: CompanionManager
    @ObservedObject var connections: AppConnections
    @ObservedObject var browser: BrowserBridge
    @ObservedObject var browserSetup: BrowserExtensionSetup
    @ObservedObject var routines: RoutineStore

    var body: some View {
        TabView(selection: $selection.tab) {
            ConnectionsSettingsView(connections: connections, browser: browser, browserSetup: browserSetup)
                .tabItem { Label("Connections", systemImage: "link") }
                .tag(SettingsTab.connections)
            RoutinesSettingsView(manager: manager, routines: routines)
                .tabItem { Label("Routines", systemImage: "alarm") }
                .tag(SettingsTab.routines)
        }
        .padding(16)
        .frame(minWidth: 560, minHeight: 480)
    }
}

// MARK: - Connections

private struct ConnectionsSettingsView: View {
    @ObservedObject var connections: AppConnections
    @ObservedObject var browser: BrowserBridge
    @ObservedObject var browserSetup: BrowserExtensionSetup

    private static let icons = ["gmail": "envelope", "googlecalendar": "calendar", "notion": "doc.text", "github": "chevron.left.forwardslash.chevron.right", "linear": "checklist"]

    var body: some View {
        Form {
            Section {
                ForEach(connections.apps) { app in
                    HStack(spacing: 10) {
                        Image(systemName: Self.icons[app.app] ?? "app").frame(width: 20)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(app.name)
                            Text(statusText(app)).font(.caption).foregroundStyle(app.connected ? .green : .secondary)
                        }
                        Spacer()
                        if connections.busyApp == app.app {
                            ProgressView().controlSize(.small)
                        } else if app.connected {
                            Button("Disconnect") { Task { await connections.disconnect(app.app) } }.pointerCursor()
                        } else {
                            Button("Connect") { Task { await connections.connect(app.app) } }
                                .disabled(!connections.isAvailable).pointerCursor()
                        }
                    }
                }
                if !connections.message.isEmpty {
                    Text(connections.message).font(.caption).foregroundStyle(.secondary)
                }
                Button("Refresh") { Task { await connections.refresh() } }.pointerCursor()
            } header: {
                Text("Apps for agents")
            } footer: {
                Text("Agents can read and act in these apps. They ask you before sending, creating or deleting anything. Connections go through Composio; Luno's keys stay on Luno's server.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack(spacing: 10) {
                    Image(systemName: "globe").frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Chrome")
                        Text(browser.isConnected ? "Connected (extension \(browser.extensionVersion ?? ""))"
                             : (browserSetup.isHostRegistered ? "Set up. Load the extension in Chrome, then keep Chrome open." : "Not set up"))
                            .font(.caption).foregroundStyle(browser.isConnected ? .green : .secondary)
                    }
                    Spacer()
                    Button(browserSetup.isHostRegistered ? "Set up again…" : "Set up Chrome…") { browserSetup.setUpChrome() }.pointerCursor()
                }
                if !browserSetup.message.isEmpty {
                    Text(browserSetup.message).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            } header: {
                Text("Browser")
            } footer: {
                Text("Agents can open tabs, read pages, click and fill forms in Chrome. Passwords are always left to you, and buying, sending or deleting asks you first.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onAppear {
            browserSetup.refreshStatus()
            Task { await connections.refresh() }
        }
    }

    private func statusText(_ app: AppConnections.App) -> String {
        if app.connected { return "Connected" }
        if app.status == "INITIATED" { return "Waiting for you to finish connecting" }
        if app.status == "EXPIRED" { return "Expired: connect again" }
        return "Not connected"
    }
}

// MARK: - Routines

private struct RoutinesSettingsView: View {
    let manager: CompanionManager
    @ObservedObject var routines: RoutineStore
    @State private var quickAdd = ""
    @State private var quickAddMessage = ""
    @State private var editing: Routine?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Every morning at 9 summarise my unread Gmail", text: $quickAdd)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addQuick)
                Button("Add", action: addQuick).disabled(quickAdd.trimmingCharacters(in: .whitespaces).isEmpty).pointerCursor()
            }
            if !quickAddMessage.isEmpty { Text(quickAddMessage).font(.caption).foregroundStyle(.secondary) }

            if routines.routines.isEmpty {
                Text("No routines yet. Describe one above, or say \u{201C}Luno agent, every weekday at 6 pm, …\u{201D}.")
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(routines.routines) { routine in
                        RoutineRow(routine: routine, routines: routines,
                                   runNow: { manager.runRoutine(routine) },
                                   edit: { editing = routine })
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: true))
            }
            Text(routines.syncStatus).font(.caption).foregroundStyle(.secondary)
        }
        .sheet(item: $editing) { routine in
            RoutineEditor(routine: routine, routines: routines) { editing = nil }
        }
        .onAppear { Task { await routines.refresh() } }
    }

    private func addQuick() {
        guard let parsed = RoutineRequest.parse(quickAdd) else {
            quickAddMessage = "Say when it should run, like \u{201C}every morning at 9\u{201D}, \u{201C}every weekday at 6 pm\u{201D} or \u{201C}every Monday at 10am\u{201D}."
            return
        }
        let text = quickAdd
        quickAdd = ""
        Task {
            if let created = await routines.create(title: AgentCenter.title(for: parsed.task), instructions: parsed.task, cron: parsed.cron) {
                quickAddMessage = "Added \u{201C}\(created.title)\u{201D}: \(created.schedule?.summary ?? parsed.cron)."
            } else {
                quickAddMessage = "Couldn't add \u{201C}\(text)\u{201D}."
            }
        }
    }
}

private struct RoutineRow: View {
    let routine: Routine
    @ObservedObject var routines: RoutineStore
    let runNow: () -> Void
    let edit: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Toggle("", isOn: Binding(get: { routine.enabled }, set: { enabled in Task { await routines.setEnabled(routine.id, enabled) } }))
                .toggleStyle(.switch).labelsHidden().help(routine.enabled ? "Pause" : "Resume").pointerCursor()
            VStack(alignment: .leading, spacing: 3) {
                Text(routine.title).font(.headline).foregroundStyle(routine.enabled ? .primary : .secondary)
                Text(routine.schedule?.summary ?? "Invalid schedule \(routine.scheduleCron)").font(.caption)
                Text(timing).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Run now", action: runNow).pointerCursor()
            Button("Edit", action: edit).pointerCursor()
            Button(role: .destructive) { Task { await routines.delete(routine.id) } } label: { Image(systemName: "trash") }
                .buttonStyle(.borderless).help("Delete routine").pointerCursor()
        }
        .padding(.vertical, 4)
    }

    private var timing: String {
        var parts: [String] = []
        if !routine.enabled { parts.append("Paused") }
        else if let next = routine.nextRun(after: Date()) { parts.append("Next \(next.formatted(date: .abbreviated, time: .shortened))") }
        if let last = routine.lastRunAt { parts.append("last ran \(last.formatted(.relative(presentation: .named)))") }
        if routine.isLocalOnly { parts.append("on this Mac only") }
        return parts.joined(separator: " · ")
    }
}

private struct RoutineEditor: View {
    @State var routine: Routine
    @ObservedObject var routines: RoutineStore
    let close: () -> Void

    private var schedule: CronSchedule? { CronSchedule(routine.scheduleCron) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Edit routine").font(.title3.bold())
            TextField("Name", text: $routine.title).textFieldStyle(.roundedBorder)
            Text("What the agent does each time").font(.caption).foregroundStyle(.secondary)
            TextEditor(text: $routine.instructions).font(.body).frame(minHeight: 90)
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(.secondary.opacity(0.3)))
            HStack {
                Text("Schedule (cron)")
                TextField("0 9 * * *", text: $routine.scheduleCron).textFieldStyle(.roundedBorder).font(.system(.body, design: .monospaced)).frame(width: 160)
                Menu("Presets") {
                    Button("Every day at 9:00") { routine.scheduleCron = "0 9 * * *" }
                    Button("Weekdays at 9:00") { routine.scheduleCron = "0 9 * * 1-5" }
                    Button("Mondays at 9:00") { routine.scheduleCron = "0 9 * * 1" }
                    Button("Every hour") { routine.scheduleCron = "0 * * * *" }
                }.fixedSize()
            }
            Text(schedule.map { "\($0.summary) · next \($0.nextFire(after: Date(), in: routine.timeZone)?.formatted(date: .abbreviated, time: .shortened) ?? "never")" }
                 ?? "Five fields: minute hour day-of-month month day-of-week")
                .font(.caption).foregroundStyle(schedule == nil ? .red : .secondary)
            HStack {
                Spacer()
                Button("Cancel", action: close).keyboardShortcut(.cancelAction).pointerCursor()
                Button("Save") {
                    let edited = routine
                    Task { await routines.update(edited); close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(schedule == nil || routine.title.trimmingCharacters(in: .whitespaces).isEmpty)
                .pointerCursor()
            }
        }
        .padding(20)
        .frame(width: 480)
    }
}
