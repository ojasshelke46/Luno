//
//  TaskDetailsView.swift
//  Luno
//
//  Prompt 12J phase 6: Task details in the hub. The last task traces (goal,
//  outcome, why it stopped, time, estimated tokens, questions refused), each
//  opening to its steps, with Export trace for a bug report.
//

import SwiftUI

struct TaskDetailsCard: View {
    @ObservedObject var store: TraceStore
    @State private var openID: String?
    @State private var exported: String?
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Text("Task details").lunoText(.headline).foregroundStyle(palette.text)
                Text("Every task leaves a trace: its plan, each step, what Luno saw and why it stopped. Export one to attach to a bug report.")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                if store.recent.isEmpty {
                    Text("No tasks yet.").lunoText(.callout).foregroundStyle(palette.secondaryText)
                }
                ForEach(store.recent.prefix(20)) { trace in
                    VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                        Button {
                            openID = openID == trace.id ? nil : trace.id
                        } label: {
                            HStack(spacing: LunoDS.Spacing.sm) {
                                Image(systemName: openID == trace.id ? "chevron.down" : "chevron.right")
                                    .foregroundStyle(palette.secondaryText)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(trace.goal).lunoText(.callout).foregroundStyle(palette.text).lineLimit(1)
                                    Text(Self.line(for: trace)).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .lunoPointerCursor()
                        if openID == trace.id {
                            TraceStepsView(trace: trace)
                            HStack {
                                LunoButton(title: "Export trace", systemImage: "square.and.arrow.up", size: .small) {
                                    exported = store.export(trace.id).map { "Saved to Downloads: \($0.lastPathComponent)" } ?? "Couldn't export it."
                                }
                                if let exported { Text(exported).lunoText(.caption).foregroundStyle(palette.secondaryText) }
                            }
                        }
                    }
                }
            }
        }
    }

    static func line(for trace: TaskTrace) -> String {
        var parts = [trace.outcome, "\(trace.steps.count) steps", String(format: "%.1f s", Double(trace.totalMs) / 1000)]
        if trace.estimatedTokens > 0 { parts.append("≈\(trace.estimatedTokens) tokens") }
        if trace.disallowedAsks > 0 { parts.append("\(trace.disallowedAsks) question\(trace.disallowedAsks == 1 ? "" : "s") refused") }
        parts.append(trace.route)
        return parts.joined(separator: " · ")
    }
}

private struct TraceStepsView: View {
    let trace: TaskTrace
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Why it stopped: \(trace.stopReason.isEmpty ? "—" : trace.stopReason)").lunoText(.caption).foregroundStyle(palette.text)
            ForEach(trace.contract.notchLines, id: \.self) { line in
                Text(line).lunoText(.caption).foregroundStyle(palette.secondaryText)
            }
            ForEach(Array(trace.steps.enumerated()), id: \.offset) { _, step in
                HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                    Image(systemName: step.succeeded ? "checkmark.circle" : (step.recovery != nil ? "arrow.triangle.turn.up.right.circle" : "xmark.circle"))
                        .foregroundStyle(step.succeeded ? palette.secondaryText : palette.text)
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(step.number). \(step.call)").lunoText(.caption).foregroundStyle(palette.text).lineLimit(2)
                        Text("\(step.result) · plan \(step.planMs) ms · act \(step.actMs) ms\(step.stuck.map { " · stuck: \($0)" } ?? "")")
                            .lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(2)
                    }
                }
            }
            ForEach(Array(trace.asks.enumerated()), id: \.offset) { _, ask in
                Text("\(ask.allowed ? "Asked" : "Refused question") (\(ask.reason ?? "no reason")): \(ask.question)")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(2)
            }
        }
        .padding(.leading, LunoDS.Spacing.lg)
        .textSelection(.enabled)
    }
}
