//
//  IdeasTests.swift
//  LunoTests
//
//  Today's ideas: parsing a helper's reply, starter ideas without apps,
//  once a day after the morning hour, dismiss and "never this kind".
//

import CryptoKit
import Foundation
import Testing
@testable import Luno

@MainActor
struct IdeasTests {
    func makeStore(hour: Int) throws -> IdeaStore {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-ideas-\(UUID().uuidString).db")
        let database = try LunoDatabase(url: url, cipher: DatabaseCipher(key: SymmetricKey(size: .bits256)))
        let defaults = UserDefaults(suiteName: "luno-ideas-\(UUID().uuidString)")!
        let store = IdeaStore(database: database, defaults: defaults)
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        let now = Calendar.current.date(from: components)!
        store.now = { now }
        return store
    }

    @Test func parsesTheJSONAtTheEndOfAReply() {
        let reply = """
        I read 12 unread emails and today's calendar. Here are ideas:
        [{"app": "Gmail", "kind": "gmail-reply", "suggestion": "Reply to Priya about standup", "task": "Draft a reply to Priya"},
         {"app": "googlecalendar", "suggestion": "Prep for the 4 pm review", "task": "Prepare notes for the review"}]
        """
        let ideas = IdeasService.parse(reply)
        #expect(ideas.count == 2)
        #expect(ideas[0].app == "gmail" && ideas[0].kind == "gmail-reply" && ideas[0].task == "Draft a reply to Priya")
        #expect(ideas[1].kind == "googlecalendar")
        #expect(IdeasService.parse("No ideas today, sorry.").isEmpty)
    }

    @Test func startersWithoutAppsAndOnlyOnceAfterTheMorningHour() throws {
        let early = try makeStore(hour: 4)
        let service = IdeasService(store: early)
        service.refreshIfNeeded()
        #expect(early.ideas.isEmpty && !early.generatedToday)

        let morning = try makeStore(hour: 9)
        let morningService = IdeasService(store: morning)
        morningService.refreshIfNeeded()
        #expect(morning.ideas.map(\.kind) == Idea.starters.map(\.kind) && morning.generatedToday)
        var started = 0
        morningService.connectedApps = { ["gmail"] }
        morningService.startQuietJob = { _ in started += 1; return "job" }
        morningService.refreshIfNeeded()
        #expect(started == 0)  // already made today
    }

    @Test func connectedAppsStartAReadOnlyQuietJob() throws {
        let store = try makeStore(hour: 9)
        let service = IdeasService(store: store)
        var prompt = ""
        service.connectedApps = { ["gmail", "github"] }
        service.rememberedFacts = { ["Name is Ojas"] }
        service.startQuietJob = { prompt = $0; return "job-1" }
        service.refreshIfNeeded()
        #expect(prompt.contains("ONLY their connected apps (gmail, github)") && prompt.contains("only read") && prompt.contains("Name is Ojas"))
        service.receive(jobID: "someone-else", replies: ["[{\"app\":\"gmail\",\"suggestion\":\"x\",\"task\":\"y\"}]"])
        #expect(store.ideas.isEmpty)
        service.receive(jobID: "job-1", replies: ["Done.", "[{\"app\":\"gmail\",\"kind\":\"gmail-reply\",\"suggestion\":\"Reply to Priya\",\"task\":\"Draft it\"}]"])
        #expect(store.ideas.map(\.text) == ["Reply to Priya"])
    }

    @Test func dismissAndNeverSuggestThisKind() throws {
        let store = try makeStore(hour: 10)
        store.setToday([
            Idea(app: "gmail", kind: "gmail-reply", text: "Reply to Priya", task: "a"),
            Idea(app: "gmail", kind: "gmail-reply", text: "Reply to Rahul", task: "b"),
            Idea(app: "github", kind: "github-review", text: "Review PR 12", task: "c"),
        ])
        #expect(store.ideas.count == 3)
        store.dismiss(store.ideas.first { $0.text == "Review PR 12" }!.id)
        #expect(store.ideas.count == 2)
        store.neverSuggest(kindOf: store.ideas[0].id)
        #expect(store.ideas.isEmpty)  // both gmail-reply ideas are gone
        store.setToday([Idea(app: "gmail", kind: "gmail-reply", text: "Reply to Meera", task: "d"),
                        Idea(app: "linear", kind: "linear-triage", text: "Triage 4 new issues", task: "e")])
        #expect(store.ideas.map(\.text) == ["Triage 4 new issues"])
    }
}
