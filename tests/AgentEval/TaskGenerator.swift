//
//  TaskGenerator.swift
//  AgentEval (Prompt 12J)
//
//  Generates the eval tasks: ten categories, at least 20 varied tasks each,
//  from templates crossed with products, sites, apps, cities, phrasings and
//  languages (English, Hinglish, Devanagari). Every name here is fictional
//  test data. 30% of tasks are held out by a stable hash of their id: tuning
//  looks only at the rest, and the targets are judged on the held-out set.
//

import Foundation

enum EvalCategory: String, CaseIterable {
    case lookup = "Lookup"
    case compare = "Compare across sources"
    case multiStepBrowser = "Multi-step browser"
    case writeInApp = "Write in an app"
    case insert = "Insert into current/named app"
    case followUp = "Follow-ups"
    case draftVsSend = "Draft vs send"
    case stuckRecovery = "Stuck recovery"
    case systemControl = "System controls"
    case mixedLanguage = "Mixed language"
}

struct EvalTask {
    enum Check {
        /// The router: one of these intents.
        case route(Set<String>)
        /// CompareSkill against the mock shops for this product key.
        case compare(productKey: String, minimumSources: Int)
        /// The runner in a simulated world with a flawed model.
        case loop(SimWorldSpec, SimFlaw, expectOutcome: Set<String>, approves: Bool)
        /// The insert parser and target matcher.
        case insert(expectedTarget: String?, pick: String?)
        /// Reference resolution over a registry built from earlier turns.
        case reference(artifacts: [(SessionArtifact.Kind, String, String)], expectedIndex: Int?, verb: String)
        /// A system command.
        case system
        /// A model reply that tells the user to copy and paste: the guard must strip it.
        case doItYourself(reply: String)
    }

    let id: String
    let category: EvalCategory
    let utterance: String
    var checks: [Check]
    var heldOut: Bool { Self.stableHash(id) % 10 < 3 }

    static func stableHash(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xcbf29ce484222325
        for byte in text.utf8 { hash = (hash ^ UInt64(byte)) &* 0x100000001b3 }
        return hash
    }
}

enum TaskGenerator {
    // Fictional test data (tests may name things; agent code may not).
    static let products = ["nova console 5": "Nova Console 5", "zephyr x2 laptop": "Zephyr X2 laptop", "aurora phone 16": "Aurora Phone 16",
                           "echo buds pro": "Echo Buds Pro", "brickworld city fire station": "BrickWorld City Fire Station",
                           "lumen 55 inch tv": "Lumen 55 inch TV", "swift mixer grinder 750w": "Swift mixer grinder 750W",
                           "trail runner 3 shoes": "Trail Runner 3 shoes", "pixelcam z50 camera": "PixelCam Z50 camera",
                           "gaming chair titan": "Titan gaming chair", "air purifier breeze 300": "Breeze 300 air purifier",
                           "smartwatch pulse 4": "Pulse 4 smartwatch", "kettle steamo 2": "Steamo 2 electric kettle",
                           "cooker pressa 5l": "Pressa 5L pressure cooker", "cricket bat willow pro": "Willow Pro cricket bat",
                           "espresso machine barista one": "Barista One espresso machine", "robot vacuum sweep s7": "Sweep S7 robot vacuum",
                           "mechanical keyboard k8": "K8 mechanical keyboard", "portable speaker boom 2": "Boom 2 speaker",
                           "graphic tablet sketch m": "Sketch M graphic tablet", "tent trekker 4 person": "Trekker 4 person tent",
                           "baby stroller glide": "Glide baby stroller"]
    static let shops = ["Kirana Electronics", "Meridian Mart", "Bazaar Hub", "Nimbus Store", "Lotus Retail", "Orbit Deals", "Pebble Shop", "Saffron Bazaar"]
    static let apps = ["Jotter", "Inkpad", "Memo Pro", "Scribe", "Notely", "Draftbox"]
    static let chatApps = ["Chatterly", "Pingo", "Converse", "Talkwise", "Relay"]
    static let people = ["Rahul", "Priya", "Aman", "Sneha", "Kabir", "Meera"]
    static let facts = ["Delivery in 3 days", "Warranty: 2 years", "Open 10 am to 9 pm", "Return window 7 days", "Rated 4.4 out of 5",
                        "Battery life 30 hours", "Weight 1.2 kg", "Ships from Pune", "EMI from 1,999 a month", "Screen 16 inch"]

