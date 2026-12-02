//
//  WhatsAppFlow.swift
//  Luno
//
//  "Open WhatsApp and send Rahul 'reaching in 10 mins'": the demo case, done
//  by a fixed, fast route instead of step-by-step planning.
//   1. Open WhatsApp (the app, or WhatsApp Web when it isn't installed).
//   2. A number opens the chat by deep link with the text filled in. A name
//      is searched; the result's name must match, and several matches ask
//      "Which one?" with a small picker.
//   3. The message is typed (any script) and read back from the box.
//   4. A draft stops here: typed, never sent (Prompt 12I bug 2). Otherwise
//      the confirm card shows name, number and the exact text, unless it's
//      the user's own dictated words to a trusted contact and that's on.
//   5. The box is read back right before Enter; Luno checks the message is
//      in the chat with its tick: "Sent to Rahul ✓", with Undo for 5 s.
//  Anything unexpected hands over to the general planner with the WhatsApp
//  recipe, so the task still finishes.
//

import AppKit
import Contacts
import Foundation

nonisolated struct WhatsAppRequest: Equatable, Sendable {
    enum Recipient: Equatable, Sendable {
        /// Digits with the country code ("919876543210").
        case phone(String)
        case name(String)
    }

    let recipient: Recipient
    let message: String

    var displayName: String {
        switch recipient {
        case .name(let name): name
        case .phone(let digits): Self.formatted(digits)
        }
    }

    /// "+91 98765 43210".
    static func formatted(_ digits: String) -> String {
        guard digits.count == 12, digits.hasPrefix("91") else { return "+" + digits }
        let local = digits.dropFirst(2)
        return "+91 \(local.prefix(5)) \(local.suffix(5))"
    }

    private static let fillerWords: Set<String> = [
        "open", "and", "send", "a", "an", "the", "message", "msg", "text", "to", "on", "in", "via", "over", "using", "whatsapp", "app",
        "tell", "ping", "please", "ko", "pe", "par", "per", "bolo", "bol", "bhejo", "bhej", "do", "karo", "kar", "hey", "luno", "can",
        "you", "could", "would", "quickly", "my", "just", "then", "write", "reply", "dm", "whatsapps", "मैसेज", "भेजो", "को",
        "draft", "type", "prepare", "compose",
    ]

    static func parse(_ goal: String) -> WhatsAppRequest? {
        let lower = goal.lowercased()
        guard lower.contains("whatsapp") || lower.contains("whats app") || lower.contains("व्हाट्सएप") || lower.contains("वॉट्सऐप") else { return nil }
        // The draft and "Luno wrote this" notes are for the runner, not part of the name or message.
        var head = goal.replacingOccurrences(of: MessageIntent.draftNote, with: " ").replacingOccurrences(of: MessageIntent.lunoWroteNote, with: " ")
            .replacingOccurrences(of: "whats app", with: "whatsapp", options: .caseInsensitive)
        var message: String?
        if let quoted = quotedText(head) {
            message = quoted.text
            head.removeSubrange(quoted.range)
        } else {
            for marker in [" saying ", " that says ", " which says ", " telling ", " to say ", " ki ", " that ", ": "] {
                if let range = head.range(of: marker, options: .caseInsensitive) {
                    message = String(head[range.upperBound...])
                    head = String(head[..<range.lowerBound])
                    break
                }
            }
        }
        let trimSet = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "'\"“”‘’"))
        guard let text = message?.trimmingCharacters(in: trimSet), !text.isEmpty else { return nil }

        // A number anywhere before the message.
        if let range = head.range(of: #"\+?\d[\d\s-]{8,}\d"#, options: .regularExpression) {
            var digits = head[range].filter(\.isNumber)
            if digits.count == 10 { digits = "91" + digits }
            guard (11...15).contains(digits.count) else { return nil }
            return WhatsAppRequest(recipient: .phone(digits), message: text)
        }
        let words = head.split { $0.isWhitespace || $0 == "," || $0 == "." }.map(String.init)
        let name = words.filter { !fillerWords.contains($0.lowercased()) }.joined(separator: " ")
        guard !name.isEmpty, name.split(separator: " ").count <= 4 else { return nil }
        return WhatsAppRequest(recipient: .name(name), message: text)
    }

    /// The quoted message, double or single quotes (apostrophes inside are fine).
    static func quotedText(_ text: String) -> (text: String, range: Range<String.Index>)? {
        let patterns = [#"[\"“]([^\"”]+)[\"”]"#, #"(?:^|(?<=\s))['‘](.+)['’](?=\s|$|[.!?,])"#]
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern),
                  let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
                  let whole = Range(match.range, in: text), let inner = Range(match.range(at: 1), in: text) else { continue }
            return (String(text[inner]), whole)
        }
        return nil
    }

    /// The deep link that opens the chat with the text filled in.
    func deepLink(web: Bool) -> URL? {
        guard case .phone(let digits) = recipient else { return nil }
        guard var components = URLComponents(string: web ? "https://web.whatsapp.com/send" : "whatsapp://send") else { return nil }
        components.queryItems = [URLQueryItem(name: "phone", value: digits), URLQueryItem(name: "text", value: message)]
        return components.url
    }
}

