//
//  CompanionManager+WalkthroughExport.swift
//  Luno
//
//  What happens with a finished walkthrough: it can be saved as an annotated
//  step-by-step guide (PDF and HTML, see `TutorialExporter`) by saying
//  "save guide" or with Save guide in the panel's Lessons section.
//

import AppKit
import os

struct SavedWalkthroughGuide: Equatable {
    var title: String
    var pdf: URL
    var html: URL
}

extension CompanionManager {
    private static let walkthroughLogger = Logger(subsystem: "in.luno.app", category: "walkthrough")

    func walkthroughDidFinish(_ record: WalkthroughRecord) {
        Self.walkthroughLogger.info("walkthrough finished: \(record.title, privacy: .public) · \(record.steps.count) steps · \(record.outcome.rawValue, privacy: .public)")
        lastSavedWalkthroughGuide = nil
    }

    func walkthroughSaveGuide(_ record: WalkthroughRecord) {
        do {
            let (pdf, html) = try TutorialExporter.export(record, to: walkthroughGuideDirectory)
            lastSavedWalkthroughGuide = SavedWalkthroughGuide(title: record.title, pdf: pdf, html: html)
            Self.walkthroughLogger.info("saved guide: \(pdf.path, privacy: .public)")
            if opensSavedWalkthroughGuides { NSWorkspace.shared.open(pdf) }
            walkthroughSay("Saved. Your guide is in Documents, Luno Guides.")
        } catch {
            Self.walkthroughLogger.error("saving guide failed: \(error.localizedDescription, privacy: .public)")
            walkthroughSay("Sorry, I couldn't save the guide.")
        }
    }

    /// The panel's Save guide button.
    func saveLastWalkthroughGuide() {
        guard let record = walkthroughSession.lastRecord else { return }
        walkthroughSaveGuide(record)
    }
}