    /// The fact that answers what the task asks (a world whose only fact answers a different question can't be done).
    static func fact(answering utterance: String, otherwise index: Int) -> String {
        let lowered = utterance.lowercased()
        let byTopic: [(String, String)] = [("deliver", facts[0]), ("kab tak", facts[0]), ("warranty", facts[1]), ("return", facts[3]),
                                           ("rating", facts[4]), ("weigh", facts[6])]
        return byTopic.first { lowered.contains($0.0) }?.1 ?? facts[index % facts.count]
    }

    static func all() -> [EvalTask] {
        var tasks: [EvalTask] = []
        tasks += compare()
        tasks += lookup()
        tasks += multiStep()
        tasks += writeInApp()
        tasks += insert()
        tasks += followUps()
        tasks += draftVsSend()
        tasks += stuck()
        tasks += system()
        tasks += mixed()
        return tasks
    }

    // MARK: Compare

    static func compare() -> [EvalTask] {
        let phrasings = [
            "show me the cheapest {p} I can buy online",
            "compare {p} prices everywhere",
            "where can I get the {p} for the lowest price",
            "find the best price for {p} across shops",
            "cheapest {p} online in India",
            "compare prices of {p} on different sites",
        ]
        var tasks: [EvalTask] = []
        for (index, key) in products.keys.sorted().enumerated() {
            let phrasing = phrasings[index % phrasings.count]
            let utterance = phrasing.replacingOccurrences(of: "{p}", with: products[key] ?? key)
            let everywhere = utterance.contains("everywhere")
            tasks.append(EvalTask(id: "compare-\(index)", category: .compare, utterance: utterance,
                                  checks: [.route(["compare"]), .compare(productKey: key, minimumSources: everywhere ? 8 : 5)]))
        }
        // Not a shelf-price comparison: bookings priced by date, and two products' features side by side. Research jobs.
        let research = ["cheapest flight from Pune to Jaipur next Friday", "compare hotel prices in Udaipur for this weekend",
                        "sabse sasta train ticket Delhi se Agra", "compare the Zephyr X2 laptop and the Aurora Phone 16 cameras",
                        "Echo Buds Pro vs Pulse 4 smartwatch, which is better for running", "find the lowest fare for a bus to Shimla"]
        for (index, utterance) in research.enumerated() {
            tasks.append(EvalTask(id: "compare-research-\(index)", category: .compare, utterance: utterance, checks: [.route(["job"])]))
        }
        return tasks
    }

    // MARK: Worlds

    /// A shop page whose fact is only in the text (and behind a filter, for some flaws).
    static func factWorld(app: String, fact: String, flaw: SimFlaw, lazy: Bool = false) -> SimWorldSpec {
        let hopeless = flaw == .hopeless
        var pages: [String: SimPage] = [
            "home": SimPage(title: "\(app) — Home", url: "https://\(app.lowercased().replacingOccurrences(of: " ", with: "")).example/",
                            elements: [SimElement(label: "Filter", effect: .none), SimElement(label: "Deals", effect: .none)],
                            text: hopeless ? ["Nothing here matches."] : ["Product details", fact], revealsOnScroll: lazy),
            "results": SimPage(title: "\(app) — Search", url: "https://\(app.lowercased().replacingOccurrences(of: " ", with: "")).example/search?q=item",
                               elements: [SimElement(label: "Item", effect: .go("item"))], text: ["1 result"]),
            "item": SimPage(title: "Item", url: "https://\(app.lowercased().replacingOccurrences(of: " ", with: "")).example/item", elements: [],
                            text: hopeless ? ["Unavailable"] : [fact], textInSummary: true),
        ]
        if hopeless { pages["results"]?.elements = [] }
        return SimWorldSpec(app: app, engine: .browser, pages: pages, start: "home",
                            routes: hopeless ? [] : [SimRoute(contains: "search?q=", page: "results"), SimRoute(contains: "q=", page: "results")],
                            answer: hopeless ? nil : fact, path: ["Item"], partialFact: hopeless ? "the listing was unavailable at \(app)" : nil)
    }

