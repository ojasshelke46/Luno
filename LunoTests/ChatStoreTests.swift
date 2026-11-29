//
//  ChatStoreTests.swift
//  LunoTests
//
//  Chat history: the 30-minute split, titles, encryption at rest, search,
//  pinning, paging and deleting.
//

import CryptoKit
import Foundation
import Testing
@testable import Luno

@MainActor
struct ChatStoreTests {
    func makeStore() throws -> (ChatStore, URL) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-test-\(UUID().uuidString).db")
        let database = try LunoDatabase(url: url, cipher: DatabaseCipher(key: SymmetricKey(size: .bits256)))
        return (ChatStore(database: database), url)
    }

    @Test func turnsWithinThirtyMinutesShareAChat() throws {
        let (store, _) = try makeStore()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        store.now = { clock }
        store.recordTurn(question: "what's on my screen", source: .voice, answer: "A Figma file.", card: nil, chips: [], screenshots: [])
        let first = try #require(store.currentChatID)
        clock += 29 * 60
        store.recordTurn(question: "and the left panel?", source: .voice, answer: "Layers.", card: nil, chips: ["pointed at Layers"], screenshots: [])
        #expect(store.currentChatID == first)
        #expect(store.messages(in: first).count == 4)
        clock += 31 * 60
        store.recordTurn(question: "new topic: dark mode", source: .typed, answer: "Settings, Appearance.", card: nil, chips: [], screenshots: [])
        #expect(store.currentChatID != first)
        #expect(store.chats.count == 2)
        #expect(store.chats.first?.title == "New topic: dark mode")
        #expect(store.chats.first?.kind == .typed)
    }

    @Test func newChatStartsFreshAndTitlesAreShort() throws {
        let (store, _) = try makeStore()
        store.recordTurn(question: "one", source: .voice, answer: "a", card: nil, chips: [], screenshots: [])
        let first = store.currentChatID
        store.newChat()
        store.recordTurn(question: "compare these three laptops under eighty thousand rupees please", source: .voice, answer: "b",
                         card: "| A | B |\n|---|---|\n| 1 | 2 |", chips: [], screenshots: [])
        #expect(store.currentChatID != first)
        #expect(store.chats.first?.title == "Compare these three laptops under eighty")
        let answer = try #require(store.messages(in: store.currentChatID!).last)
        #expect(answer.extras.card?.contains("| A | B |") == true)
    }

    @Test func textIsEncryptedOnDisk() throws {
        let (store, url) = try makeStore()
        store.recordTurn(question: "my secret plan for the OJT demo", source: .typed, answer: "Rehearse twice.", card: nil, chips: [], screenshots: [])
        let raw = try Data(contentsOf: url) + ((try? Data(contentsOf: URL(fileURLWithPath: url.path + "-wal"))) ?? Data())
        #expect(raw.range(of: Data("secret plan".utf8)) == nil)
        #expect(raw.range(of: Data("Rehearse".utf8)) == nil)
        #expect(store.search("rehearse").count == 1)
        #expect(store.search("nothing like this").isEmpty)
    }

    @Test func pinRenameDeleteAndPaging() throws {
        let (store, _) = try makeStore()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        store.now = { clock }
        for index in 0..<130 {
            store.newChat()
            store.recordTurn(question: "question \(index)", source: .voice, answer: "answer", card: nil, chips: [], screenshots: [])
            clock += 60
        }
        #expect(store.chats.count == ChatStore.pageSize && store.hasMore)
        store.loadMore()
        #expect(store.chats.count == 2 * ChatStore.pageSize)
        store.loadMore()
        #expect(store.chats.count == 130 && !store.hasMore)
        let oldest = store.chats.last!
        store.togglePin(oldest.id)
        #expect(store.chats.first?.id == oldest.id && store.chats.first?.pinned == true)
        store.rename(oldest.id, to: "OJT notes")
        #expect(store.chats.first?.title == "OJT notes")
        store.delete(oldest.id)
        #expect(!store.chats.contains { $0.id == oldest.id })
        #expect(store.messages(in: oldest.id).isEmpty)
    }

    @Test func groupsByDay() {
        let calendar = Calendar(identifier: .gregorian)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        #expect(ChatStore.group(for: now.addingTimeInterval(-3600), now: now, calendar: calendar) == "Today")
        #expect(ChatStore.group(for: now.addingTimeInterval(-86_400), now: now, calendar: calendar) == "Yesterday")
        #expect(ChatStore.group(for: now.addingTimeInterval(-4 * 86_400), now: now, calendar: calendar) == "This week")
        #expect(ChatStore.group(for: now.addingTimeInterval(-30 * 86_400), now: now, calendar: calendar) == "Older")
    }

    @Test func historySurvivesARestart() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-test-\(UUID().uuidString).db")
        let key = SymmetricKey(size: .bits256)
        do {
            let store = ChatStore(database: try LunoDatabase(url: url, cipher: DatabaseCipher(key: key)))
            store.recordTurn(question: "remember this chat", source: .voice, answer: "Saved.", card: nil, chips: [], screenshots: [Data([0xFF, 0xD8])])
        }
        let reopened = ChatStore(database: try LunoDatabase(url: url, cipher: DatabaseCipher(key: key)))
        let chat = try #require(reopened.chats.first)
        let messages = reopened.messages(in: chat.id)
        #expect(messages.first?.text == "remember this chat" && messages.first?.attachments.first?.thumbnail == Data([0xFF, 0xD8]))
        // The wrong key opens nothing.
        let stranger = ChatStore(database: try LunoDatabase(url: url, cipher: DatabaseCipher(key: SymmetricKey(size: .bits256))))
        #expect(stranger.messages(in: chat.id).first?.text == "")
    }
}
