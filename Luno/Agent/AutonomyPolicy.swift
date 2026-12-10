//
//  AutonomyPolicy.swift
//  Luno
//
//  Prompt 12J phase 1 and 3, enforced in code rather than asked of a model:
//
//  - Luno may stop and ask the user for exactly three reasons: a confirmation
//    before something that can't be undone, a sign-in (password, OTP,
//    captcha), or a fact it truly can't default or find. Every other
//    question, including "what should I do now?", is rejected and the task
//    replans with the recovery ladder.
//  - Luno never tells the user to copy, paste, click or type something it
//    can do itself.
//
//  Pure, English/Hinglish/Devanagari aware, unit tested.
//

import Foundation

/// The only reasons Luno may stop and ask.
nonisolated enum AskReason: String, Codable, Sendable, CaseIterable {
    /// Before something the user can't undo: send, post, buy, pay, delete.
    case confirmation
    /// A login, password, one-time code or captcha.
    case signIn = "sign_in"
    /// Information that can't be defaulted or found (an unknown recipient).
    case missingFact = "missing_fact"
}

nonisolated enum AskVerdict: Equatable, Sendable {
    case allowed(AskReason)
    /// Not a reason to ask: the task replans. The text goes to the planner.
    case rejected(String)

    var isAllowed: Bool { if case .allowed = self { true } else { false } }
}

nonisolated enum AutonomyPolicy {
    /// What a rejected ask is told (the planner and the agent tool result).
    static let replanNote = "You may not ask the user that. Luno asks only for a confirmation before something irreversible, a sign-in, or a fact that can't be defaulted or found. Decide yourself: use the task's defaults, read the page as text, try the site's search or another source, and if nothing works finish with the best partial result and say what failed."

    /// "I don't know what to do", "what should I do next?", "tell me what to do", in any of the user's languages.
    static let stuckPatterns = [
        #"\b(i\s+)?(don't|do not|dont)\s+know\s+(what|how)\s+(to\s+do|i\s+should|should\s+i|to\s+proceed|next)"#,
        #"\bwhat\s+(should|shall|do|would you like|can)\s+(i|me)\s+(do|try|proceed)"#,
        #"\bwhat\s+(should|shall)\s+i\s+do\b"#,
        #"\btell\s+me\s+what\s+to\s+do\b"#,
        #"\bhow\s+(should|would you like|do you want)\s+(i|me)\s+(to\s+)?(proceed|continue|go on)"#,
        #"\bwhat('s| is)\s+(the\s+)?next\s+step\b"#,
        #"\bwhat\s+next\b"#,
        #"\bi('m| am)\s+(not sure|unsure)\s+(what|how)\b"#,
        #"\bi('m| am)\s+stuck\b"#,
        #"\bplease\s+(advise|guide me|tell me how)\b"#,
        #"\b(kya|kaise)\s+(karu|karun|karoon|karna\s+hai)\b"#,
        #"\bbatao\s+(kya|kaise)\b"#,
        #"\bmujhe\s+(nahi|nahin)\s+pata\b"#,
        #"(क्या|कैसे)\s+करूं"#, #"मुझे\s+नहीं\s+पता"#,
    ]

    /// Questions whose answer Luno can choose itself (a site, a result, whether to carry on).
    static let defaultablePatterns = [
        #"\bwhich\s+(site|website|store|shop|seller|source|one|option|result|link|product|model|variant|version|edition|colou?r|size|tab|page)\b"#,
        #"\b(should|shall|can|may)\s+i\s+(continue|proceed|go ahead|try|use|search|open|click|check|look|keep|start|scroll|filter|compare|pick|choose|select)\b"#,
        #"\b(do|would)\s+you\s+(want|like)\s+me\s+to\b"#,
        #"\bwhere\s+(should|shall|do you want me to)\b"#,
        #"\bwhat\s+(should|shall)\s+i\s+(search|type|look|click|open)\b"#,
        #"\b(new|used|refurbished)\s+or\s+(new|used|refurbished)\b"#,
        #"\bin\s+which\s+(currency|country|region|city)\b"#,
        #"\bwhat\s+(budget|price range)\b"#,
        #"\bkaunsa\b"#, #"\bkaun\s*sa\b"#, #"\bkya\s+main\b"#, #"कौन\s*सा"#,
        // The content of something Luno was asked to write: it writes from the screen and the conversation, or uses placeholders.
        #"\b(can|could|would)\s+you\s+(please\s+)?(share|provide|give|send|paste|tell)\s+(me\s+)?(the|your|some|any|a\s+few)?\s*(meeting\s+)?(notes|points|key\s+points|details|content|text|info|information|context|draft|bullet\s+points)\b"#,
        #"\bwhat\s+(should|do you want)\s+(it|the\s+\w+|me\s+to)\s+(say|write|include|cover)\b"#,
        #"\bwhat\s+(should|do you want)\s+(i|me)\s+to\s+write\b"#,
        #"\bwhat\s+(was|were)\s+(discussed|decided|the\s+(key\s+)?points)\b"#,
    ]

    /// Steps that can't be undone: the only thing a confirmation is for.
    static let irreversiblePattern = #"\b(send|sending|sent|post|posting|publish|tweet|reply|buy|buying|purchase|pay|paying|payment|order|checkout|check out|place the order|delete|deleting|remove|erase|empty the trash|submit|submitting|book|booking|transfer|subscribe|unsubscribe|cancel (my|the) (order|subscription|booking)|share|bhej|bhejo|bhejun|भेज)\w*"#

    static let signInPattern = #"\b(sign(ed)?[\s-]?in|log(ged)?[\s-]?in|login|password|passcode|otp|one[\s-]time|verification code|security code|captcha|2fa|two[\s-]factor|authenticat\w*|verify (it's|that it is) you)\b"#

    /// For questions that come without a reason (Codex's own question tool): the reason the words suggest, if any.
    static func inferredReason(for question: String) -> AskReason? {
        if mentionsSignIn(question) { return .signIn }
        if mentionsIrreversibleStep(question) { return .confirmation }
        return nil
    }

    static func saysStuck(_ text: String) -> Bool {
        let lowered = normalised(text)
        return stuckPatterns.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }

    static func isDefaultable(_ question: String) -> Bool {
        let lowered = normalised(question)
        return defaultablePatterns.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }

    static func mentionsIrreversibleStep(_ text: String) -> Bool {
        normalised(text).range(of: irreversiblePattern, options: .regularExpression) != nil
    }

    static func mentionsSignIn(_ text: String) -> Bool {
        normalised(text).range(of: signInPattern, options: .regularExpression) != nil
    }

    /// The one gate every question to the user passes through.
    static func review(reason raw: String?, question: String) -> AskVerdict {
        let question = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return .rejected("An empty question. " + replanNote) }
        guard let raw, let reason = AskReason(rawValue: raw.lowercased().replacingOccurrences(of: "-", with: "_")) else {
            return .rejected("ask_user needs a reason: confirmation, sign_in or missing_fact. " + replanNote)
        }
        if saysStuck(question) { return .rejected("Not knowing what to do next is never a reason to ask. " + replanNote) }
        switch reason {
        case .confirmation:
            guard mentionsIrreversibleStep(question) else {
                return .rejected("Only a step that can't be undone (send, post, buy, pay, delete, submit) needs a confirmation; reversible steps you just do. " + replanNote)
            }
            return .allowed(.confirmation)
        case .signIn:
            guard mentionsSignIn(question) else {
                return .rejected("A sign_in question must be about a login, password, one-time code or captcha. " + replanNote)
            }
            return .allowed(.signIn)
        case .missingFact:
            if isDefaultable(question) { return .rejected("That has a sensible default or can be found: choose it yourself and say what you assumed. " + replanNote) }
            return .allowed(.missingFact)
        }
    }

    private static func normalised(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "’", with: "'")
    }
}

