//
//  AgentAutonomyTests.swift
//  LunoTests
//
//  Prompt 12J: the ask policy, stuck detection and the recovery ladder, task
//  contracts and budgets, insert and reference parsing, compare parsing and
//  extraction, the target matcher, draft cleaning and the planner's new keys.
//  Each class is checked with varied wording (English, Hinglish, Devanagari),
//  never one example.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct AgentAutonomyTests {
    // MARK: Ask policy

    @Test func asksWithoutAnAllowedReasonAreRejected() {
        let rejected: [(String?, String)] = [
            (nil, "Which site should I use?"),
            ("ambiguous", "Do you want the blue one?"),
            ("missing_fact", "Which website should I check?"),
            ("missing_fact", "Should I continue scrolling?"),
            ("missing_fact", "Do you want me to try another store?"),
            ("missing_fact", "New or refurbished?"),
            ("confirmation", "Should I open the filters panel?"),
            ("confirmation", "I don't know what to do now, what should I do?"),
            ("sign_in", "Which tab should I use?"),
            ("missing_fact", "kaunsa wala chahiye?"),
            ("missing_fact", "मुझे नहीं पता, क्या करूं?"),
            ("missing_fact", "Can you share the meeting notes or the key points to summarize?"),
            ("missing_fact", "What should the reply say?"),
            ("missing_fact", "What do you want me to write?"),
            ("missing_fact", "   "),
        ]
        for (reason, question) in rejected {
            #expect(!AutonomyPolicy.review(reason: reason, question: question).isAllowed, "\(reason ?? "nil"): \(question)")
        }
    }

    @Test func theThreeLegitimateReasonsAreAllowed() {
        let allowed: [(String, String, AskReason)] = [
            ("confirmation", "Send “running late” to Priya?", .confirmation),
            ("confirmation", "Place the order for ₹4,999?", .confirmation),
            ("confirmation", "Delete these 3 files?", .confirmation),
            ("confirmation", "Pay ₹200 now?", .confirmation),
            ("sign_in", "The site wants you to sign in. Can you log in?", .signIn),
            ("sign_in", "Please enter the OTP sent to your phone.", .signIn),
            ("sign-in", "There's a captcha I can't solve. Can you do it?", .signIn),
            ("missing_fact", "What's Priya's new phone number?", .missingFact),
            ("missing_fact", "What date is the party?", .missingFact),
            ("MISSING_FACT", "What is your PAN number for the form?", .missingFact),
        ]
        for (reason, question, expected) in allowed {
            #expect(AutonomyPolicy.review(reason: reason, question: question) == .allowed(expected), "\(reason): \(question)")
        }
    }

    @Test func stuckTalkIsRecognisedInEveryLanguage() {
        for line in ["I don't know what to do now.", "What should I do next?", "Tell me what to do", "I'm not sure how to proceed with this",
                     "I am stuck on the filter page", "please advise", "What next?", "ab kya karu", "mujhe nahi pata", "मुझे नहीं पता", "अब क्या करूं"] {
            #expect(AutonomyPolicy.saysStuck(line), "\(line)")
        }
        for line in ["The cheapest is ₹49,990 at Store A.", "I typed the note.", "Done: volume is 20%.", "I know what the price is"] {
            #expect(!AutonomyPolicy.saysStuck(line), "\(line)")
        }
    }

    @Test func questionsWithoutAReasonGetOneFromTheirWords() {
        #expect(AutonomyPolicy.inferredReason(for: "Enter the verification code") == .signIn)
        #expect(AutonomyPolicy.inferredReason(for: "Send it now?") == .confirmation)
        #expect(AutonomyPolicy.inferredReason(for: "Which store?") == nil)
        #expect(AutonomyPolicy.inferredReason(for: "Should I scroll down?") == nil)
    }

    // MARK: Do-it-yourself replies

    @Test func repliesThatHandTheWorkBackAreCaught() {
        let caught = ["Copy this and paste it into the chat.", "You can now paste it in Claude.", "Just click Send.", "Paste it yourself into the box.",
                      "You'll need to copy the text above.", "Go ahead and paste it.", "Feel free to copy the prompt.", "Ise copy karke paste kar do.",
                      "Aap khud paste kar dijiye.", "इसे कॉपी करके पेस्ट करें।", "Copy and paste the table into Notes."]
        for line in caught { #expect(DoItYourselfGuard.matches(line), "\(line)") }
        let fine = ["Here's the draft: Hi Priya, running late.", "I pasted it into the chat.", "The cheapest is at Store B.", "I copied the table to the clipboard and pasted it."]
        for line in fine { #expect(!DoItYourselfGuard.matches(line), "\(line)") }
    }

    @Test func strippingKeepsTheUsefulPartAndHowToQuestionsAreExempt() {
        let stripped = DoItYourselfGuard.strip("Here is the prompt: Explain recursion simply. Copy this and paste it in the chat.")
        #expect(stripped.contains("Explain recursion") && !DoItYourselfGuard.matches(stripped))
        #expect(!DoItYourselfGuard.applies(toRequest: "how do I paste in Terminal"))
        #expect(!DoItYourselfGuard.applies(toRequest: "teach me to copy files"))
        #expect(DoItYourselfGuard.applies(toRequest: "write a prompt and paste it in the chat"))
        #expect(DoItYourselfGuard.applies(toRequest: "paste it"))
    }

    // MARK: Stuck detection and recovery

    @Test func unchangedScreensRepeatedActionsAndSilenceAreStuck() {
        let start = Date(timeIntervalSince1970: 1_000)
        var detector = StuckDetector(now: start)
        #expect(detector.observe(screen: 7, now: start) == nil)
        #expect(detector.observe(screen: 7, now: start) == nil)
        #expect(detector.observe(screen: 7, now: start) == .unchangedScreen)

        var moving = StuckDetector(now: start)
        for fingerprint in 1...6 { #expect(moving.observe(screen: fingerprint, now: start.addingTimeInterval(Double(fingerprint))) == nil) }

        var looping = StuckDetector(now: start)
        _ = looping.observe(screen: 1, now: start); _ = looping.observe(screen: 2, now: start.addingTimeInterval(1))
        #expect(looping.observe(screen: 1, now: start.addingTimeInterval(25)) == .noProgress)

        var repeating = StuckDetector(now: start)
        _ = repeating.observe(screen: 1, now: start)
        #expect(repeating.observe(action: "click e4") == nil)
        #expect(repeating.observe(action: "click e4") == .repeatedAction)
        #expect(repeating.observe(action: "click e5") == nil)
    }

    @Test func scrollingAgainIsFineWhileThePageChanges() {
        var detector = StuckDetector()
        _ = detector.observe(screen: 1)
        #expect(detector.observe(action: "scroll 600") == nil)
        _ = detector.observe(screen: 2)
        #expect(detector.observe(action: "scroll 600") == nil)
        #expect(detector.observe(action: "scroll 600") == .repeatedAction)
    }

    @Test func progressAndResetClearTheUnchangedCount() {
        var detector = StuckDetector()
        _ = detector.observe(screen: 3); _ = detector.observe(screen: 3)
        detector.noteProgress()
        #expect(detector.observe(screen: 3) == nil)
        #expect(detector.observe(screen: 3) == nil)
        detector.reset()
        #expect(detector.lastAction == nil && detector.fingerprints.isEmpty)
    }

    @Test func theLadderClimbsInOrderSkipsAndEndsPartial() {
        var ladder = RecoveryLadder()
        #expect(ladder.next() == .readAsText)
        #expect(ladder.next() == .scrollOrExpand)
        #expect(ladder.next(skipping: [.searchInstead, .goBack]) == .otherSource)
        #expect(ladder.next() == .searchInstead)
        #expect(ladder.next() == .goBack)
        #expect(ladder.next() == .webSearch)
        #expect(!ladder.isExhausted)
        #expect(ladder.next() == .finishPartial)
        #expect(ladder.next() == .finishPartial && ladder.isExhausted)
        for rung in RecoveryRung.allCases { #expect(!rung.note(goal: "find the price").isEmpty) }
        #expect(RecoveryRung.allCases.count == 7)
    }

    @Test func partialResultsSayWhatWasFoundAndWhatFailed() {
        let some = PartialResult.line(goal: "find the price", found: ["₹999 at Store A"], failure: "the filters didn't load", stuck: nil)
        #expect(some.contains("₹999 at Store A") && some.contains("filters didn't load"))
        let none = PartialResult.line(goal: "find the price", found: [], failure: nil, stuck: .unchangedScreen)
        #expect(none.contains("couldn't finish") && none.contains(StuckDetector.Reason.unchangedScreen.rawValue))
    }

    // MARK: Contracts and budgets

    @Test func tasksAreClassifiedByKind() {
        let cases: [(String, TaskKind)] = [
            ("set the volume to 20 percent", .systemControl),
            ("turn on dark mode", .systemControl),
            ("paste it in the chat window", .insertText),
            ("show me the cheapest air purifier online", .compare),
            ("compare prices of the K8 keyboard everywhere", .compare),
            ("sabse sasta mixer grinder kahan milega", .compare),
            ("research the best CRM for a small team", .research),
            ("send Rahul a message on WhatsApp saying hi", .message),
            ("send Priya 'running late' on Chatterly", .message),
            ("write a note about the meeting in Notes", .writeInApp),
            ("create a folder called Invoices on my Desktop", .appTask),
        ]
        for (goal, kind) in cases { #expect(TaskContract.classify(goal) == kind, "\(goal)") }
    }

    @Test func budgetsFitTheKindAndNeverExceedTheUserLimits() {
        #expect(TaskBudget.forKind(.systemControl).steps < TaskBudget.forKind(.lookup).steps)
        #expect(TaskBudget.forKind(.lookup).steps < TaskBudget.forKind(.compare).steps)
        #expect(TaskBudget.forKind(.research).seconds >= TaskBudget.forKind(.compare).seconds)
        for kind in TaskKind.allCases {
            let budget = TaskBudget.forKind(kind)
            #expect(budget.steps > 0 && budget.seconds > 0)
            let capped = budget.capped(steps: 5, seconds: 30)
            #expect(capped.steps <= 5 && capped.seconds <= 30 && capped.steps >= 1 && capped.seconds >= 1)
        }
        #expect(TaskBudget(steps: 10, seconds: 60).capped(steps: 0, seconds: 0) == TaskBudget(steps: 1, seconds: 1))
    }

    @Test func contractsCarryTheGoalAndShowInTheNotch() {
        for goal in ["show me the cheapest air purifier online", "turn on dark mode", "write a note about the meeting in Notes", "paste it here"] {
            let contract = TaskContract.make(goal: goal)
            #expect(!contract.promptBlock.isEmpty)
            #expect((2...4).contains(contract.notchLines.count), "\(goal): \(contract.notchLines)")
        }
    }

    // MARK: Insert requests

    @Test func insertRequestsFindTheirTarget() {
        let focused = ["paste it", "paste it here", "isko yahan paste karo", "put it here", "यहाँ पेस्ट करो", "insert it", "paste the draft"]
        for line in focused { #expect(InsertRequest.parse(line)?.target == .focused, "\(line)") }
        let named: [(String, String)] = [
            ("paste it in the Claude chat", "Claude"),
            ("paste this into Jotter", "Jotter"),
            ("put it in the Memo Pro app", "Memo Pro"),
            ("isse Memo Pro mein paste kar do", "Memo Pro"),
            ("paste the table in Sheetly", "Sheetly"),
            ("insert this into the Chatterly chat", "Chatterly"),
        ]
        for (line, name) in named {
            guard case .named(let parsed, _) = InsertRequest.parse(line)?.target else { Issue.record("no named target: \(line)"); continue }
            #expect(parsed == name, "\(line) → \(parsed)")
        }
        for line in ["how do I paste in Terminal", "add a reminder for 5pm", "what type of music is this", "copy the file to Desktop"] {
            #expect(InsertRequest.parse(line) == nil, "\(line)")
        }
    }

    @Test func draftAndInsertKeepsTheInstructionAndTheTarget() {
        let request = DraftAndInsertRequest.parse("write a prompt for a logo design and paste it in the Claude chat")
        #expect(request?.instruction.contains("logo") == true)
        guard case .named(let name, _) = request?.target else { Issue.record("no target"); return }
        #expect(name == "Claude")
        #expect(DraftAndInsertRequest.parse("draft a reply to this email and paste it here")?.target == .focused)
        #expect(DraftAndInsertRequest.parse("write a note about the meeting") == nil)
    }

    @Test func theMatcherPicksTheRightWindowAmongLookAlikes() {
        let tabs = ["Claude — New chat", "Chatterly — New chat", "Jotter — Untitled", "Inbox (3)", "Claude Docs — Help", "Search results"]
        #expect(InsertTargetMatcher.best(tabs, name: "Claude", label: { $0 }) == "Claude — New chat" || InsertTargetMatcher.best(tabs, name: "Claude", label: { $0 })?.hasPrefix("Claude") == true)
        #expect(InsertTargetMatcher.best(tabs, name: "Chatterly", label: { $0 }) == "Chatterly — New chat")
        #expect(InsertTargetMatcher.best(tabs, name: "Jotter", label: { $0 }) == "Jotter — Untitled")
        #expect(InsertTargetMatcher.best(tabs, name: "Nothing Like It", label: { $0 }) == nil)
        #expect(InsertTargetMatcher.score(name: "Memo Pro", label: "Memo Pro — Untitled") >= 1)
        #expect(InsertTargetMatcher.prefersBrowser("tab") && !InsertTargetMatcher.prefersBrowser(nil))
    }

    // MARK: References

    @Test func referencesPreferWhatTheWordsDescribeThenTheNewestDraft() {
        var registry = ArtifactRegistry()
        let draft = registry.add(.draftText, summary: "leave application", content: "Dear Sir, …", request: "write a leave application")
        let table = registry.add(.table, summary: "air purifier prices", content: "| Store | Price |", request: "compare air purifiers")
        let cases: [(String, SessionArtifact?)] = [
            ("paste it", draft), ("paste the draft here", draft), ("paste the table in Sheetly", table), ("make it shorter", draft),
            ("send it to Priya", draft), ("isko chhota karo", draft), ("इसे छोटा करो", draft), ("paste the leave application", draft),
            ("paste the air purifier prices", table), ("make the air purifier prices shorter", table),
        ]
        for (line, expected) in cases {
            let resolution = ReferenceResolver.resolve(line, in: registry)
            #expect(resolution?.artifact.id == expected?.id, "\(line) → \(resolution?.artifact.summary ?? "nothing")")
            #expect(resolution.map { !$0.spokenChoice.isEmpty } ?? false, "\(line)")
        }
        #expect(ReferenceResolver.resolve("paste it", in: ArtifactRegistry()) == nil)
        #expect(ReferenceResolver.resolve("what's the weather", in: registry) == nil)
        #expect(registry.internalClipboard == "Dear Sir, …")
    }

    @Test func verbsAreReadFromTheWords() {
        #expect(ReferenceResolver.verb(in: "paste it") == .paste(.focused))
        #expect(ReferenceResolver.verb(in: "send it to Priya") == .send(to: "priya"))
        if case .rewrite = ReferenceResolver.verb(in: "make it more formal") {} else { Issue.record("formal is a rewrite") }
        if case .repeatOn = ReferenceResolver.verb(in: "do the same on the other site") {} else { Issue.record("same on is a repeat") }
        #expect(ReferenceResolver.verb(in: "open it") == .open)
        #expect(ReferenceResolver.verb(in: "tell me a joke") == nil)
    }

    // MARK: Compare

    @Test func compareRequestsParseSubjectAndSourceCount() {
        let cases: [(String, String, Int)] = [
            ("show me the cheapest Breeze 300 air purifier I can buy online", "breeze 300 air purifier", 5),
            ("compare Aurora Phone 16 prices everywhere", "aurora phone 16", 8),
            ("find the best price for Boom 2 speaker across shops", "boom 2 speaker", 5),
            ("find the best price for Boom 2 speaker across all shops", "boom 2 speaker", 8),
            ("Glide baby stroller ka price compare karo", "glide baby stroller", 5),
            ("Titan gaming chair ke prices sab jagah compare karo", "titan gaming chair", 8),
        ]
        for (line, subject, minimum) in cases {
            let request = ResearchRequest.parse(line)
            #expect(request?.kind == .compare, "\(line)")
            #expect(request?.subject == subject, "\(line) → \(request?.subject ?? "nil")")
            #expect(request?.minimumSources == minimum, "\(line)")
        }
        #expect(ResearchRequest.maxPrice(in: "best laptop under ₹60,000") == 60000)
        #expect(ResearchRequest.maxPrice(in: "phone under 20k") == 20000)
        #expect(ResearchRequest.parse("what is a robot vacuum")?.kind != .compare)
    }

    @Test func bookingsAndFeatureComparisonsAreResearchNotShelfPrices() {
        for line in ["cheapest flight from Pune to Jaipur next Friday", "compare hotel prices in Udaipur for this weekend", "sabse sasta train ticket Delhi se Agra",
                     "compare the Zephyr X2 laptop and the Aurora Phone 16 cameras", "Echo Buds Pro vs Pulse 4 smartwatch, which is better for running",
                     "find the lowest fare for a bus to Shimla"] {
            let request = ResearchRequest.parse(line)
            #expect(request?.kind == .research && request?.asksToCompare == true, "\(line)")
            #expect(IntentRouter.classify(line) == .job, "\(line)")
        }
        #expect(IntentRouter.classify("compare prices of the Echo Buds Pro and Pulse 4") == .compare)
        #expect(IntentRouter.classify("which is better, tea or coffee?") == .answer)
        #expect(IntentRouter.classify("Rahul ko WhatsApp pe message likh do ki kal milte hain") == .message)
        #expect(IntentRouter.classify("send Priya 'running late' on Chatterly") == .message)
    }

    @Test func offersAreReadInOrderOfReliability() {
        let jsonld = """
        <html><head><title>Breeze 300 Air Purifier</title>
        <script type="application/ld+json">{"@type":"Product","name":"Breeze 300 Air Purifier","offers":{"@type":"Offer","price":"12469","priceCurrency":"INR","availability":"https://schema.org/InStock"}}</script>
        </head><body><h1>Breeze 300 Air Purifier</h1><p>MRP ₹15,999</p></body></html>
        """
        let fromLD = OfferExtractor.offer(on: HTMLExtract.page(html: jsonld, url: "https://a.example/p"), subject: "breeze 300 air purifier", source: "A")
        #expect(fromLD?.price == 12469 && fromLD?.method == "JSON-LD")
        let meta = """
        <html><head><title>Breeze 300 Air Purifier</title><meta property="product:price:amount" content="11989"><meta property="product:price:currency" content="INR"></head>
        <body><h1>Breeze 300 Air Purifier</h1></body></html>
        """
        #expect(OfferExtractor.offer(on: HTMLExtract.page(html: meta, url: "https://b.example/p"), subject: "breeze 300 air purifier", source: "B")?.price == 11989)
        let text = "<html><head><title>Breeze 300 Air Purifier</title></head><body><h1>Breeze 300 Air Purifier</h1><p>Price: ₹10,789</p><p>In stock</p></body></html>"
        #expect(OfferExtractor.offer(on: HTMLExtract.page(html: text, url: "https://c.example/p"), subject: "breeze 300 air purifier", source: "C")?.price == 10789)
        #expect(OfferExtractor.decimal("1,23,456") == 123456)
        #expect(OfferExtractor.prices(in: "Now ₹4,999 (MRP ₹6,999)").first?.0 == 4999)
        #expect(OfferExtractor.stock(in: "Currently out of stock") == false)
        #expect(OfferExtractor.isAccessory("Breeze 300 replacement filter", subject: "breeze 300 air purifier"))
        #expect(OfferExtractor.matchScore(title: "Breeze 300 Air Purifier (White)", subject: "breeze 300 air purifier") > OfferExtractor.matchScore(title: "Gale 900 Fan", subject: "breeze 300 air purifier"))
    }

    @Test func blockedPagesAndLinkContextAreRecognised() {
        let wall = HTMLExtract.page(html: "<html><head><title>Are you a robot?</title></head><body>Please complete the captcha</body></html>", url: "https://d.example")
        #expect(wall.isBlocked)
        let results = HTMLExtract.page(html: #"<a href="https://e.example/p">Breeze 300</a> ₹9,999 free delivery <a href="https://f.example">Other</a>"#, url: "https://s.example")
        #expect(results.links.first?.context.contains("9,999") == true)
    }

    @Test func rankingKeepsUnavailableSourcesApart() {
        guard let request = ResearchRequest.parse("show me the cheapest Breeze 300 air purifier online") else { Issue.record("no request"); return }
        let now = Date()
        func offer(_ source: String, _ price: Decimal?, _ status: OfferRecord.Status, inStock: Bool? = true) -> OfferRecord {
            OfferRecord(source: source, title: "Breeze 300", variant: [], price: price, currency: "INR", seller: nil, inStock: inStock, delivery: nil,
                        url: "https://\(source).example", checkedAt: now, status: status, method: "JSON-LD", note: nil)
        }
        let result = CompareResult.make(request: request, records: [offer("a", 12000, .found), offer("b", 9000, .found), offer("c", 8000, .found, inStock: false),
                                                                    offer("d", nil, .blocked), offer("e", 10000, .found)], now: now)
        #expect(result.cheapest?.source == "b")
        #expect(result.ranked.map(\.source) == ["b", "e", "a"])
        #expect(!result.ranked.contains { ["c", "d"].contains($0.source) })
        #expect(result.sourcesChecked == 5)
    }

    @Test func sitesAreNamedEvenWhenTheyAreAddresses() {
        #expect(SourceDirectory.name(forHost: "127.0.0.1:8791") == "127.0.0.1:8791")
        #expect(SourceDirectory.name(forHost: "shop.example.in") != "0")
        #expect(SourceDirectory.name(forHost: "localhost:3000") == "localhost:3000")
        #expect(CompareSkill.siteKey(URL(string: "https://www.store.example/p")!) == "store.example")
        #expect(CompareSkill.siteKey(URL(string: "http://127.0.0.1:8791/p")!) != CompareSkill.siteKey(URL(string: "http://127.0.0.1:8792/p")!))
    }

    // MARK: Drafts

    @Test func draftCleaningRemovesWhatModelsAddAround() {
        #expect(DraftWriter.clean("Sure! Here's the draft:\nHi Priya, running late.") == "Hi Priya, running late.")
        #expect(DraftWriter.clean("\u{201C}Hi Priya\u{201D}") == "Hi Priya")
        #expect(DraftWriter.clean("```\nprint(1)\n```") == "print(1)")
        #expect(DraftWriter.clean("```python\nprint(1)\n```") == "print(1)")
        #expect(DraftWriter.clean("  Plain text.  ") == "Plain text.")
        #expect(DraftWriter.clean("Okay, here is a prompt:\nDesign a logo.") == "Design a logo.")
        #expect(DraftWriter.isDraftRequest("write a prompt for a logo"))
        #expect(DraftWriter.isDraftRequest("draft it"))
        #expect(!DraftWriter.isDraftRequest("what is a prompt"))
    }

    // MARK: Planner keys

    @Test func thePlannerReadsReasonContractFoundAndUnmet() throws {
        let geometry = CaptureGeometry(screenNumber: 1, pixelSize: CGSize(width: 1280, height: 800), displayFrame: CGRect(x: 0, y: 0, width: 1440, height: 900))
        func parse(_ json: String) throws -> PlannerReply { try ComputerPlanner.parse(json, captures: [geometry], primaryHeight: 900) }
        #expect(try parse(#"{"check":"ok","action":{"type":"ask_user","reason":"sign_in","question":"Please log in"}}"#).next == .askUser("Please log in", reason: "sign_in"))
        #expect(try parse(#"{"check":"ok","action":{"type":"ask_user","question":"Which one?"}}"#).next == .askUser("Which one?", reason: nil))
        let first = try parse(#"{"check":"first","found":"₹999 at Store A","contract":{"goal":"cheapest kettle","deliverable":"answer","done_criteria":["5 sources"],"defaults":["new"]},"action":{"type":"scroll","dy":600}}"#)
        #expect(first.found == "₹999 at Store A")
        #expect(first.contract?.goal == "cheapest kettle" && first.contract?.doneCriteria == ["5 sources"] && first.contract?.defaults == ["new"])
        let done = try parse(#"{"check":"ok","action":{"type":"done","summary":"Done.","unmet":["the note isn't saved"]}}"#)
        #expect(done.unmetCriteria == ["the note isn't saved"])
        #expect(try parse(#"{"check":"ok","found":"   ","action":{"type":"done","summary":"Done."}}"#).found == nil)
    }
}
