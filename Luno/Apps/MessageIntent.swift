//
//  MessageIntent.swift
//  Luno
//
//  Prompt 12I bug 2: drafting is not sending, and Luno never changes the
//  user's words. On 1 Dec the request to draft was lost, "Send him the
//  message" became the text "him the message", and a 139-character
//  complaint said while the card waited was read as "yes" because it
//  contained "send". See docs/bugs/whatsapp-sent-a-draft.md.
//

import Foundation

/// Draft: type into the message box and stop. Send: only after the card.
nonisolated enum MessageMode: String, Equatable, Sendable { case draft, send }

/// Whose words the message is. Only dictated text may skip the card for a trusted contact.
nonisolated enum MessageTextSource: String, Equatable, Sendable { case dictated, lunoWrote }

nonisolated enum MessageIntent {
    /// Verbs that prepare a message without sending it.
    static let draftVerbs: Set<String> = ["draft", "drafts", "type", "prepare", "compose", "write", "likh", "likho", "likhna", "likhke", "लिखो", "लिख"]
    /// Verbs that mean "send it".
    static let sendVerbs: Set<String> = ["send", "message", "msg", "text", "ping", "dm", "tell", "bhejo", "bhej", "bhejna", "भेजो", "भेज", "bolo", "बोलो", "batao", "बताओ", "whatsapp", "imessage", "telegram", "reply"]
    /// Phrases that hold the message back, wherever they appear in the instruction.
    static let holdPhrases = [
        "don't send", "dont send", "do not send", "not send", "don't press send", "don't hit send", "without sending", "no need to send",
        "keep it ready", "keep ready", "keep it in the box", "leave it in the box", "leave it there", "ready rakh", "ready rakho",
        "i'll send it", "i will send it", "i'll send myself", "i'll press send", "i'll hit send", "let me send", "let me review", "let me check",
        "for me to send", "for me to review", "so i can review", "so i can check", "just type", "only type", "just write", "only write",
        "just draft", "draft it", "draft only", "send mat", "bhejna mat", "mat bhej", "mat bhejo", "mat bhejna", "abhi mat", "मत भेज", "मत भेजो",
    ]

    static func normalized(_ text: String) -> String {
        " " + text.lowercased().replacingOccurrences(of: "’", with: "'").split { $0.isWhitespace || ",.!?;:\"“”".contains($0) }.joined(separator: " ") + " "
    }

    /// The instruction without the message text, so words inside the message ("don't send the files") don't count.
    static func instruction(_ request: String, removing text: String?) -> String {
        guard let text, !text.isEmpty, let range = request.range(of: text, options: [.caseInsensitive, .backwards]) else { return request }
        var instruction = request
        instruction.replaceSubrange(range, with: " ")
        return instruction
    }

    /// Draft or send, from the instruction words only.
    static func mode(of instruction: String) -> MessageMode {
        let lowered = normalized(instruction)
        if holdPhrases.contains(where: { lowered.contains(" " + $0 + " ") }) { return .draft }
        let words = lowered.split(separator: " ").map(String.init)
        guard words.contains(where: draftVerbs.contains) else { return .send }
        // "write and send", "draft a reply and send it": both asked, so it's a send (with the card).
        let explicitSend = words.contains(where: { ["send", "bhejo", "bhej", "भेजो", "भेज"].contains($0) })
        return explicitSend ? .send : .draft
    }

    /// Trailing clauses that are instructions, not message ("…, but don't send it yet").
    static let trailingHold = #"(?i)[\s,.;—–-]*\b(but |and |just |only |abhi )?(don'?t|do not|mat|no need to) (send|bhej|press send|hit send)\w*( it| yet| abhi| now| it yet)*[.!]?\s*$|(?i)[\s,.;—–-]*\b(and |just )?(keep it ready|draft it|leave it there|i'?ll send it( myself)?)[.!]?\s*$"#

    static func strippingTrailingHold(_ text: String) -> (text: String, held: Bool) {
        guard let range = text.range(of: trailingHold, options: .regularExpression) else { return (text, false) }
        return (String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespaces), true)
    }

    /// Words that only point at a message said earlier ("him the message", "it", "that one"):
    /// never sent as text, and never filled in from older chat; Luno asks instead.
    static let placeholderWords: Set<String> = ["him", "her", "them", "the", "a", "an", "that", "this", "it", "message", "msg", "text", "my", "our",
                                                "one", "reply", "draft", "same", "above", "earlier", "last", "previous", "again", "ko", "wo", "woh",
                                                "ye", "yeh", "vo", "usko", "unko", "use", "उसको", "उसे", "mera", "wala", "vala", "whatever", "i", "said",
                                                "told", "you", "what", "wrote", "drafted", "typed", "before", "to", "on", "whatsapp"]

    static func isPlaceholder(_ text: String) -> Bool {
        let words = normalized(text).split(separator: " ").map(String.init)
        return !words.isEmpty && words.allSatisfy(placeholderWords.contains)
    }

    /// "write a polite message saying I'm late", "rephrase it nicely": Luno writes the words.
    static let styleWords = #"\b(polite|politely|formal|formally|professional|professionally|nice|nicely|sweet|funny|proper|warm|friendly|apology|apologetic|birthday|congratulations|congratulate|condolence|condolences|better|cute|romantic|casual|respectful|short note|thank you note|acche se|achhe se|sahi se)\b"#
    static let rewriteWords = #"\b(rephrase|reword|rewrite|polish|improve|make it sound|in better words|write something|write him something|write her something|compose something|draft something)\b"#

    static func asksLunoToWrite(_ instruction: String) -> Bool {
        let lowered = instruction.lowercased()
        if lowered.range(of: rewriteWords, options: .regularExpression) != nil { return true }
        guard lowered.range(of: styleWords, options: .regularExpression) != nil else { return false }
        return lowered.range(of: #"\b(message|msg|text|note|reply|wish|email|mail|whatsapp|write|draft|compose)\b"#, options: .regularExpression) != nil
    }

    /// The goal line a task runs. The WhatsApp route and the planner read the mode and source back from it.
    static func goal(contact: String, text: String, service: String, mode: MessageMode, source: MessageTextSource) -> String {
        let verb = mode == .draft ? "draft" : "send"
        var goal = "\(verb) \(contact) \"\(text)\" on \(service)"
        if mode == .draft { goal += " " + draftNote }
        if source == .lunoWrote { goal += " " + lunoWroteNote }
        return goal
    }

    /// The person a built goal names: "send Rahul Sharma "hi" on WhatsApp" → "Rahul Sharma". nil for raw requests.
    static func contact(ofGoal goal: String) -> String? {
        guard goal.hasPrefix("send ") || goal.hasPrefix("draft "),
              let quote = goal.firstIndex(where: { $0 == "\"" || $0 == "“" }) else { return nil }
        let head = goal[..<quote].split(separator: " ").dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return head.isEmpty ? nil : head
    }

    static let draftNote = "(type it into the message box and stop; never press Enter or Send)"
    static let lunoWroteNote = "(Luno wrote this message)"

    /// Any goal: one Luno built ("draft Rahul "hi" on WhatsApp (…)") or a raw request the router passed on.
    static func mode(ofGoal goal: String) -> MessageMode {
        if goal.contains(draftNote) { return .draft }
        let quoted = WhatsAppRequest.quotedText(goal)?.text
        return mode(of: instruction(goal.replacingOccurrences(of: lunoWroteNote, with: " "), removing: quoted))
    }

    static func source(ofGoal goal: String) -> MessageTextSource {
        goal.contains(lunoWroteNote) ? .lunoWrote : .dictated
    }

    static let composeInstructions = """
    Write the message the user asked for, ready to send as it is. Use the user's language and script, keep it short and natural, \
    and keep every fact, name, number and time exactly as given. Return only the message text: no quotes, labels or commentary.
    """
}

