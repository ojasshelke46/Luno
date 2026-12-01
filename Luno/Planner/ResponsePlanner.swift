//
//  ResponsePlanner.swift
//  Luno
//
//  Before every answer: how to answer, picked from the words and what's on
//  screen, so the user never has to say "draw" or "point".
//
//    explain this / what's happening here, on a visual   → speak + draw, step by step (teaching)
//    where is X / how do I find X                         → point + one short line
//    how do I do X (several steps in an app)              → walkthrough
//    lists, tables, comparisons                           → short summary + card
//    do X / send / open / change a setting                → action
//    research, writing, files, routines                   → agent job
//    quick facts                                          → voice
//
//  "No drawing", "just tell me" and "draw it" override it for that turn.
//  Local and instant (no extra model call); the choice and its reason go to
//  the brain as one line and to the debug panel.
//

import AppKit
import Foundation

nonisolated enum ResponseModality: String, CaseIterable, Codable, Sendable, Comparable {
    case voice, draw, point, walkthrough, card, action, agent
    /// A generated diagram about a topic (nothing on screen to draw on).
    case diagram
    static func < (first: Self, second: Self) -> Bool { (allCases.firstIndex(of: first) ?? 0) < (allCases.firstIndex(of: second) ?? 0) }
}

/// What kind of thing is on screen, from the app in front and its window title.
nonisolated enum ScreenKind: String, Codable, Sendable {
    case image, document, code, video, appUI, empty, unknown

    var isVisual: Bool { [.image, .document, .code, .video].contains(self) }

    static let imageApps: Set<String> = ["com.apple.Preview", "com.apple.Photos", "com.adobe.Photoshop", "com.figma.Desktop", "com.pixelmatorteam.pixelmator.x"]
    static let documentApps: Set<String> = ["com.adobe.Acrobat.Pro", "com.adobe.Reader", "com.apple.iBooksX", "com.microsoft.Word", "com.apple.iWork.Pages",
                                           "com.apple.TextEdit", "com.microsoft.Powerpoint", "com.apple.iWork.Keynote", "notion.id", "md.obsidian"]
    static let codeApps: Set<String> = ["com.microsoft.VSCode", "com.apple.dt.Xcode", "com.todesktop.230313mzl4w4u92", "com.jetbrains.intellij", "com.sublimetext.4",
                                       "com.apple.Terminal", "com.googlecode.iterm2", "dev.zed.Zed"]
    static let videoApps: Set<String> = ["com.apple.QuickTimePlayerX", "org.videolan.vlc", "com.apple.TV", "com.colliderli.iina"]
    static let browsers: Set<String> = ["com.google.Chrome", "com.apple.Safari", "company.thebrowser.Browser", "org.mozilla.firefox", "com.brave.Browser", "com.microsoft.edgemac"]

    static func classify(bundleID: String?, windowTitle: String?) -> ScreenKind {
        guard let bundleID else { return .empty }
        let title = (windowTitle ?? "").lowercased()
        if bundleID == "com.apple.finder" && title.isEmpty { return .empty }
        if imageApps.contains(bundleID) { return title.hasSuffix(".pdf") || title.contains(".pdf ") ? .document : .image }
        if documentApps.contains(bundleID) { return .document }
        if codeApps.contains(bundleID) { return .code }
        if videoApps.contains(bundleID) { return .video }
        if browsers.contains(bundleID) {
            if ["youtube", "vimeo", "netflix", "hotstar", "prime video"].contains(where: title.contains) { return .video }
            if title.contains(".pdf") { return .document }
            if [".png", ".jpg", ".jpeg", ".gif", ".webp", ".svg"].contains(where: title.contains) { return .image }
            if ["github", "gitlab", "stack overflow", "leetcode", "codepen", "replit"].contains(where: title.contains) { return .code }
            if ["wikipedia", "medium", "docs", "notes", "article", "chapter"].contains(where: title.contains) { return .document }
        }
        if ["net.whatsapp.WhatsApp", "com.apple.MobileSMS", "ru.keepcoder.Telegram"].contains(bundleID) {
            // A chat often shows a shared photo or document: treat it as something to look at.
            return .image
        }
        return .appUI
    }

    @MainActor static func current() -> ScreenKind {
        guard let front = NSWorkspace.shared.frontmostApplication, front.bundleIdentifier != Bundle.main.bundleIdentifier else { return .unknown }
        let title = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]])?
            .first { ($0[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == front.processIdentifier && ($0[kCGWindowLayer as String] as? Int) == 0 }?[kCGWindowName as String] as? String
        return classify(bundleID: front.bundleIdentifier, windowTitle: title)
    }
}

