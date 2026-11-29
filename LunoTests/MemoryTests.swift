//
//  MemoryTests.swift
//  LunoTests
//
//  The never-store list, voice commands, recall ranking, extraction, the
//  rolling summary and "continue what we did yesterday".
//

import CryptoKit
import Foundation
import Testing
@testable import Luno

@MainActor
struct MemoryTests {
    func makeStores() throws -> (ChatStore, MemoryStore) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-memory-\(UUID().uuidString).db")
        let database = try LunoDatabase(url: url, cipher: DatabaseCipher(key: SymmetricKey(size: .bits256)))
        UserDefaults.standard.set(false, forKey: "memoryPaused")
        return (ChatStore(database: database), MemoryStore(database: database))
    }

    @Test func neverStoresSecretsIdsOrHealth() {
        #expect(MemoryFilter.allows("Name is Ojas"))
        #expect(MemoryFilter.allows("Studies at Polaris School of Technology"))
        #expect(MemoryFilter.allows("Prefers short answers"))
        #expect(MemoryFilter.allows("Likes spinning classes on Sundays"))
        #expect(!MemoryFilter.allows("Gmail password is hunter2"))
        #expect(!MemoryFilter.allows("OTP is 482913"))
        #expect(!MemoryFilter.allows("Card 4111 1111 1111 1111"))
        #expect(!MemoryFilter.allows("Bank account number 001234567890"))
        #expect(!MemoryFilter.allows("PAN is ABCDE1234F"))
        #expect(!MemoryFilter.allows("Aadhaar ends with 1234 5678 9012"))
        #expect(!MemoryFilter.allows("Phone PIN is 1234"))
        #expect(!MemoryFilter.allows("Was diagnosed with diabetes"))
        #expect(MemoryFilter.allows("Was diagnosed with diabetes", explicit: true))
        #expect(!MemoryFilter.allows("Was diagnosed with ●●● [redacted]", explicit: true))
        #expect(!MemoryFilter.allows("hi"))
    }

    @Test func parsesMemoryCommands() {
        #expect(MemoryCommand.parse("Remember that I prefer short answers.") == .remember("I prefer short answers"))
        #expect(MemoryCommand.parse("Luno, forget that I study at Polaris") == .forget("I study at Polaris"))
        #expect(MemoryCommand.parse("What do you remember about me?") == .list)
        #expect(MemoryCommand.parse("Can you remember what this button does") == nil)
        #expect(MemoryCommand.parse("what's on my screen") == nil)
    }

    @Test func parsesFactsOutOfRepliesWithTags() {
        #expect(MemoryService.parseFacts("[POINT:none] [\"Name is Ojas\", \"Is building Luno\"]") == ["Name is Ojas", "Is building Luno"])
        #expect(MemoryService.parseFacts("[POINT:none] []").isEmpty)
        #expect(MemoryService.parseFacts("[POINT:none] Sorry, nothing here.").isEmpty)
    }

    @Test func recallRanksRelatedFactsFirst() throws {
        let (_, memories) = try makeStores()
        memories.add("Name is Ojas", sourceChatID: nil)
        memories.add("Studies at Polaris School of Technology", sourceChatID: nil)
        memories.add("Is building Luno, a macOS menu bar assistant", sourceChatID: nil)
        memories.add("Prefers short answers", sourceChatID: nil)
        #expect(memories.memories.count == 4)
        #expect(memories.recall(for: "where do I study?").first?.text.contains("Polaris") == true)
        #expect(memories.recall(for: "what's my name").first?.text == "Name is Ojas")
        #expect(memories.recall(for: "tell me about the app I'm building").first?.text.contains("Luno") == true)
        #expect(memories.add("name is ojas", sourceChatID: nil) == nil)  // duplicate
        #expect(memories.add("Password is hunter2", sourceChatID: nil) == nil)
        memories.isPaused = true
        #expect(memories.add("Likes chai", sourceChatID: nil) == nil)
        memories.isPaused = false
    }

    @Test func extractsFactsFromQuietChatsThroughTheFilter() async throws {
        let (chats, memories) = try makeStores()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        chats.now = { clock }
        chats.recordTurn(question: "My name is Ojas and I study at Polaris", source: .voice, answer: "Nice to meet you, Ojas.", card: nil, chips: [], screenshots: [])
        clock += 31 * 60
        let service = MemoryService(chats: chats, memories: memories) { _ in
            "[POINT:none] [\"Name is Ojas\", \"Studies at Polaris\", \"Email password is hunter2\"]"
        }
        await service.extractFromQuietChats()
        #expect(Set(memories.memories.map(\.text)) == ["Name is Ojas", "Studies at Polaris"])
        #expect(memories.memories.allSatisfy { $0.sourceChatID != nil })
        await service.extractFromQuietChats()
        #expect(memories.memories.count == 2)  // each chat once
    }

    @Test func contextCarriesRecentTurnsSummaryAndYesterday() async throws {
        let (chats, memories) = try makeStores()
        var clock = Date(timeIntervalSince1970: 1_800_000_000)
        chats.now = { clock }
        memories.add("Is building Luno for an OJT project", sourceChatID: nil)
        chats.recordTurn(question: "let's plan the OJT demo video", source: .voice, answer: "Start with the gallery.", card: nil, chips: [], screenshots: [])
        clock += 20 * 60 * 60
        var asked: [String] = []
        let service = MemoryService(chats: chats, memories: memories) { prompt in asked.append(prompt); return "[POINT:none] - Planned the OJT demo" }
        let continuation = service.context(for: "continue the OJT demo plan from yesterday", chatID: nil)
        #expect(continuation.history.isEmpty)  // a new chat starts after 30 minutes
        #expect(continuation.note?.contains("plan the OJT demo video") == true)
        #expect(continuation.note?.contains("Is building Luno") == true)
        // Rolling summary once a chat has more than the recent turns.
        chats.newChat()
        for index in 0..<9 {
            chats.recordTurn(question: "question \(index)", source: .typed, answer: "answer \(index)", card: nil, chips: [], screenshots: [])
            clock += 60
        }
        let chatID = try #require(chats.currentChatID)
        service.afterTurn(in: chatID)
        for _ in 0..<50 where chats.summary(of: chatID) == nil { try await Task.sleep(for: .milliseconds(10)) }
        #expect(chats.summary(of: chatID)?.text == "- Planned the OJT demo")
        #expect(asked.last?.contains("question 0") == true && asked.last?.contains("question 8") == false)
        let context = service.context(for: "and then?", chatID: chatID)
        #expect(context.history.count == MemoryService.recentTurns && context.history.last?.userTranscript == "question 8")
        #expect(context.note?.contains("Earlier in this conversation") == true)
    }

    @Test func voiceCommandsRememberForgetAndList() throws {
        let (chats, memories) = try makeStores()
        let service = MemoryService(chats: chats, memories: memories) { _ in "" }
        #expect(service.handle(.remember("my favourite editor is VS Code"), chatID: nil).spoken.hasPrefix("Got it"))
        #expect(memories.memories.first?.text == "My favourite editor is VS Code")
        #expect(service.handle(.remember("my bank PIN is 4321"), chatID: nil).spoken.contains("won't save"))
        #expect(service.handle(.list, chatID: nil).card?.contains("VS Code") == true)
        #expect(service.handle(.forget("my favourite editor"), chatID: nil).spoken.hasPrefix("Okay"))
        #expect(memories.memories.isEmpty)
    }
}
