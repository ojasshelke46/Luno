//
//  TeachingMode.swift
//  Luno
//
//  Explaining with drawings, step by step. Each spoken sentence carries its
//  own drawings, which appear when Sarvam starts that sentence; earlier steps
//  dim. Afterwards the user can say "next", "again", "slower", "clear" or
//  "explain this part" (or circle it with the talk shortcut).
//

import CoreGraphics
import Foundation

/// Requests that must be answered with drawings.
nonisolated enum DrawingRequest {
    static let drawWords: Set<String> = ["draw", "drawing", "drawings", "sketch", "annotate", "highlight", "circle", "underline",
                                         "arrow", "arrows", "visually", "dikhao", "samjhao", "दिखाओ", "समझाओ"]
    /// Phrases about something on screen ("explain this", not "explain the difference between…").
    static let showPhrases = ["show me", "show where", "point out", "explain this", "explain that", "with drawing", "with drawings", "draw on"]

    /// "draw on the screen to explain", "show me where the N+ is", "highlight the total".
    static func wantsDrawing(_ transcript: String) -> Bool {
        let words = IntentRouter.words(transcript)
        if words.contains(where: drawWords.contains) { return true }
        // "mark the nitro group" is drawing; "mark it as read" is an app task.
        if words.contains("mark"), !words.contains("as") { return true }
        let sentence = " " + words.joined(separator: " ") + " "
        return showPhrases.contains { sentence.contains(" \($0) ") || sentence.hasPrefix(" \($0)") }
    }

    /// Added to a drawing request's question (the voice prompt says the same; this keeps it front of mind).
    static let nudge = "\n\n(Answer by drawing on the screen: any pixel works, including images, PDFs and videos.)"

    /// The retry after a "nothing to draw on" reply.
    static func forcedPrompt(_ transcript: String) -> String {
        transcript + """


        Answer this by drawing on the screen. Drawing is ink on a clear layer over the screen: it works on any pixel, \
        including images, photos, PDFs, videos and empty space, with no controls needed. Use [DRAW] records with for= targets, \
        one step per sentence, each step's drawings just before its sentence. Don't mention controls or buttons.
        """
    }
}

nonisolated enum TeachingCommand: Equatable, Sendable {
    case next, again, slower, clear, explainThisPart

    static func parse(_ transcript: String) -> TeachingCommand? {
        let words = IntentRouter.words(transcript).filter { !fillers.contains($0) }
        guard !words.isEmpty, words.count <= 5 else { return nil }
        let phrase = words.joined(separator: " ")
        return phrases.first { $0.1.contains(phrase) }?.0
    }

    private static let fillers: Set<String> = ["ok", "okay", "please", "luno", "now", "hey", "so", "just", "can", "you", "karo", "kar", "do", "ji", "a", "bit", "little"]
    private static let phrases: [(TeachingCommand, Set<String>)] = [
        (.next, ["next", "next step", "next one", "continue", "go on", "carry on", "keep going", "go ahead", "aage", "aage badho", "agla", "agla step", "आगे", "अगला"]),
        (.again, ["again", "say that again", "repeat", "repeat that", "one more time", "once more", "show me again", "show again", "do it again",
                  "explain again", "phir se", "fir se", "dobara", "फिर से", "दोबारा"]),
        (.slower, ["slower", "slow down", "more slowly", "go slower", "slowly", "explain slower", "explain slowly", "dheere", "dheere se", "dhire", "धीरे", "धीरे से"]),
        (.clear, ["clear", "clear it", "clear that", "clear screen", "clear the screen", "clear the drawings", "clear drawings", "clear the drawing",
                  "erase", "erase it", "erase that", "erase the drawings", "remove the drawings", "remove drawings", "saaf", "hatao", "mitao", "मिटाओ", "हटाओ"]),
        (.explainThisPart, ["explain this part", "explain that part", "explain this bit", "what's this part", "what is this part", "this part",
                            "explain this one", "ye part samjhao", "isko samjhao", "is part ko samjhao", "ye samjhao", "यह समझाओ", "इसे समझाओ"]),
    ]
}

/// The last answer that taught with drawings: enough to replay it, go on, or zoom into a part.
struct TeachingSession {
    let transcript: String
    let captures: [CompanionScreenCapture]
    /// Spoken sentences in order; sentence k reveals the drawings of step k.
    var sentences: [String]
    var drawings: [DrawingInstruction]
    let source: ChatMessage.Source
    let chatID: String?
    let startedAt = Date()

    /// Commands still mean this explanation for a while after it ends.
    var isRecent: Bool { Date().timeIntervalSince(startedAt) < 15 * 60 }

    /// The follow-up prompt for "next" once every step has been spoken.
    func continuationPrompt() -> String {
        "Earlier you explained \"\(transcript)\" in these steps:\n" + sentences.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            + "\n\nContinue with the next step only, drawing it on the screen (one step per sentence, its drawings just before it). If the explanation is complete, say so briefly and draw a check mark next to the main result."
    }

    /// "Explain this part" with the mouse on screen `screenNumber` at a JPEG pixel.
    func zoomPrompt(screenNumber: Int, pixel: CGPoint, near mark: String?) -> String {
        let what = mark.map { " (the part you marked as \"\($0)\")" } ?? ""
        return "Earlier you explained \"\(transcript)\". The user now points the mouse at screen\(screenNumber) pixel \(Int(pixel.x)),\(Int(pixel.y))\(what) and asks: explain this part. "
            + "Explain just that part in more detail, simply, in 2 to 4 steps, drawing on it."
    }
}
