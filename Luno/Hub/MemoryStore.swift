//
//  MemoryStore.swift
//  Luno
//
//  Long-term memory: short facts the user stated ("My name is Ojas", "I
//  prefer short answers"), each linked to the chat it came from, sealed in
//  luno.db and recalled on device with Apple's sentence embeddings. Some
//  things are never stored (see MemoryFilter).
//

import Combine
import Foundation
import NaturalLanguage

struct Memory: Identifiable, Equatable {
    let id: String
    var text: String
    let createdAt: Date
    var updatedAt: Date
    let sourceChatID: String?
}

/// What may never become a memory.
nonisolated enum MemoryFilter {
    static let secretWords = ["password", "passcode", "otp", "one time code", "one-time code", " pin ", " pins ", "cvv", "cvc",
                              "card number", "account number", "ifsc", "aadhaar", "aadhar", "pan card", "pan number",
                              "passport", "ssn", "social security", "upi pin", "bank account", "routing number", "secret key", "api key"]
    static let healthWords = ["diagnos", "disease", "medication", "medicine", "prescri", "therapy", "therapist", "depress", "anxiety",
                              "diabet", "cancer", "pregnan", "hiv", "blood pressure", "mental health", "disorder", "surgery", "symptom", "illness"]

    /// Whether `fact` may be stored. `explicit` means the user said
    /// "remember …", which allows health details (never secrets).
    static func allows(_ fact: String, explicit: Bool = false) -> Bool {
        let text = fact.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3, text.count <= 240 else { return false }
        let lowered = " " + text.lowercased() + " "
        // Anything the privacy shield redacted, or would redact.
        if lowered.contains("[redacted") || lowered.contains("[private") || lowered.contains("•••") || !SensitiveText.ranges(in: text).isEmpty { return false }
        if secretWords.contains(where: lowered.contains) { return false }
        // Long digit runs: card, bank, ID and account numbers.
        let digitsOnly = text.replacingOccurrences(of: "[\\s-]", with: "", options: .regularExpression)
        if digitsOnly.range(of: "\\d{8,}", options: .regularExpression) != nil { return false }
        // PAN-style IDs (ABCDE1234F).
        if text.range(of: "\\b[A-Z]{5}[0-9]{4}[A-Z]\\b", options: .regularExpression) != nil { return false }
        if !explicit && healthWords.contains(where: lowered.contains) { return false }
        return true
    }
}

/// On-device sentence vectors (no network).
nonisolated enum MemoryEmbedding {
    static func vector(_ text: String) -> [Float]? {
        guard let embedding = NLEmbedding.sentenceEmbedding(for: .english),
              let vector = embedding.vector(for: text.lowercased()) else { return nil }
        return vector.map(Float.init)
    }

    static func cosine(_ a: [Float], _ b: [Float]) -> Float {
        guard a.count == b.count, !a.isEmpty else { return 0 }
        var dot: Float = 0, normA: Float = 0, normB: Float = 0
        for index in a.indices { dot += a[index] * b[index]; normA += a[index] * a[index]; normB += b[index] * b[index] }
        return normA > 0 && normB > 0 ? dot / (normA.squareRoot() * normB.squareRoot()) : 0
    }

    /// Word overlap, for when embeddings are unavailable (or the text isn't English).
    static func overlap(_ query: String, _ text: String) -> Float {
        let stop: Set<String> = ["the", "a", "an", "i", "my", "me", "you", "your", "is", "am", "are", "what", "did", "do", "about", "to", "of", "in", "and", "that", "it", "tell", "told"]
        // Light stemming so "study" meets "studies" and "build" meets "building".
        func stem(_ word: String) -> String {
            for (suffix, replacement) in [("ies", "y"), ("ing", ""), ("ed", ""), ("es", ""), ("s", "")] where word.count > suffix.count + 2 && word.hasSuffix(suffix) {
                return String(word.dropLast(suffix.count)) + replacement
            }
            return word
        }
        func words(_ string: String) -> Set<String> {
            Set(string.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 1 && !stop.contains($0) }.map(stem))
        }
        let queryWords = words(query), textWords = words(text)
        guard !queryWords.isEmpty, !textWords.isEmpty else { return 0 }
        return Float(queryWords.intersection(textWords).count) / Float(queryWords.count)
    }

    static func encode(_ vector: [Float]) -> Data { vector.withUnsafeBufferPointer { Data(buffer: $0) } }
    static func decode(_ data: Data) -> [Float] {
        data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }
}

