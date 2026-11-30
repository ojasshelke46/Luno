//
//  MessagingHarness.swift
//  Prompt 12G part 3: 20 message requests (WhatsApp, Telegram, iMessage;
//  English, Hinglish, Devanagari) through the real CompanionManager router.
//  Each must pick the right native app, contact and text; missing pieces are
//  asked for one at a time; "Which Rahul?" appears when two fit; app names
//  open the app and are never searched for. Installed apps and contacts are
//  a fixed test list; nothing is sent and no app is opened.
//
//    scripts/test-messaging.sh
//

import AppKit

@MainActor
final class SilentBrain: LLMProvider {
    let displayName = "Silent stub"
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.yield("[POINT:none] Okay."); $0.finish() }
    }
}

@main
struct MessagingHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static func main() async {
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-messaging-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [SilentBrain()], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        manager.appResolverOverride = AppResolver(apps: [
            InstalledApp(name: "WhatsApp", bundleID: "net.whatsapp.WhatsApp", url: URL(fileURLWithPath: "/Applications/WhatsApp.app")),
            InstalledApp(name: "Telegram", bundleID: "ru.keepcoder.Telegram", url: URL(fileURLWithPath: "/Applications/Telegram.app")),
            InstalledApp(name: "Messages", bundleID: "com.apple.MobileSMS", url: URL(fileURLWithPath: "/System/Applications/Messages.app")),
            InstalledApp(name: "Google Chrome", bundleID: "com.google.Chrome", url: URL(fileURLWithPath: "/Applications/Google Chrome.app")),
        ])
        var contacts = ["Rahul Sharma", "Priya Patel", "Neha Gupta", "Aman Sharma", "Mom", "Dad", "Papa", "Ankit"]
        ContactDirectory.shared.extraNames = { contacts }
        var plans: [(MessageSlots, EnginePlan)] = []
        var opened: [InstalledApp] = []
        var spoken: [String] = []
        var toolLanes: [Intent] = []
        manager.messagePlanObserver = { slots, plan, _ in plans.append((slots, plan)) }
        manager.appOpenObserver = { opened.append($0) }
        manager.spokenLineObserver = { spoken.append($0) }
        manager.toolLaneObserver = { intent, _ in toolLanes.append(intent) }