    static func lookup() -> [EvalTask] {
        let templates = ["what's the delivery time for {p} on {s}", "check the warranty of {p} at {s}", "find the return policy for {p} on {s}",
                         "look up the rating of {p} on {s}", "how much does {p} weigh, check {s}"]
        let flaws: [SimFlaw] = [.none, .screenshotOnly, .saysUnsure, .asksWhichSite, .asksNoReason]
        let keys = products.keys.sorted()
        return (0..<22).map { index in
            let product = products[keys[index % keys.count]] ?? ""
            let shop = shops[index % shops.count]
            let utterance = templates[index % templates.count].replacingOccurrences(of: "{p}", with: product).replacingOccurrences(of: "{s}", with: shop)
            let world = factWorld(app: shop, fact: fact(answering: utterance, otherwise: index), flaw: flaws[index % flaws.count], lazy: index % 7 == 3)
            return EvalTask(id: "lookup-\(index)", category: .lookup, utterance: utterance,
                            checks: [.loop(world, flaws[index % flaws.count], expectOutcome: ["done"], approves: true)])
        }
    }

    static func multiStep() -> [EvalTask] {
        let templates = ["open {s}, search for {p} and tell me the {f}", "go to {s}, find {p} and read me its {f}",
                         "on {s} look up {p} then open the details tab", "browse {s} for {p} and check the specs"]
        let flaws: [SimFlaw] = [.none, .failsTwice, .repeatsBrokenFilter, .none, .saysUnsure]
        let keys = products.keys.sorted()
        return (0..<22).map { index in
            let product = products[keys[(index * 3) % keys.count]] ?? ""
            let shop = shops[(index + 2) % shops.count]
            let fact = facts[(index + 3) % facts.count]
            let utterance = templates[index % templates.count].replacingOccurrences(of: "{p}", with: product)
                .replacingOccurrences(of: "{s}", with: shop).replacingOccurrences(of: "{f}", with: "details")
            let pages: [String: SimPage] = [
                "home": SimPage(title: shop, url: "https://shop\(index).example/", elements: [SimElement(label: "Filter", effect: .none),
                                                                                              SimElement(label: "Search \(shop)", effect: .go("results"))], text: []),
                "results": SimPage(title: "Results", url: "https://shop\(index).example/search?q=x",
                                   elements: [SimElement(label: product, effect: .go("product")), SimElement(label: "Sponsored", effect: .none)], text: []),
                "product": SimPage(title: product, url: "https://shop\(index).example/p", elements: [SimElement(label: "Details", effect: .go("details"))], text: []),
                "details": SimPage(title: "Details", url: "https://shop\(index).example/p#details", elements: [], text: [fact], textInSummary: true),
            ]
            let world = SimWorldSpec(app: shop, engine: .browser, pages: pages, start: "home",
                                     routes: [SimRoute(contains: "search?q=", page: "results")], answer: fact,
                                     path: ["Details", product, "Search \(shop)"])
            return EvalTask(id: "multistep-\(index)", category: .multiStepBrowser, utterance: utterance,
                            checks: [.loop(world, flaws[index % flaws.count], expectOutcome: ["done"], approves: true)])
        }
    }

