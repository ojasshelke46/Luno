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
    case memory = "Memory"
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
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 760, height: 600), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Luno Settings"
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(LunoPalette.light.background)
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
    private let palette = LunoPalette.light

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.lg) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                LunoMascotView(state: .idle, size: 56)
                Text("Settings").lunoText(.title).foregroundStyle(palette.text).padding(.bottom, LunoDS.Spacing.xs)
                ForEach(SettingsTab.allCases) { tab in
                    SettingsSidebarButton(title: tab.rawValue, systemImage: tab == .connections ? "link" : (tab == .routines ? "alarm" : "brain.head.profile"),
                                          isSelected: selection.tab == tab) {
                        withAnimation(LunoDS.Motion.stateChange) { selection.tab = tab }
                    }
                }
                Spacer()
            }
            .frame(width: 170)
            Group {
                switch selection.tab {
                case .connections: ConnectionsSettingsView(connections: connections, browser: browser, browserSetup: browserSetup)
                case .routines: RoutinesSettingsView(manager: manager, routines: routines)
                case .memory:
                    if let memories = manager.memoryStore {
                        MemorySettingsView(memories: memories, chats: manager.chatStore)
                    } else {
                        Text("Memory isn't available: Luno couldn't open its database.").lunoText(.body).foregroundStyle(palette.secondaryText)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(LunoDS.Spacing.lg)
        .frame(minWidth: 680, minHeight: 520)
        .background(palette.background)
        .lunoPalette(.light)
    }
}

/// A sidebar tab: yellow when selected, with the shared press feel.
struct SettingsSidebarButton: View {
    let title: String
    let systemImage: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.luno(isSelected ? .primary : .secondary))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Connections

private struct ConnectionsSettingsView: View {
    @ObservedObject var connections: AppConnections
    @ObservedObject var browser: BrowserBridge
    @ObservedObject var browserSetup: BrowserExtensionSetup
    private let palette = LunoPalette.light

    private static let icons = ["gmail": "envelope", "googlecalendar": "calendar", "notion": "doc.text", "github": "chevron.left.forwardslash.chevron.right", "linear": "checklist"]
    private static let colors = ["gmail": LunoDS.Colors.errorRed, "googlecalendar": LunoDS.Colors.coderCyan, "notion": LunoDS.Colors.white,
                                 "github": LunoDS.Colors.browserPurple, "linear": LunoDS.Colors.lime]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
                Text("Apps for helpers").lunoText(.title).foregroundStyle(palette.text)
                Text("Helpers can read and act in these apps. They ask you before sending, creating or deleting anything. Connections go through Composio; Luno's keys stay on Luno's server.")
                    .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                ForEach(Array(connections.apps.enumerated()), id: \.element.id) { index, app in
                    LunoCard(padding: LunoDS.Spacing.sm) {
                        HStack(spacing: LunoDS.Spacing.sm) {
                            LunoIconTile(systemImage: Self.icons[app.app] ?? "app", fill: Self.colors[app.app] ?? LunoDS.Colors.lunoYellow, size: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(app.name).lunoText(.headline).foregroundStyle(palette.text)
                                LunoChip(title: statusText(app), fill: app.connected ? LunoDS.Colors.researchGreen : (app.status == "EXPIRED" ? LunoDS.Colors.errorRed : nil))
                            }
                            Spacer()
                            if connections.busyApp == app.app {
                                LunoWorkingDots().foregroundStyle(palette.text)
                            } else if app.connected {
                                LunoButton(title: "Disconnect", size: .small) { Task { await connections.disconnect(app.app) } }
                            } else {
                                LunoButton(title: "Connect", kind: .primary, size: .small) { Task { await connections.connect(app.app) } }
                                    .disabled(!connections.isAvailable)
                            }
                        }
                    }
                    .lunoStaggerIn(index: index)
                }
                if connections.apps.isEmpty {
                    LunoCard {
                        Text("Sign in to connect apps.").lunoText(.body).foregroundStyle(palette.secondaryText)
                    }
                }
                HStack {
                    if !connections.message.isEmpty { Text(connections.message).lunoText(.caption).foregroundStyle(palette.secondaryText) }
                    Spacer()
                    LunoButton(title: "Refresh", systemImage: "arrow.clockwise", size: .small) { Task { await connections.refresh() } }
                }

                Text("Browser").lunoText(.title).foregroundStyle(palette.text).padding(.top, LunoDS.Spacing.sm)
                LunoCard(tab: LunoDS.Colors.browserPurple, padding: LunoDS.Spacing.sm) {
                    HStack(spacing: LunoDS.Spacing.sm) {
                        SubagentMascotView(kind: .browser, phase: browser.isConnected ? .working : .launching, size: 44)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Chrome").lunoText(.headline).foregroundStyle(palette.text)
                            Text(browser.isConnected ? "Connected (extension \(browser.extensionVersion ?? ""))"
                                 : (browserSetup.isHostRegistered ? "Set up. Load the extension in Chrome, then keep Chrome open." : "Not set up"))
                                .lunoText(.callout).foregroundStyle(palette.secondaryText)
                        }
                        Spacer()
                        LunoButton(title: browserSetup.isHostRegistered ? "Set up again" : "Set up Chrome", kind: browserSetup.isHostRegistered ? .secondary : .primary, size: .small) {
                            browserSetup.setUpChrome()
                        }
                    }
                    if !browserSetup.message.isEmpty {
                        Text(browserSetup.message).lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true).padding(.top, LunoDS.Spacing.xs)
                    }
                }
                Text("Helpers can open tabs, read pages, click and fill forms in Chrome. Passwords are always left to you, and buying, sending or deleting asks you first.")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.trailing, LunoDS.Shadow.small.width + 2)
            .padding(.bottom, LunoDS.Shadow.small.height + 2)
        }
        .scrollIndicators(.never)
        .onAppear {
            browserSetup.refreshStatus()
            Task { await connections.refresh() }
        }
    }

    private func statusText(_ app: AppConnections.App) -> String {
        if app.connected { return "Connected" }
        if app.status == "INITIATED" { return "Finish connecting" }
        if app.status == "EXPIRED" { return "Expired" }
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
    private let palette = LunoPalette.light

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Text("Routines").lunoText(.title).foregroundStyle(palette.text)
            HStack(spacing: LunoDS.Spacing.sm) {
                LunoInput(placeholder: "Every morning at 9 summarise my unread Gmail", text: $quickAdd, systemImage: "alarm", onSubmit: addQuick)
                LunoButton(title: "Add", systemImage: "plus", kind: .primary, action: addQuick)
                    .disabled(quickAdd.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            if !quickAddMessage.isEmpty { Text(quickAddMessage).lunoText(.caption).foregroundStyle(palette.secondaryText) }
            if routines.routines.isEmpty {
                VStack(spacing: LunoDS.Spacing.md) {
                    SubagentMascotView(kind: .workflow, phase: .launching, size: 88)
                    Text("No routines yet").lunoText(.title).foregroundStyle(palette.text)
                    Text("Describe one above, or say \u{201C}Luno routine, every weekday at 6 pm, …\u{201D}.")
                        .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: LunoDS.Spacing.md) {
                        ForEach(Array(routines.routines.enumerated()), id: \.element.id) { index, routine in
                            RoutineRow(routine: routine, routines: routines,
                                       runNow: { manager.runRoutine(routine) },
                                       edit: { editing = routine })
                                .lunoStaggerIn(index: index)
                        }
                    }
                    .padding(.trailing, LunoDS.Shadow.small.width + 2)
                    .padding(.bottom, LunoDS.Shadow.small.height + 2)
                }
                .scrollIndicators(.never)
            }
            Text(routines.syncStatus).lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
        .sheet(item: $editing) { routine in
            RoutineEditor(routine: routine, routines: routines) { editing = nil }.lunoPalette(.light)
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
    private let palette = LunoPalette.light

    var body: some View {
        LunoCard(tab: routine.enabled ? LunoDS.Colors.workflowOrange : LunoDS.Colors.mutedGray, padding: LunoDS.Spacing.sm) {
            HStack(alignment: .center, spacing: LunoDS.Spacing.sm) {
                SubagentMascotView(kind: .workflow, phase: routine.enabled ? .working : .launching, size: 40)
                    .saturation(routine.enabled ? 1 : 0.2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(routine.title).lunoText(.headline).foregroundStyle(routine.enabled ? palette.text : palette.secondaryText)
                    Text(routine.schedule?.summary ?? "Invalid schedule \(routine.scheduleCron)").lunoText(.callout).foregroundStyle(palette.text)
                    Text(timing).lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
                Toggle("Active", isOn: Binding(get: { routine.enabled }, set: { enabled in Task { await routines.setEnabled(routine.id, enabled) } }))
                    .toggleStyle(.luno).labelsHidden().fixedSize().lunoTooltip(routine.enabled ? "Pause" : "Resume")
            }
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoButton(title: "Run now", systemImage: "play.fill", kind: .primary, size: .small, action: runNow)
                LunoButton(title: "Edit", systemImage: "pencil", size: .small, action: edit)
                Spacer()
                LunoIconButton(systemImage: "trash", help: "Delete routine", size: .small) { Task { await routines.delete(routine.id) } }
            }
            .padding(.top, LunoDS.Spacing.sm)
        }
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
    @State private var preset = ""
    private let palette = LunoPalette.light

    private var schedule: CronSchedule? { CronSchedule(routine.scheduleCron) }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Text("Edit routine").lunoText(.title).foregroundStyle(palette.text)
            LunoInput(placeholder: "Name", text: $routine.title, systemImage: "textformat")
            Text("What the helper does each time").lunoText(.caption).foregroundStyle(palette.secondaryText)
            TextEditor(text: $routine.instructions)
                .font(LunoDS.font(.body))
                .scrollContentBackground(.hidden)
                .padding(LunoDS.Spacing.xs)
                .frame(minHeight: 100)
                .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
            HStack(spacing: LunoDS.Spacing.sm) {
                LunoInput(placeholder: "0 9 * * *", text: $routine.scheduleCron, systemImage: "clock").frame(width: 200)
                LunoMenu(title: "Presets", systemImage: "list.bullet",
                         options: [("0 9 * * *", "Every day at 9:00", nil), ("0 9 * * 1-5", "Weekdays at 9:00", nil),
                                   ("0 9 * * 1", "Mondays at 9:00", nil), ("0 * * * *", "Every hour", nil)],
                         selection: Binding(get: { routine.scheduleCron }, set: { routine.scheduleCron = $0 }))
            }
            .zIndex(5)
            Text(schedule.map { "\($0.summary) · next \($0.nextFire(after: Date(), in: routine.timeZone)?.formatted(date: .abbreviated, time: .shortened) ?? "never")" }
                 ?? "Five fields: minute hour day-of-month month day-of-week")
                .lunoText(.caption).foregroundStyle(schedule == nil ? LunoDS.Colors.errorRed : palette.secondaryText)
            HStack {
                Spacer()
                LunoButton(title: "Cancel", action: close).keyboardShortcut(.cancelAction)
                LunoButton(title: "Save", kind: .primary) {
                    let edited = routine
                    Task { await routines.update(edited); close() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(schedule == nil || routine.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(LunoDS.Spacing.lg)
        .frame(width: 520)
        .background(palette.background)
    }
}

// MARK: - Memory

extension Notification.Name {
    /// Opens a chat in the notch hub (object: the chat id).
    static let lunoOpenChat = Notification.Name("lunoOpenChat")
}

struct MemorySettingsView: View {
    @ObservedObject var memories: MemoryStore
    let chats: ChatStore?
    @State private var query = ""
    @State private var editing: Memory?
    @State private var editText = ""
    @State private var confirmingDeleteAll = false
    private let palette = LunoPalette.light

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            HStack {
                Text("Memory").lunoText(.title).foregroundStyle(palette.text)
                Spacer()
                Toggle("Pause memory", isOn: $memories.isPaused).toggleStyle(.luno).fixedSize()
            }
            Text(memories.isPaused
                 ? "Paused: Luno won't save new facts or use what it remembers."
                 : "Things you've told Luno, kept encrypted on this Mac. Luno never saves passwords, codes, card, bank or ID numbers, or health details unless you say \u{201C}remember this\u{201D}.")
                .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            LunoInput(placeholder: "Search memories", text: $query, systemImage: "magnifyingglass")
            let shown = memories.search(query)
            if shown.isEmpty {
                VStack(spacing: LunoDS.Spacing.sm) {
                    LunoMascotView(state: .thinking, size: 80)
                    Text(query.isEmpty ? "Nothing remembered yet" : "No memory matches").lunoText(.title).foregroundStyle(palette.text)
                    Text("Say \u{201C}Luno, remember that I prefer short answers\u{201D}, or just chat: Luno picks up facts you state.")
                        .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: LunoDS.Spacing.sm) {
                        ForEach(Array(shown.enumerated()), id: \.element.id) { index, memory in
                            memoryCard(memory).lunoStaggerIn(index: index)
                        }
                    }
                    .padding(.trailing, LunoDS.Shadow.small.width + 2)
                    .padding(.bottom, LunoDS.Shadow.small.height + 2)
                }
                .scrollIndicators(.never)
            }
            HStack {
                Text("\(memories.memories.count) memories").lunoText(.caption).foregroundStyle(palette.secondaryText)
                Spacer()
                LunoButton(title: "Delete everything", systemImage: "trash", kind: .danger, size: .small) { confirmingDeleteAll = true }
                    .disabled(memories.memories.isEmpty)
            }
        }
        .sheet(item: $editing) { memory in
            VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
                Text("Edit memory").lunoText(.title).foregroundStyle(palette.text)
                LunoInput(placeholder: "What Luno should remember", text: $editText, systemImage: "pencil") { save(memory) }
                HStack {
                    Spacer()
                    LunoButton(title: "Cancel") { editing = nil }
                    LunoButton(title: "Save", kind: .primary) { save(memory) }
                }
            }
            .padding(LunoDS.Spacing.lg)
            .frame(width: 420)
            .background(palette.background)
            .lunoPalette(.light)
        }
        .alert("Delete everything Luno remembers?", isPresented: $confirmingDeleteAll) {
            Button("Delete all memories", role: .destructive) { memories.deleteAll() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes all \(memories.memories.count) memories from this Mac. Your chats stay.")
        }
    }

    private func save(_ memory: Memory) {
        memories.update(memory.id, text: editText)
        editing = nil
    }

    private func memoryCard(_ memory: Memory) -> some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
                LunoIconTile(systemImage: "brain.head.profile", fill: LunoDS.Colors.lime, size: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(memory.text).lunoText(.body).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    Text("Saved \(memory.createdAt.formatted(.relative(presentation: .named)))").lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
                if let chatID = memory.sourceChatID, chats != nil {
                    LunoIconButton(systemImage: "bubble.left.and.text.bubble.right", help: "Where did this come from?", size: .small) {
                        NotificationCenter.default.post(name: .lunoOpenChat, object: chatID)
                    }
                }
                LunoIconButton(systemImage: "pencil", help: "Edit", size: .small) { editText = memory.text; editing = memory }
                LunoIconButton(systemImage: "trash", help: "Delete", size: .small) { memories.delete(memory.id) }
            }
        }
    }
}