nonisolated struct ResponsePlan: Equatable, Sendable {
    enum Override: String, Equatable, Sendable { case noDrawing, justTell, drawIt }

    var modalities: Set<ResponseModality>
    var reason: String
    var override: Override?
    var screen: ScreenKind

    var routesToTools: Bool { modalities.contains(.action) || modalities.contains(.agent) }
    var summary: String { modalities.sorted().map(\.rawValue).joined(separator: "+") + " · " + reason }

    /// One line for the brain, with the turn's plan.
    var promptLine: String? {
        guard !routesToTools, !modalities.contains(.walkthrough), !modalities.contains(.diagram) else { return nil }
        var parts: [String] = []
        if modalities.contains(.draw) { parts.append("teach it with drawings, step by step (each step's [DRAW] records just before its sentence)") }
        if modalities.contains(.point) { parts.append("point at it with the [POINT] header and say one short line") }
        if modalities.contains(.card) { parts.append("give a short spoken summary, then [CARD] with the full answer") }
        if parts.isEmpty { parts.append(override == .justTell ? "just speak the answer: no drawings, no card" : "answer by voice, briefly") }
        if override == .noDrawing { parts.append("do not draw") }
        return "Answer plan for this turn (\(screen.rawValue) on screen): " + parts.joined(separator: "; ") + "."
    }
}

enum ResponsePlanner {
    static let noDrawing = ["no drawing", "no drawings", "don't draw", "do not draw", "without drawing", "without drawings", "without any drawing",
                            "bina drawing", "drawing mat", "drawing nahi", "no annotations"]
    static let justTell = ["just tell me", "just say", "only tell me", "just answer", "just speak", "bas batao", "bas bata do", "sirf batao", "tell me only"]
    static let drawIt = ["draw it", "draw this", "draw that", "draw on", "with drawing", "with drawings", "show me with a drawing", "sketch it", "annotate it"]
    static let pointPhrases = ["where is", "where's", "where are", "where do i", "how do i find", "how can i find", "how do i get to", "find the",
                               "locate", "show me where", "point to", "point at", "kahan hai", "kaha hai", "कहाँ है", "what is this button", "what's this button",
                               "what does this button", "which button", "what is this icon", "what's this icon"]
    static let explainPhrases = ["explain", "what's happening", "what is happening", "what is this", "what's this", "what does this", "what do these",
                                 "what's wrong with this", "what is wrong with this", "how does this work", "help me understand", "break this down", "break it down",
                                 "samjhao", "samjha do", "kya hai ye", "ye kya hai", "yeh kya hai", "ye structure", "समझाओ", "यह क्या है"]
    static let deictic: Set<String> = ["this", "these", "that", "those", "here", "it", "ye", "yeh", "is", "isko", "iska", "यह", "ये", "इसे", "इसका"]
    static let structured = ["compare", "comparison", "difference between", "differences between", "pros and cons", "list the", "list all", "list of", "make a list",
                             " vs ", " versus ", "top 10", "top ten", "table of", "in a table", "step by step guide", "timeline of", "summary of", "summarise this",
                             "summarize this", "all the", "every "]
    /// "Explain it through a diagram", "make a flowchart", "show me visually".
    static let diagramPhrases = ["diagram", "flowchart", "flow chart", "draw it out", "draw this out", "show me visually", "explain visually",
                                 "visually explain", "visualise", "visualize", "mind map", "mindmap", "concept map", "chart it out",
                                 "graph of how", "diagram bana", "chitra", "आरेख"]
    /// Words that point at something on screen (stronger than "it", which in a follow-up means the topic).
    static let screenPointers: Set<String> = ["this", "these", "here", "ye", "yeh", "isko", "iska", "यह", "ये", "इसे", "इसका"]
    static let agentWords = ["research", "write a", "write an", "draft a", "draft an", "make a report", "write me", "every morning", "every day", "every evening",
                             "every week", "remind me every"]

    static func contains(_ sentence: String, _ phrases: [String]) -> Bool { phrases.contains { sentence.contains($0) } }

    /// `available` comes from the CapabilityRegistry (`availableIDs`). A plan that needs something
    /// switched off still routes there, so the user hears the real reason and how to turn it on.
    /// `aboutTheScreen`: the words are about something on screen even without "this" (a circled area).
    static func plan(_ transcript: String, screen: ScreenKind, available: Set<CapabilityRegistry.ID> = Set(CapabilityRegistry.ID.allCases),
                     aboutTheScreen: Bool = false) -> ResponsePlan {
        var plan = basePlan(transcript, screen: screen, aboutTheScreen: aboutTheScreen)
        if plan.routesToTools {
            let needs = CapabilityRegistry.requirement(for: IntentRouter.classify(transcript)) ?? (plan.modalities.contains(.agent) ? .brain : nil)
            if let needed = needs, !available.contains(needed) {
                plan.reason += " (needs \(needed.rawValue), which is off now: Luno will say how to turn it on)"
            }
        }
        if plan.modalities.contains(.draw), !available.contains(.drawing) {
            plan.modalities.remove(.draw)
            plan.modalities.insert(.point)
            plan.reason += " (drawing unavailable, pointing instead)"
        }
        return plan
    }

