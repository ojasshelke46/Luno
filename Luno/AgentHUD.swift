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
    private var panel: AgentHUDPanel?
    private var jobsCancellable: AnyCancellable?
    private var contentHeight: CGFloat = 120

    init(center: AgentCenter) {
        self.center = center
        jobsCancellable = center.$jobs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] jobs in self?.jobsChanged(jobs) }
    }

    var isVisible: Bool { panel?.isVisible == true }

    private func jobsChanged(_ jobs: [AgentCenter.Job]) {
        if jobs.isEmpty {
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
        let measuring = NSHostingView(rootView: AgentHUDContent(center: center).frame(width: AgentHUDView.width))
        return measuring.fittingSize.height
    }

    private func makePanel() -> AgentHUDPanel {
        let panel = AgentHUDPanel(contentRect: CGRect(x: 0, y: 0, width: AgentHUDView.width, height: contentHeight),
                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        let hostingView = NSHostingView(rootView: AgentHUDView(center: center))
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
    static let width: CGFloat = 340
    @ObservedObject var center: AgentCenter

    var body: some View {
        ScrollView { AgentHUDContent(center: center) }
            .frame(width: Self.width)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.secondary.opacity(0.25)))
    }
}

/// The stack of job cards, also laid out off screen to size the panel.
struct AgentHUDContent: View {
    @ObservedObject var center: AgentCenter

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").foregroundStyle(.tint)
                Text(center.runningCount > 0 ? "Luno agents · \(center.runningCount) working" : "Luno agents")
                    .font(.system(size: 12, weight: .semibold))
                Spacer()
                Button {
                    NSWorkspace.shared.open(center.workspace.root.appendingPathComponent("WORK.md"))
                } label: { Image(systemName: "list.bullet.rectangle") }
                    .buttonStyle(.borderless).help("Open WORK.md, the index of all jobs").pointerCursor()
            }
            .padding(.horizontal, 4)
            ForEach(center.jobs) { job in
                AgentJobCard(job: job, center: center)
            }
        }
        .padding(10)
    }
}

private struct AgentJobCard: View {
    let job: AgentCenter.Job
    @ObservedObject var center: AgentCenter
    @State private var pulse = false
    @State private var typedAnswer = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if job.isRunning { runningBody } else { resultBody }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.orange.opacity(job.needsYou == nil ? 0 : (pulse ? 0.95 : 0.25)), lineWidth: 2)
        )
        .scaleEffect(job.needsYou != nil && pulse ? 1.012 : 1)
        .onChange(of: job.needsYou != nil) { _, needsYou in startPulse(needsYou) }
        .onAppear { startPulse(job.needsYou != nil) }
    }

    private func startPulse(_ active: Bool) {
        if active {
            withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { pulse = true }
        } else {
            withAnimation(.easeOut(duration: 0.2)) { pulse = false }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 8) {
            SubagentMascotView(kind: job.helper, phase: job.helperPhase, size: 34, reason: job.status == .stopped ? "Stopped" : nil)
                .frame(width: 36, height: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(job.title).font(.system(size: 12, weight: .semibold)).lineLimit(2)
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    Text(statusLine(now: context.date)).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if job.isRunning {
                Button { center.stop(job.id) } label: { Image(systemName: "stop.circle") }
                    .buttonStyle(.borderless).help("Stop this job").pointerCursor()
            } else {
                Button { center.dismiss(job.id) } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless).help("Dismiss (the files stay in the job folder)").pointerCursor()
            }
        }
    }

    @ViewBuilder private var statusIcon: some View {
        switch job.status {
        case .working: ProgressView().controlSize(.small)
        case .needsYou: Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        case .finished: Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .failed: Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
        case .stopped: Image(systemName: "stop.circle.fill").foregroundStyle(.secondary)
        }
    }

    private func statusLine(now: Date) -> String {
        let seconds = Int((job.finishedAt ?? now).timeIntervalSince(job.startedAt))
        let elapsed = seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
        return job.isRunning ? "\(elapsed) · \(job.activity)" : "\(job.activity) in \(elapsed)"
    }

    @ViewBuilder private var runningBody: some View {
        if !job.plan.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(Array(job.plan.enumerated()), id: \.offset) { _, step in
                    HStack(alignment: .top, spacing: 6) {
                        Image(systemName: step.status == .completed ? "checkmark.circle.fill" : (step.status == .inProgress ? "circle.dotted.circle" : "circle"))
                            .font(.system(size: 10))
                            .foregroundStyle(step.status == .completed ? Color.green : (step.status == .inProgress ? Color.accentColor : Color.secondary))
                        Text(step.text).font(.system(size: 11))
                            .foregroundStyle(step.status == .completed ? .secondary : .primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        if let request = job.needsYou { needsYouBody(request) }
    }

    private func needsYouBody(_ request: AgentCenter.NeedsYou) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(request.title).font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
            Text(request.detail).font(.system(size: 11)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if request.kind == .approval {
                HStack {
                    Button("Approve") { center.answer(job.id, .approve) }.keyboardShortcut(.defaultAction).pointerCursor()
                    Button("Decline") { center.answer(job.id, .decline) }.pointerCursor()
                }.controlSize(.small)
            } else {
                if !request.options.isEmpty {
                    HStack {
                        ForEach(request.options.prefix(4), id: \.self) { option in
                            Button(option) { center.answer(job.id, .text(option)) }.pointerCursor()
                        }
                    }.controlSize(.small)
                }
                HStack {
                    TextField("Type an answer", text: $typedAnswer)
                        .textFieldStyle(.roundedBorder).font(.system(size: 11))
                        .onSubmit(sendTyped)
                    Button("Send", action: sendTyped).controlSize(.small).disabled(typedAnswer.trimmingCharacters(in: .whitespaces).isEmpty).pointerCursor()
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.1)))
    }

    private func sendTyped() {
        let answer = typedAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }
        typedAnswer = ""
        center.answer(job.id, .text(answer))
    }

    @ViewBuilder private var resultBody: some View {
        if let failure = job.failure {
            Text(failure).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if !job.summary.isEmpty {
            Text(job.summary).font(.system(size: 11)).lineLimit(5).fixedSize(horizontal: false, vertical: true)
        }
        ForEach(job.outputs, id: \.self) { file in
            HStack(spacing: 7) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(file.lastPathComponent).font(.system(size: 11, weight: .medium)).lineLimit(1)
                    Text(Self.size(of: file)).font(.system(size: 9)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open") { NSWorkspace.shared.open(file) }.controlSize(.small).pointerCursor()
                Button { NSWorkspace.shared.activateFileViewerSelecting([file]) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless).help("Show in Finder").pointerCursor()
            }
            .padding(6)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.04)))
        }
        HStack(spacing: 10) {
            Button("Report") { NSWorkspace.shared.open(job.report) }.pointerCursor()
            Button("Job folder") { NSWorkspace.shared.open(job.folder) }.pointerCursor()
        }
        .buttonStyle(.link).font(.system(size: 11))
    }

    private static func size(of file: URL) -> String {
        let bytes = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file)
    }
}
