//
//  IntentRouter.swift
//  Luno
//
//  What the user wants, decided from the whole sentence rather than its first
//  word (which is how "हे Luno, can you search on Chrome…" ended up on the
//  voice lane). Everything except answering and pointing goes to a lane with
//  tools. Pure and English/Hinglish/Devanagari aware, so it's unit tested.
//

import Foundation

nonisolated enum FileFormat: String, CaseIterable, Sendable {
    case pdf, docx, pptx, xlsx, csv, png, markdown

    var fileExtension: String { self == .markdown ? "md" : rawValue }
    var displayName: String {
        switch self {
        case .pdf: "PDF"
        case .docx: "Word document"
        case .pptx: "PowerPoint deck"
        case .xlsx: "Excel spreadsheet"
        case .csv: "CSV"
        case .png: "chart image"
        case .markdown: "Markdown note"
        }
    }
}

nonisolated enum Intent: Equatable, Sendable {
    /// A question to answer by voice.
    case answer
    /// "Where is…", "explain this": answer while pointing or drawing.
    case point
    case systemSetting
    case makeFile(FileFormat)
    /// Anything on the web: search, a site, a form.
    case browserTask
    /// Doing something in a Mac app.
    case appTask
    /// Message someone (WhatsApp, Messages, Slack…).
    case message
    /// Research and other multi-step work for a background agent.
    case job
    /// Prices or options across many sources at once (Prompt 12J): a ranked table, the cheapest said aloud.
    case compare
    /// Put text into the focused field or a named app or chat ("paste it", "draft … and paste it in …"). Never submits.
    case insertText
    /// Circle to Search (the gesture sets this, never the words).
    case circleQuery

    var needsTools: Bool { self != .answer && self != .point }

    var name: String {
        switch self {
        case .answer: "answer"
        case .point: "point/explain"
        case .systemSetting: "system setting"
        case .makeFile(let format): "make file (\(format.rawValue))"
        case .browserTask: "browser task"
        case .appTask: "app task"
        case .message: "message someone"
        case .job: "multi-step job"
        case .compare: "compare across sources"
        case .insertText: "insert text"
        case .circleQuery: "circle query"
        }
    }
}

