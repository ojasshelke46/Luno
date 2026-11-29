//
//  MemoryService.swift
//  Luno
//
//  Puts chat history and memories to work:
//  - short term: each request carries the current chat's recent turns, with
//    older turns folded into a rolling summary;
//  - long term: when a chat goes quiet, the facts the user stated are
//    extracted (through the brain, then MemoryFilter) and saved;
//  - recall: the most related memories, the chat's summary and, for
//    "continue what we did yesterday", the previous chat's summary go into a
//    short "what you know about the user" note.
//

import Foundation

@MainActor
final class MemoryService {
    let chats: ChatStore
    let memories: MemoryStore
    /// Asks the brain silently and returns its text reply.
    let ask: (String) async throws -> String
    private var extractionTimer: Timer?
    private var summarizing: Set<String> = []

    /// Recent turns sent as they are; older ones go into the summary.
    static let recentTurns = 6

    init(chats: ChatStore, memories: MemoryStore, ask: @escaping (String) async throws -> String) {
        self.chats = chats
        self.memories = memories
        self.ask = ask
    }

    func start() {
        extractionTimer?.invalidate()
        extractionTimer = Timer.scheduledTimer(withTimeInterval: 5 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.runExtraction() }
        }
        runExtraction()
    }

    private func runExtraction() {
        Task { await extractFromQuietChats() }
    }

    func stop() { extractionTimer?.invalidate() }

    // MARK: Context for a request

    struct Context {
        var history: [(userTranscript: String, assistantResponse: String)]
        var note: String?
    }

    /// The chat a new turn will join (nil if a new one will start).
    func continuingChatID(requested: String?) -> String? {
        if let requested { return requested }
        guard let current = chats.currentChatID, let chat = chats.chats.first(where: { $0.id == current }),
              chats.now().timeIntervalSince(chat.updatedAt) < ChatStore.splitAfter else { return nil }
        return current
    }

    func context(for question: String, chatID requested: String?) -> Context {
        let chatID = continuingChatID(requested: requested)
        let exchanges = chatID.map(chats.exchanges(in:)) ?? []
        let history = exchanges.suffix(Self.recentTurns).map { (userTranscript: $0.question, assistantResponse: $0.answer) }
        var sections: [String] = []
        if !memories.isPaused {
            let recalled = memories.recall(for: question)
            if !recalled.isEmpty {
                sections.append("What you know about the user (from earlier chats; use it only when it helps, and don't recite it):\n"
                                + recalled.map { "- \($0.text)" }.joined(separator: "\n"))
            }
        }
        if let chatID, exchanges.count > Self.recentTurns, let summary = chats.summary(of: chatID) {
            sections.append("Earlier in this conversation:\n\(summary.text)")
        }
        if Self.asksToContinue(question), let previous = chats.previousChat(before: chatID) {
            let earlier = chats.summary(of: previous.id)?.text
                ?? chats.exchanges(in: previous.id).suffix(4).map { "User: \($0.question)\nLuno: \($0.answer)" }.joined(separator: "\n")
            if !earlier.isEmpty {
                sections.append("The previous conversation (\(previous.updatedAt.formatted(date: .abbreviated, time: .shortened)), \u{201C}\(previous.title)\u{201D}):\n\(earlier)")
            }
        }
        return Context(history: history, note: sections.isEmpty ? nil : sections.joined(separator: "\n\n"))
    }

    static func asksToContinue(_ question: String) -> Bool {
        let lowered = question.lowercased()
        return ["yesterday", "last time", "continue what", "where we left", "pick up where", "carry on with", "kal ", "pichli baar"].contains(where: lowered.contains)
    }

    // MARK: Rolling summary

    /// After a turn: fold everything but the recent turns into the summary.
    func afterTurn(in chatID: String?) {
        guard let chatID, !summarizing.contains(chatID) else { return }
        let exchanges = chats.exchanges(in: chatID)
        guard exchanges.count > Self.recentTurns + 2 else { return }
        let older = Array(exchanges.dropLast(Self.recentTurns))
        let through = older.last?.at ?? Date()
        if let existing = chats.summary(of: chatID), existing.through >= through { return }
        summarizing.insert(chatID)
        let previous = chats.summary(of: chatID)?.text
        let transcript = older.map { "User: \($0.question)\nLuno: \($0.answer)" }.joined(separator: "\n")
        Task {
            defer { summarizing.remove(chatID) }
            let prompt = """
            Summarise this conversation between the user and Luno in at most 6 short bullet points: facts, decisions, results and open questions. \
            Reply with [POINT:none] and then only the bullets.
            \(previous.map { "Summary so far:\n\($0)\n" } ?? "")
            Conversation:
            \(transcript)
            """
            if let reply = try? await ask(prompt) {
                let bullets = Self.stripTags(reply)
                if !bullets.isEmpty { chats.setSummary(bullets, of: chatID, through: through) }
            }
        }
    }

    // MARK: Long-term facts

    func extractFromQuietChats() async {
        for chatID in chats.chatsReadyForMemory() {
            defer { chats.markMemoryExtracted(chatID) }
            guard !memories.isPaused else { continue }
            let said = chats.exchanges(in: chatID).map(\.question).filter { !$0.isEmpty }
            guard !said.isEmpty else { continue }
            let prompt = """
            Below is what the user said to Luno in one conversation. List durable facts the USER explicitly stated about themselves: \
            their name, studies, work, projects, preferences, people they mention, recurring plans. Only what the user said, nothing temporary, \
            and never passwords, codes, card, bank or ID numbers, or health details. Write each as a short phrase without a subject, like \
            "Name is Ojas", "Studies at Polaris", "Prefers short answers". Reply with [POINT:none] and then only a JSON array of strings; [] if none.

            \(said.map { "- \($0)" }.joined(separator: "\n"))
            """
            guard let reply = try? await ask(prompt) else { continue }
            for fact in Self.parseFacts(reply) { memories.add(fact, sourceChatID: chatID) }
        }
    }

    /// The JSON array of strings in a reply (tags and prose around it ignored).
    static func parseFacts(_ reply: String) -> [String] {
        let text = stripTags(reply)
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end,
              let data = String(text[start...end]).data(using: .utf8),
              let facts = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return facts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }

    static func stripTags(_ reply: String) -> String {
        reply.replacingOccurrences(of: "\\[(POINT|DRAW):[^\\]]*\\]", with: "", options: .regularExpression)
            .replacingOccurrences(of: "[CARD]", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Voice commands

    /// What Luno says (and an optional card) for a memory command.
    func handle(_ command: MemoryCommand, chatID: String?) -> (spoken: String, card: String?) {
        switch command {
        case .remember(let fact):
            if memories.isPaused { return ("Memory is paused, so I won't save that. You can turn it back on in Settings, under Memory.", nil) }
            let normalized = fact.prefix(1).uppercased() + fact.dropFirst()
            if memories.add(normalized, sourceChatID: chatID, explicit: true) != nil { return ("Got it, I'll remember that.", nil) }
            if !MemoryFilter.allows(normalized, explicit: true) { return ("I don't keep passwords, codes or ID numbers, so I won't save that one.", nil) }
            return ("I already know that.", nil)
        case .forget(let fact):
            guard let match = memories.bestMatch(for: fact) else { return ("I don't have anything like that saved.", nil) }
            memories.delete(match.id)
            return ("Okay, I've forgotten that \(match.text.prefix(1).lowercased() + match.text.dropFirst()).", nil)
        case .list:
            guard !memories.memories.isEmpty else { return ("I haven't saved anything about you yet. Say \u{201C}remember that…\u{201D} to teach me.", nil) }
            let card = "## What I remember\n\n" + memories.memories.prefix(30).map { "- \($0.text)" }.joined(separator: "\n")
            return ("Here's what I remember about you. You can edit or delete any of it in Settings, under Memory.", card)
        }
    }
}