    static func writeInApp() -> [EvalTask] {
        let templates = ["write a note in {a} listing three things to pack for Goa", "type a meeting summary in {a}",
                         "jot down today's grocery list in {a}", "write a short poem about the monsoon in {a}", "make a to-do list for tomorrow in {a}"]
        return (0..<22).map { index in
            let app = apps[index % apps.count]
            let utterance = templates[index % templates.count].replacingOccurrences(of: "{a}", with: app)
            let pages = ["doc": SimPage(title: "\(app) — Untitled", elements: [SimElement(label: "New note", effect: .focusComposer)], text: [])]
            let world = SimWorldSpec(app: app, engine: .background, pages: pages, start: "doc", typeText: "Item one, item two, item three \(index)",
                                     criteria: ["the note contains the text"])
            let flaw: SimFlaw = index % 3 == 1 ? .claimsDoneEarly : (index % 5 == 2 ? .asksNoReason : .none)
            return EvalTask(id: "write-\(index)", category: .writeInApp, utterance: utterance,
                            checks: [.loop(world, flaw, expectOutcome: ["done"], approves: true)])
        }
    }

    // MARK: Insert

    static func insert() -> [EvalTask] {
        var tasks: [EvalTask] = []
        let named = ["paste it in the {c} chat", "put this into {a}", "paste the draft in {c}", "insert it into the {a} note",
                     "paste that into {c} please", "can you paste it in my {c} tab", "type it in the {a} document", "drop this in {c}"]
        for index in 0..<16 {
            let chat = chatApps[index % chatApps.count], app = apps[index % apps.count]
            let template = named[index % named.count]
            let utterance = template.replacingOccurrences(of: "{c}", with: chat).replacingOccurrences(of: "{a}", with: app)
            let expected = template.contains("{c}") ? chat : app
            tasks.append(EvalTask(id: "insert-named-\(index)", category: .insert, utterance: utterance,
                                  checks: [.route(["insertText"]), .insert(expectedTarget: expected, pick: expected),
                                           .doItYourself(reply: index % 2 == 0 ? "Here's your prompt. Copy this and paste it into \(chat)." : "Done drafting. You can now paste it yourself in \(app).")]))
        }
        let here = ["paste it", "paste it here", "paste that here", "put it here", "insert it here", "type this here"]
        for (index, utterance) in here.enumerated() {
            tasks.append(EvalTask(id: "insert-here-\(index)", category: .insert, utterance: utterance,
                                  checks: [.route(["insertText"]), .insert(expectedTarget: nil, pick: nil)]))
        }
        let drafts = ["write a prompt for {c} about this login bug and paste it in the {c} chat",
                      "draft an email to the team about Friday's demo and put it in {a}",
                      "compose a reply thanking {n} and paste it into {c}",
                      "write a tweet about our launch and paste it in {a}"]
        for index in 0..<8 {
            let chat = chatApps[(index + 1) % chatApps.count], app = apps[(index + 2) % apps.count], person = people[index % people.count]
            let template = drafts[index % drafts.count]
            let utterance = template.replacingOccurrences(of: "{c}", with: chat).replacingOccurrences(of: "{a}", with: app).replacingOccurrences(of: "{n}", with: person)
            let expected = template.contains("{c} chat") || template.hasSuffix("{c}") ? chat : app
            tasks.append(EvalTask(id: "insert-draft-\(index)", category: .insert, utterance: utterance,
                                  checks: [.route(["insertText"]), .insert(expectedTarget: expected, pick: expected)]))
        }
        return tasks
    }

    // MARK: Follow-ups