/// "Which Rahul?": a few options, picked by click or by voice.
nonisolated struct PickerCard: Equatable, Sendable {
    let question: String
    let options: [String]

    static let ordinals: [(words: Set<String>, index: Int)] = [
        (["first", "1", "1st", "pehla", "pehle", "top"], 0), (["second", "2", "two", "2nd", "doosra", "dusra"], 1),
        (["third", "3", "three", "3rd", "teesra", "tisra"], 2), (["fourth", "4", "four", "4th"], 3), (["fifth", "5", "five", "5th"], 4),
    ]

    /// "the second one" → 1; "Rahul Verma" → its index; nil if unclear.
    static func match(_ answer: String, in options: [String]) -> Int? {
        let words = Set(SystemCommandParser.normalise(answer).split(separator: " ").map(String.init))
        let scored = options.enumerated().map { index, option -> (Int, Int) in
            let optionWords = Set(SystemCommandParser.normalise(option).split(separator: " ").map(String.init))
            return (index, optionWords.intersection(words).count)
        }
        // A distinguishing word ("Verma") wins over an ordinal.
        if let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0, scored.filter({ $0.1 == best.1 }).count == 1 { return best.0 }
        if words.contains("last") { return options.isEmpty ? nil : options.count - 1 }
        return ordinals.first { !$0.words.isDisjoint(with: words) && $0.index < options.count }?.index
    }
}

