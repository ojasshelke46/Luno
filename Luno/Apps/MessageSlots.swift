//
//  MessageSlots.swift
//  Luno
//
//  A message request, from natural speech: which app, to whom, and what.
//    "send message on WhatsApp to Rahul, good morning"
//    "WhatsApp Rahul good morning"
//    "Rahul ko WhatsApp pe bolo good morning"
//    "text Priya on iMessage see you at 5"
//  Missing pieces stay nil, so Luno asks only for those.
//

import Foundation

nonisolated struct MessageSlots: Equatable, Sendable {
    enum Service: String, CaseIterable, Sendable {
        case whatsapp, telegram, messages, slack, mail

        var displayName: String {
            switch self {
            case .whatsapp: "WhatsApp"
            case .telegram: "Telegram"
            case .messages: "Messages"
            case .slack: "Slack"
            case .mail: "Mail"
            }
        }
        var bundleIDs: [String] {
            switch self {
            case .whatsapp: ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
            case .telegram: ["ru.keepcoder.Telegram", "org.telegram.desktop"]
            case .messages: ["com.apple.MobileSMS"]
            case .slack: ["com.tinyspeck.slackmacgap"]
            case .mail: ["com.apple.mail"]
            }
        }
        /// The web version, when there is one.
        var webURL: URL? {
            switch self {
            case .whatsapp: URL(string: "https://web.whatsapp.com")
            case .telegram: URL(string: "https://web.telegram.org")
            case .slack: URL(string: "https://app.slack.com")
            case .messages, .mail: nil
            }
        }
        /// Spoken names, longest first per service.
        static let spoken: [(String, Service)] = [
            ("whats app", .whatsapp), ("whatsapp", .whatsapp), ("व्हाट्सएप", .whatsapp), ("वॉट्सऐप", .whatsapp), ("व्हाट्सऐप", .whatsapp), ("wa", .whatsapp),
            ("telegram", .telegram), ("टेलीग्राम", .telegram), ("tg", .telegram),
            ("imessage", .messages), ("i message", .messages), ("messages app", .messages), ("sms", .messages),
            ("slack", .slack), ("email", .mail), ("e-mail", .mail), ("mail", .mail),
        ]
    }

    var service: Service?
    var contact: String?
    var text: String?
    var phone: String?
    /// Draft (type it and stop) or send (after the card). Prompt 12I bug 2.
    var mode: MessageMode = .send
    /// The user's own words, or words Luno writes from their instruction ("a polite message saying…").
    var textSource: MessageTextSource = .dictated
    /// The words only pointed at an earlier message ("send him the message"): Luno asks for the exact words.
    var textWasPlaceholder = false

    var missing: [String] {
        var gaps: [String] = []
        if contact == nil && phone == nil { gaps.append("contact") }
        if text == nil { gaps.append("text") }
        return gaps
    }

    // Words that are part of asking, not the contact or the message.
    static let leadFillers: Set<String> = ["hey", "hi", "ok", "okay", "luno", "luna", "please", "can", "could", "would", "you", "just", "quickly", "zara", "pls", "plz"]
    static let verbs: Set<String> = ["send", "message", "msg", "text", "ping", "tell", "write", "drop", "dm", "whatsapp", "imessage", "telegram",
                                     "draft", "type", "prepare", "compose"]
    static let connectors: Set<String> = ["a", "an", "the", "to", "on", "via", "through", "using", "in", "with", "over", "from", "my", "me", "for"]
    /// Words that route a request ("on WhatsApp", "via Slack"), dropped only at the start of a message.
    static let routingWords: Set<String> = ["to", "on", "via", "through", "using", "over", "pe", "par"]

    /// The message as said: routing words and asking verbs come off the front, and every word after
    /// that is kept ("the build is green", "reaching in 10 mins").
    static func messageWords(_ words: [String]) -> [String] {
        var index = 0
        while index < words.count {
            let lowered = words[index].lowercased()
            guard routingWords.contains(lowered) || verbs.contains(lowered) || lowered == "message" || lowered == "msg" else { break }
            index += 1
        }
        return Array(words[index...])
    }
    static let hindiTrailingVerbs = ["message karo", "message kar do", "msg karo", "send karo", "send kar do", "bhej do", "bhejo", "bhejna", "bhej",
                                     "bol do", "bolo", "bata do", "batao", "likh do", "likho", "kar do", "karo", "भेज दो", "भेजो", "बोलो", "बता दो", "बताओ", "करो"]
    static let markers = [" saying ", " that says ", " which says ", " telling them ", " telling ", " to say ", " that ", " ki ", " कि ", ": ", ", ", " - ", " — "]

    /// Openings that ask about, read or show something rather than send it.
    static let notSendingLeads: Set<String> = ["what", "what's", "whats", "how", "why", "where", "when", "which", "who", "whose", "is", "are", "does", "do", "did",
                                               "explain", "read", "check", "show", "draw", "summarise", "summarize", "find", "search", "open", "close", "describe", "translate", "kaise", "कैसे"]

    /// nil when the sentence isn't a message request at all.
    /// "Hey Luno, …": the greeting isn't part of the request (its comma isn't a message marker).
    static let greeting = #"(?i)^\s*((hey|hi|hello|ok|okay)\s+)?(luno|luna|lumo|lumos|loona)\b\s*[,.!:]?\s*"#

    static func parse(_ transcript: String, knownNames: [String] = []) -> MessageSlots? {
        var request = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
        if let range = request.range(of: greeting, options: .regularExpression) { request.removeSubrange(range) }
        // Only the full stop speech adds is dropped: "are you coming?" keeps its question mark.
        var sentence = " " + request.trimmingCharacters(in: CharacterSet(charactersIn: ".")) + " "
        var slots = MessageSlots()
        // Quoted words, or everything after "send him:", are the message exactly as said: taken out
        // before anything else so no word in them (an app name, "don't send") is read as an instruction.
        if let quoted = WhatsAppRequest.quotedText(sentence) {
            slots.text = quoted.text
            sentence.replaceSubrange(quoted.range, with: " ")
        } else if let colon = sentence.range(of: ": ") {
            let after = String(sentence[colon.upperBound...]).trimmingCharacters(in: .whitespaces)
            if !after.isEmpty {
                slots.text = after
                sentence = String(sentence[..<colon.lowerBound]) + " "
            }
        }
        let verbatim = slots.text != nil
        // "…, abhi mat bhejna" / "…, but don't send it": an instruction at the end, not the message.
        var heldBack = false
        if !verbatim {
            let (kept, held) = MessageIntent.strippingTrailingHold(sentence.trimmingCharacters(in: .whitespaces))
            if held { sentence = " " + kept + " "; heldBack = true }
        }

        // The app, and the words that tie it to the sentence ("on WhatsApp", "WhatsApp pe").
        for (spoken, service) in Service.spoken {
            let pattern = #"(?i)(\s(on|via|through|in|using|over))?\s+"# + NSRegularExpression.escapedPattern(for: spoken) + #"(\s+(pe|par|par se|se|पर|पे|से))?(?=[\s,.:!?])"#
            guard let range = sentence.range(of: pattern, options: .regularExpression) else { continue }
            slots.service = service
            let usedAsVerb = sentence[..<range.lowerBound].trimmingCharacters(in: .whitespaces).split(separator: " ")
                .allSatisfy { leadFillers.contains($0.lowercased()) || ["send", "a", "an"].contains($0.lowercased()) }
            sentence.replaceSubrange(range, with: usedAsVerb && !sentence[range].lowercased().contains(" on ") ? " message " : " ")
            break
        }
        let lowered = sentence.lowercased()
        let words = IntentRouter.words(sentence)
        // A message word must be asking to send: first ("message Rahul…"), or with "ko"/"bhejo" ("Rahul ko message karo").
        let content = IntentRouter.content(sentence)
        let verbFirst = content.first.map { ["message", "msg", "text", "ping", "dm"].contains($0) } ?? false
        let hindiSend = words.contains(where: { ["bhejo", "bhej", "भेजो", "karo", "करो"].contains($0) }) && (words.contains("ko") || words.contains("को"))
        // Naming an app isn't enough ("what is WhatsApp", "check my email", "explain this Telegram
        // screenshot"): the sentence must also ask to send something.
        let sendWords: Set<String> = verbs.union(["bhejo", "bhej", "bhejna", "भेजो", "भेज", "karo", "करो", "bolo", "बोलो", "batao", "बताओ", "likho", "reply"])
        // "tell me what's in my mail", "show me today's messages": addressed to Luno, never a message to send.
        // Only the instruction counts, never the message after "saying …" ("message Rahul saying tell me when you reach").
        let instructionEnd = markers.compactMap { sentence.range(of: $0, options: .caseInsensitive)?.lowerBound }.min() ?? sentence.endIndex
        let instructionWords = IntentRouter.words(String(sentence[..<instructionEnd]))
        let addressedToLuno = zip(instructionWords, instructionWords.dropFirst()).contains { verb, object in
            ["tell", "show", "give", "read", "batao", "bata", "dikhao"].contains(verb.lowercased()) && ["me", "us", "mujhe", "hume", "humein", "मुझे"].contains(object.lowercased())
        }
        let asksSomethingElse = (content.first.map(Self.notSendingLeads.contains) ?? false) || addressedToLuno
        let firstIsSendOrTell = content.first.map { ["tell", "send"].contains($0) } ?? false
        // "draft a message to Rahul…", "type a reply to Mom…", "write Priya a WhatsApp…" (12I: drafts are message requests too).
        let draftFirst = content.first.map(MessageIntent.draftVerbs.contains) ?? false
        let holdsBack = MessageIntent.mode(of: sentence) == .draft
        let asksToMessage = !asksSomethingElse && (
            (slots.service != nil && (words.contains(where: sendWords.contains) || words.contains(where: MessageIntent.draftVerbs.contains)))
            || verbFirst || hindiSend
            || (firstIsSendOrTell && lowered.contains(" ko "))
            // "send a message to Rahul saying hi", "send Rahul a text": no app named.
            || ((firstIsSendOrTell || draftFirst || holdsBack) && words.contains(where: { ["message", "msg", "text", "dm", "reply", "note"].contains($0) })))
        guard asksToMessage else { return nil }
        // "Open WhatsApp" is opening an app, not a message.
        if slots.service != nil, words.count <= 3, words.contains(where: AppResolver.openVerbs.contains) { return nil }

        // A phone number.
        if let range = sentence.range(of: #"\+?\d[\d\s-]{8,}\d"#, options: .regularExpression) {
            var digits = sentence[range].filter(\.isNumber)
            if digits.count == 10 { digits = "91" + digits }
            if (11...15).contains(digits.count) { slots.phone = String(digits); sentence.replaceSubrange(range, with: " ") }
        }

        // The message: quoted or after "send him:" (taken above), or after a marker.
        var head = sentence
        if slots.text != nil {
            // Already taken, word for word.
        } else if let marker = markers.compactMap({ marker -> Range<String.Index>? in head.range(of: marker, options: .caseInsensitive) })
                    .min(by: { $0.lowerBound < $1.lowerBound }) {
            slots.text = String(head[marker.upperBound...])
            head = String(head[..<marker.lowerBound])
        }

        // Hindi: "Rahul ko …": the contact is before "ko".
        let hindi = head.range(of: #"(?i)\s(ko|को)\s"#, options: .regularExpression)
        if let hindi {
            slots.contact = cleanName(String(head[..<hindi.lowerBound]))
            var rest = String(head[hindi.upperBound...])
            if slots.text == nil {
                rest = stripHindiVerbs(rest)
                let remaining = messageWords(rest.split(separator: " ").map(String.init))
                if !remaining.isEmpty { slots.text = remaining.joined(separator: " ") }
            }
        } else {
            // English: "… to Rahul", "send Rahul a message", "text Priya see you at 5".
            var tokens = head.split(separator: " ").map(String.init)
            while let first = tokens.first, leadFillers.contains(first.lowercased()) { tokens.removeFirst() }
            let hasMessageVerb = tokens.first.map { verbs.contains($0.lowercased()) } ?? false
            if let toIndex = tokens.firstIndex(where: { $0.lowercased() == "to" }), toIndex + 1 < tokens.count {
                let after = Array(tokens[(toIndex + 1)...])
                let (name, rest) = splitName(after, knownNames: knownNames, wholeIsName: slots.text != nil)
                slots.contact = name
                if slots.text == nil, !rest.isEmpty { slots.text = rest.joined(separator: " ") }
                // "send good morning to Rahul": the words before "to" are the message.
                let before = tokens[..<toIndex].filter { !verbs.contains($0.lowercased()) && !connectors.contains($0.lowercased()) && $0.lowercased() != "message" }
                if slots.text == nil, !before.isEmpty { slots.text = before.joined(separator: " ") }
            } else if hasMessageVerb {
                var rest = Array(tokens.dropFirst())
                while let first = rest.first, connectors.contains(first.lowercased()) || ["message", "msg", "reply", "note"].contains(first.lowercased()) { rest.removeFirst() }
                // "send Rahul a message saying …"
                if let article = rest.firstIndex(where: { ["a", "an"].contains($0.lowercased()) }), article > 0,
                   rest.dropFirst(article + 1).first.map({ ["message", "msg", "text", "note", "whatsapp", "imessage"].contains($0.lowercased()) }) == true {
                    slots.contact = cleanName(rest[..<article].joined(separator: " "))
                    let after = messageWords(Array(rest.dropFirst(article + 2)))
                    if slots.text == nil, !after.isEmpty { slots.text = after.joined(separator: " ") }
                } else if !rest.isEmpty {
                    let (name, remainder) = splitName(rest, knownNames: knownNames, wholeIsName: slots.text != nil)
                    // "send good morning on WhatsApp": after "send", words that aren't a name are the message.
                    let firstIsName = looksLikeName(rest[0]) || !ContactMatcher.rank(rest[0], in: knownNames).isEmpty
                        || rest[0].unicodeScalars.contains(where: ContactMatcher.isIndic)
                    if slots.text == nil, tokens.first?.lowercased() == "send", !firstIsName {
                        slots.text = rest.joined(separator: " ")
                    } else {
                        slots.contact = name
                        if slots.text == nil, !remainder.isEmpty { slots.text = remainder.joined(separator: " ") }
                    }
                }
            }
        }
        if verbatim {
            // Exactly as said: only surrounding spaces go.
            slots.text = slots.text.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        } else {
            slots.text = slots.text.map { text -> String in
                // "…, but don't send it yet" is an instruction, not part of the message.
                let (kept, held) = MessageIntent.strippingTrailingHold(text)
                if held { heldBack = true }
                return stripHindiVerbs(kept).trimmingCharacters(in: CharacterSet(charactersIn: " ,.:\"'“”‘’"))
            }.flatMap { $0.isEmpty ? nil : $0 }
        }
        slots.contact = slots.contact.flatMap { $0.isEmpty ? nil : $0 }
        if slots.phone != nil, slots.contact.map({ $0.allSatisfy { $0.isNumber || $0 == " " || $0 == "+" } }) == true { slots.contact = nil }
        // Draft or send, and whose words: read from the instruction only, never from the message.
        let instruction = MessageIntent.instruction(" " + request + " ", removing: slots.text)
        slots.mode = heldBack ? .draft : MessageIntent.mode(of: instruction)
        slots.textSource = MessageIntent.asksLunoToWrite(instruction) ? .lunoWrote : .dictated
        // "Send him the message": the words point at an earlier message. Never send them, never guess it.
        if let text = slots.text, !verbatim, MessageIntent.isPlaceholder(text) {
            slots.text = nil
            slots.textWasPlaceholder = true
        }
        return slots
    }

    /// What a reply to "What should I say to …?" is (Prompt 12K). On 10 Dec the user restated the
    /// whole request ("can you message Parth saying when are you coming?") and Luno typed that
    /// sentence as the message; the next press ("tell me today's mail") was taken as an answer too.
    enum TextAnswer: Equatable {
        /// The message, word for word.
        case words(String)
        /// The request again, with the words in it: use its text (and its contact or app if named).
        case restated(MessageSlots)
        /// Something for Luno, not the message: route it normally.
        case newRequest
        /// "Never mind", "cancel": drop the message.
        case cancel
    }

    static let cancelReplies: Set<String> = ["never mind", "nevermind", "cancel", "cancel it", "leave it", "forget it", "don't send", "dont send",
                                             "don't send it", "rehne do", "rehne de", "chhodo", "chodo", "mat bhejo", "no", "nothing"]

    static func textAnswer(_ reply: String, knownNames: [String]) -> TextAnswer {
        let trimmed = reply.trimmingCharacters(in: CharacterSet(charactersIn: " .!\"'“”"))
        if cancelReplies.contains(trimmed.lowercased()) { return .cancel }
        if let restated = parse(trimmed, knownNames: knownNames), restated.text != nil { return .restated(restated) }
        // "tell me today's mail", "and show me…": addressed to Luno. Message words never start that way.
        var words = IntentRouter.words(trimmed)
        while let first = words.first, ["and", "also", "ok", "okay", "acha", "accha", "haan", "so", "now"].contains(first) { words.removeFirst() }
        if words.count >= 2, ["tell", "show", "give", "read", "batao", "bata", "dikhao"].contains(words[0]),
           ["me", "us", "mujhe", "hume", "humein", "मुझे"].contains(words[1]) { return .newRequest }
        return .words(trimmed)
    }

    /// The answer to "Who should I send it to?": the whole name ("Ravi Kishan Paliwal on WhatsApp"
    /// lost "Paliwal" on 1 Dec when it was parsed as a new message), plus an app if one is named.
    static func recipientAnswer(_ reply: String) -> (contact: String?, service: Service?) {
        var sentence = " " + reply.trimmingCharacters(in: CharacterSet(charactersIn: " .!?\"'“”")) + " "
        var service: Service?
        for (spoken, candidate) in Service.spoken {
            let pattern = #"(?i)(\s(on|via|through|in|using|over|pe|par))?\s+"# + NSRegularExpression.escapedPattern(for: spoken) + #"(\s+(pe|par|par se|se|पर|पे|से))?(?=[\s,.:!?])"#
            guard let range = sentence.range(of: pattern, options: .regularExpression) else { continue }
            service = candidate
            sentence.replaceSubrange(range, with: " ")
            break
        }
        var words = sentence.split(separator: " ").map(String.init)
        while let first = words.first, leadFillers.contains(first.lowercased()) || ["to", "send", "it", "message", "him", "her"].contains(first.lowercased()) { words.removeFirst() }
        return (cleanName(words.joined(separator: " ")), service)
    }

    /// The contact's words from the front of `tokens`: a known name if one fits (longest first), else one word.
    /// Connectors go only around the name: in the message after it they are the user's words
    /// ("reaching in 10 mins" lost "in" when every connector was dropped).
    static func splitName(_ tokens: [String], knownNames: [String], wholeIsName: Bool) -> (String?, [String]) {
        if wholeIsName {
            let named = tokens.filter { !connectors.contains($0.lowercased()) }
            if !named.isEmpty, named.count <= 4 { return (cleanName(named.joined(separator: " ")), []) }
        }
        let cleaned = Array(tokens.drop { connectors.contains($0.lowercased()) })
        guard !cleaned.isEmpty else { return (nil, []) }
        func message(after length: Int) -> [String] { messageWords(Array(cleaned[length...])) }
        for length in stride(from: min(3, cleaned.count), through: 2, by: -1) {
            let candidate = cleaned[..<length].joined(separator: " ")
            if ContactMatcher.rank(candidate, in: knownNames).first.map({ ContactMatcher.score(candidate, $0.name) >= 0.85 }) == true {
                return (cleanName(candidate), message(after: length))
            }
            // Two capitalised words: a first and last name ("Aman Sharma").
            if length == 2, looksLikeName(cleaned[0]), looksLikeName(cleaned[1]), cleaned.count > 2 {
                return (cleanName(candidate), message(after: 2))
            }
        }
        return (cleanName(cleaned[0]), message(after: 1))
    }

    /// A capitalised word that isn't "I", "I'll" or similar.
    static func looksLikeName(_ word: String) -> Bool {
        guard let first = word.first, first.isUppercase else { return false }
        return word.count > 1 && word.allSatisfy(\.isLetter)
    }

    static func cleanName(_ text: String) -> String? {
        let words = text.split(separator: " ").map(String.init).filter {
            !leadFillers.contains($0.lowercased()) && !verbs.contains($0.lowercased()) && !connectors.contains($0.lowercased()) && $0.lowercased() != "message"
        }
        let name = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,.:"))
        return name.isEmpty || words.count > 4 ? nil : name
    }

    static func stripHindiVerbs(_ text: String) -> String {
        var result = " " + text.trimmingCharacters(in: .whitespaces) + " "
        for verb in hindiTrailingVerbs {
            // At either end ("bolo good morning", "good morning bhejo").
            if result.lowercased().hasPrefix(" " + verb + " ") { result = String(result.dropFirst(verb.count + 1)) }
            if result.lowercased().hasSuffix(" " + verb + " ") { result = String(result.dropLast(verb.count + 1)) }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// The goal a task runs: the form the WhatsApp flow and the app agents understand.
    var goal: String {
        let who = phone.map { "+" + $0 } ?? contact ?? ""
        return MessageIntent.goal(contact: who, text: text ?? "", service: (service ?? .whatsapp).displayName, mode: mode, source: textSource)
    }
}
