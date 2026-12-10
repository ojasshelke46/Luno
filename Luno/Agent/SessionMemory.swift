//
//  SessionMemory.swift
//  Luno
//
//  Prompt 12J phase 4: one session, many presses. Every Control + Option press
//  is a turn in the same session (the chat; a new one after 30 minutes idle or
//  "new chat"). Everything Luno produced or found in the session is kept in a
//  registry (drafted text, answers, tables, pages, files, prices, task
//  results), sent with every turn, and used to resolve "it", "this", "that",
//  "the message", "paste it", "send that", "make it shorter" and "do the same
//  on …" to the most recent matching thing. Luno only asks when there's
//  nothing at all to point to. The latest draft is also Luno's own clipboard;
//  the system clipboard is never left changed.
//

import Foundation

nonisolated struct SessionArtifact: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable, CaseIterable {
        /// Text Luno wrote for the user to use somewhere (a prompt, a message, an email).
        case draftText = "draft"
        case answer
        case table
        case page
        case file
        case prices
        /// A finished task: its goal (for "do the same on …") and result.
        case taskResult = "task"
    }

    let id: String
    let kind: Kind
    /// One line: "Claude prompt about the agent getting stuck".
    var summary: String
    /// The full text, URL, file path or table.
    var content: String
    /// The request that produced it.
    var request: String
    let createdAt: Date

    /// Text that can be pasted, sent or rewritten.
    var isText: Bool { [.draftText, .answer, .table, .prices].contains(kind) }
}

