//
//  LunoDatabase.swift
//  Luno
//
//  Luno's local store: ~/Library/Application Support/Luno/luno.db (SQLite,
//  built into macOS; no third-party code). Every piece of user text (chat
//  titles, messages, memories, ideas, file paths) is sealed with AES-GCM
//  under a 256-bit key kept in the Keychain, so the file alone reveals
//  nothing but ids, kinds and times.
//
//  Tables: chats, messages, attachments, memories, ideas, jobs.
//

import CryptoKit
import Foundation
import SQLite3

/// Seals and opens text with the database key.
nonisolated struct DatabaseCipher: Sendable {
    let key: SymmetricKey

    /// The Keychain key, created on first use.
    @MainActor static func keychainKey(store: KeychainStore = KeychainStore(service: "in.luno.app.database"), account: String = "luno.db") throws -> SymmetricKey {
        if let data = try store.readData(forAccount: account), data.count == 32 { return SymmetricKey(data: data) }
        let key = SymmetricKey(size: .bits256)
        try store.saveData(key.withUnsafeBytes { Data($0) }, forAccount: account)
        return key
    }

    func seal(_ text: String) -> Data {
        // AES-GCM output: nonce + ciphertext + tag. Never fails for a valid key.
        (try? AES.GCM.seal(Data(text.utf8), using: key).combined) ?? Data()
    }

    func open(_ data: Data?) -> String? {
        guard let data, !data.isEmpty, let box = try? AES.GCM.SealedBox(combined: data),
              let plain = try? AES.GCM.open(box, using: key) else { return nil }
        return String(data: plain, encoding: .utf8)
    }
}

enum DatabaseError: Error, LocalizedError {
    case open(String)
    case statement(String)

    var errorDescription: String? {
        switch self {
        case .open(let message): "Couldn't open Luno's database: \(message)"
        case .statement(let message): "Database error: \(message)"
        }
    }
}

/// A thin SQLite wrapper, used only on the main actor.
@MainActor
final class LunoDatabase {
    nonisolated(unsafe) private var handle: OpaquePointer?
    let cipher: DatabaseCipher
    let url: URL

