//
//  WalkthroughRecord.swift
//  Luno
//
//  What a finished (or stopped) guided walkthrough leaves behind: per step,
//  the screenshot Luno looked at, where it pointed and drew, and what it
//  said. Tutorial export turns this into an annotated step-by-step guide
//  (PDF and HTML). This is the contract between the walkthrough engine
//  (`WalkthroughSession`) and the exporter (`TutorialExporter`).
//
//  All coordinates are in the step screenshot's own pixel space, top-left
//  origin, the same space the brain's [POINT] and [DRAW] records use.
//

import CoreGraphics
import Foundation

struct WalkthroughRecord: Codable, Equatable, Sendable {
    enum Outcome: String, Codable, Sendable {
        /// Every step was completed (checked done, or the user said "next").
        case completed
        /// The user said "stop" (or started something else) part way.
        case stopped
    }

    struct Annotation: Codable, Equatable, Sendable {
        /// Same names as `DrawingInstruction.Kind`: arrow, circle, box, highlight, label.
        var kind: String
        var start: CGPoint
        var end: CGPoint
        var label: String?
    }

    struct Step: Codable, Equatable, Sendable {
        /// 1-based.
        var number: Int
        /// The step as planned or written in the lesson pack.
        var instruction: String
        /// What Luno last said for this step (a rephrase replaces the first try).
        var spokenGuidance: String
        /// JPEG of the display Luno guided on when it showed this step.
        var screenshotJPEG: Data
        var screenshotPixelWidth: Int
        var screenshotPixelHeight: Int
        /// Where the cursor pointed (after snapping), if it pointed.
        var pointedAt: CGPoint?
        var pointLabel: String?
        var annotations: [Annotation]
        /// true when a fresh-screenshot check saw it done; false when the user said "next".
        var confirmedByCheck: Bool
        /// How many times Luno had to rephrase before it was done.
        var rephraseCount: Int
    }

    var title: String
    var goal: String
    /// The lesson pack's file name without extension, or nil for a planned walkthrough.
    var lessonPackID: String?
    var startedAt: Date
    var finishedAt: Date
    var outcome: Outcome
    var steps: [Step]
}