/// A spoken answer to a confirm card. Only a short, plain yes approves: on
/// 1 Dec a long complaint ("…I told you to draft it…") approved a send
/// because it contained "send". Anything with a no, a not or a complaint
/// declines; anything else is unclear and Luno asks again.
nonisolated enum SpokenApproval {
    enum Decision: Equatable, Sendable { case approve, decline, unclear }

    static let yesWords: Set<String> = ["yes", "yeah", "yep", "yup", "ya", "haan", "han", "haanji", "ha", "ji", "ok", "okay", "sure", "send", "go",
                                        "confirm", "confirmed", "proceed", "approve", "approved", "bhejo", "bhej", "theek", "thik", "right", "correct",
                                        "perfect", "absolutely", "हाँ", "हां", "भेजो", "भेज"]
    /// Words that may sit beside a yes ("yes, send it now please").
    static let fillerWords: Set<String> = ["it", "it's", "its", "please", "now", "ahead", "do", "de", "dena", "kar", "karo", "hai", "the", "message",
                                           "that", "this", "and", "luno", "fine", "good", "just", "all", "set", "looks", "sounds", "on", "dijiye",
                                           "bilkul", "दो", "है"]
    static let noWords: Set<String> = ["no", "nope", "nah", "nahi", "nahin", "na", "mat", "don't", "dont", "not", "never", "stop", "cancel", "wait",
                                       "ruko", "hold", "wrong", "galat", "why", "told", "draft", "didn't", "didnt", "isn't", "wasn't", "shouldn't",
                                       "नहीं", "मत", "रुको"]

    static func decide(_ answer: String) -> Decision {
        let words = MessageIntent.normalized(answer).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return .unclear }
        if words.contains(where: noWords.contains) { return .decline }
        // Only a few words, every one of them a yes or a filler, with at least one yes.
        guard words.count <= 7, words.contains(where: yesWords.contains),
              words.allSatisfy({ yesWords.contains($0) || fillerWords.contains($0) }) else { return .unclear }
        return .approve
    }
}

