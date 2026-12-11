//
//  LatencyDebugPanel.swift
//  Luno
//
//  Developer panel opened with Option-click on the menu bar icon. Shows the
//  listening engine and, for each recent push-to-talk turn, how long each
//  stage took: key down → first partial, key up → final transcript (target
//  under 300 ms), then brain and speech.
//

import AppKit
import SwiftUI

@MainActor
final class LatencyDebugPanelController {
    private var panel: NSPanel?
    private let listeningStatus: ListeningStatus
    private let performance: PerformanceMonitor

    init(listeningStatus: ListeningStatus, performance: PerformanceMonitor = PerformanceMonitor()) {
        self.listeningStatus = listeningStatus
        self.performance = performance
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            performance.stop()
            return
        }
        performance.start()
        if panel == nil {
            createPanel()
        }
        panel?.makeKeyAndOrderFront(nil)
        panel?.orderFrontRegardless()
    }

    private func createPanel() {
        let debugPanel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 420),
            styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        debugPanel.title = "Luno latency"
        debugPanel.isFloatingPanel = true
        debugPanel.level = .floating
        debugPanel.hidesOnDeactivate = false
        debugPanel.isReleasedWhenClosed = false
        debugPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        debugPanel.contentView = NSHostingView(
            rootView: LatencyDebugView(latencyLog: LatencyLog.shared, listeningStatus: listeningStatus, performance: performance)
        )
        if let screenFrame = NSScreen.main?.visibleFrame {
            debugPanel.setFrameOrigin(NSPoint(x: screenFrame.maxX - 480, y: screenFrame.maxY - 440))
        }
        panel = debugPanel
    }
}

private struct LatencyDebugView: View {
    @ObservedObject var latencyLog: LatencyLog
    @ObservedObject var listeningStatus: ListeningStatus
    @ObservedObject var performance: PerformanceMonitor
    @Environment(\.lunoPalette) private var palette
    /// Prompt 12I bug 1: keep the last 10 presses' audio (exactly as sent to Sarvam) and every partial and final.
    @AppStorage(ListeningDebugRecorder.enabledKey) private var savesListeningAudio = false
    /// Prompt 12K: flash each computer-task click target on screen.
    @AppStorage(ClickTargetOverlay.enabledKey) private var showsClickTargets = false

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            performanceRow
            HStack(spacing: LunoDS.Spacing.sm) {
                Toggle("Save what Luno hears (last 10 presses)", isOn: $savesListeningAudio)
                    .toggleStyle(LunoToggleStyle())
                    .lunoText(.caption).foregroundStyle(palette.text)
                Spacer()
                LunoButton(title: "Show files", size: .small) {
                    try? FileManager.default.createDirectory(at: ListeningDebugRecorder.folder, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(ListeningDebugRecorder.folder)
                }
            }
            Toggle("Show click targets (computer tasks)", isOn: $showsClickTargets)
                .toggleStyle(LunoToggleStyle())
                .lunoText(.caption).foregroundStyle(palette.text)
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Latency").lunoText(.title).foregroundStyle(palette.text)
                    Text("Listening: \(listeningStatus.summary)").lunoText(.callout).foregroundStyle(palette.text)
                    Text("Mode: \(SpeechInputMode.savedPreference.displayName) · last language: \(listeningStatus.lastDetectedLanguageCode ?? "—")")
                        .lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
                LunoButton(title: "Clear", size: .small) { latencyLog.clear() }
            }
            if latencyLog.turns.isEmpty {
                VStack(spacing: LunoDS.Spacing.sm) {
                    LunoMascotView(state: .sleeping, size: 72)
                    Text("Hold Control + Option and speak. Each turn's timings appear here.")
                        .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                        ForEach(latencyLog.turns) { turn in LatencyTurnRow(turn: turn) }
                    }
                    .padding(.trailing, LunoDS.Shadow.small.width + 2)
                    .padding(.bottom, LunoDS.Shadow.small.height + 2)
                }
                .scrollIndicators(.never)
            }
        }
        .padding(LunoDS.Spacing.md)
        .frame(minWidth: 400, minHeight: 280)
        .background(palette.background)
        .lunoThemed()
    }
}