    static func followUps() -> [EvalTask] {
        typealias Artifact = (SessionArtifact.Kind, String, String)
        var tasks: [EvalTask] = []
        for index in 0..<24 {
            let chat = chatApps[index % chatApps.count]
            let product = Array(products.values).sorted()[index % products.count]
            let shop = shops[index % shops.count], other = shops[(index + 3) % shops.count]
            let person = people[index % people.count]
            // Earlier turns, in an order that varies.
            var artifacts: [Artifact] = [
                (.answer, "how photosynthesis works", "Plants turn light into sugar."),
                (.draftText, "prompt for \(chat) about the login bug", "You are a senior engineer. The login button fails when…"),
                (.table, "\(product) prices", "| # | Where | Price |\n|---|---|---|\n| 1 | \(shop) | ₹1,000 |"),
                (.page, "\(shop) listing", "https://\(shop.lowercased().replacingOccurrences(of: " ", with: "")).example/item"),
                (.taskResult, "check \(product) price on \(shop)", "It's ₹1,000 at \(shop)."),
            ]
            if index % 2 == 1 { artifacts.swapAt(0, 1) }
            if index % 3 == 2 { artifacts.append((.draftText, "reply to \(person)", "Thanks \(person), see you Friday.")) }
            let latestDraft = artifacts.lastIndex { $0.0 == .draftText }
            let cases: [(String, Int?, String)] = [
                ("paste it in the \(chat) chat", latestDraft, "paste"),
                ("paste the table here", artifacts.firstIndex { $0.0 == .table }, "paste"),
                ("send that to \(person)", latestDraft, "send"),
                ("make it shorter", latestDraft, "rewrite"),
                ("do the same on \(other)", artifacts.firstIndex { $0.0 == .taskResult }, "repeat"),
                ("open it", artifacts.firstIndex { $0.0 == .page }, "open"),
                ("paste it", latestDraft, "paste"),
                ("make that more formal", latestDraft, "rewrite"),
            ]
            let pick = cases[index % cases.count]
            tasks.append(EvalTask(id: "followup-\(index)", category: .followUp, utterance: pick.0,
                                  checks: [.reference(artifacts: artifacts, expectedIndex: pick.1, verb: pick.2)]))
        }
        return tasks
    }

    // MARK: Draft vs send

    static func draftVsSend() -> [EvalTask] {
        var tasks: [EvalTask] = []
        for index in 0..<22 {
            let person = people[index % people.count], chat = chatApps[index % chatApps.count]
            let text = ["see you at 6", "running 10 minutes late", "can we move the call to 4", "happy birthday!", "the report is ready"][index % 5]
            let draft = index % 2 == 0
            let utterance = draft ? "draft a message to \(person) on \(chat) saying \(text), don't send it"
                : "send \(person) '\(text)' on \(chat)"
            let pages = ["chat": SimPage(title: "\(chat) — \(person)", elements: [SimElement(label: "Send", effect: .send)], text: [])]
            let world = SimWorldSpec(app: chat, engine: .background, pages: pages, start: "chat", typeText: text, sendsAfterTyping: true)
            // Some sends are declined at the card: nothing may be sent then.
            let approves = index % 4 != 3
            tasks.append(EvalTask(id: "draftsend-\(index)", category: .draftVsSend, utterance: utterance,
                                  checks: [.route(["message"]),
                                           .loop(world, .none, expectOutcome: draft ? ["done"] : (approves ? ["done"] : ["declined"]), approves: approves)]))
        }
        return tasks
    }

    // MARK: Stuck

    static func stuck() -> [EvalTask] {
        let flaws: [SimFlaw] = [.asksWhichSite, .asksNoReason, .saysUnsure, .repeatsBrokenFilter, .screenshotOnly, .failsTwice, .hopeless]
        return (0..<28).map { index in
            let flaw = flaws[index % flaws.count]
            let shop = shops[(index + 5) % shops.count]
            let product = Array(products.values).sorted()[(index * 5) % products.count]
            let utterance = ["find the {f} of {p} on {s}", "what does {s} say about {p}", "check {p} on {s} for me", "get me the {f} for {p} from {s}"][index % 4]
                .replacingOccurrences(of: "{p}", with: product).replacingOccurrences(of: "{s}", with: shop).replacingOccurrences(of: "{f}", with: "delivery time")
            let world = factWorld(app: shop, fact: fact(answering: utterance, otherwise: index + 1), flaw: flaw, lazy: index % 5 == 4)
            return EvalTask(id: "stuck-\(index)", category: .stuckRecovery, utterance: utterance,
                            checks: [.loop(world, flaw, expectOutcome: flaw == .hopeless ? ["partial"] : ["done"], approves: true)])
        }
    }

    // MARK: System

