//
//  LessonsSectionView.swift
//  Luno
//
//  Panel block listing the lesson packs in ~/Library/Application Support/
//  Luno/lessons, with Start (or Stop for the running one) and a button to
//  open the folder so people can add their own packs.
//

import AppKit
import SwiftUI

struct LessonsSectionView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject var library: LessonPackLibrary
    @ObservedObject var session: WalkthroughSession

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("LESSONS")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundColor(DS.Colors.textTertiary)
                Spacer()
                Button("Open folder") {
                    library.reload()
                    NSWorkspace.shared.open(library.directory)
                }
                .buttonStyle(.plain)
                .font(.system(size: 10, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
                .pointerCursor()
            }
            .padding(.bottom, 4)

            ForEach(library.packs) { lessonPack in
                lessonRow(lessonPack)
            }

            if let record = session.lastRecord, !session.isActive, !record.steps.isEmpty {
                finishedGuideRow(record)
            }

            ForEach(library.loadProblems, id: \.self) { problem in
                Text(problem)
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.warning)
                    .lineLimit(2)
            }

            Text("Or hold Control + Option and say \"walk me through…\"")
                .font(.system(size: 10))
                .foregroundColor(DS.Colors.textTertiary)
                .padding(.top, 4)
        }
        .onAppear { library.reload() }
    }

    /// The last walkthrough: save it as a guide, then open the files.
    private func finishedGuideRow(_ record: WalkthroughRecord) -> some View {
        let saved = companionManager.lastSavedWalkthroughGuide
        return HStack(spacing: 8) {
            Image(systemName: "doc.richtext")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textTertiary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text("Guide: \(record.title)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                Text("\(record.steps.count) steps\(record.outcome == .stopped ? " · stopped early" : "")")
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            Spacer()
            if let saved {
                smallButton("PDF") { NSWorkspace.shared.open(saved.pdf) }
                smallButton("HTML") { NSWorkspace.shared.open(saved.html) }
            } else {
                smallButton("Save guide") { companionManager.saveLastWalkthroughGuide() }
            }
        }
        .padding(.vertical, 5)
    }

    private func smallButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .overlay(Capsule().stroke(DS.Colors.borderSubtle, lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func lessonRow(_ lessonPack: LessonPack) -> some View {
        let isRunning = session.pack?.id == lessonPack.id && !lessonPack.id.isEmpty
        return HStack(spacing: 8) {
            Image(systemName: isRunning ? "figure.walk.motion" : "list.number")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(isRunning ? DS.Colors.accent : DS.Colors.textTertiary)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 1) {
                Text(lessonPack.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                Text(isRunning ? "Step \(session.currentStepNumber) of \(session.stepCount)" : "\(lessonPack.steps.count) steps")
                    .font(.system(size: 10))
                    .foregroundColor(DS.Colors.textTertiary)
            }
            Spacer()
            Button(action: {
                if isRunning { session.stop() } else { companionManager.startLesson(lessonPack) }
            }) {
                Text(isRunning ? "Stop" : "Start")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(isRunning ? DS.Colors.textSecondary : DS.Colors.textOnAccent)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(isRunning ? Color.clear : DS.Colors.accent))
                    .overlay(Capsule().stroke(isRunning ? DS.Colors.borderSubtle : Color.clear, lineWidth: 0.8))
            }
            .buttonStyle(.plain)
            .pointerCursor()
        }
        .padding(.vertical, 5)
    }
}