nonisolated enum IntentRouter {
    /// Openers and politeness in English, Hinglish and Devanagari.
    static let fillers: Set<String> = [
        "hey", "hi", "hello", "ok", "okay", "so", "and", "but", "also", "now", "then", "please", "pls", "plz", "kindly", "just", "quickly",
        "luno", "luna", "loona", "lunar", "lunu", "can", "could", "would", "will", "you", "u", "me", "for", "go", "ahead",
        "हे", "हाय", "लूनो", "लूना", "अरे", "ज़रा", "जरा", "प्लीज़", "zara", "arre", "are", "yaar", "bhai", "acha", "accha", "theek", "hai",
    ]
    static let questionStarts: Set<String> = ["what", "why", "how", "when", "where", "who", "which", "whose", "is", "are", "does", "do", "did",
                                              "should", "kya", "kaise", "kyun", "kyu", "kab", "kahan", "kaun", "क्या", "कैसे", "क्यों"]

    /// Lowercased words without punctuation (keeps Devanagari letters and marks).
    static func words(_ text: String) -> [String] {
        let lowered = text.lowercased()
        var words: [String] = []
        var current = ""
        for scalar in lowered.unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) || CharacterSet.nonBaseCharacters.contains(scalar) || scalar == "+" || scalar == "'" || scalar == "." {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                words.append(current.trimmingCharacters(in: CharacterSet(charactersIn: ".'")))
                current = ""
            }
        }
        if !current.isEmpty { words.append(current.trimmingCharacters(in: CharacterSet(charactersIn: ".'"))) }
        return words.filter { !$0.isEmpty }
    }

    /// Words with the openers ("hey Luno, can you…") removed from the front.
    static func content(_ text: String) -> [String] {
        var list = words(text)
        while let first = list.first, fillers.contains(first) { list.removeFirst() }
        return list
    }

    static let fileNouns: [(String, FileFormat)] = [
        ("pdf", .pdf), ("pdfs", .pdf), ("docx", .docx), ("word document", .docx), ("word doc", .docx), ("doc file", .docx), ("document", .docx),
        ("pptx", .pptx), ("ppt", .pptx), ("powerpoint", .pptx), ("presentation", .pptx), ("slides", .pptx), ("slide deck", .pptx), ("deck", .pptx),
        ("xlsx", .xlsx), ("excel", .xlsx), ("spreadsheet", .xlsx), ("sheet", .xlsx), ("csv", .csv),
        ("chart", .png), ("graph", .png), ("bar chart", .png), ("pie chart", .png), ("markdown", .markdown), ("notes file", .markdown), ("md file", .markdown),
    ]
    static let makeVerbs: Set<String> = ["make", "create", "generate", "build", "prepare", "produce", "export", "write", "draft", "save", "turn", "convert",
                                         "banao", "bana", "banado", "banake", "बनाओ", "बना", "बनाना"]
    static let researchWords: Set<String> = ["research", "compare", "comparison", "best", "latest", "top", "price", "prices", "review", "reviews",
                                             "under", "cheapest", "news", "today's", "current", "find", "look", "summarise", "summarize"]
    static let messageWords: Set<String> = ["whatsapp", "message", "msg", "text", "dm", "bhejo", "bhej", "भेजो", "भेज", "imessage", "telegram", "slack"]
    static let pronouns: Set<String> = ["him", "her", "them", "usko", "use", "unko", "isko", "उसको", "उसे", "उन्हें"]
    static let browserWords: Set<String> = Set<String>(["google", "search", "browse", "browser", "website", "site", "web", "online", "internet", "youtube", "chrome",
                                            "safari", "url", "link", "gmail", "dhundo", "dhoondo", "खोजो", "ढूंढो", "सर्च", "गूगल"]).union(KnownSites.browserWords)
    static let jobWords: Set<String> = ["research", "compare", "analyse", "analyze", "investigate", "report", "every", "daily", "routine", "inbox", "unread"]
    static let pointStarts: [String] = ["where is", "where's", "where do", "how do i", "how can i", "how to", "show me", "what is this", "what's this",
                                        "explain this", "explain what", "what am i looking at", "walk me through", "teach me", "kahan hai", "ye kya hai", "yeh kya hai"]
    static let appVerbs: Set<String> = [
        "open", "close", "quit", "click", "press", "tap", "type", "scroll", "go", "navigate", "rename", "move", "delete", "select", "copy", "paste",
        "fill", "switch", "minimize", "minimise", "maximize", "maximise", "bookmark", "empty", "archive", "mark", "sort", "zoom", "add", "start",
        "launch", "play", "pause", "skip", "create", "make", "new", "send", "reply", "download", "upload", "set", "turn", "enable", "disable", "find",
        "kholo", "khol", "chalao", "band", "likho", "खोलो", "चलाओ", "बंद", "लिखो",
    ]
    /// Things the user has, by app: create a folder in Finder, a note in Notes.
    static let appObjects: Set<String> = ["folder", "file", "files", "note", "notes", "finder", "desktop", "downloads", "documents", "window", "tab", "app",
                                          "spotify", "song", "music", "playlist", "reminder", "calendar", "event", "mail", "email", "photo", "photos",
                                          "slack", "vs", "code", "terminal", "settings", "trash", "screenshot", "whatsapp"]

    static func fileFormat(in text: String) -> FileFormat? {
        let padded = " " + words(text).joined(separator: " ") + " "
        return fileNouns.first { padded.contains(" \($0.0) ") }?.1
    }

    /// Prompt 12I bug 3: travel and shopping research is a background job with browser tools
    /// ("check cheapest flight on browser", "plan my trip to a city", "cheapest <product> online").
    static let travelWords: Set<String> = ["flight", "flights", "hotel", "hotels", "trip", "itinerary", "vacation", "holiday", "tickets", "airbnb", "hostel", "stay"]
    static let shoppingWords: Set<String> = ["cheapest", "cheap", "best", "price", "prices", "deal", "deals", "buy", "compare", "latest"]
    static let researchVerbs: Set<String> = ["plan", "find", "check", "search", "look", "book", "research", "compare", "show", "get", "make", "dhundo", "dhoondo"]

    static func isResearch(_ list: [String]) -> Bool {
        let all = Set(list)
        let travel: Bool = !all.isDisjoint(with: travelWords)
        // "under" only counts before a price ("under 80k", "under ₹50000"), never in a lyric ("under the city lights").
        let underPrice: Bool = zip(list, list.dropFirst()).contains { $0 == "under" && $1.contains(where: \.isNumber) }
        let shopping: Bool = !all.isDisjoint(with: shoppingWords) || underPrice
        let researching: Bool = !all.isDisjoint(with: researchVerbs)
        if travel && (researching || shopping) { return true }
        // "cheapest <product> I can buy online", "best <category> under 80k", "latest flight prices".
        if all.contains("cheapest") { return true }
        let buying: Bool = !all.isDisjoint(with: ["online", "buy", "prices", "price"]) || underPrice
        return shopping && buying && list.count >= 4
    }

    /// Diagrams are drawn by the voice lane's planner (12H), not a tool lane.
    static let diagramWords: Set<String> = ["diagram", "flowchart", "flowcharts", "mindmap"]

    static func classify(_ transcript: String) -> Intent {
        let list = content(transcript)
        guard !list.isEmpty else { return .answer }
        let all = Set(list)
        let sentence = list.joined(separator: " ")
        if SystemCommandParser.parse(transcript) != nil { return .systemSetting }
        // "paste it", "paste it in the <app> chat", "draft … and paste it in …": Luno does it (Prompt 12J).
        if InsertRequest.parse(transcript) != nil || DraftAndInsertRequest.parse(transcript) != nil, WhatsAppRequest.parse(transcript) == nil { return .insertText }
        // Prices across many sources: the compare skill, unless a file is wanted too (a background job makes both).
        if let research = ResearchRequest.parse(transcript), fileFormat(in: list.joined(separator: " ")) == nil {
            if research.kind == .compare { return .compare }
            // Fares and stays by date, or two things' features side by side: a research job with the browser.
            // A question ("which is better, tea or coffee?") is still answered in the voice lane.
            let startsAsQuestion = list.first.map(questionStarts.contains) ?? false
            if research.asksToCompare, !startsAsQuestion { return .job }
        }
        // "open WhatsApp", "WhatsApp kholo": opening the app, not a message.
        let appNames: Set<String> = ["whatsapp", "imessage", "telegram", "slack"]
        let opensFirst: Bool = list.first.map { AppResolver.openVerbs.contains($0) } ?? false
        let opensLast: Bool = ["kholo", "khol", "खोलो"].contains(list.last ?? "")
        if list.count <= 3, !all.isDisjoint(with: appNames), opensFirst || opensLast {
            return .appTask
        }
        // Research before anything else that could claim it ("show me…", "make my trip…"), but not a file request without it.
        if isResearch(list), !(all.contains("message") || all.contains("whatsapp")) { return .job }
        let wantsDiagram: Bool = !all.isDisjoint(with: diagramWords) || sentence.contains("flow chart") || sentence.contains("mind map")
        if wantsDiagram {
            let aboutScreen: Bool = pointStarts.contains { sentence.hasPrefix($0) } || all.contains("this")
            return aboutScreen ? .point : .answer
        }

        // A file to make: needs a file noun and a making verb anywhere.
        if let format = fileFormat(in: sentence), !all.isDisjoint(with: makeVerbs) {
            // "Research laptops and make a PDF" needs the web first: a job.
            let needsResearch = !all.isDisjoint(with: ["research", "compare", "comparison", "latest", "news", "prices", "price", "reviews", "under", "cheapest", "best"])
            return needsResearch ? .job : .makeFile(format)
        }
        // Messaging: an app or "message" word used as a verb, or "send … to him/Rahul".
        // ("explain this error message" and "read the last message" aren't sending anything.)
        let messageAsNoun = ["message", "msg", "text"].contains { word in
            guard let index = list.firstIndex(of: word) else { return false }
            let before = index > 0 ? list[index - 1] : ""
            return all.isDisjoint(with: ["whatsapp", "imessage", "telegram", "slack", "send", "bhejo", "bhej", "भेजो"]) && index > 0
                && !["to", "ko", "a", "pe", "par"].contains(before) && list.first != word
        }
        // An app's name alone isn't a message ("Hello WhatsApp", "what is WhatsApp"): it needs a send or
        // draft word, or the app used as a verb ("WhatsApp Rahul good morning").
        let sendOrDraft: Set<String> = ["message", "msg", "text", "dm", "bhejo", "bhej", "भेजो", "भेज", "send", "tell", "ping", "reply", "bolo", "batao",
                                        "बोलो", "बताओ", "draft", "write", "type", "likh", "likho", "likhna", "prepare", "compose", "karo"]
        let appAsVerb: Bool = list.first.map { appNames.contains($0) } ?? false
        let startsAsQuestionHere: Bool = list.first.map { questionStarts.contains($0) } ?? false
        let hasSendWord: Bool = !all.isDisjoint(with: sendOrDraft)
        let saysSend: Bool = hasSendWord || (appAsVerb && list.count >= 3)
        let asksAboutIt: Bool = startsAsQuestionHere && all.isDisjoint(with: ["send", "message", "tell"])
        let namesMessaging: Bool = !all.isDisjoint(with: messageWords) && !messageAsNoun
        let sendsToPronoun: Bool = all.contains("send") && !all.isDisjoint(with: pronouns)
        let isMessage: Bool = (namesMessaging && saysSend && !asksAboutIt) || sendsToPronoun
        if isMessage {
            if all.contains("email") || all.contains("mail") { return .appTask }
            return .message
        }
        if all.contains("send"), let toIndex = list.firstIndex(of: "to"), toIndex + 1 < list.count, !all.contains("email") { return .message }
        // "send Priya 'running late' on <any app>": a send verb, someone, then the words in quotes is a message in whatever app it names.
        if !all.isDisjoint(with: ["send", "bhejo", "bhej", "भेजो"]), all.isDisjoint(with: ["email", "mail", "file", "files", "pdf", "photo", "photos"]),
           transcript.range(of: #"(?i)\b(send|bhejo|bhej)\b[^'"“‘]{1,40}['"“‘][^'"”’]{1,300}['"”’]"#, options: .regularExpression) != nil
            || transcript.range(of: #"['"“‘][^'"”’]{1,300}['"”’][^'"“‘]{0,40}(bhejo|bhej do|भेजो)"#, options: .regularExpression) != nil {
            return .message
        }

        // 12K: "solve this quiz", "answer these questions and click the options": read, solve and click on screen.
        if OnScreenAnswering.wants(transcript) { return .appTask }
        // "write notes on recursion in Notes", "put this in my notes": writing into an app is doing it there.
        let writeVerbs: Set<String> = ["write", "make", "create", "take", "add", "put", "jot", "save", "likho", "banao"]
        if !all.isDisjoint(with: writeVerbs), let inIndex = list.lastIndex(where: { ["in", "into", "inside", "mein", "me"].contains($0) }),
           list[(inIndex + 1)...].contains(where: { ["notes", "note", "pages", "textedit", "reminders", "reminder", "calendar"].contains($0) }) {
            return .appTask
        }
        // "find the email from my landlord in Mail", "check my calendar in Calendar": a Mac app named after "in" is where to do it.
        if let inIndex = list.lastIndex(where: { ["in", "inside", "mein"].contains($0) }), inIndex + 1 < list.count,
           ["mail", "notes", "calendar", "reminders", "finder", "photos", "messages", "music", "contacts"].contains(list[inIndex + 1]),
           !(list.first.map(questionStarts.contains) ?? false) {
            return .appTask
        }

        // Drawing never needs a tool lane: "mark the nitro group" is ink, not a click.
        if DrawingRequest.wantsDrawing(transcript) { return .point }
        if pointStarts.contains(where: { sentence.hasPrefix($0) }) { return .point }
        let startsAsQuestion = list.first.map(questionStarts.contains) ?? false

        // Research and recurring work: a background job.
        if !startsAsQuestion, all.contains("research") || (all.contains("compare") && list.count > 3) || all.contains("every") && all.contains("morning") {
            return .job
        }
        // The web: search words, a domain, or "on Chrome".
        let hasDomain = list.contains { $0.contains(".") && $0.split(separator: ".").last.map { ["com", "in", "org", "net", "io", "dev", "app", "ai"].contains(String($0)) } == true }
        if !startsAsQuestion, !all.isDisjoint(with: browserWords) || hasDomain {
            // "search my files / downloads" is Finder.
            if all.contains("files") || all.contains("downloads") || all.contains("finder") { return .appTask }
            return .browserTask
        }
        if startsAsQuestion {
            // "can you search…" was stripped already; "what's the weather" stays a question.
            return .answer
        }
        if let first = list.first, appVerbs.contains(first) {
            // "do it", "you do it": only pronouns, no thing to act on. A reply, not a new task. ("paste it" was an insert above.)
            let objectless: Set<String> = ["it", "this", "that", "them", "i", "will", "not", "won't", "wont", "you", "again", "now", "here", "there", "yourself", "myself"]
            let onlyPronouns: Bool = list.allSatisfy { word in appVerbs.contains(word) || objectless.contains(word) }
            if onlyPronouns { return .answer }
            return .appTask
        }
        // Hindi puts the verb last: "WhatsApp kholo", "Finder mein folder banao".
        if let last = list.last, ["kholo", "khol", "chalao", "banao", "bana", "karo", "kar", "खोलो", "चलाओ", "बनाओ", "करो"].contains(last),
           !all.isDisjoint(with: appObjects) || list.count <= 3 {
            return .appTask
        }
        if list.count <= 12, !all.isDisjoint(with: appVerbs.intersection(["open", "close", "rename", "move", "delete", "play", "pause", "create"])),
           !all.isDisjoint(with: appObjects) {
            return .appTask
        }
        return .answer
    }
}