/// Prompt 12J phase 3: "copy this", "paste it yourself", "you can now click…".
/// Luno does those itself, so a reply that hands them to the user is held back.
nonisolated enum DoItYourselfGuard {
    static let patterns = [
        #"\bcopy\s+(and|&)\s+paste\b"#,
        #"\bcopy\s+(this|that|it|the\s+(text|prompt|message|draft|above|below|following|code|reply))\b"#,
        #"\b(you\s+can|you\s+could|just|simply|then|now)\s+(copy|paste|click|tap|press|type|select|open)\b"#,
        #"\bpaste\s+(it|this|that|the\s+\w+)\s+(yourself|into|in|on|there|here)\b"#,
        #"\bpaste\s+(it|this|that)\s+yourself\b"#,
        #"\byou('ll| will)\s+(need|have)\s+to\s+(copy|paste|click|tap|press|type|open|select)\b"#,
        #"\bgo\s+ahead\s+and\s+(copy|paste|click|tap|press|type|send)\b"#,
        #"\b(click|tap|press)\s+(on\s+)?(the\s+)?(send|submit|post|enter|search|ok|save)\s*(button)?\s+(yourself|to)\b"#,
        #"\bfeel\s+free\s+to\s+(copy|paste|use)\b"#,
        #"\b(khud|aap)\s+(copy|paste|click|type)\b"#,
        #"\bcopy\s+kar(ke|ko|o|lo|do)\b"#,
        #"\bpaste\s+kar\s*(do|dena|lo|lena|dijiye)\b"#,
        #"कॉपी\s+कर"#, #"पेस्ट\s+कर"#,
    ]

    static func matches(_ text: String) -> Bool {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return patterns.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }

    /// A "how do I…" question is the user asking to be taught: instructions are the answer there.
    static func applies(toRequest transcript: String) -> Bool {
        let words = IntentRouter.content(transcript)
        let sentence = words.joined(separator: " ")
        let teaching = ["how do i", "how can i", "how to", "how do you", "teach me", "show me how", "walk me through", "explain how", "kaise karu", "kaise karte"]
        if teaching.contains(where: { sentence.hasPrefix($0) || sentence.contains(" " + $0 + " ") }) { return false }
        return true
    }

    /// The reply without its sentences that hand the work to the user.
    static func strip(_ text: String) -> String {
        let sentences = text.components(separatedBy: CharacterSet(charactersIn: "\n")).flatMap { line -> [String] in
            var parts: [String] = []
            var current = ""
            for character in line {
                current.append(character)
                if ".!?।".contains(character) {
                    parts.append(current)
                    current = ""
                }
            }
            if !current.isEmpty { parts.append(current) }
            return parts + ["\n"]
        }
        return sentences.filter { $0 == "\n" || !matches($0) }.joined().replacingOccurrences(of: #"\n{3,}"#, with: "\n\n", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