        let cases: [(String, String, String, String)] = [
            ("send message on WhatsApp to Rahul, good morning", "WhatsApp", "Rahul Sharma", "good morning"),
            ("WhatsApp Rahul good morning", "WhatsApp", "Rahul Sharma", "good morning"),
            ("Send Rahul a WhatsApp saying I'll be late", "WhatsApp", "Rahul Sharma", "I'll be late"),
            ("tell Priya on WhatsApp that the meeting moved to 4", "WhatsApp", "Priya Patel", "the meeting moved to 4"),
            ("message Mom on WhatsApp: reached home", "WhatsApp", "Mom", "reached home"),
            ("Rahul ko WhatsApp pe bolo good morning", "WhatsApp", "Rahul Sharma", "good morning"),
            ("WhatsApp pe Rahul ko good night bhejo", "WhatsApp", "Rahul Sharma", "good night"),
            ("राहुल को व्हाट्सएप पर गुड मॉर्निंग भेजो", "WhatsApp", "Rahul Sharma", "गुड मॉर्निंग"),
            ("hey Luno can you WhatsApp Aman Sharma that I'm on my way", "WhatsApp", "Aman Sharma", "I'm on my way"),
            ("send a WhatsApp message to +91 98765 43210 saying hello", "WhatsApp", "+919876543210", "hello"),
            ("send a message on Telegram to Neha saying call me", "Telegram", "Neha Gupta", "call me"),
            ("Telegram Neha see you tomorrow", "Telegram", "Neha Gupta", "see you tomorrow"),
            ("Neha ko telegram pe message karo ki main aa raha hoon", "Telegram", "Neha Gupta", "main aa raha hoon"),
            ("text Priya on iMessage see you at 5", "Messages", "Priya Patel", "see you at 5"),
            ("iMessage Dad I'll call you tonight", "Messages", "Dad", "I'll call you tonight"),
            ("send an iMessage to Priya saying happy birthday", "Messages", "Priya Patel", "happy birthday"),
            ("message Ankit on iMessage that the cab is here", "Messages", "Ankit", "the cab is here"),
            ("Papa ko iMessage karo ki dinner ready hai", "Messages", "Papa", "dinner ready hai"),
        ]
        var right = 0
        for (sentence, app, contact, text) in cases {
            plans.removeAll()
            let handled = manager.routeIntent(sentence, source: .voice)
            let plan = plans.first
            let who = plan?.0.phone.map { "+" + $0 } ?? plan?.0.contact
            let ok = handled && plan?.1.engine == .background && plan?.1.appName == app && who == contact && plan?.0.text == text
            if ok { right += 1 } else { print("      \(sentence) → \(plan.map { "\($0.1.engine) \($0.1.appName) · \($0.0.contact ?? $0.0.phone ?? "-") · \($0.0.text ?? "-")" } ?? "no plan")") }
        }
        // Two that need one short question each.
        plans.removeAll(); spoken.removeAll()
        _ = manager.routeIntent("send a WhatsApp to Rahul", source: .voice)
        let askedText = spoken.last ?? ""
        _ = manager.routeIntent("I'll call you after the lecture", source: .voice)
        let filledText = plans.first.map { $0.1.appName == "WhatsApp" && $0.0.contact == "Rahul Sharma" && $0.0.text == "I'll call you after the lecture" } ?? false
        if askedText == "What should I say to Rahul Sharma?" && filledText { right += 1 } else { print("      missing text: asked \"\(askedText)\", plan \(String(describing: plans.first?.0))") }
        plans.removeAll(); spoken.removeAll()
        _ = manager.routeIntent("send good morning on WhatsApp", source: .voice)
        let askedWho = spoken.last ?? ""
        _ = manager.routeIntent("Neha", source: .voice)
        let filledWho = plans.first.map { $0.1.appName == "WhatsApp" && $0.0.contact == "Neha Gupta" && $0.0.text == "good morning" } ?? false
        if askedWho == "Who should I send it to?" && filledWho { right += 1 } else { print("      missing contact: asked \"\(askedWho)\", plan \(String(describing: plans.first?.0))") }
        check(right == 20, "\(right)/20 message requests chose the right native app, contact and text (missing pieces asked one at a time)")
        check(!toolLanes.contains(.browserTask), "none of them went to a browser search")

        // Two people called Rahul: the picker, answered by voice.
        contacts.append("Rahul Verma")
        plans.removeAll()
        _ = manager.routeIntent("WhatsApp Rahul see you at the station", source: .voice)
        let deadline = ContinuousClock.now + .seconds(3)
        while manager.computerTasks.pendingPicker == nil && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(20)) }
        let picker = manager.computerTasks.pendingPicker
        check(picker?.question == "Which Rahul?" && Set(picker?.options ?? []) == ["Rahul Sharma", "Rahul Verma"], "two Rahuls: \"Which Rahul?\" with both (\(picker?.options ?? []))")
        let second = picker?.options.firstIndex(of: "Rahul Verma") == 1 ? "the second one" : "the first one"
        _ = manager.computerTasks.answer(second)
        try? await Task.sleep(for: .milliseconds(100))
        check(plans.first?.0.contact == "Rahul Verma" && plans.first?.1.appName == "WhatsApp", "\"\(second)\" picked Rahul Verma and the message went on")

        // App names open the app; they are never searched for.
        opened.removeAll(); toolLanes.removeAll()
        _ = manager.routeIntent("open WhatsApp", source: .voice)
        _ = manager.routeIntent("WhatsApp kholo", source: .voice)
        manager.runQuickAction(QuickAction(kind: .search, value: "WhatsApp"))
        manager.runQuickAction(QuickAction(kind: .search, value: "telegram"))
        check(opened.map(\.name) == ["WhatsApp", "WhatsApp", "WhatsApp", "Telegram"] && toolLanes.isEmpty,
              "\"open WhatsApp\", \"WhatsApp kholo\" and searches for \"WhatsApp\"/\"telegram\" opened the installed apps (\(opened.map(\.name)))")
        print(failures == 0 ? "All messaging checks passed" : "\(failures) messaging check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
