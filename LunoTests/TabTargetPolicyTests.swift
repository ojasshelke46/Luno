//
//  TabTargetPolicyTests.swift
//  LunoTests
//
//  Prompt 12H FIX 2: which tab a request means, corrections that become
//  session rules, and media in agent tabs.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct TabTargetPolicyTests {
    @Test func pointingAtTheUsersTabReadsIt() {
        for request in ["Give me details opened on my browser's tab", "summarise this page", "what's open in my browser",
                        "explain the tab I have open", "So it's on Chrome. I have opened my browser.", "read my current tab",
                        "is page pe kya likha hai", "what does this article say"] {
            #expect(TabTargetPolicy.target(for: request, rules: [], isBrowserWork: false) == .readActiveTab, "\(request)")
        }
        // Asking to act there is allowed, and only then.
        #expect(TabTargetPolicy.target(for: "click the first link on this page", rules: [], isBrowserWork: false) == .actInActiveTab)
        #expect(TabTargetPolicy.target(for: "scroll down in my current tab", rules: [], isBrowserWork: false) == .actInActiveTab)
        #expect(TabTargetPolicy.target(for: "check what this page says about pricing", rules: [], isBrowserWork: false) == .readActiveTab)
    }

    @Test func thisPageMeansChromeOnlyWhenChromeIsInFrontOrNamed() {
        #expect(TabTargetPolicy.meansChromeTab("summarise this page", frontmostBundleID: "com.google.Chrome"))
        #expect(!TabTargetPolicy.meansChromeTab("summarise this page", frontmostBundleID: "com.apple.Preview"))
        #expect(TabTargetPolicy.meansChromeTab("Give me details opened on my browser's tab", frontmostBundleID: "com.apple.Preview"))
        #expect(TabTargetPolicy.meansChromeTab("explain the tab I have open", frontmostBundleID: nil))
        #expect(!TabTargetPolicy.meansChromeTab("what's the weather", frontmostBundleID: "com.google.Chrome"))
    }

    @Test func newResearchGetsAnAgentTabUnlessARuleSaysOtherwise() {
        #expect(TabTargetPolicy.target(for: "search Roblox Studio updates", rules: [], isBrowserWork: true) == .agentTab)
        #expect(TabTargetPolicy.target(for: "what's the capital of Japan", rules: [], isBrowserWork: false) == nil)
        #expect(TabTargetPolicy.target(for: "search Roblox Studio updates", rules: [.useCurrentTab], isBrowserWork: true) == .actInActiveTab)
        #expect(TabTargetPolicy.target(for: "look up Luau docs", rules: [.noNewTabs], isBrowserWork: true) == .actInActiveTab)
    }

    @Test func correctionsBecomeRules() {
        #expect(TabTargetPolicy.ruleChange(in: "I said use the current browser main window").added == [.useCurrentTab])
        #expect(TabTargetPolicy.ruleChange(in: "use my current window").added == [.useCurrentTab])
        #expect(TabTargetPolicy.ruleChange(in: "don't open new tabs").added == [.noNewTabs])
        #expect(TabTargetPolicy.ruleChange(in: "stop playing videos").added == [.noMedia])
        #expect(TabTargetPolicy.ruleChange(in: "No, I meant use my tab, and don't open new tabs").added == [.useCurrentTab, .noNewTabs])
        #expect(TabTargetPolicy.ruleChange(in: "you can open new tabs again").lifted.contains(.useCurrentTab))
        #expect(TabTargetPolicy.ruleChange(in: "forget the rules").lifted == Set(SessionRule.allCases))
        // Ordinary requests change nothing.
        for request in ["search Roblox Studio updates", "summarise this page", "Close the video tab you opened", "use a pen to draw"] {
            #expect(TabTargetPolicy.ruleChange(in: request).isEmpty, "\(request)")
        }
    }

    @Test func rulesShapeBrowserPlans() {
        let agentTab = EnginePlan(engine: .browser, appName: "Google", kind: .research)
        var plan = TaskScheduler.applying([], to: agentTab, goal: "search Luau")
        #expect(!plan.onThisPage && !plan.allowsMedia)
        plan = TaskScheduler.applying([.useCurrentTab], to: agentTab, goal: "search Luau")
        #expect(plan.onThisPage && plan.navigatesUserTab)
        // Media only when asked, never under "no videos".
        #expect(TaskScheduler.applying([], to: agentTab, goal: "play the Luau video on YouTube").allowsMedia)
        #expect(!TaskScheduler.applying([.noMedia], to: agentTab, goal: "play the Luau video").allowsMedia)
        // WhatsApp Web and app tasks are left alone.
        #expect(!TaskScheduler.applying([.useCurrentTab], to: EnginePlan(engine: .browser, appName: "WhatsApp Web", kind: .operator), goal: "send hi").onThisPage)
        #expect(TaskScheduler.applying([.useCurrentTab], to: EnginePlan(engine: .background, appName: "Notes", kind: .operator), goal: "x").engine == .background)
        let told = TaskScheduler.goal("open the docs", with: [.useCurrentTab, .noMedia])
        #expect(told.hasPrefix("open the docs") && told.contains("current Chrome tab") && told.contains("Never play videos"))
        #expect(TaskScheduler.goal("open the docs", with: []) == "open the docs")
    }

    @Test func theTabIsQuotedForTheBrain() {
        let prompt = CompanionManager.activeTabPrompt(question: "explain it", title: "Luau", url: "https://create.roblox.com/docs/luau",
                                                      text: "Luau is Roblox's scripting language.\npassword: hunter22")
        #expect(prompt.hasPrefix("explain it") && prompt.contains("Title: Luau") && prompt.contains("create.roblox.com"))
        #expect(!prompt.contains("hunter22"))
    }
}
