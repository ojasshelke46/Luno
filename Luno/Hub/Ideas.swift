//
//  Ideas.swift
//  Luno
//
//  Today's ideas on the hub's Home: once each morning a quiet helper reads
//  only the user's connected apps (through Composio) and what Luno
//  remembers, and suggests a few things Luno could take off their plate.
//  Ideas live in luno.db; the user can do one, dismiss it, or never see that
//  kind again. Without connected apps, three starter ideas show instead.
//

import Combine
import Foundation

struct Idea: Identifiable, Equatable, Codable {
    var id: String = UUID().uuidString
    /// Where it came from: gmail, googlecalendar, notion, github, linear, or luno.
    var app: String
    /// A category ("gmail-reply", "calendar-prep") for "never suggest this kind".
    var kind: String
    /// One line for the card.
    var text: String
    /// What the helper does on "Do it"; "luno:…" tasks are handled inside Luno.
    var task: String

    enum CodingKeys: String, CodingKey { case app, kind, text = "suggestion", task }

    init(app: String, kind: String, text: String, task: String) {
        self.app = app; self.kind = kind; self.text = text; self.task = task
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        app = (try? container.decode(String.self, forKey: .app))?.lowercased() ?? "luno"
        text = try container.decode(String.self, forKey: .text)
        task = (try? container.decode(String.self, forKey: .task)) ?? text
        kind = (try? container.decode(String.self, forKey: .kind)) ?? app
    }

    static let starters: [Idea] = [
        Idea(app: "luno", kind: "starter-connect", text: "Connect Gmail and I'll sum up your unread mail every morning", task: "luno:connections"),
        Idea(app: "luno", kind: "starter-lesson", text: "Learn Git in a few steps, with me pointing at every click", task: "luno:lesson"),
        Idea(app: "luno", kind: "starter-research", text: "Make a one-page PDF comparing 3 laptops under ₹80,000", task: "Make a one page PDF comparing 3 laptops under 80k"),
    ]
}

@MainActor
final class IdeaStore: ObservableObject {
    @Published private(set) var ideas: [Idea] = []
    let database: LunoDatabase
    private let defaults: UserDefaults
    var now: () -> Date = Date.init

    init(database: LunoDatabase, defaults: UserDefaults = .standard) {
        self.database = database
        self.defaults = defaults
        reload()
    }

    var blockedKinds: Set<String> { Set(defaults.stringArray(forKey: "ideaKindsBlocked") ?? []) }

    /// Today's ideas that are still open.
    func reload() {
        let startOfDay = Calendar.current.startOfDay(for: now()).timeIntervalSince1970
        let rows = (try? database.query("SELECT * FROM ideas WHERE status = 'new' AND created_at >= ? ORDER BY created_at", [.real(startOfDay)])) ?? []
        let blocked = blockedKinds
        ideas = rows.compactMap { row in
            guard let text = database.cipher.open(row["text"] as? Data), let kind = row["kind"] as? String, !blocked.contains(kind) else { return nil }
            var idea = Idea(app: row["app"] as? String ?? "luno", kind: kind, text: text, task: database.cipher.open(row["task"] as? Data) ?? text)
            idea.id = row["id"] as? String ?? idea.id
            return idea
        }
    }

    /// Replaces today's open ideas.
    func setToday(_ newIdeas: [Idea]) {
        let startOfDay = Calendar.current.startOfDay(for: now()).timeIntervalSince1970
        try? database.run("DELETE FROM ideas WHERE status = 'new' AND created_at >= ?", [.real(startOfDay)])
        let blocked = blockedKinds
        for idea in newIdeas where !blocked.contains(idea.kind) {
            try? database.run("INSERT INTO ideas (id, created_at, app, kind, text, task, status) VALUES (?, ?, ?, ?, ?, ?, 'new')",
                              [.text(idea.id), .real(now().timeIntervalSince1970), .text(idea.app), .text(idea.kind),
                               .blob(database.cipher.seal(idea.text)), .blob(database.cipher.seal(idea.task))])
        }
        defaults.set(Self.dayStamp(now()), forKey: "ideasGeneratedDay")
        reload()
    }