/// Right before Send: the message box must hold exactly the approved text.
nonisolated enum MessageReadBack {
    static func clean(_ text: String?) -> String {
        (text ?? "").replacingOccurrences(of: "\u{FFFC}", with: "").replacingOccurrences(of: "\u{00A0}", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// nil when they match; otherwise a short sentence saying what differs.
    static func mismatch(approved: String?, inBox: String?) -> String? {
        let wanted = clean(approved), found = clean(inBox)
        guard wanted != found else { return nil }
        if found.isEmpty { return "The message box is empty, so I didn't send anything." }
        if wanted.isEmpty { return "I don't know what you approved, so I didn't send \u{201C}\(found.prefix(80))\u{201D}." }
        return "The box says \u{201C}\(found.prefix(80))\u{201D}, not \u{201C}\(wanted.prefix(80))\u{201D}, so I didn't send it."
    }
}

/// "Sent ✓, Undo (5s)": what was sent, so Undo can delete it for everyone.
nonisolated struct SentMessage: Equatable, Sendable {
    var app: String
    var recipient: String
    var text: String

    /// Marks the Undo task: the user already chose to delete that message, so its delete step needs no second card.
    static let undoMarker = "(the user pressed Undo)"

    /// The goal for the Undo task.
    var undoGoal: String {
        "In \(app), in the chat with \(recipient), delete the last message I sent (\u{201C}\(text.prefix(60))\u{201D}) using Delete for everyone. Don't send or type anything. \(Self.undoMarker)"
    }
}

/// Prompt 12K: before a send, the open chat must be the right person's. Any chat app: the name (or number)
/// is read from the window title and the screen's labels, never from the message box.
nonisolated enum ChatHeader {
    static let boxRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    /// Chat lists name every other conversation; they never say which chat is open.
    static let listRoles: Set<String> = ["AXCell", "AXRow", "AXOutlineRow"]

    enum Verdict: Equatable {
        /// The open chat is this contact's.
        case matches
        /// A chat heading names someone else.
        case other(String)
        /// The app exposes no chat name.
        case unknown
    }

    static func shows(_ contact: String, on screen: ScreenSummary?) -> Bool { verdict(contact, on: screen) == .matches }

    static func verdict(_ contact: String, on screen: ScreenSummary?) -> Verdict {
        guard let screen else { return .unknown }
        let headings = screen.elements.filter { $0.role == "AXHeading" && !$0.label.trimmingCharacters(in: .whitespaces).isEmpty }.map(\.label)
        // A heading is the chat header: it decides on its own.
        if !headings.isEmpty {
            return headings.contains { names(contact, $0) } || names(contact, screen.windowTitle ?? "") ? .matches : .other(headings[0])
        }
        let candidates = [screen.windowTitle ?? ""] + screen.elements.filter { !boxRoles.contains($0.role) && !listRoles.contains($0.role) }.map(\.label)
        return candidates.contains { names(contact, $0) } ? .matches : .unknown
    }

    private static func names(_ contact: String, _ text: String) -> Bool {
        guard !text.isEmpty else { return false }
        let digits = contact.filter(\.isNumber)
        if digits.count >= 8, text.filter(\.isNumber).hasSuffix(String(digits.suffix(10))) { return true }
        // "Rahul Sharma" on screen for "Rahul"; "राहुल" for "Rahul".
        return ContactMatcher.score(contact, String(text.prefix(60))) >= 0.75
    }
}