/// Spoken or typed refusals that shouldn't reach the user when Luno can do the thing.
nonisolated enum RefusalGuard {
    static let patterns = [
        #"\bi\s*(can't|cannot|can not|cant)\b"#, #"\bi('m| am)\s+(unable|not able)\b"#, #"\bi\s+don't\s+have\s+(the\s+)?(ability|access|a way|tools)"#,
        #"\bi\s+do\s+not\s+have\s+(the\s+)?(ability|access)"#, #"\bas an ai\b"#, #"\bisn't something i can\b"#, #"\bnot something i can\b"#,
        #"\b(i|main)\s+(nahi|nahin)\s+kar\s+(sakta|sakti)\b"#, #"(मैं|मै)\s+.*नहीं\s+कर\s+(सकता|सकती)"#, #"\bi('m| am) (just )?a (voice|spoken|desktop) guide\b"#,
        #"\bfrom this view\b"#, #"\bi have no way to\b"#, #"\byou('ll| will) (need|have) to (do|type|click|search) (it|that|this)? ?yourself\b"#,
    ]

    /// "I can only draw on buttons": drawing works on any pixel, so these are never true.
    static let drawingPatterns = [
        #"\b(only|just)\s+(draw|mark|annotate|point)\s+(on|at|to)\s+(buttons|controls|elements|interface|ui|clickable)"#,
        #"\bno\s+(controls|buttons|elements|ui elements)\b.*\b(mark|draw|annotate|point|arrow)"#,
        #"\b(aren't|are not|isn't|is not|there's no|there are no)\s+(any\s+)?(controls|buttons|elements|interactive)\b"#,
        #"\bnothing\s+(for me\s+)?to\s+(mark|draw|annotate|point at)\b"#,
        #"\bflat\s+(image|picture|photo|screenshot)\b"#,
        #"\b(can't|cannot|can not|unable to|not able to)\s+(draw|annotate|mark up|sketch)\b"#,
        #"\bdon't\s+have\s+(a\s+)?(drawing|pen|annotation)"#,
        #"\bcan('t| not|not)\s+(draw|annotate|mark)\s+(on|over)\s+(images|pictures|photos|pdfs|videos|this)"#,
        #"\buse\s+(whatsapp's|the app's|its|the)\s+(own\s+)?(drawing|markup|pen)\s+tool"#,
    ]

    static func isDrawingRefusal(_ text: String) -> Bool {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return drawingPatterns.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }

    static func isRefusal(_ text: String) -> Bool {
        let lowered = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return patterns.contains { lowered.range(of: $0, options: .regularExpression) != nil }
    }
}