nonisolated enum WhatsAppScreen {
    static let bundleIDs = ["net.whatsapp.WhatsApp", "desktop.WhatsApp"]
    static let inputRoles: Set<String> = ["AXTextArea", "AXTextField", "AXComboBox", "AXSearchField"]

    static func searchField(in elements: [ScreenElement]) -> ScreenElement? {
        elements.first { $0.role == "AXSearchField" }
            ?? elements.first { inputRoles.contains($0.role) && ($0.label.lowercased().contains("search") || ($0.value ?? "").lowercased().contains("search")) }
    }

    /// The message box: labelled for messages, else the lowest text input that isn't search.
    static func composer(in elements: [ScreenElement]) -> ScreenElement? {
        let inputs = elements.filter { inputRoles.contains($0.role) && !$0.isSecure && $0.role != "AXSearchField" && !$0.label.lowercased().contains("search") }
        return inputs.first { ["message", "type a", "compose"].contains(where: $0.label.lowercased().contains) }
            ?? inputs.max { $0.frame.midY < $1.frame.midY }
    }

    /// A chat row's name: its label up to the first comma or line break.
    static func displayName(_ label: String) -> String {
        String(label.split(whereSeparator: { $0 == "," || $0 == "\n" }).first ?? "").trimmingCharacters(in: .whitespaces)
    }

    /// Chats whose name has every word of `name` (as word starts), best first, distinct.
    static func candidates(for name: String, in elements: [ScreenElement], excluding: Set<String>) -> [(name: String, id: String)] {
        let wanted = name.lowercased().split(separator: " ").map(String.init)
        var seen: Set<String> = []
        var results: [(name: String, id: String)] = []
        for element in elements where !excluding.contains(element.id) && ["AXButton", "AXCell", "AXRow", "AXStaticText", "AXLink", "AXGroup"].contains(element.role) {
            let display = displayName(element.label)
            let words = display.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
            // Every word as a word start, or the same name in another script or spelling ("राहुल" = "Rahul").
            let fits = wanted.allSatisfy({ part in words.contains { $0.hasPrefix(part) } }) || ContactMatcher.score(name, display) >= 0.8
            guard !display.isEmpty, display.count <= 60, fits, !seen.contains(display.lowercased()) else { continue }
            seen.insert(display.lowercased())
            results.append((display, element.id))
        }
        return results.sorted { first, second in
            let firstExact = first.name.lowercased() == name.lowercased(), secondExact = second.name.lowercased() == name.lowercased()
            return firstExact != secondExact ? firstExact : first.name.count < second.name.count
        }
    }

    static func sameText(_ first: String?, _ second: String) -> Bool {
        func clean(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\u{FFFC}", with: "") }
        return clean(first ?? "") == clean(second)
    }

    static let statusPattern = #"(\bsent\b|\bdelivered\b|\bread\b|✓|✔|\bseen\b)"#
}

/// The phone number saved for a name in Contacts, only if Luno already has
/// Contacts access (it never asks just for this).
@MainActor
enum ContactNumbers {
    static func number(for name: String) -> String? {
        guard CNContactStore.authorizationStatus(for: .contacts) == .authorized else { return nil }
        let keys = [CNContactPhoneNumbersKey, CNContactGivenNameKey, CNContactFamilyNameKey] as [CNKeyDescriptor]
        let matches = (try? CNContactStore().unifiedContacts(matching: CNContact.predicateForContacts(matchingName: name), keysToFetch: keys)) ?? []
        guard matches.count == 1 else { return nil }
        return matches[0].phoneNumbers.first?.value.stringValue
    }
}

// MARK: - The flow

extension ComputerTaskRunner {
    enum FlowOutcome {
        case finished(Report.Outcome, String)
        /// Couldn't finish the fixed route: the planner takes over with this note.
        case handOver(String)
    }

    /// Where WhatsApp lives on this Mac. Tests point it at a bench app.
    struct WhatsAppTarget {
        /// The app to open; nil means WhatsApp Web (in a background tab when the task has one).
        var appName: String?
        /// WhatsApp Web's address (tests point it at a local fixture).
        nonisolated(unsafe) static var webAddress = "https://web.whatsapp.com"
        var webURL = WhatsAppTarget.webAddress
        static var installed: WhatsAppTarget {
            let installed = WhatsAppScreen.bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
            return WhatsAppTarget(appName: installed ? "WhatsApp" : nil)
        }
    }

    func runWhatsApp(_ request: WhatsAppRequest, goal: String) async -> (outcome: FlowOutcome, steps: [ComputerStepRecord]) {
        var steps: [ComputerStepRecord] = []
        let target = whatsAppTarget()
        let appLabel = target.appName == nil ? "WhatsApp Web" : "WhatsApp"

        @discardableResult
        func act(_ action: ComputerAction, _ activity: String, on screen: ScreenSummary? = nil) async -> ComputerActionResult {
            noteAction(action)
            setDriving(step: steps.count + 1, activity: activity, point: session.ghostPoint(for: action, on: screen))
            let result = await session.perform(action, screenshot: false).result
            steps.append(ComputerStepRecord(number: steps.count + 1, action: action.name, summary: result.summary, succeeded: result.succeeded, detail: result.detail))
            return result
        }
        func look() async -> ScreenSummary? { try? await session.readScreen(includeText: false) }
        /// Reads the screen until `condition` holds or time runs out.
        func waitFor(_ seconds: Double, _ condition: (ScreenSummary) -> Bool) async -> ScreenSummary? {
            let deadline = ContinuousClock.now + .milliseconds(Int(seconds * 1000))
            while ContinuousClock.now < deadline, !Task.isCancelled {
                if let screen = await look(), condition(screen) { return screen }
                try? await Task.sleep(for: .milliseconds(300))
            }
            return nil
        }
        let handOver = "The fixed WhatsApp route stopped; continue from the current screen."

        // 1–2. Open the chat.
        var chatName = request.displayName
        var handle: String?
        switch request.recipient {
        case .phone(let digits):
            handle = WhatsAppRequest.formatted(digits)
            guard let link = request.deepLink(web: target.appName == nil), await act(.openURL(link.absoluteString), "opening the chat").succeeded else {
                return (.handOver(handOver), steps)
            }
            guard let opened = await waitFor(target.appName == nil ? 20 : 8, { WhatsAppScreen.composer(in: $0.elements) != nil || Self.needsLogin($0) }) else {
                return (.handOver("The chat didn't open from the link. " + handOver), steps)
            }
            if Self.needsLogin(opened) { return (.finished(.failed, "Please log in to WhatsApp Web first, then ask me again."), steps) }
            if let title = opened.windowTitle, !title.isEmpty, title.lowercased() != "whatsapp", target.appName != nil { chatName = title }
        case .name(let name):
            if let appName = target.appName {
                guard await act(.focusApp(appName), "opening WhatsApp").succeeded else { return (.handOver(handOver), steps) }
            } else {
                guard await act(.openURL(target.webURL), "opening WhatsApp Web").succeeded else { return (.handOver(handOver), steps) }
            }
            guard var screen = await waitFor(target.appName == nil ? 20 : 6, { WhatsAppScreen.searchField(in: $0.elements) != nil || Self.needsLogin($0) }) else {
                return (.handOver("I couldn't find the chat search. " + handOver), steps)
            }
            if Self.needsLogin(screen) { return (.finished(.failed, "Please log in to WhatsApp Web first, then ask me again."), steps) }
            guard let search = WhatsAppScreen.searchField(in: screen.elements) else {
                return (.handOver("I couldn't find the chat search. " + handOver), steps)
            }
            await act(.click(.element(search.id)), "searching chats", on: screen)
            await act(.key("cmd+a"), "searching chats")
            await act(.typeText(name, into: nil), "searching for \(name)")
            guard !Task.isCancelled else { return (.finished(.failed, ""), steps) }
            try? await Task.sleep(for: .milliseconds(700))
            guard let results = await look() else { return (.handOver(handOver), steps) }
            screen = results
            let searchIDs = Set(results.elements.filter { WhatsAppScreen.inputRoles.contains($0.role) }.map(\.id))
            let found = WhatsAppScreen.candidates(for: name, in: results.elements, excluding: searchIDs)
            guard !found.isEmpty else { return (.finished(.failed, "I couldn't find \(name) in \(appLabel)."), steps) }
            var choice = found[0]
            let exact = found.filter { $0.name.lowercased() == name.lowercased() }
            if exact.count != 1, found.count > 1 {
                let options = Array(found.prefix(5))
                guard let index = await pick("Which \(name)?", options: options.map(\.name)), options.indices.contains(index) else {
                    return (.finished(.declined, "Okay, I didn't send anything."), steps)
                }
                choice = options[index]
                // The list may have moved while waiting.
                if let fresh = await look() { screen = fresh }
                if let row = WhatsAppScreen.candidates(for: choice.name, in: screen.elements, excluding: searchIDs).first(where: { $0.name == choice.name }) { choice = row }
            } else if exact.count == 1 {
                choice = exact[0]
            }
            await act(.click(.element(choice.id)), "opening \(choice.name)", on: screen)
            guard await waitFor(4, { WhatsAppScreen.composer(in: $0.elements) != nil && $0.elements.contains { WhatsAppScreen.displayName($0.label) == choice.name } }) != nil else {
                return (.handOver("I clicked \(choice.name) but the chat didn't open. " + handOver), steps)
            }
            chatName = choice.name
            handle = ContactNumbers.number(for: choice.name)
        }
        guard !Task.isCancelled else { return (.finished(.failed, ""), steps) }

        // 3. The message, typed and read back.
        guard var screen = await look(), let composer = WhatsAppScreen.composer(in: screen.elements) else { return (.handOver(handOver), steps) }
        func boxText(_ screen: ScreenSummary) -> String? {
            let box = WhatsAppScreen.composer(in: screen.elements)
            return box?.isFocused == true ? (screen.focusedText ?? box?.value) : box?.value
        }
        if !WhatsAppScreen.sameText(boxText(screen), request.message) {
            await act(.click(.element(composer.id)), "opening the message box", on: screen)
            if !(boxText(screen) ?? "").isEmpty { await act(.key("cmd+a"), "clearing the box") }
            await act(.typeText(request.message, into: nil), "typing the message")
            if let typed = await waitFor(2, { WhatsAppScreen.sameText(boxText($0), request.message) }) {
                screen = typed
            } else {
                // Some boxes drop fast input: set it directly and check again.
                if let again = await look(), let box = WhatsAppScreen.composer(in: again.elements) {
                    await act(.setValue(element: box.id, text: request.message), "fixing the message", on: again)
                }
                guard let fixed = await waitFor(2, { WhatsAppScreen.sameText(boxText($0), request.message) }) else {
                    return (.handOver("The message box doesn't show the message correctly. " + handOver), steps)
                }
                screen = fixed
            }
        }
        guard !Task.isCancelled else { return (.finished(.failed, ""), steps) }

        // 4. A draft stops here: typed and read back, never sent.
        if MessageIntent.mode(ofGoal: goal) == .draft {
            LunoLog.note(LunoLog.controller, "controller", "whatsapp: draft typed, not sent")
            return (.finished(.done, "It's typed in \(chatName)'s chat on \(appLabel). I didn't send it."), steps)
        }
        // The card, unless it's the user's own words to a trusted contact and that's switched on.
        let source = MessageIntent.source(ofGoal: goal)
        let verdict = ComputerSafety.messageVerdict(recipientName: chatName, handle: handle, isVerbatimDictation: source == .dictated, policy: safetyPolicy())
        if case .confirm = verdict {
            let card = ConfirmationCard(kind: .send, appName: appLabel, recipientName: chatName, recipientHandle: handle, text: request.message,
                                        detail: "Luno will press Enter in \(appLabel).", writtenByLuno: source == .lunoWrote)
            let approved = await approve(card, goal: goal, action: .key("enter"), activity: "sending the message", screen: screen)
            guard !Task.isCancelled else { return (.finished(.failed, ""), steps) }
            guard approved else { return (.finished(.declined, "Okay, I didn't send it. The message is still in the box."), steps) }
            // Read back right before Enter: the box must still hold exactly what was approved.
            guard let now = await look() else { return (.finished(.failed, "I couldn't read the message box again, so I didn't send it."), steps) }
            if let difference = MessageReadBack.mismatch(approved: request.message, inBox: boxText(now)) {
                return (.finished(.failed, difference), steps)
            }
            screen = now
        }

        // 5. Send, then find the message and its tick in the chat.
        let snippet = String(request.message.prefix(30))
        let composerID = WhatsAppScreen.composer(in: screen.elements)?.id
        // Bubbles are elements in the app, and page text on WhatsApp Web.
        func bubbleCount(_ screen: ScreenSummary, excluding box: String?) -> Int {
            let elements = screen.elements.filter { $0.id != box && ($0.label.contains(snippet) || ($0.value ?? "").contains(snippet)) }.count
            let lines = screen.recognizedText.filter { $0.contains(snippet) }.count
            return max(elements, lines - (WhatsAppScreen.composer(in: screen.elements).map { ($0.value ?? "").contains(snippet) ? 1 : 0 } ?? 0))
        }
        let earlier = bubbleCount(screen, excluding: composerID)
        await act(.key("enter"), "sending the message")
        let delivered = await waitFor(6) { screen in
            let box = WhatsAppScreen.composer(in: screen.elements)
            let emptied = (box?.value ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            return emptied && bubbleCount(screen, excluding: box?.id) > earlier
        }
        guard let delivered else {
            return (.finished(.failed, "I pressed Send, but I can't see the message in the chat yet. Please check \(appLabel)."), steps)
        }
        let ticked = delivered.elements.contains { $0.label.range(of: WhatsAppScreen.statusPattern, options: [.regularExpression, .caseInsensitive]) != nil }
            || delivered.recognizedText.contains { $0.contains(snippet) && ($0.contains("✓") || $0.range(of: WhatsAppScreen.statusPattern, options: [.regularExpression, .caseInsensitive]) != nil) }
        sentMessage = SentMessage(app: appLabel, recipient: chatName, text: request.message)
        return (.finished(.done, ticked ? "Sent to \(chatName) ✓" : "Sent to \(chatName). I can't see the tick yet."), steps)
    }

    static let loginPattern = #"(scan the qr|scan to log in|steps to log in|log in with phone|link with phone|use whatsapp on your computer)"#

    static func needsLogin(_ screen: ScreenSummary) -> Bool {
        screen.elements.contains { $0.label.range(of: loginPattern, options: [.regularExpression, .caseInsensitive]) != nil }
            || screen.recognizedText.contains { $0.range(of: loginPattern, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}
