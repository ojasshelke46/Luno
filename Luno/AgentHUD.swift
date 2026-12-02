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

/// What the card's header asks of its controller (drag, close, hover).
@MainActor
final class HelpersHUDActions: ObservableObject {
    var onHover: (Bool) -> Void = { _ in }
    var onClose: () -> Void = {}
    var onDragChanged: (CGSize) -> Void = { _ in }
    var onDragEnded: () -> Void = {}
    var onExpand: () -> Void = {}
}

/// Prompt 12I bug 4: the Helpers card is never stuck. It can be dragged by its
/// header (snapping to edges, remembered), collapses to a small pill beside the
/// notch after 6 s without hover while jobs run (hover or click the pill to
/// expand), shows results for 4 s when everything's done and then fades away,
/// and ✕ or Escape never stops a job.
@MainActor
final class AgentHUDController {
    private let center: AgentCenter
    private let tasks: TaskScheduler
    private var panel: AgentHUDPanel?
    private var pillPanel: NSPanel?
    private var jobsCancellable: AnyCancellable?
    private var tasksCancellable: AnyCancellable?
    private var contentHeight: CGFloat = 120
    let actions = HelpersHUDActions()
    let dragger = CardPanelDragger()
    private var timer: Timer?
    private var hovered = false
    private var lastHoverEnd = Date()
    private var allDoneAt: Date?
    private var userCollapsed = false
    /// Escape twice: hidden until something new happens (a new job, or one needs the user).
    private var panicHidden = false
    private var knownJobIDs: Set<String> = []
    private(set) var mode: HelpersPresentation.Mode = .hidden
    var now: () -> Date = { Date() }