/// Who and what the conversation is about, so "send another to him" works.
nonisolated struct ConversationReferents: Equatable, Sendable {
    struct Contact: Equatable, Sendable {
        var name: String
        var handle: String?
        /// "WhatsApp", "Messages"…
        var app: String
    }
    var contact: Contact?
    var lastFile: URL?
    var lastURL: URL?
    var lastMessage: String?
    /// What the conversation is about ("Roblox Studio development updates"): follow-ups like
    /// "search it" or "explain it through a diagram" stay on it.
    var lastTopic: String?

    /// The topic a question sets: "Give me details about Roblox Studio development" → "Roblox Studio development".
    /// nil for follow-ups that lean on an earlier topic ("explain it", "next").
    static func topic(from question: String) -> String? {
        var text = question.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "?.!")))
        let leads = ["hey luno, ", "hey luno ", "hey lumos, ", "hey lumos ", "can you ", "please ", "give me details about ", "give me details on ", "tell me about ",
                     "what is ", "what are ", "what's ", "explain ", "search about ", "search for ", "search ", "details about ", "how does ", "how do ", "who is "]
        // Strip leading phrases repeatedly ("Hey Luno, search about …").
        while let lead = leads.first(where: { text.lowercased().hasPrefix($0) }) { text = String(text.dropFirst(lead.count)) }
        for tail in [" on chrome", " on google", " in chrome", " on the web", " online"] where text.lowercased().hasSuffix(tail) {
            text = String(text.dropLast(tail.count))
        }
        let words = text.split(separator: " ")
        let lead = words.first.map { $0.lowercased() } ?? ""
        guard words.count >= 2, !["it", "its", "this", "that", "these", "those", "next", "again"].contains(lead) else { return nil }
        return String(text.prefix(80))
    }

    /// "Search it on Google" / "its details" → the topic instead of the pronoun, for searches only.
    func resolveTopic(_ transcript: String) -> String {
        guard let lastTopic, !lastTopic.isEmpty else { return transcript }
        let lowered = transcript.lowercased()
        guard ["search", "google", "look up", "find", "details", "dhundo"].contains(where: lowered.contains) else { return transcript }
        let pattern = #"(?i)\b(its|it|this topic|that topic|about it|about this|iske|uske)\b"#
        guard transcript.range(of: pattern, options: .regularExpression) != nil else { return transcript }
        var resolved = transcript
        resolved = resolved.replacingOccurrences(of: #"(?i)\babout (it|this)\b"#, with: "about \(lastTopic)", options: .regularExpression)
        resolved = resolved.replacingOccurrences(of: #"(?i)\bits\b"#, with: "\(lastTopic)'s", options: .regularExpression)
        resolved = resolved.replacingOccurrences(of: #"(?i)\b(it|this topic|that topic|iske|uske)\b"#, with: lastTopic, options: .regularExpression)
        return resolved
    }

    /// Words that make a sentence a message request, so a pronoun in it can mean the last contact.
    static let messageCue = #"(?i)\b(send|message|msg|text|tell|ping|reply|dm|whatsapp|bolo|bol do|batao|bata do|bhejo|bhej|likh|draft|write)\b|(भेजो|बोलो|बताओ)"#

    /// "send another to him saying ok" → "send another Rahul on WhatsApp saying ok".
    /// Only in message requests: on 1 Dec "And use browser control and find me a hotel" became a message
    /// to Ravi, because the English word "use" was taken for the Hindi "use" (him/her).
    func resolve(_ transcript: String) -> String {
        guard let contact, transcript.range(of: Self.messageCue, options: .regularExpression) != nil else { return transcript }
        // Hindi "use" only before a verb ("use bolo ki…"), never the English word.
        let pattern = #"(?i)\b(to\s+)?(him|her|them|usko|unko|uske)\b|\buse(?=\s+(bolo|bol|batao|bata|bhejo|bhej|message|msg|likh|likho)\b)|(उसको|उसे|उन्हें)"#
        guard let first = transcript.range(of: pattern, options: .regularExpression) else { return transcript }
        // The app goes right after the name, never after the message ("send him: call me" keeps "call me" exact).
        // Only the instruction counts: the message after ":" or in quotes may name the app itself.
        let instruction = transcript.components(separatedBy: ": ").first?.split(whereSeparator: { "\"“'‘".contains($0) }).first.map(String.init) ?? transcript
        let carriesApp = !instruction.lowercased().contains(contact.app.lowercased())
        var text = transcript
        text.replaceSubrange(first, with: contact.name + (carriesApp ? " on \(contact.app)" : ""))
        return text.replacingOccurrences(of: pattern, with: contact.name, options: .regularExpression)
    }

    /// The message in a follow-up without one ("send another to him" → nil).
    static func messageText(in transcript: String) -> String? {
        WhatsAppRequest.parse(transcript.contains("whatsapp") || transcript.contains("WhatsApp") ? transcript : transcript + " on WhatsApp")?.message
    }
}

/// "Solve this quiz", "answer the questions on screen", "do this MCQ test and click the answers"
/// (Prompt 12K): one skill for quizzes, tests, forms and surveys on screen. Read every question and
/// its options as text, solve with the reasoning model, click each answer and check it's selected.
/// A final Submit needs the confirm card unless the user said to submit.
nonisolated enum OnScreenAnswering {
    static let things: Set<String> = ["quiz", "quizzes", "test", "mcq", "mcqs", "exam", "questions", "question", "questionnaire", "survey",
                                      "worksheet", "assignment", "assessment", "poll", "form", "options", "answers", "sawal", "prashn", "प्रश्न", "सवाल"]
    static let doing: Set<String> = ["solve", "answer", "attempt", "complete", "finish", "do", "take", "fill", "click", "select", "pick", "mark", "tick", "choose",
                                     "karo", "kar", "hal", "करो", "हल"]
    static let pointers: Set<String> = ["this", "these", "the", "screen", "here", "page", "all", "each", "every", "right", "correct", "is", "ye", "yeh", "isko", "इसे", "ये"]

    static func wants(_ transcript: String) -> Bool {
        let words = IntentRouter.words(transcript)
        let all = Set(words)
        guard !all.isDisjoint(with: things), !all.isDisjoint(with: doing) else { return false }
        // "what is a quiz", "how do I make a survey": questions about the thing, not doing it.
        if let first = words.first, ["what", "what's", "how", "why", "who", "explain", "define", "make", "create", "build", "design"].contains(first) { return false }
        // A thing on screen ("this quiz", "the questions") or the clicking itself ("click the right answers").
        let clicks = !all.isDisjoint(with: ["click", "select", "tick", "mark", "pick", "choose"])
        return clicks || !all.isDisjoint(with: pointers)
    }

    /// Whether the user already said to submit at the end ("…and submit it").
    static func saysSubmit(_ transcript: String) -> Bool {
        let lower = " " + transcript.lowercased() + " "
        guard [" submit", " send it", " finish it", " turn it in", " jama karo"].contains(where: lower.contains) else { return false }
        return ![" don't submit", " dont submit", " do not submit", " before submit", " not submit", " without submit", " submit mat"].contains(where: lower.contains)
    }

    /// The goal the planner gets: the whole skill, so every quiz is handled the same way.
    static func goal(for transcript: String) -> String {
        let submit = saysSubmit(transcript)
        return """
        \(transcript.trimmingCharacters(in: .whitespacesAndNewlines))
        How: read every question and all its options in full first (the elements, and scroll down until you've seen them all; \
        read_screen when the text is cut off). Work out the correct answer yourself, carefully. Then for each question in order: \
        click its correct option, check on the next screen that it is selected (filled radio or checked box), then move to the next \
        question (scroll or press Next). \
        \(submit ? "When all are answered, press Submit." : "Don't press the final Submit/Finish button: stop when every question is answered and say which options you chose.")
        """
    }
}