    private static func basePlan(_ transcript: String, screen: ScreenKind, aboutTheScreen circled: Bool) -> ResponsePlan {
        let sentence = " " + IntentRouter.words(transcript).joined(separator: " ").replacingOccurrences(of: " .", with: " ") + " "
        let raw = " " + transcript.lowercased() + " "
        let words = Set(IntentRouter.words(transcript))
        var override: ResponsePlan.Override?
        if contains(raw, noDrawing) { override = .noDrawing }
        if contains(raw, justTell) { override = .justTell }
        if contains(raw, drawIt) { override = .drawIt }

        // A diagram, asked for: drawn on a visual on screen when the words point at it,
        // otherwise generated. Never text only. Before "doing", so "search it… with a diagram" is a diagram.
        if contains(raw, diagramPhrases) && override != .justTell && override != .noDrawing {
            let pointsAtScreen = circled || !words.isDisjoint(with: screenPointers) || contains(raw, ["on screen", "on my screen", "on the screen"])
            if pointsAtScreen {
                return ResponsePlan(modalities: [.voice, .draw], reason: "a diagram on the visual on screen (\(screen.rawValue))", override: override, screen: screen)
            }
            return ResponsePlan(modalities: [.voice, .diagram], reason: "asked for a diagram of a topic: Luno makes one", override: override, screen: screen)
        }

        // "How do I …" asks for guidance, never for Luno to do it or make a file.
        let asksHow = sentence.hasPrefix(" how do i ") || sentence.hasPrefix(" how can i ") || sentence.hasPrefix(" how to ") || sentence.hasPrefix(" how do you ")
        // Doing, not answering.
        if (override == nil || override == .noDrawing) && !asksHow {
            let intent = IntentRouter.classify(transcript)
            // A plain comparison is an answer (a card); with "latest", "prices", "best … under" it needs research.
            let needsResearch = contains(sentence, [" research", " latest", " price", " prices", " under ", " best ", " reviews", " news", " cheapest"])
            let plainComparison = intent == .job && contains(sentence, structured) && !needsResearch
            if contains(sentence, agentWords) || (intent == .job && !plainComparison) || { if case .makeFile = intent { return true } else { return false } }() {
                return ResponsePlan(modalities: [.agent], reason: "research, writing or a file: a background job", override: override, screen: screen)
            }
            if [.systemSetting, .appTask, .message, .browserTask].contains(intent) {
                return ResponsePlan(modalities: [.action], reason: "something to do (\(intent.name))", override: override, screen: screen)
            }
        }
        // Explicit drawing words ("with an arrow", "circle it", "underline") beat "where"/"point at".
        let explicitDraw = !words.isDisjoint(with: DrawingRequest.drawWords) || (words.contains("mark") && !words.contains("as"))
        let isPoint = contains(sentence, pointPhrases) && override != .drawIt && !explicitDraw
        let howTo = sentence.contains(" how do i ") || sentence.contains(" how can i ") || sentence.contains(" how to ")
        if WalkthroughRequest.isWalkthroughRequest(transcript) || (howTo && !isPoint) {
            // "explain this … step by step" on a visual is teaching, not a UI walkthrough.
            let teaching = contains(sentence, explainPhrases) && screen.isVisual
            if !teaching && override != .drawIt {
                return ResponsePlan(modalities: [.walkthrough], reason: "a multi-step task in an app", override: override, screen: screen)
            }
        }

        var modalities: Set<ResponseModality> = [.voice]
        var reasons: [String] = []
        let aboutTheScreen = circled || !words.isDisjoint(with: deictic) || sentence.hasPrefix(" what's happening") || sentence.hasPrefix(" what is happening")
        if isPoint {
            modalities.insert(.point)
            reasons.append("asks where something is")
        } else if override == .drawIt || explicitDraw {
            modalities.insert(.draw)
            reasons.append(override == .drawIt ? "asked to draw" : "asks to mark something")
        } else if contains(sentence, explainPhrases) && aboutTheScreen {
            if screen.isVisual || screen == .unknown {
                modalities.insert(.draw)
                reasons.append("explaining a visual on screen (\(screen.rawValue))")
            } else {
                modalities.insert(.point)
                reasons.append("explaining part of an app")
            }
        }
        if contains(sentence, structured) || (sentence.hasPrefix(" list ")) {
            modalities.insert(.card)
            reasons.append("a list or comparison")
        }
        switch override {
        case .noDrawing?:
            modalities.remove(.draw)
            reasons.append("the user said no drawing")
        case .justTell?:
            modalities = [.voice]
            reasons = ["the user said just tell me"]
        default: break
        }
        if reasons.isEmpty { reasons.append("a quick answer") }
        return ResponsePlan(modalities: modalities, reason: reasons.joined(separator: ", "), override: override, screen: screen)
    }
}
