//
//  ChatStore.swift
//  Luno
//
//  Chat history: every push-to-talk turn anywhere on the Mac, every typed
//  question in the hub and every helper result is saved into the current
//  chat. A new chat starts after 30 minutes without activity, or on ⌘N.
//  The list loads in pages so thousands of chats stay smooth.
//

import Combine
import Foundation

struct ChatSummary: Identifiable, Equatable {
    enum Kind: String { case voice, typed, agent }
    let id: String
    var title: String
    var kind: Kind
    var pinned: Bool
    var createdAt: Date
    var updatedAt: Date
}

struct ChatMessage: Identifiable, Equatable {
    enum Role: String { case user, assistant }
    enum Source: String { case voice, typed, agent }

    struct Extras: Codable, Equatable {
        /// "pointed at Export button", "drew 2 arrows".
        var chips: [String] = []
        /// The answer's card (Markdown), shown as rich content.
        var card: String?
        /// Files a helper made.
        var files: [String] = []
        var report: String?
        /// Actions Luno took on the Mac, in order (thumbnails are `.step` attachments).
        var steps: [StepLog]?
        /// A UI event ("Stopped…"), shown in the chat but never sent to the model.
        var isStatus: Bool?
        /// An explanation (12L) that can be played again from the chat.
        var explanation: ExplainRecord?
    }

    struct StepLog: Codable, Equatable {
        let number: Int
        /// "clicked Send", "typed 24 characters".
        let summary: String
        let succeeded: Bool
    }

    struct Attachment: Identifiable, Equatable {
        /// `step`: a computer-control thumbnail; `path` is "3:before" or "3:after".
        enum Kind: String { case screenshot, image, file, step }
        let id: String
        let kind: Kind
        let path: String?
        /// A small, privacy-shielded JPEG.
        let thumbnail: Data?
    }

    let id: String
    let chatID: String
    let createdAt: Date
    let role: Role
    let source: Source
    var text: String
    var extras: Extras
    var attachments: [Attachment]
}

@MainActor
final class ChatStore: ObservableObject {
    /// Chats, newest (and pinned) first; grows with `loadMore`.
    @Published private(set) var chats: [ChatSummary] = []
    @Published private(set) var currentChatID: String?
    @Published private(set) var hasMore = false
    /// Bumped whenever messages change, so open views reload.
    @Published private(set) var revision = 0

    let database: LunoDatabase
    static let splitAfter: TimeInterval = 30 * 60
    static let pageSize = 60
    var now: () -> Date = Date.init

    init(database: LunoDatabase) {
        self.database = database
        reload()
    }

    // MARK: Listing

    func reload() {
        chats = page(offset: 0)
        hasMore = chats.count == Self.pageSize
        if currentChatID == nil, let latest = chats.first(where: { !$0.pinned }) ?? chats.first,
           now().timeIntervalSince(latest.updatedAt) < Self.splitAfter {
            currentChatID = latest.id
        }
    }

    func loadMore() {
        guard hasMore else { return }
        let next = page(offset: chats.count)
        chats += next
        hasMore = next.count == Self.pageSize
    }

    private func page(offset: Int) -> [ChatSummary] {
        let rows = (try? database.query("SELECT * FROM chats ORDER BY pinned DESC, updated_at DESC LIMIT ? OFFSET ?",
                                         [.int(Self.pageSize), .int(offset)])) ?? []
        return rows.map(summary)
    }

    private func summary(_ row: [String: Any]) -> ChatSummary {
        ChatSummary(id: row["id"] as? String ?? "", title: database.cipher.open(row["title"] as? Data) ?? "Chat",
                    kind: ChatSummary.Kind(rawValue: row["kind"] as? String ?? "") ?? .voice,
                    pinned: (row["pinned"] as? Int ?? 0) == 1,
                    createdAt: Date(timeIntervalSince1970: row["created_at"] as? Double ?? 0),
                    updatedAt: Date(timeIntervalSince1970: row["updated_at"] as? Double ?? 0))
    }

    /// Today / Yesterday / This week / Older.
    static func group(for date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        if let weekAgo = calendar.date(byAdding: .day, value: -7, to: now), date > weekAgo { return "This week" }
        return "Older"
    }

