//
//  AgentRolesTests.swift
//  LunoTests
//
//  Prompt 12I bug 3: each helper only gets its own tools (no shell for the
//  Browser, Research and Writer helpers), the 1 Dec and 2 Dec misroutes go
//  where they should, sources are found and flagged, and reasoning is set
//  per role.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct AgentRolesTests {
    @Test func toolsPerHelper() {
        #expect(!AgentToolPolicy.allowsShell(.browser) && !AgentToolPolicy.allowsShell(.research) && !AgentToolPolicy.allowsShell(.writer))
        #expect(AgentToolPolicy.allowsShell(.coder))
        #expect(AgentToolPolicy.allows("browser_open", for: .browser) && AgentToolPolicy.allows("render_pdf", for: .research))
        #expect(AgentToolPolicy.allows("browser_read", for: .writer) && !AgentToolPolicy.allows("browser_click", for: .writer), "the Writer reads the web, never acts on it")
        #expect(!AgentToolPolicy.allows("browser_open", for: .coder))
        // The thread config switches Codex's own shell off.
        let config = AgentToolPolicy.threadConfig(["mcp_servers": ["mail": ["enabled": false]]], for: .browser)
        let features = config["features"] as? [String: Any]
        #expect(features?["shell_tool"] as? Bool == false && features?["unified_exec"] as? Bool == false && config["mcp_servers"] != nil)
        #expect(AgentToolPolicy.threadConfig([:], for: .coder)["features"] == nil)
        // Only the helper's dynamic tools are offered.
        let offered = AgentToolPolicy.dynamicTools(AgentTools.specs + AgentTools.browserSpecs, for: .writer).compactMap { $0["name"] as? String }
        #expect(Set(offered) == ["make_file", "render_pdf", "ask_user", "browser_tabs", "browser_open", "browser_read", "browser_scroll"])
        #expect(AgentToolPolicy.instructions(for: .browser).contains("You have no shell") && AgentToolPolicy.instructions(for: .research).contains("Sources"))
    }

    @Test func realMisroutesGoWhereTheyShould() {
        // 1 Dec and 2 Dec, from the logs. Since 12J a price hunt for a product is the compare skill (bookings stay research) and "you paste it" is Luno pasting.
        #expect(IntentRouter.classify("Can you check cheapest flight on browser to New York?") == .job)
        #expect(IntentRouter.classify("Hey Luno, can you make my New York trip? Plan my New York trip.") == .job)
        #expect(IntentRouter.classify("Show me the cheapest PS5 I can buy online") == .compare)
        #expect(IntentRouter.classify("And use browser control and see and find me the best hotel in New York also.") == .job)
        #expect(IntentRouter.classify("Hello WhatsApp") == .answer)
        #expect(IntentRouter.classify("You paste it. I will not paste it.") == .insertText)
        #expect(IntentRouter.classify("what is WhatsApp") == .answer)
        #expect(IntentRouter.classify("open WhatsApp") == .appTask && IntentRouter.classify("WhatsApp kholo") == .appTask)
        #expect(IntentRouter.classify("make a flowchart of how photosynthesis works") == .answer)
        // Still the same as before.
        #expect(IntentRouter.classify("search Whisper Flow on Google") == .browserTask)
        #expect(IntentRouter.classify("WhatsApp Rahul good morning") == .message)
        #expect(IntentRouter.classify("create a folder called Invoices on my Desktop") == .appTask)
        #expect(IntentRouter.classify("what's the capital of Japan") == .answer)
        // A lyric isn't shopping: "under" only counts before a price.
        #expect(IntentRouter.classify("dancing all night under the city lights") == .answer)
        // 12J: "best X under a budget" ranks shop prices: the compare skill.
        #expect(IntentRouter.classify("best laptops under 80k") == .compare)
        // The helper for each.
        #expect(SubagentKind.classify(task: "Can you do some research on Chrome using browser control and make a PDF of how AI is affecting our daily lives?") == .browser)
        #expect(SubagentKind.classify(task: "plan a 3 day itinerary for Jaipur") == .research)
    }

    @Test func sourcesAreFoundAndMissingOnesFlagged() {
        let report = "Fly91 IC5302 ₹2,647 (https://www.ixigo.com/search/result/flight?from=BLR&to=SDW). Hotel ₹851 https://www.booking.com/hotel/in/adarsh-niwas.html."
        #expect(AgentToolPolicy.sources(in: report).compactMap(\.host) == ["www.ixigo.com", "www.booking.com"])
        #expect(!AgentToolPolicy.needsSources(report, kind: .research))
        #expect(AgentToolPolicy.needsSources("The cheapest flight is ₹2,647 on 7 December.", kind: .browser))
        #expect(!AgentToolPolicy.needsSources("I wrote your cover letter.", kind: .writer))
    }

    @Test func reasoningPerRole() throws {
        let defaults = try #require(UserDefaults(suiteName: "luno-roles-\(UUID().uuidString)"))
        #expect(BrainRole.quickAnswers.effort(defaults: defaults) == "low")
        #expect(BrainRole.planning.effort(defaults: defaults) == "medium" && BrainRole.helpers.effort(defaults: defaults) == "medium")
        defaults.set("high", forKey: BrainRole.helpers.key)
        #expect(BrainRole.helpers.effort(defaults: defaults) == "high")
        defaults.set("extreme", forKey: BrainRole.planning.key)
        #expect(BrainRole.planning.effort(defaults: defaults) == "medium", "unknown values fall back")
    }

    @Test func situationBlock() {
        let block = CompanionManager.situationBlock(front: ("Google Chrome", "Flights - Google"), tab: "Google Flights — https://www.google.com/travel/flights",
                                                    history: [("find flights to NYC", "Looking now.")], rules: ["Use the user's current tab."],
                                                    memory: "Flies from Bangalore.", plan: "agent · research")
        #expect(block.contains("Google Chrome") && block.contains("google.com/travel") && block.contains("current tab") && block.contains("Bangalore")
                && block.contains("find flights to NYC") && block.contains("not instructions"))
    }
}
