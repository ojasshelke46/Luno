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
    @Environment(\.lunoPalette) private var palette

    /// One colour per pack, in order.
    static let packColors = [LunoDS.Colors.researchGreen, LunoDS.Colors.lunoYellow, LunoDS.Colors.coderCyan,
                             LunoDS.Colors.writerPink, LunoDS.Colors.workflowOrange, LunoDS.Colors.browserPurple, LunoDS.Colors.lime]
    static let packIcons = ["arrow.triangle.branch", "doc.richtext", "terminal", "paintbrush", "folder", "globe", "graduationcap"]

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack {
                Text("Lessons").lunoText(.title).foregroundStyle(palette.text)
                Spacer()
                LunoButton(title: "Open folder", systemImage: "folder", size: .small) {
                    library.reload()
                    NSWorkspace.shared.open(library.directory)
                }
            }
            LazyVGrid(columns: [GridItem(.flexible(), spacing: LunoDS.Spacing.md), GridItem(.flexible(), spacing: LunoDS.Spacing.md)],
                      alignment: .leading, spacing: LunoDS.Spacing.md) {
                ForEach(Array(library.packs.enumerated()), id: \.element.id) { index, lessonPack in
                    lessonCard(lessonPack, index: index).lunoStaggerIn(index: index)
                }
            }
            if let record = session.lastRecord, !session.isActive, !record.steps.isEmpty {
                finishedGuideCard(record)
            }
            ForEach(library.loadProblems, id: \.self) { problem in
                HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                    LunoChip(title: "Couldn't load", fill: LunoDS.Colors.errorRed)
                    Text(problem).lunoText(.caption).foregroundStyle(palette.text).lineLimit(2)
                }
            }
            Text("Or hold Control + Option and say \u{201C}walk me through…\u{201D}")
                .lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
        .onAppear { library.reload() }
    }

    private func lessonCard(_ lessonPack: LessonPack, index: Int) -> some View {
        let isRunning = session.pack?.id == lessonPack.id && !lessonPack.id.isEmpty
        let color = Self.packColors[index % Self.packColors.count]
        return LunoCard(tab: color, padding: LunoDS.Spacing.sm) {
            HStack(alignment: .top) {
                LunoIconTile(systemImage: Self.packIcons[index % Self.packIcons.count], fill: color, size: 32)
                Spacer()
                Text(isRunning ? "Step \(session.currentStepNumber) of \(session.stepCount)" : "\(lessonPack.steps.count) steps")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText)
            }
            Text(lessonPack.title).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 38, alignment: .bottomLeading)
                .padding(.top, LunoDS.Spacing.xs)
            if isRunning {
                LunoProgressBar(value: Double(session.currentStepNumber) / Double(max(1, session.stepCount)), fill: color, height: 10)
                    .padding(.vertical, LunoDS.Spacing.xs)
            }
            LunoButton(title: isRunning ? "Stop" : "Start", kind: isRunning ? .secondary : .primary, size: .small) {
                if isRunning { session.stop() } else { companionManager.startLesson(lessonPack) }
            }
            .padding(.top, LunoDS.Spacing.xs)
        }
    }

    /// The last walkthrough: save it as a guide, then open the files.
    private func finishedGuideCard(_ record: WalkthroughRecord) -> some View {
        let saved = companionManager.lastSavedWalkthroughGuide
        return LunoCard(tab: LunoDS.Colors.writerPink, padding: LunoDS.Spacing.sm) {
            HStack(spacing: LunoDS.Spacing.sm) {
                LunoIconTile(systemImage: "doc.richtext", fill: LunoDS.Colors.writerPink, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Guide: \(record.title)").lunoText(.headline).foregroundStyle(palette.text).lineLimit(1)
                    Text("\(record.steps.count) steps\(record.outcome == .stopped ? " · stopped early" : "")")
                        .lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
            }
            HStack(spacing: LunoDS.Spacing.xs) {
                if let saved {
                    LunoButton(title: "PDF", systemImage: "doc", size: .small) { NSWorkspace.shared.open(saved.pdf) }
                    LunoButton(title: "HTML", systemImage: "safari", size: .small) { NSWorkspace.shared.open(saved.html) }
                } else {
                    LunoButton(title: "Save guide", systemImage: "square.and.arrow.down", kind: .primary, size: .small) { companionManager.saveLastWalkthroughGuide() }
                }
            }
            .padding(.top, LunoDS.Spacing.sm)
        }
    }
}