    // MARK: Searching

    /// Chats whose title or any message contains `query` (decrypted on device).
    func search(_ query: String) -> [ChatSummary] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return chats }
        let all = (try? database.query("SELECT * FROM chats ORDER BY updated_at DESC")) ?? []
        var matches: [ChatSummary] = []
        for row in all {
            let chat = summary(row)
            if chat.title.lowercased().contains(needle) { matches.append(chat); continue }
            let messages = (try? database.query("SELECT text FROM messages WHERE chat_id = ?", [.text(chat.id)])) ?? []
            if messages.contains(where: { database.cipher.open($0["text"] as? Data)?.lowercased().contains(needle) == true }) {
                matches.append(chat)
            }
        }
        return matches
    }

    // MARK: Messages

    func messages(in chatID: String) -> [ChatMessage] {
        let rows = (try? database.query("SELECT * FROM messages WHERE chat_id = ? ORDER BY created_at", [.text(chatID)])) ?? []
        return rows.map { row in
            let id = row["id"] as? String ?? ""
            let extrasJSON = database.cipher.open(row["extras"] as? Data).flatMap { $0.data(using: .utf8) }
            let attachments = ((try? database.query("SELECT * FROM attachments WHERE message_id = ?", [.text(id)])) ?? []).map { attachment in
                ChatMessage.Attachment(id: attachment["id"] as? String ?? "", kind: .init(rawValue: attachment["kind"] as? String ?? "") ?? .file,
                                       path: database.cipher.open(attachment["path"] as? Data),
                                       thumbnail: database.cipher.open(attachment["thumbnail"] as? Data).flatMap { Data(base64Encoded: $0) })
            }
            return ChatMessage(id: id, chatID: chatID, createdAt: Date(timeIntervalSince1970: row["created_at"] as? Double ?? 0),
                               role: .init(rawValue: row["role"] as? String ?? "") ?? .assistant,
                               source: .init(rawValue: row["source"] as? String ?? "") ?? .voice,
                               text: database.cipher.open(row["text"] as? Data) ?? "",
                               extras: extrasJSON.flatMap { try? JSONDecoder().decode(ChatMessage.Extras.self, from: $0) } ?? .init(),
                               attachments: attachments)
        }
    }

    /// The chat new turns go into: the current one unless it's been quiet
    /// for 30 minutes.
    func activeChatID(kind: ChatSummary.Kind, firstText: String) -> String {
        if let currentChatID, let chat = chats.first(where: { $0.id == currentChatID }) ?? fetch(currentChatID),
           now().timeIntervalSince(chat.updatedAt) < Self.splitAfter {
            return currentChatID
        }
        return createChat(kind: kind, title: Self.title(from: firstText))
    }

    @discardableResult
    func newChat() -> String? {
        currentChatID = nil
        return nil
    }

    func select(_ chatID: String) { currentChatID = chatID }

    private func fetch(_ chatID: String) -> ChatSummary? {
        ((try? database.query("SELECT * FROM chats WHERE id = ?", [.text(chatID)])) ?? []).first.map(summary)
    }

    private func createChat(kind: ChatSummary.Kind, title: String) -> String {
        let id = UUID().uuidString
        let time = now().timeIntervalSince1970
        try? database.run("INSERT INTO chats (id, created_at, updated_at, kind, title) VALUES (?, ?, ?, ?, ?)",
                          [.text(id), .real(time), .real(time), .text(kind.rawValue), .blob(database.cipher.seal(title))])
        currentChatID = id
        reload()
        return id
    }

    /// A short title from the first thing said: up to six words.
    static func title(from text: String) -> String {
        let words = text.split(whereSeparator: \.isWhitespace).prefix(6).joined(separator: " ")
        let trimmed = words.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;: "))
        guard !trimmed.isEmpty else { return "New chat" }
        return trimmed.prefix(1).uppercased() + trimmed.dropFirst()
    }

    /// Saves one exchange: the user's words and Luno's answer.
    func recordTurn(question: String, source: ChatMessage.Source, answer: String, card: String?, chips: [String], screenshots: [Data],
                    into requestedChatID: String? = nil, explanation: ExplainRecord? = nil) {
        let kind: ChatSummary.Kind = source == .typed ? .typed : (source == .agent ? .agent : .voice)
        let chatID = requestedChatID ?? activeChatID(kind: kind, firstText: question)
        let time = now()
        insertMessage(chatID: chatID, role: .user, source: source, text: question, extras: .init(),
                      attachments: screenshots.map { (.screenshot, nil, $0) }, at: time)
        insertMessage(chatID: chatID, role: .assistant, source: source, text: answer,
                      extras: .init(chips: chips, card: card, explanation: explanation), attachments: [], at: time.addingTimeInterval(0.001))
        touch(chatID, at: time)
    }

    /// A task Luno did on the Mac: the request, what it said, and each action
    /// as a chip with small before/after screenshots (already shielded).
    func recordComputerTask(goal: String, source: ChatMessage.Source, answer: String, steps: [ComputerStepRecord],
                            thumbnails: [Int: (before: Data?, after: Data?)], into requestedChatID: String? = nil, isStatus: Bool = false) {
        let kind: ChatSummary.Kind = source == .typed ? .typed : .voice
        let chatID = requestedChatID ?? activeChatID(kind: kind, firstText: goal)
        let time = now()
        insertMessage(chatID: chatID, role: .user, source: source, text: goal, extras: .init(), attachments: [], at: time)
        var attachments: [(ChatMessage.Attachment.Kind, String?, Data?)] = []
        for step in steps {
            if let before = thumbnails[step.number]?.before { attachments.append((.step, "\(step.number):before", before)) }
            if let after = thumbnails[step.number]?.after { attachments.append((.step, "\(step.number):after", after)) }
        }
        let logs = steps.map { ChatMessage.StepLog(number: $0.number, summary: $0.summary, succeeded: $0.succeeded) }
        insertMessage(chatID: chatID, role: .assistant, source: source, text: answer,
                      extras: .init(chips: ["did \(steps.count) step\(steps.count == 1 ? "" : "s")"], steps: logs, isStatus: isStatus ? true : nil),
                      attachments: attachments, at: time.addingTimeInterval(0.001))
        touch(chatID, at: time)
    }

    /// A file Luno made for a request, shown with Open and Show in Finder.
    func recordFile(question: String, source: ChatMessage.Source, answer: String, file: URL, into requestedChatID: String? = nil) {
        let kind: ChatSummary.Kind = source == .typed ? .typed : .voice
        let chatID = requestedChatID ?? activeChatID(kind: kind, firstText: question)
        let time = now()
        insertMessage(chatID: chatID, role: .user, source: source, text: question, extras: .init(), attachments: [], at: time)
        insertMessage(chatID: chatID, role: .assistant, source: source, text: answer, extras: .init(chips: ["made \(file.pathExtension.uppercased())"], files: [file.path]),
                      attachments: [], at: time.addingTimeInterval(0.001))
        touch(chatID, at: time)
    }

    /// A finished helper job, with its files and report.
    func recordJob(title: String, summary: String, files: [URL], report: URL?) {
        let chatID = activeChatID(kind: .agent, firstText: title)
        let time = now()
        insertMessage(chatID: chatID, role: .assistant, source: .agent, text: summary.isEmpty ? "\(title) is done." : summary,
                      extras: .init(chips: ["helper: \(title)"], files: files.map(\.path), report: report?.path),
                      attachments: [], at: time)
        touch(chatID, at: time)
    }

    private func insertMessage(chatID: String, role: ChatMessage.Role, source: ChatMessage.Source, text: String,
                               extras: ChatMessage.Extras, attachments: [(ChatMessage.Attachment.Kind, String?, Data?)], at time: Date) {
        let id = UUID().uuidString
        let extrasText = (try? JSONEncoder().encode(extras)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        try? database.run("INSERT INTO messages (id, chat_id, created_at, role, source, text, extras) VALUES (?, ?, ?, ?, ?, ?, ?)",
                          [.text(id), .text(chatID), .real(time.timeIntervalSince1970), .text(role.rawValue), .text(source.rawValue),
                           .blob(database.cipher.seal(text)), .blob(database.cipher.seal(extrasText))])
        for (kind, path, thumbnail) in attachments {
            try? database.run("INSERT INTO attachments (id, message_id, kind, path, thumbnail) VALUES (?, ?, ?, ?, ?)",
                              [.text(UUID().uuidString), .text(id), .text(kind.rawValue),
                               .blob(path.map(database.cipher.seal)), .blob(thumbnail.map { database.cipher.seal($0.base64EncodedString()) })])
        }
    }

    private func touch(_ chatID: String, at time: Date) {
        try? database.run("UPDATE chats SET updated_at = ? WHERE id = ?", [.real(time.timeIntervalSince1970), .text(chatID)])
        currentChatID = chatID
        reload()
        revision += 1
    }

    // MARK: Context for the brain and memory

    struct Exchange: Equatable {
        let question: String
        let answer: String
        let at: Date
    }

    /// Question/answer pairs in a chat, oldest first.
    func exchanges(in chatID: String) -> [Exchange] {
        var result: [Exchange] = []
        var pendingQuestion: (String, Date)?
        for message in messages(in: chatID) {
            switch message.role {
            case .user: pendingQuestion = (message.text, message.createdAt)
            case .assistant:
                // Stops and cancels are UI events: the model never reads them.
                if message.extras.isStatus == true {
                    pendingQuestion = nil
                    continue
                }
                let answer = message.extras.card.map { message.text + "\n" + $0 } ?? message.text
                result.append(Exchange(question: pendingQuestion?.0 ?? "", answer: answer, at: pendingQuestion?.1 ?? message.createdAt))
                pendingQuestion = nil
            }
        }
        return result
    }

    func summary(of chatID: String) -> (text: String, through: Date)? {
        guard let row = ((try? database.query("SELECT summary, summarized_through FROM chats WHERE id = ?", [.text(chatID)])) ?? []).first,
              let text = database.cipher.open(row["summary"] as? Data), !text.isEmpty else { return nil }
        return (text, Date(timeIntervalSince1970: row["summarized_through"] as? Double ?? 0))
    }

    func setSummary(_ text: String, of chatID: String, through: Date) {
        try? database.run("UPDATE chats SET summary = ?, summarized_through = ? WHERE id = ?",
                          [.blob(database.cipher.seal(text)), .real(through.timeIntervalSince1970), .text(chatID)])
    }

    /// Chats that have gone quiet and haven't had their facts extracted.
    func chatsReadyForMemory(idleFor interval: TimeInterval = ChatStore.splitAfter) -> [String] {
        let cutoff = now().timeIntervalSince1970 - interval
        return ((try? database.query("SELECT id FROM chats WHERE memory_extracted = 0 AND updated_at < ? ORDER BY updated_at LIMIT 5",
                                     [.real(cutoff)])) ?? []).compactMap { $0["id"] as? String }
    }

    func markMemoryExtracted(_ chatID: String) {
        try? database.run("UPDATE chats SET memory_extracted = 1 WHERE id = ?", [.text(chatID)])
    }

    /// The chat before the current one (for "continue what we did yesterday").
    func previousChat(before chatID: String?) -> ChatSummary? {
        let rows = (try? database.query("SELECT * FROM chats ORDER BY updated_at DESC LIMIT 3")) ?? []
        return rows.map(summary).first { $0.id != chatID }
    }

    // MARK: Editing

    func rename(_ chatID: String, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        try? database.run("UPDATE chats SET title = ? WHERE id = ?", [.blob(database.cipher.seal(trimmed)), .text(chatID)])
        reload()
    }

    func togglePin(_ chatID: String) {
        try? database.run("UPDATE chats SET pinned = 1 - pinned WHERE id = ?", [.text(chatID)])
        reload()
    }

    func delete(_ chatID: String) {
        try? database.run("DELETE FROM chats WHERE id = ?", [.text(chatID)])
        if currentChatID == chatID { currentChatID = nil }
        reload()
        revision += 1
    }
}
