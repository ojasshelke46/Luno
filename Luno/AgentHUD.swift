//
//  AgentHUD.swift
//  Luno
//
//  A small floating panel at the top right that lists background jobs:
//  live plan and latest activity while they run, a pulsing card with
//  answer buttons when one needs the user, and a result card with the
//  delivered files when it's done. Several jobs stack in one panel. It
//  appears with the first job and hides when the last card is dismissed.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class AgentHUDController {
    private let center: AgentCenter
    private let tasks: TaskScheduler
    private var panel: AgentHUDPanel?
    private var jobsCancellable: AnyCancellable?
    private var tasksCancellable: AnyCancellable?
    private var contentHeight: CGFloat = 120

    init(center: AgentCenter, tasks: TaskScheduler) {
        self.center = center
        self.tasks = tasks
        jobsCancellable = center.$jobs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] jobs in self?.jobsChanged(jobs) }
        // Computer tasks share the HUD: their ghost colour, live step and Stop.
        tasksCancellable = tasks.$tasks
            .map(\.count)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.jobsChanged(self.center.jobs)
            }
    }

    var isVisible: Bool { panel?.isVisible == true }

    private func jobsChanged(_ jobs: [AgentCenter.Job]) {
        if jobs.allSatisfy(\.isQuiet) && tasks.tasks.isEmpty {
            panel?.orderOut(nil)
            return
        }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        // @Published fires before the new value is stored: measure next turn.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.contentHeight = self.measuredHeight()
                self.position(panel)
                if !panel.isVisible { panel.orderFrontRegardless() }
            }
        }
    }

    /// The content's natural height, laid out off screen at the HUD's width.
    private func measuredHeight() -> CGFloat {
        let measuring = NSHostingView(rootView: AgentHUDContent(center: center, tasks: tasks)
            .frame(width: AgentHUDView.width - LunoDS.Shadow.large.width).lunoThemed())
        // Room for the outline and the hard shadow under the cards.
        return measuring.fittingSize.height + LunoDS.Shadow.large.height + 2 * LunoDS.Border.large
    }

    private func makePanel() -> AgentHUDPanel {
        let panel = AgentHUDPanel(contentRect: CGRect(x: 0, y: 0, width: AgentHUDView.width, height: contentHeight),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // The hard shadow is drawn by the view.
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let hostingView = NSHostingView(rootView: AgentHUDView(center: center, tasks: tasks))
        // The panel follows the measured content height; without this the
        // hosting view pins the window to the ScrollView's small ideal size.
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        return panel
    }

    /// Top right of the screen with the menu bar, under it.
    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let height = min(contentHeight, area.height - 24)
        panel.setFrame(CGRect(x: area.maxX - AgentHUDView.width - 12, y: area.maxY - height - 8,
                              width: AgentHUDView.width, height: height), display: true)
    }
}

/// Non-activating, but can take keyboard focus for typed answers.
final class AgentHUDPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

struct AgentHUDView: View {
    static let width: CGFloat = 360
    @ObservedObject var center: AgentCenter
    @ObservedObject var tasks: TaskScheduler
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        ScrollView { AgentHUDContent(center: center, tasks: tasks) }
            .scrollIndicators(.never)
            .background(palette.background)
            .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.panel, style: .continuous))
            .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
            .padding(.trailing, LunoDS.Shadow.large.width)
            .padding(.bottom, LunoDS.Shadow.large.height)
            .frame(width: Self.width)
            .lunoThemed()
    }
}

/// The stack of job cards, also laid out off screen to size the panel.
/// Cards that need the user come first.
struct AgentHUDContent: View {
    @ObservedObject var center: AgentCenter
    @ObservedObject var tasks: TaskScheduler
    @Environment(\.lunoPalette) private var palette

    private var orderedJobs: [AgentCenter.Job] {
        let visible = center.jobs.filter { !$0.isQuiet }
        return visible.filter { $0.needsYou != nil } + visible.filter { $0.needsYou == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            HStack(spacing: LunoDS.Spacing.xs) {
                Text("Helpers").lunoText(.title).foregroundStyle(palette.text)
                if center.runningCount > 0 {
                    LunoChip(title: "\(center.runningCount) working", fill: LunoDS.Colors.lunoYellow)
                }
                Spacer()
                LunoIconButton(systemImage: "list.bullet.rectangle", help: "Open WORK.md, every job", size: .small) {
                    NSWorkspace.shared.open(center.workspace.root.appendingPathComponent("WORK.md"))
                }
            }
            ForEach(tasks.tasks) { item in
                ComputerTaskRow(item: item) { tasks.stop(item.id) }
            }
            ForEach(Array(orderedJobs.enumerated()), id: \.element.id) { index, job in
                AgentJobCard(job: job, center: center).lunoStaggerIn(index: index)
            }
        }
        .padding(LunoDS.Spacing.md)
        .padding(.trailing, LunoDS.Spacing.xxs)
        .animation(LunoDS.Motion.stateChange, value: orderedJobs.map(\.id))
    }
}

/// A computer task in the HUD: its ghost colour, what it's doing, how, and Stop.
private struct ComputerTaskRow: View {
    let item: TaskScheduler.TaskItem
    let stop: () -> Void
    @Environment(\.lunoPalette) private var palette

    private var activity: String {
        switch item.state {
        case .queued(let reason): reason
        case .running(let step, let activity): "Step \(step) · \(activity)"
        case .waiting(let question): question
        }
    }