    var generatedToday: Bool { defaults.string(forKey: "ideasGeneratedDay") == Self.dayStamp(now()) }

    static func dayStamp(_ date: Date) -> String {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return "\(parts.year ?? 0)-\(parts.month ?? 0)-\(parts.day ?? 0)"
    }

    func mark(_ id: String, as status: String) {
        try? database.run("UPDATE ideas SET status = ? WHERE id = ?", [.text(status), .text(id)])
        reload()
    }

    func dismiss(_ id: String) { mark(id, as: "dismissed") }
    func done(_ id: String) { mark(id, as: "done") }

    func neverSuggest(kindOf id: String) {
        guard let idea = ideas.first(where: { $0.id == id }) else { return }
        defaults.set(Array(blockedKinds.union([idea.kind])), forKey: "ideaKindsBlocked")
        mark(id, as: "dismissed")
    }
}

/// Makes today's ideas once each morning.
@MainActor
final class IdeasService {
    let store: IdeaStore
    var connectedApps: () -> [String] = { [] }
    var rememberedFacts: () -> [String] = { [] }
    /// Starts a quiet helper job and returns its id.
    var startQuietJob: (String) -> String? = { _ in nil }
    private(set) var pendingJobID: String?
    private var timer: Timer?
    /// Ideas are made after this hour of the day.
    static let morningHour = 6

    init(store: IdeaStore) { self.store = store }

    func start(firstCheckAfter delay: Duration = .seconds(90)) {
        // Give app connections time to load, so a connected Gmail isn't
        // mistaken for "no apps" on the first check of the day.
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            self?.refreshIfNeeded()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshIfNeeded() }
        }
    }

    func stop() { timer?.invalidate() }

    func refreshIfNeeded() {
        guard !store.generatedToday, pendingJobID == nil,
              Calendar.current.component(.hour, from: store.now()) >= Self.morningHour else { return }
        generate()
    }

    func generate() {
        let apps = connectedApps()
        guard !apps.isEmpty else {
            store.setToday(Idea.starters)
            return
        }
        pendingJobID = startQuietJob(Self.prompt(apps: apps, facts: rememberedFacts()))
        if pendingJobID == nil { store.setToday(Idea.starters) }
    }

    /// The quiet job finished: turn its reply into ideas.
    func receive(jobID: String, replies: [String]) {
        guard jobID == pendingJobID else { return }
        pendingJobID = nil
        // The final message usually ends with the JSON; the report is a fallback.
        let ideas = replies.lazy.map(Self.parse).first { !$0.isEmpty } ?? []
        store.setToday(ideas.isEmpty ? Idea.starters : Array(ideas.prefix(5)))
    }

    static func prompt(apps: [String], facts: [String]) -> String {
        """
        Make today's ideas for the user. Read ONLY their connected apps (\(apps.joined(separator: ", "))) through the luno_apps tools: \
        unread or flagged mail, today's and tomorrow's calendar, open issues and pull requests, recent pages. Do not send, create, change \
        or delete anything; only read. Then suggest up to 5 concrete things Luno could take off their plate today, each doable by a helper \
        (draft replies, prepare for a meeting, summarise a thread, triage issues).
        \(facts.isEmpty ? "" : "What Luno knows about the user:\n" + facts.map { "- \($0)" }.joined(separator: "\n") + "\n")
        Do not write any files. End your reply with only a JSON array, each item: \
        {"app": "gmail|googlecalendar|notion|github|linear", "kind": "a short category like gmail-reply", \
        "suggestion": "one friendly line, under 90 characters", "task": "the full instruction for a helper"}.
        """
    }

    /// The JSON array at the end of a helper's reply.
    static func parse(_ reply: String) -> [Idea] {
        guard let start = reply.firstIndex(of: "["), let end = reply.lastIndex(of: "]"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              let ideas = try? JSONDecoder().decode([Idea].self, from: data) else { return [] }
        return ideas.filter { !$0.text.isEmpty && $0.text.count <= 140 }
    }
}