    init(center: AgentCenter, tasks: TaskScheduler) {
        self.center = center
        self.tasks = tasks
        actions.onHover = { [weak self] inside in self?.hoverChanged(inside) }
        actions.onClose = { [weak self] in self?.closePressed() }
        actions.onExpand = { [weak self] in self?.expandPressed() }
        actions.onDragChanged = { [weak self] translation in
            guard let self, let panel = self.panel else { return }
            self.dragger.panel = panel
            self.dragger.changed(translationSoFar: translation)
        }
        actions.onDragEnded = { [weak self] in self?.dragEnded() }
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

    var isVisible: Bool { panel?.isVisible == true || pillPanel?.isVisible == true }

    private var visibleJobs: [AgentCenter.Job] { center.jobs.filter { !$0.isQuiet } }

    var inputs: HelpersPresentation.Inputs {
        let jobs = visibleJobs
        return HelpersPresentation.Inputs(
            running: jobs.filter(\.isRunning).count + tasks.tasks.count,
            needsYou: jobs.contains { $0.needsYou != nil },
            finished: jobs.filter { !$0.isRunning }.count,
            hovered: hovered,
            secondsWithoutHover: now().timeIntervalSince(lastHoverEnd),
            secondsSinceAllDone: allDoneAt.map { now().timeIntervalSince($0) },
            userCollapsed: userCollapsed)
    }

    private func jobsChanged(_ jobs: [AgentCenter.Job]) {
        let ids = Set(jobs.filter { !$0.isQuiet }.map(\.id))
        // Something new wakes the card up (expanded, with a fresh 6 s before it tucks away).
        if !ids.subtracting(knownJobIDs).isEmpty || jobs.contains(where: { !$0.isQuiet && $0.needsYou != nil }) {
            panicHidden = false
            userCollapsed = false
            lastHoverEnd = now()
        }
        knownJobIDs = ids
        refresh()
    }

    /// Re-applies the rules (twice a second while anything shows).
    func refresh() {
        // When everything finished: the 4 s result clock starts now (and stops if new work arrives).
        let counts = inputs
        if counts.running == 0, counts.finished > 0 {
            if allDoneAt == nil { allDoneAt = now() }
        } else {
            allDoneAt = nil
        }
        let current = inputs
        if HelpersPresentation.clearsFinished(current) {
            // Results shown long enough: they fade away (the files stay in each job folder).
            for job in visibleJobs where !job.isRunning { center.dismiss(job.id) }
            allDoneAt = nil
        }
        var next = HelpersPresentation.mode(inputs)
        if panicHidden && !current.needsYou { next = .hidden }
        apply(next)
        // The user clicked into a field under the card: move it aside (not while they're on the card).
        if next == .expanded, !hovered, let panel, panel.isVisible { WindowLayoutManager.shared.keepClear(panel) }
        if next == .hidden { stopTimer() } else { startTimer() }
    }

    private func apply(_ next: HelpersPresentation.Mode) {
        mode = next
        switch next {
        case .hidden:
            fadeOut(panel)
            fadeOut(pillPanel)
            OverlayRegistry.shared.unregister("helpers")
            OverlayRegistry.shared.unregister("helpers-pill")
        case .expanded:
            fadeOut(pillPanel)
            OverlayRegistry.shared.unregister("helpers-pill")
            showExpanded()
        case .pill:
            fadeOut(panel)
            OverlayRegistry.shared.unregister("helpers")
            showPill()
        }
    }

    private func fadeOut(_ window: NSWindow?) {
        guard let window, window.isVisible else { return }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.2
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    private func showExpanded() {
        let panel = self.panel ?? makePanel()
        self.panel = panel
        OverlayRegistry.shared.register("helpers", kind: .helpers, owner: "agents", window: panel) { [weak self] in
            self?.panicHidden = true
            self?.refresh()
        }
        // @Published fires before the new value is stored: measure next turn.
        DispatchQueue.main.async { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.mode == .expanded else { return }
                self.contentHeight = self.measuredHeight()
                self.position(panel)
                if !panel.isVisible { panel.alphaValue = 1; panel.orderFrontRegardless() }
            }
        }
    }

    private func showPill() {
        let pill = pillPanel ?? makePill()
        pillPanel = pill
        OverlayRegistry.shared.register("helpers-pill", kind: .helpersPill, owner: "agents", window: pill) { [weak self] in
            self?.panicHidden = true
            self?.refresh()
        }
        pill.setFrame(Self.pillFrame(size: Self.pillSize), display: true)
        if !pill.isVisible { pill.alphaValue = 1; pill.orderFrontRegardless() }
    }

    // MARK: User actions

    private func hoverChanged(_ inside: Bool) {
        hovered = inside
        if !inside { lastHoverEnd = now() }
        if inside, mode == .pill { userCollapsed = false }
        refresh()
    }

    /// ✕: collapse to the pill while jobs run, otherwise close. Never stops a job.
    func closePressed() {
        if inputs.running > 0 {
            userCollapsed = true
        } else {
            for job in visibleJobs where !job.isRunning { center.dismiss(job.id) }
        }
        hovered = false
        refresh()
    }

    /// One Escape: the same as ✕.
    func escapePressed() {
        guard mode == .expanded else { return }
        closePressed()
    }

    private func expandPressed() {
        userCollapsed = false
        panicHidden = false
        lastHoverEnd = now()
        refresh()
    }

    private func dragEnded() {
        guard let panel else { return }
        dragger.panel = panel
        dragger.onDrop = { frame in
            let screen = (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame
            let snapped = OverlayPositions.snapped(frame, in: screen)
            if snapped != frame { panel.setFrame(snapped, display: true) }
            OverlayPositions.save(.helpers, topLeft: CGPoint(x: snapped.minX, y: snapped.maxY))
        }
        dragger.ended()
    }

    // MARK: Layout

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
    }

    /// The content's natural height, laid out off screen at the HUD's width.
    private func measuredHeight() -> CGFloat {
        let measuring = NSHostingView(rootView: AgentHUDContent(center: center, tasks: tasks, actions: actions)
            .frame(width: AgentHUDView.width - LunoDS.Shadow.large.width).lunoThemed())
        // Room for the outline and the hard shadow under the cards.
        return measuring.fittingSize.height + LunoDS.Shadow.large.height + 2 * LunoDS.Border.large
    }

    private func makePanel() -> AgentHUDPanel {
        let panel = AgentHUDPanel(contentRect: CGRect(x: 0, y: 0, width: AgentHUDView.width, height: contentHeight),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = WindowLayoutManager.level(for: .helpers)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        // The hard shadow is drawn by the view.
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let hostingView = NSHostingView(rootView: AgentHUDView(center: center, tasks: tasks, actions: actions))
        // The panel follows the measured content height; without this the
        // hosting view pins the window to the ScrollView's small ideal size.
        hostingView.sizingOptions = []
        panel.contentView = hostingView
        // Clicks pass through the shadow margin, and through the card unless the pointer is on it.
        OverlayClickThrough.shared.track(panel, visibleRect: { window in
            CGRect(x: 0, y: LunoDS.Shadow.large.height, width: window.frame.width - LunoDS.Shadow.large.width,
                   height: window.frame.height - LunoDS.Shadow.large.height)
        }, wantsInput: { [weak self] in self?.inputs.needsYou == true })
        return panel
    }

    static let pillSize = CGSize(width: 240, height: 30)

    /// Just below the menu bar, to the right of the notch (or the top centre).
    static func pillFrame(size: CGSize) -> CGRect {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main else { return CGRect(origin: .zero, size: size) }
        let info = NotchScreenInfo(screen)
        let notch = NotchGeometry.notchRect(on: info)
        let x = min(notch.maxX + NotchGeometry.statusWingWidth + 8, info.frame.maxX - size.width - 8)
        return CGRect(x: x, y: screen.visibleFrame.maxY - size.height - 6, width: size.width, height: size.height)
    }

    private func makePill() -> NSPanel {
        let pill = NSPanel(contentRect: CGRect(origin: .zero, size: Self.pillSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        pill.isFloatingPanel = true
        pill.level = WindowLayoutManager.level(for: .helpersPill)
        pill.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        pill.backgroundColor = .clear
        pill.isOpaque = false
        pill.hasShadow = false
        pill.hidesOnDeactivate = false
        pill.contentView = NSHostingView(rootView: HelpersPill(center: center, tasks: tasks, actions: actions).lunoThemed())
        OverlayClickThrough.shared.track(pill)
        return pill
    }

    /// The remembered spot (snapped to an edge), else the top right under the menu bar; never over the field being typed in.
    private func position(_ panel: NSPanel) {
        guard let screen = NSScreen.screens.first else { return }
        let area = screen.visibleFrame
        let height = min(contentHeight, area.height - 24)
        let size = CGSize(width: AgentHUDView.width, height: height)
        var frame: CGRect
        if let saved = OverlayPositions.saved(.helpers) {
            frame = CardPlacement.frame(topLeft: saved, size: size, screens: NSScreen.screens.map(\.visibleFrame))
        } else {
            frame = CGRect(x: area.maxX - AgentHUDView.width - 12, y: area.maxY - height - 8, width: size.width, height: size.height)
        }
        frame = WindowLayoutManager.shared.placeClear(frame, in: (panel.screen ?? screen).visibleFrame)
        panel.setFrame(frame, display: true)
    }
}

/// "2 working" with the helpers' mascots, docked by the notch. Hover or click to expand.
private struct HelpersPill: View {
    @ObservedObject var center: AgentCenter
    @ObservedObject var tasks: TaskScheduler
    @ObservedObject var actions: HelpersHUDActions
    @Environment(\.lunoPalette) private var palette

    private var running: [AgentCenter.Job] { center.jobs.filter { !$0.isQuiet && $0.isRunning } }

    /// "2/4 · Set BLR → NYC": the first helper's current plan step, ticked off as it goes.
    private var step: String? {
        guard let job = running.first, !job.plan.isEmpty else { return nil }
        let index = job.plan.firstIndex { $0.status != .completed } ?? job.plan.count - 1
        return "\(index + 1)/\(job.plan.count) · \(job.plan[index].text)"
    }

    var body: some View {
        Button(action: actions.onExpand) {
            HStack(spacing: LunoDS.Spacing.xxs) {
                HStack(spacing: -6) {
                    ForEach(running.prefix(3)) { job in
                        SubagentMascotView(kind: job.helper, phase: job.helperPhase, size: 18).frame(width: 20, height: 20)
                    }
                }
                Text(step ?? "\(running.count + tasks.tasks.count) working").lunoText(.caption).fontWeight(.semibold).foregroundStyle(palette.text)
                    .lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(LunoDS.bodyFont(size: 9, weight: .bold)).foregroundStyle(palette.secondaryText)
            }
            .padding(.horizontal, LunoDS.Spacing.sm)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .lunoSurface(fill: palette.background, radius: 15, border: LunoDS.Border.small, shadow: .zero)
        }
        .buttonStyle(.plain)
        .lunoPointerCursor()
        .onHover { actions.onHover($0) }
        .help("Helpers: hover or click to see them. Jobs keep running.")
        .accessibilityLabel("Helpers, \(running.count + tasks.tasks.count) working. Expand.")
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
    @ObservedObject var actions: HelpersHUDActions
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        ScrollView { AgentHUDContent(center: center, tasks: tasks, actions: actions) }
            .scrollIndicators(.never)
            .background(palette.background)
            .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.panel, style: .continuous))
            .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
            .padding(.trailing, LunoDS.Shadow.large.width)
            .padding(.bottom, LunoDS.Shadow.large.height)
            .frame(width: Self.width)
            .onHover { actions.onHover($0) }
            .lunoThemed()
    }
}

/// The stack of job cards, also laid out off screen to size the panel.
/// Cards that need the user come first.
struct AgentHUDContent: View {
    @ObservedObject var center: AgentCenter
    @ObservedObject var tasks: TaskScheduler
    var actions: HelpersHUDActions? = nil
    @Environment(\.lunoPalette) private var palette

    private var orderedJobs: [AgentCenter.Job] {
        let visible = center.jobs.filter { !$0.isQuiet }
        return visible.filter { $0.needsYou != nil } + visible.filter { $0.needsYou == nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            // The whole header is the drag handle.
            HStack(spacing: LunoDS.Spacing.xs) {
                Text("Helpers").lunoText(.title).foregroundStyle(palette.text)
                if center.runningCount > 0 {
                    LunoChip(title: "\(center.runningCount) working", fill: LunoDS.Colors.lunoYellow)
                }
                Spacer()
                LunoIconButton(systemImage: "list.bullet.rectangle", help: "Open WORK.md, every job", size: .small) {
                    NSWorkspace.shared.open(center.workspace.root.appendingPathComponent("WORK.md"))
                }
                LunoIconButton(systemImage: "xmark", help: "Close (jobs keep running in the pill by the notch)", size: .small) {
                    actions?.onClose()
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { actions?.onDragChanged($0.translation) }
                .onEnded { _ in actions?.onDragEnded() })
            .onHover { inside in if inside { NSCursor.openHand.push() } else { NSCursor.pop() } }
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
        // Where the numbers came from (Prompt 12I bug 3).
        if !job.sources.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("Sources").lunoText(.caption).fontWeight(.semibold).foregroundStyle(palette.secondaryText)
                ForEach(job.sources.prefix(5), id: \.self) { url in
                    Button { NSWorkspace.shared.open(url) } label: {
                        Text(url.host ?? url.absoluteString).lunoText(.caption).underline().foregroundStyle(palette.text).lineLimit(1)
                    }
                    .buttonStyle(.plain).lunoPointerCursor().help(url.absoluteString)
                }
            }
        } else if job.failure == nil, AgentToolPolicy.needsSources(job.summary, kind: job.toolRole) {
            LunoChip(title: "No sources given: check these numbers", systemImage: "exclamationmark", fill: LunoDS.Colors.lunoYellow)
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
