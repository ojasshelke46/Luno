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

    init(listeningStatus: ListeningStatus) {
        self.listeningStatus = listeningStatus
    }

    func toggle() {
        if let panel, panel.isVisible {
            panel.orderOut(nil)
            return
        }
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
            rootView: LatencyDebugView(latencyLog: LatencyLog.shared, listeningStatus: listeningStatus)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening: \(listeningStatus.summary)")
                        .font(.system(size: 12, weight: .semibold))
                    Text("Mode: \(SpeechInputMode.savedPreference.displayName) · last language: \(listeningStatus.lastDetectedLanguageCode ?? "—")")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button("Clear") { latencyLog.clear() }
                    .pointerCursor()
            }

            if latencyLog.turns.isEmpty {
                Text("Hold Control + Option and speak. Each turn's timings appear here.")
                    .font(.system(size: 12))
                    .foregroundColor(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(latencyLog.turns) { turn in
                            LatencyTurnRow(turn: turn)
                            Divider()
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(minWidth: 380, minHeight: 260)
    }
}

private struct LatencyTurnRow: View {
    let turn: LatencyLog.TurnRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text("Turn \(turn.turnNumber)")
                    .font(.system(size: 12, weight: .semibold))
                Text(turn.startedAt.formatted(date: .omitted, time: .standard))
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
                Spacer()
                if let engine = turn.stageDetails[.transcriptFinal] ?? turn.stageDetails[.firstPartial] {
                    Text(engine)
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
            }

            HStack(spacing: 10) {
                metric("key↓→1st partial", turn.keyDownToFirstPartialMilliseconds, target: nil)
                metric("held", turn.offset(.hotkeyReleased), target: nil)
                metric("key↑→final", turn.keyUpToFinalTranscriptMilliseconds, target: LatencyLog.releaseToFinalTargetMilliseconds)
                metric("key↑→first token", turn.keyUpToFirstTokenMilliseconds, target: nil)
                metric("key↑→first audio", turn.keyUpToFirstAudioMilliseconds, target: 1000)
            }

            Text(stageTimeline)
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(.secondary)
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
        return VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: 9))
                .foregroundColor(.secondary)
            Text(milliseconds.map { "\($0) ms" } ?? "—")
                .font(.system(size: 13, weight: .semibold, design: .monospaced))
                .foregroundColor(milliseconds == nil ? .secondary : (target == nil ? .primary : (isOverTarget ? .red : .green)))
        }
    }
}