    static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Luno/luno.db")
    }

    init(url: URL = LunoDatabase.defaultURL, cipher: DatabaseCipher) throws {
        self.url = url
        self.cipher = cipher
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open_v2(url.path, &handle, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nil) == SQLITE_OK else {
            throw DatabaseError.open(String(cString: sqlite3_errmsg(handle)))
        }
        // Only this user can read the file.
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        try execute("PRAGMA journal_mode = WAL")
        try execute("PRAGMA foreign_keys = ON")
        try migrate()
    }

    deinit { sqlite3_close_v2(handle) }

    // MARK: Schema

    private func migrate() throws {
        let version = try scalarInt("PRAGMA user_version") ?? 0
        if version < 1 {
            try execute("""
            CREATE TABLE IF NOT EXISTS chats (
                id TEXT PRIMARY KEY, created_at REAL NOT NULL, updated_at REAL NOT NULL,
                kind TEXT NOT NULL, pinned INTEGER NOT NULL DEFAULT 0,
                title BLOB, summary BLOB, summarized_through REAL NOT NULL DEFAULT 0, memory_extracted INTEGER NOT NULL DEFAULT 0);
            CREATE INDEX IF NOT EXISTS chats_updated ON chats(pinned DESC, updated_at DESC);
            CREATE TABLE IF NOT EXISTS messages (
                id TEXT PRIMARY KEY, chat_id TEXT NOT NULL REFERENCES chats(id) ON DELETE CASCADE,
                created_at REAL NOT NULL, role TEXT NOT NULL, source TEXT NOT NULL,
                text BLOB, extras BLOB);
            CREATE INDEX IF NOT EXISTS messages_chat ON messages(chat_id, created_at);
            CREATE TABLE IF NOT EXISTS attachments (
                id TEXT PRIMARY KEY, message_id TEXT NOT NULL REFERENCES messages(id) ON DELETE CASCADE,
                kind TEXT NOT NULL, path BLOB, thumbnail BLOB);
            CREATE TABLE IF NOT EXISTS memories (
                id TEXT PRIMARY KEY, created_at REAL NOT NULL, updated_at REAL NOT NULL,
                text BLOB NOT NULL, source_chat_id TEXT, embedding BLOB);
            CREATE TABLE IF NOT EXISTS ideas (
                id TEXT PRIMARY KEY, created_at REAL NOT NULL, app TEXT NOT NULL, kind TEXT NOT NULL,
                text BLOB NOT NULL, task BLOB, status TEXT NOT NULL DEFAULT 'new');
            CREATE TABLE IF NOT EXISTS jobs (
                id TEXT PRIMARY KEY, chat_id TEXT, created_at REAL NOT NULL, helper TEXT NOT NULL,
                status TEXT NOT NULL, title BLOB, folder BLOB);
            PRAGMA user_version = 1;
            """)
        }
    }

    // MARK: Running SQL

    func execute(_ sql: String) throws {
        var error: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &error) == SQLITE_OK else {
            let message = error.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(error)
            throw DatabaseError.statement(message)
        }
    }

    enum Value {
        case text(String)
        case real(Double)
        case int(Int)
        case blob(Data?)
        case null
    }

    func run(_ sql: String, _ values: [Value] = []) throws {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        guard sqlite3_step(statement) == SQLITE_DONE else { throw DatabaseError.statement(String(cString: sqlite3_errmsg(handle))) }
    }

    /// Rows as column-name → value dictionaries.
    func query(_ sql: String, _ values: [Value] = []) throws -> [[String: Any]] {
        let statement = try prepare(sql, values)
        defer { sqlite3_finalize(statement) }
        var rows: [[String: Any]] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            var row: [String: Any] = [:]
            for column in 0..<sqlite3_column_count(statement) {
                let name = String(cString: sqlite3_column_name(statement, column))
                switch sqlite3_column_type(statement, column) {
                case SQLITE_INTEGER: row[name] = Int(sqlite3_column_int64(statement, column))
                case SQLITE_FLOAT: row[name] = sqlite3_column_double(statement, column)
                case SQLITE_TEXT: row[name] = String(cString: sqlite3_column_text(statement, column))
                case SQLITE_BLOB:
                    let count = Int(sqlite3_column_bytes(statement, column))
                    row[name] = count == 0 ? Data() : Data(bytes: sqlite3_column_blob(statement, column), count: count)
                default: break
                }
            }
            rows.append(row)
        }
        return rows
    }

    func scalarInt(_ sql: String, _ values: [Value] = []) throws -> Int? {
        try query(sql, values).first?.values.first as? Int
    }

    func transaction(_ body: () throws -> Void) throws {
        try execute("BEGIN")
        do { try body(); try execute("COMMIT") } catch { try? execute("ROLLBACK"); throw error }
    }

    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    private func prepare(_ sql: String, _ values: [Value]) throws -> OpaquePointer? {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK else {
            throw DatabaseError.statement(String(cString: sqlite3_errmsg(handle)))
        }
        for (index, value) in values.enumerated() {
            let position = Int32(index + 1)
            switch value {
            case .text(let text): sqlite3_bind_text(statement, position, text, -1, Self.transient)
            case .real(let number): sqlite3_bind_double(statement, position, number)
            case .int(let number): sqlite3_bind_int64(statement, position, Int64(number))
            case .blob(let data?):
                _ = data.withUnsafeBytes { sqlite3_bind_blob(statement, position, $0.baseAddress, Int32(data.count), Self.transient) }
            case .blob(nil), .null: sqlite3_bind_null(statement, position)
            }
        }
        return statement
    }

    /// Wipes every table (Settings → Memory → Delete everything, and tests).
    func deleteEverything() throws {
        try transaction {
            for table in ["attachments", "messages", "chats", "memories", "ideas", "jobs"] { try execute("DELETE FROM \(table)") }
        }
        try execute("VACUUM")
    }
}