nonisolated struct ArtifactRegistry: Codable, Equatable, Sendable {
    private(set) var items: [SessionArtifact] = []
    private var counter = 0
    var limit = 40

    var isEmpty: Bool { items.isEmpty }

    @discardableResult
    mutating func add(_ kind: SessionArtifact.Kind, summary: String, content: String, request: String, now: Date = Date()) -> SessionArtifact {
        counter += 1
        let artifact = SessionArtifact(id: "a\(counter)", kind: kind, summary: TaskContract.short(summary, 120), content: content,
                                       request: TaskContract.short(request, 240), createdAt: now)
        items.append(artifact)
        if items.count > limit { items.removeFirst(items.count - limit) }
        return artifact
    }

    mutating func clear() {
        items = []
    }

    func latest(_ kinds: Set<SessionArtifact.Kind>) -> SessionArtifact? { items.last { kinds.contains($0.kind) } }

    func artifact(_ id: String) -> SessionArtifact? { items.first { $0.id == id } }

    /// Luno's own clipboard: the latest drafted text.
    var internalClipboard: String? { latest([.draftText])?.content }

    /// What every turn's brain context gets (newest last).
    var promptBlock: String? {
        guard !items.isEmpty else { return nil }
        var lines = ["What Luno made or found in this session (newest last; \u{201C}it\u{201D}, \u{201C}this\u{201D}, \u{201C}that\u{201D} usually mean the newest match):"]
        for item in items.suffix(12) {
            let preview = item.kind == .page || item.kind == .file ? item.content : TaskContract.short(item.content, 160)
            lines.append("- [\(item.id)] \(item.kind.rawValue): \(item.summary) — \(preview)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Where text should go: the focused field, or a named app or chat.
nonisolated enum InsertTarget: Equatable, Sendable, Codable {
    case focused
    /// "the Claude chat" → name "Claude", hint "chat".
    case named(String, hint: String?)

    var spoken: String {
        switch self {
        case .focused: "where your cursor is"
        case .named(let name, let hint): "the \(name)\(hint.map { " \($0)" } ?? "")"
        }
    }
}

/// "paste it", "put this in the Claude chat", "type it here", "isko WhatsApp mein paste karo".
nonisolated struct InsertRequest: Equatable, Sendable {
    var target: InsertTarget
    /// Text spelled out in the request ("type hello world in Notes"); nil means "it" (an artifact).
    var literalText: String?

    static let insertVerbs: Set<String> = ["paste", "insert", "put", "type", "drop", "add", "enter", "fill", "likh", "likho", "daalo", "dalo", "daal", "dal",
                                           "पेस्ट", "डालो", "लिखो"]
    static let pronounObjects: Set<String> = ["it", "this", "that", "them", "these", "those", "draft", "prompt", "text", "message", "reply", "answer",
                                              "isko", "ise", "isse", "isey", "iss", "inko", "ye", "yeh", "wo", "woh", "usko", "use", "usse", "unko",
                                              "इसे", "इसको", "इससे", "उसे", "उसको", "उससे", "ये", "वो"]
    static let hereWords: Set<String> = ["here", "there", "yahan", "yaha", "idhar", "यहाँ", "यहां"]
    /// Words that end a target name ("in the Claude chat window" → Claude chat).
    static let targetHints: Set<String> = ["chat", "window", "app", "box", "field", "input", "tab", "page", "composer", "editor", "document", "doc", "note"]
    static let fillerAfterTarget: Set<String> = ["please", "now", "for", "me", "karo", "kar", "do", "dena", "de", "and", "but", "don't", "dont", "without"]

    /// nil when the sentence isn't asking to put text somewhere.
    static func parse(_ transcript: String) -> InsertRequest? {
        let words = IntentRouter.content(transcript)
        guard let verbIndex = words.firstIndex(where: { insertVerbs.contains($0) }) else { return nil }
        let verb = words[verbIndex]
        let rest = Array(words[(verbIndex + 1)...])
        let before = Array(words[..<verbIndex])
        // Hinglish puts the object and place first: "isko WhatsApp mein paste karo".
        let objectWords = Set(rest.prefix(3) + before.suffix(4))
        let hasPronoun = !objectWords.isDisjoint(with: pronounObjects)
        let target = Self.target(after: rest, before: before)
        // "paste" alone or with a pronoun or a place is an insert; "put"/"add"/"type" need a pronoun and a place,
        // so "add a reminder" or "type of music" stay what they are.
        let strongVerb = ["paste", "insert", "पेस्ट"].contains(verb)
        guard strongVerb || (hasPronoun && target != nil) || (hasPronoun && ["likh", "likho", "daalo", "dalo", "daal", "dal"].contains(verb)) else { return nil }
        // "Rahul ko … message likh do": writing *to someone* is a message, not text put into a field.
        if !strongVerb, words.contains("ko") || words.contains("को") { return nil }
        // A question about pasting ("how do I paste…") is a how-to, not a request.
        if let first = words.first, ["how", "what", "why", "kaise", "kya"].contains(first) { return nil }
        return InsertRequest(target: target ?? .focused, literalText: nil)
    }

    private static func target(after rest: [String], before: [String]) -> InsertTarget? {
        if !Set(rest).isDisjoint(with: hereWords) || !Set(before).isDisjoint(with: hereWords) { return .focused }
        // "in/into/on/to the X (chat)".
        if let index = rest.firstIndex(where: { ["in", "into", "on", "onto", "to", "inside"].contains($0) }) {
            if let named = name(from: Array(rest[(index + 1)...])) { return named }
        }
        // Hinglish: "X mein/me/pe/par" before or after the verb.
        for list in [before, rest] {
            if let index = list.firstIndex(where: { ["mein", "me", "pe", "par", "में", "पे", "पर"].contains($0) }), index > 0 {
                let candidate = Array(list[..<index]).filter { !pronounObjects.contains($0) && !["ko", "का", "को"].contains($0) }
                if let named = name(from: Array(candidate.suffix(3))) { return named }
            }
        }
        return nil
    }

    private static func name(from words: [String]) -> InsertTarget? {
        var list = words
        while let first = list.first, ["the", "my", "a", "an", "this", "that", "current", "open"].contains(first) { list.removeFirst() }
        var nameWords: [String] = []
        var hint: String?
        for word in list {
            if fillerAfterTarget.contains(word) || pronounObjects.contains(word) && !nameWords.isEmpty { break }
            if targetHints.contains(word) {
                hint = word
                break
            }
            nameWords.append(word)
            if nameWords.count == 3 { break }
        }
        guard !nameWords.isEmpty else { return hint.map { .named($0, hint: nil) } }
        if nameWords.allSatisfy({ hereWords.contains($0) }) { return .focused }
        let name = nameWords.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return .named(name, hint: hint)
    }
}

/// "draft a prompt for Claude about this bug and paste it in the Claude chat".
nonisolated struct DraftAndInsertRequest: Equatable, Sendable {
    /// What to write: "a prompt for Claude about this bug".
    var instruction: String
    var target: InsertTarget

    static let draftVerbs: Set<String> = ["draft", "write", "compose", "prepare", "create", "make", "generate", "likho", "likh", "banao", "bana", "लिखो", "बनाओ"]

    static func parse(_ transcript: String) -> DraftAndInsertRequest? {
        let words = IntentRouter.content(transcript)
        guard let draftIndex = words.firstIndex(where: { draftVerbs.contains($0) }),
              let insertIndex = words.lastIndex(where: { InsertRequest.insertVerbs.contains($0) && !draftVerbs.contains($0) }),
              draftIndex < insertIndex else { return nil }
        // The insert part, alone, must be a real insert ("and paste it in the chat").
        let insertPart = words[insertIndex...].joined(separator: " ")
        let lead = words[..<insertIndex].suffix(2).joined(separator: " ")
        guard let insert = InsertRequest.parse((lead.isEmpty ? "" : lead + " ") + insertPart) ?? InsertRequest.parse(insertPart) else { return nil }
        var instructionWords = Array(words[draftIndex..<insertIndex])
        while let last = instructionWords.last, ["and", "then", "aur", "phir", "fir", "it", "this"].contains(last) { instructionWords.removeLast() }
        guard instructionWords.count >= 2 else { return nil }
        return DraftAndInsertRequest(instruction: instructionWords.joined(separator: " "), target: insert.target)
    }
}

/// What a follow-up refers to.
nonisolated enum ReferenceResolver {
    enum Verb: Equatable, Sendable {
        case paste(InsertTarget)
        /// "send that (to Rahul)": the text becomes a message, through the usual confirm card.
        case send(to: String?)
        /// "make it shorter", "more formal", "translate it to Hindi".
        case rewrite(String)
        /// "do the same on <another site>": the last task again, somewhere else.
        case repeatOn(String)
        case open
    }

    struct Resolution: Equatable, Sendable {
        var verb: Verb
        var artifact: SessionArtifact
        /// "Pasting the Claude prompt I drafted."
        var spokenChoice: String
    }

    /// The words that point back at something ("it", "this", "the message", "the same").
    static let referenceWords: Set<String> = InsertRequest.pronounObjects.union(["same", "previous", "last", "above", "earlier", "draft", "table", "list", "result", "results", "prices"])

    static func refersBack(_ transcript: String) -> Bool {
        !Set(IntentRouter.content(transcript)).isDisjoint(with: referenceWords)
    }

    /// nil when the sentence doesn't lean on something earlier, or nothing matches.
    static func resolve(_ transcript: String, in registry: ArtifactRegistry) -> Resolution? {
        guard let verb = verb(in: transcript) else { return nil }
        let wanted: [SessionArtifact.Kind]
        switch verb {
        case .paste, .send, .rewrite: wanted = [.draftText, .table, .prices, .answer]
        case .repeatOn: wanted = [.taskResult]
        case .open: wanted = [.file, .page]
        }
        // The artifact the words describe, then a kind they name, then the newest draft: what "paste it", "send that" and
        // "make it shorter" mean after Luno wrote something. Answers (tables included) are recorded every turn, so they come last.
        let artifact: SessionArtifact?
        switch verb {
        case .paste, .send, .rewrite:
            let named = namedKind(in: transcript)
            artifact = described(in: transcript, among: registry.items.filter { wanted.contains($0.kind) })
                ?? named.flatMap { registry.latest([$0]) } ?? registry.latest([.draftText]) ?? registry.latest(Set(wanted))
        default:
            artifact = registry.latest(Set(wanted))
        }
        guard let artifact else { return nil }
        return Resolution(verb: verb, artifact: artifact, spokenChoice: spoken(verb, artifact))
    }

    static func verb(in transcript: String) -> Verb? {
        let words = IntentRouter.content(transcript)
        let all = Set(words)
        let sentence = " " + words.joined(separator: " ") + " "
        if let insert = InsertRequest.parse(transcript), refersBack(transcript) || insert.target == .focused || words.count <= 6 {
            return .paste(insert.target)
        }
        let sendWords: Set<String> = ["send", "bhejo", "bhej", "भेजो", "forward"]
        if !all.isDisjoint(with: sendWords), refersBack(transcript) {
            let recipient = words.firstIndex(of: "to").flatMap { index in index + 1 < words.count ? words[(index + 1)...].prefix(3).joined(separator: " ") : nil }
                ?? words.firstIndex(of: "ko").flatMap { index in index > 0 ? words[index - 1] : nil }
            return .send(to: recipient)
        }
        let rewrites = ["shorter", "longer", "formal", "casual", "simpler", "polite", "friendlier", "translate", "rewrite", "rephrase", "summarise", "summarize",
                        "short", "chhota", "chota", "chhoti", "choti", "bada", "badi", "lamba", "lambi", "aasaan", "asaan", "saral",
                        "छोटा", "छोटी", "बड़ा", "बड़ी", "लंबा", "सरल", "आसान", "अनुवाद"]
        if refersBack(transcript), let change = rewrites.first(where: { sentence.contains(" \($0) ") }) {
            _ = change
            return .rewrite(words.joined(separator: " "))
        }
        if sentence.contains(" the same ") || sentence.contains(" same thing ") || sentence.contains(" wahi ") || sentence.contains(" same ") && sentence.contains(" on ") {
            if let index = words.lastIndex(where: { ["on", "in", "for", "pe", "par", "with"].contains($0) }), index + 1 < words.count {
                return .repeatOn(words[(index + 1)...].joined(separator: " "))
            }
        }
        if let first = words.first, ["open", "show", "kholo", "khol"].contains(first), refersBack(transcript), words.count <= 4 { return .open }
        return nil
    }

    /// "paste the leave application": the artifact whose summary the words describe (most of its words, newest on a tie).
    static func described(in transcript: String, among items: [SessionArtifact]) -> SessionArtifact? {
        let said = Set(IntentRouter.content(transcript))
        let ignored = referenceWords.union(InsertRequest.insertVerbs).union(["the", "a", "an", "and", "for", "about", "with", "into", "from"])
        var best: (artifact: SessionArtifact, score: Double)?
        for item in items {
            let words = Set(IntentRouter.content(item.summary)).filter { $0.count > 2 && !ignored.contains($0) }
            guard !words.isEmpty else { continue }
            let matched = words.intersection(said).count
            let score = Double(matched) / Double(words.count)
            if matched >= 1, score >= 0.5, score >= (best?.score ?? 0) { best = (item, score) }
        }
        return best?.artifact
    }

    /// "paste the table" → table; "paste the prompt" → a draft.
    private static func namedKind(in transcript: String) -> SessionArtifact.Kind? {
        let all = Set(IntentRouter.content(transcript))
        if !all.isDisjoint(with: ["table", "comparison", "prices"]) { return .table }
        if !all.isDisjoint(with: ["answer", "explanation", "summary"]) { return .answer }
        if !all.isDisjoint(with: ["prompt", "draft", "message", "email", "reply", "text", "note"]) { return .draftText }
        return nil
    }

    static func spoken(_ verb: Verb, _ artifact: SessionArtifact) -> String {
        let what = artifact.kind == .draftText ? "the \(artifact.summary) I drafted"
            : "the \(artifact.kind == .answer ? "answer" : artifact.kind.rawValue) about \(artifact.summary)"
        switch verb {
        case .paste(let target): return "Pasting \(what) \(target == .focused ? "where your cursor is" : "into \(target.spoken)")."
        case .send(let to): return "Sending \(what)\(to.map { " to \($0)" } ?? "")."
        case .rewrite: return "Rewriting \(what)."
        case .repeatOn(let place): return "Doing the same on \(place)."
        case .open: return "Opening \(artifact.summary)."
        }
    }
}