    var body: some View {
        LunoCard(tab: item.color.color, padding: LunoDS.Spacing.sm) {
            HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
                ZStack {
                    GhostArrow().fill(item.color.color).overlay(GhostArrow().stroke(LunoDS.Colors.ink, lineWidth: 1.4))
                        .frame(width: 18, height: 23)
                }
                .frame(width: 30, height: 30)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.label).lunoText(.headline).foregroundStyle(palette.text).lineLimit(1)
                    Text(activity).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(2)
                    Text("\(item.plan.engine.displayName)\(item.isHidden ? " · out of sight, see the preview" : "")")
                        .lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                }
                Spacer(minLength: LunoDS.Spacing.xxs)
                LunoIconButton(systemImage: "stop.fill", help: "Stop this task", size: .small, action: stop)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct AgentJobCard: View {
    let job: AgentCenter.Job
    @ObservedObject var center: AgentCenter
    @State private var typedAnswer = ""
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(tab: job.helper.color, padding: LunoDS.Spacing.sm) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                header
                if job.isRunning { runningBody } else { resultBody }
            }
        }
        // Needs you: the outline turns red.
        .overlay {
            if job.needsYou != nil {
                RoundedRectangle(cornerRadius: LunoDS.Radius.card, style: .continuous)
                    .strokeBorder(LunoDS.Colors.errorRed, lineWidth: LunoDS.Border.large)
                    .padding(.top, 11)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
            SubagentMascotView(kind: job.helper, phase: job.helperPhase, size: 40, reason: job.status == .stopped ? "Stopped" : nil)
                .frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(statusLine(now: context.date)).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                }
            }
            Spacer(minLength: LunoDS.Spacing.xxs)
            if job.isRunning {
                LunoIconButton(systemImage: "stop.fill", help: "Stop this job", size: .small) { center.stop(job.id) }
            } else {
                LunoIconButton(systemImage: "xmark", help: "Dismiss (the files stay in the job folder)", size: .small) { center.dismiss(job.id) }
            }
        }
    }

    private func statusLine(now: Date) -> String {
        let seconds = Int((job.finishedAt ?? now).timeIntervalSince(job.startedAt))
        let elapsed = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
        return job.isRunning ? "\(job.helper.title) · \(elapsed) · \(job.activity)" : "\(job.activity) in \(elapsed)"
    }

    @ViewBuilder private var runningBody: some View {
        if !job.plan.isEmpty {
            let done = job.plan.filter { $0.status == .completed }.count
            LunoProgressBar(value: Double(done) / Double(job.plan.count), fill: job.helper.color, height: 12)
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xxs) {
                ForEach(Array(job.plan.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(step.status == .completed ? job.helper.color : palette.surface)
                                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(palette.line, lineWidth: 2))
                            if step.status == .completed {
                                Image(systemName: "checkmark").font(LunoDS.bodyFont(size: 8, weight: .bold)).foregroundStyle(LunoDS.Colors.onAccent)
                            } else if step.status == .inProgress {
                                Circle().fill(palette.line).frame(width: 5, height: 5)
                            }
                        }
                        .frame(width: 14, height: 14)
                        Text(step.text).lunoText(.callout)
                            .foregroundStyle(step.status == .completed ? palette.secondaryText : palette.text)
                            .strikethrough(step.status == .completed, color: palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        if let request = job.needsYou { needsYouBody(request) }
    }

    private func needsYouBody(_ request: AgentCenter.NeedsYou) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoChip(title: "Needs you", systemImage: "exclamationmark", fill: LunoDS.Colors.errorRed)
                Text(request.title).lunoText(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            Text(request.detail).lunoText(.callout).foregroundStyle(palette.text).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if request.kind == .approval {
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoButton(title: "Approve", kind: .primary, size: .small) { center.answer(job.id, .approve) }
                        .keyboardShortcut(.defaultAction)
                    LunoButton(title: "Decline", size: .small) { center.answer(job.id, .decline) }
                }
            } else {
                if !request.options.isEmpty {
                    HStack(spacing: LunoDS.Spacing.xs) {
                        ForEach(request.options.prefix(4), id: \.self) { option in
                            LunoButton(title: option, size: .small) { center.answer(job.id, .text(option)) }
                        }
                    }
                }
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoInput(placeholder: "Type an answer", text: $typedAnswer, onSubmit: sendTyped)
                    LunoButton(title: "Send", kind: .primary, size: .small, action: sendTyped)
                        .disabled(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func sendTyped() {
        let answer = typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        typedAnswer = ""
        center.answer(job.id, .text(answer))
    }

    @ViewBuilder private var resultBody: some View {
        if let failure = job.failure {
            Text(failure).lunoText(.callout).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
        } else if !job.summary.isEmpty {
            Text(job.summary).lunoText(.callout).foregroundStyle(palette.text).lineLimit(5).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(job.outputs, id: \.self) { file in
            HStack(spacing: LunoDS.Spacing.xs) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.lastPathComponent).lunoText(.callout).foregroundStyle(palette.text).lineLimit(1)
                    Text(Self.size(of: file)).lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
                LunoButton(title: "Open", kind: .primary, size: .small) { NSWorkspace.shared.open(file) }
                LunoIconButton(systemImage: "folder", help: "Show in Finder", size: .small) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
            }
            .padding(LunoDS.Spacing.xs)
            .lunoSurface(radius: LunoDS.Radius.button, border: 2, shadow: CGSize(width: 2, height: 3))
        }
        HStack(spacing: LunoDS.Spacing.xs) {
            LunoButton(title: "Report", systemImage: "doc.text", size: .small) { NSWorkspace.shared.open(job.report) }
            LunoButton(title: "Job folder", systemImage: "folder", size: .small) { NSWorkspace.shared.open(job.folder) }
        }
    }

    private static func size(of file: URL) -> String {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