extension LatencyDebugView {
    /// CPU, memory, the slowest recent browser action and main-thread stalls, against the budget.
    @ViewBuilder var performanceRow: some View {
        if let reading = performance.reading {
            let budget = performance.budget
            let problems = performance.overruns
            VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "CPU %.1f%% of %.0f%% (%@) · memory %.0f of %.0f MB", reading.cpuPercent,
                            reading.isWorking ? budget.workingCPU : budget.idleCPU, reading.isWorking ? "task running" : "idle",
                            reading.memoryMB, budget.memoryMB))
                    .lunoText(.callout).foregroundStyle(problems.isEmpty ? palette.text : LunoDS.Colors.errorRed)
                Text("Browser actions: slowest \(reading.slowestBrowserAction.map { "\($0) ms" } ?? "—") of \(budget.browserActionMilliseconds) · main thread worst stall \(reading.mainThreadWorstStallMilliseconds) ms")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText)
                if !problems.isEmpty {
                    Text("Over budget: " + problems.joined(separator: "; ")).lunoText(.caption).foregroundStyle(LunoDS.Colors.errorRed)
                }
            }
        } else {
            Text("Measuring CPU and memory…").lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
    }
}

private struct LatencyTurnRow: View {
    let turn: LatencyLog.TurnRecord
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: LunoDS.Spacing.xs) {
                Text("Turn \(turn.turnNumber)").lunoText(.headline).foregroundStyle(palette.text)
                Text(turn.startedAt.formatted(date: .omitted, time: .standard)).lunoText(.caption).foregroundStyle(palette.secondaryText)
                Spacer()
                if let engine = turn.stageDetails[.transcriptFinal] ?? turn.stageDetails[.firstPartial] {
                    LunoChip(title: engine)
                }
            }
            HStack(spacing: LunoDS.Spacing.sm) {
                metric("key↓→1st partial", turn.keyDownToFirstPartialMilliseconds, target: nil)
                metric("held", turn.offset(.hotkeyReleased), target: nil)
                metric("key↑→final", turn.keyUpToFinalTranscriptMilliseconds, target: LatencyLog.releaseToFinalTargetMilliseconds)
                metric("key↑→token", turn.keyUpToFirstTokenMilliseconds, target: nil)
                metric("key↑→audio", turn.keyUpToFirstAudioMilliseconds, target: 1000)
            }
            .padding(.vertical, LunoDS.Spacing.xs)
            // Why Luno answered the way it did (ResponsePlanner).
            if let plan = turn.stageDetails[.responsePlanned] {
                Text("Plan: \(plan)").lunoText(.caption).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            Text(stageTimeline)
                .font(LunoDS.codeFont(size: 10))
                .foregroundStyle(palette.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Every recorded stage in order, as offsets from key down.
    private var stageTimeline: String {
        LunoTurnTimer.Stage.allCases
            .sorted { (turn.offset($0) ?? .max) < (turn.offset($1) ?? .max) }
            .compactMap { stage in turn.offset(stage).map { "\(stage.rawValue) \($0)ms" } }
            .joined(separator: " · ")
    }

    private func metric(_ label: String, _ milliseconds: Int?, target: Int?) -> some View {
        let isOverTarget = target.map { target in (milliseconds ?? 0) > target } ?? false
        return VStack(alignment: .leading, spacing: 2) {
            Text(label).lunoText(.caption).foregroundStyle(palette.secondaryText)
            Text(milliseconds.map { "\($0) ms" } ?? "—")
                .font(LunoDS.bodyFont(size: 13, weight: .bold)).monospacedDigit()
                .foregroundStyle(LunoDS.Colors.onAccent)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(milliseconds == nil || target == nil ? palette.mutedFill : (isOverTarget ? LunoDS.Colors.errorRed : LunoDS.Colors.researchGreen)))
        }
    }
}