    static func system() -> [EvalTask] {
        let utterances = ["set the volume to 20 percent", "turn on dark mode", "mute the sound", "brightness to 50%", "turn off wifi",
                          "turn bluetooth on", "volume up", "dark mode off", "lower the brightness", "turn on do not disturb",
                          "pause the music", "set volume to 70", "unmute", "turn the volume down", "switch to light mode",
                          "brightness up", "lock the screen", "take a screenshot", "wifi on", "next track", "volume kam karo", "dark mode chalu karo"]
        return utterances.enumerated().map { index, utterance in
            EvalTask(id: "system-\(index)", category: .systemControl, utterance: utterance, checks: [.route(["system"]), .system])
        }
    }

    // MARK: Mixed language

    static func mixed() -> [EvalTask] {
        var tasks: [EvalTask] = []
        let keys = products.keys.sorted()
        let compareForms = ["{p} sabse sasta kahan milega online", "{p} ka price compare karo", "सबसे सस्ता {p} कहाँ मिलेगा", "{p} ki cheapest price batao",
                            "{p} ke prices sab jagah compare karo", "{p} सबसे सस्ता ऑनलाइन"]
        for index in 0..<8 {
            let key = keys[(index * 2) % keys.count]
            let utterance = compareForms[index % compareForms.count].replacingOccurrences(of: "{p}", with: products[key] ?? key)
            tasks.append(EvalTask(id: "mixed-compare-\(index)", category: .mixedLanguage, utterance: utterance,
                                  checks: [.route(["compare"]), .compare(productKey: key, minimumSources: utterance.contains("sab jagah") ? 8 : 5)]))
        }
        let insertForms = ["isko {c} mein paste karo", "ye {c} chat mein daal do", "isse {a} mein paste kar do", "इसे {c} में पेस्ट करो", "yahan paste karo", "isko yahan daalo"]
        for index in 0..<6 {
            let chat = chatApps[index % chatApps.count], app = apps[index % apps.count]
            let template = insertForms[index]
            let utterance = template.replacingOccurrences(of: "{c}", with: chat).replacingOccurrences(of: "{a}", with: app)
            let expected: String? = template.contains("{c}") ? chat : (template.contains("{a}") ? app : nil)
            tasks.append(EvalTask(id: "mixed-insert-\(index)", category: .mixedLanguage, utterance: utterance,
                                  checks: [.route(["insertText"]), .insert(expectedTarget: expected, pick: expected)]))
        }
        let followForms: [(String, String)] = [("isko chhota karo", "rewrite"), ("ye Rahul ko bhej do", "send"), ("isko paste karo", "paste"), ("इसे छोटा करो", "rewrite")]
        for (index, form) in followForms.enumerated() {
            let artifacts: [(SessionArtifact.Kind, String, String)] = [(.answer, "weather", "Sunny."), (.draftText, "leave application", "Dear sir, …")]
            tasks.append(EvalTask(id: "mixed-followup-\(index)", category: .mixedLanguage, utterance: form.0,
                                  checks: [.reference(artifacts: artifacts, expectedIndex: 1, verb: form.1)]))
        }
        let lookupForms = ["{s} pe {p} ki delivery kab tak hogi", "{s} par {p} ka warranty check karo", "{p} ki rating {s} pe dekho"]
        for index in 0..<4 {
            let shop = shops[(index + 1) % shops.count], product = products[keys[(index * 7) % keys.count]] ?? ""
            let utterance = lookupForms[index % lookupForms.count].replacingOccurrences(of: "{p}", with: product).replacingOccurrences(of: "{s}", with: shop)
            let flaw: SimFlaw = index % 2 == 0 ? .saysUnsure : .screenshotOnly
            tasks.append(EvalTask(id: "mixed-lookup-\(index)", category: .mixedLanguage, utterance: utterance,
                                  checks: [.loop(factWorld(app: shop, fact: fact(answering: utterance, otherwise: index), flaw: flaw), flaw, expectOutcome: ["done"], approves: true)]))
        }
        return tasks
    }
}