/// "remember that…", "forget that…", "what do you remember about me?"
nonisolated enum MemoryCommand: Equatable {
    case remember(String)
    case forget(String)
    case list

    static func parse(_ transcript: String) -> MemoryCommand? {
        let text = transcript.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        let lowered = text.lowercased()
        for lead in ["luno, ", "luno ", "hey luno, ", "hey luno "] where lowered.hasPrefix(lead) {
            return parse(String(text.dropFirst(lead.count)))
        }
        if ["what do you remember about me", "what do you know about me", "what have you remembered", "what do you remember"].contains(lowered) { return .list }
        for prefix in ["remember that ", "please remember that ", "remember this: ", "remember: ", "remember "] where lowered.hasPrefix(prefix) {
            let fact = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return fact.count >= 3 ? .remember(fact) : nil
        }
        for prefix in ["forget that ", "forget about ", "forget "] where lowered.hasPrefix(prefix) {
            let fact = String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
            return fact.count >= 3 ? .forget(fact) : nil
        }
        return nil
    }
}

@MainActor
final class MemoryStore: ObservableObject {
    @Published private(set) var memories: [Memory] = []
    @Published var isPaused = UserDefaults.standard.bool(forKey: "memoryPaused") {
        didSet { UserDefaults.standard.set(isPaused, forKey: "memoryPaused") }
    }
    let database: LunoDatabase
    private var vectors: [String: [Float]] = [:]
    var now: () -> Date = Date.init

    init(database: LunoDatabase) {
        self.database = database
        reload()
    }

    func reload() {
        let rows = (try? database.query("SELECT * FROM memories ORDER BY updated_at DESC")) ?? []
        memories = rows.compactMap { row in
            guard let id = row["id"] as? String, let text = database.cipher.open(row["text"] as? Data) else { return nil }
            if let data = row["embedding"] as? Data, !data.isEmpty { vectors[id] = MemoryEmbedding.decode(data) }
            return Memory(id: id, text: text, createdAt: Date(timeIntervalSince1970: row["created_at"] as? Double ?? 0),
                          updatedAt: Date(timeIntervalSince1970: row["updated_at"] as? Double ?? 0), sourceChatID: row["source_chat_id"] as? String)
        }
    }

    /// Saves a fact unless it's filtered out, a near-duplicate, or memory is paused.
    @discardableResult
    func add(_ text: String, sourceChatID: String?, explicit: Bool = false) -> Memory? {
        let fact = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !isPaused, MemoryFilter.allows(fact, explicit: explicit), !isDuplicate(fact) else { return nil }
        let id = UUID().uuidString
        let time = now().timeIntervalSince1970
        let vector = MemoryEmbedding.vector(fact)
        try? database.run("INSERT INTO memories (id, created_at, updated_at, text, source_chat_id, embedding) VALUES (?, ?, ?, ?, ?, ?)",
                          [.text(id), .real(time), .real(time), .blob(database.cipher.seal(fact)),
                           sourceChatID.map { .text($0) } ?? .null, .blob(vector.map(MemoryEmbedding.encode))])
        reload()
        return memories.first { $0.id == id }
    }

    func isDuplicate(_ fact: String) -> Bool {
        let lowered = fact.lowercased()
        if memories.contains(where: { $0.text.lowercased() == lowered }) { return true }
        guard let vector = MemoryEmbedding.vector(fact) else { return false }
        return vectors.values.contains { MemoryEmbedding.cosine($0, vector) > 0.93 }
    }

    func update(_ id: String, text: String) {
        let fact = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard MemoryFilter.allows(fact, explicit: true) else { return }
        try? database.run("UPDATE memories SET text = ?, updated_at = ?, embedding = ? WHERE id = ?",
                          [.blob(database.cipher.seal(fact)), .real(now().timeIntervalSince1970),
                           .blob(MemoryEmbedding.vector(fact).map(MemoryEmbedding.encode)), .text(id)])
        reload()
    }

    func delete(_ id: String) {
        try? database.run("DELETE FROM memories WHERE id = ?", [.text(id)])
        vectors[id] = nil
        reload()
    }

    func deleteAll() {
        try? database.run("DELETE FROM memories")
        vectors = [:]
        reload()
    }

    func search(_ query: String) -> [Memory] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        return needle.isEmpty ? memories : memories.filter { $0.text.lowercased().contains(needle) }
    }

    /// The memories most related to `query`, best first.
    func recall(for query: String, limit: Int = 8, minimumScore: Float = 0.32) -> [Memory] {
        let queryVector = MemoryEmbedding.vector(query)
        let scored: [(Memory, Float)] = memories.map { memory in
            let semantic = queryVector.flatMap { query in vectors[memory.id].map { MemoryEmbedding.cosine(query, $0) } } ?? 0
            return (memory, max(semantic, MemoryEmbedding.overlap(query, memory.text)))
        }
        return scored.filter { $0.1 >= minimumScore }.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    /// The memory "forget that …" most likely means.
    func bestMatch(for text: String) -> Memory? {
        recall(for: text, limit: 1, minimumScore: 0.4).first
    }
}
