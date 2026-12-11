//
//  Sims.swift
//  BrainRescue eval (Prompt 12K)
//
//  A chat app for the real ComputerTaskRunner (search, a chat list, the chat
//  header, the message box, Send), scripted planners that follow Luno's own
//  recipes (with an optional bad habit), a brain stub that writes long
//  documents section by section, and surfaces that hang for the watchdog.
//

import AppKit
import Foundation

// MARK: - Chat app

@MainActor
final class ChatSim: ComputerSurface {
    let app: String
    let bundleID: String
    let contacts: [String]
    var engine: TaskEngine { .background }
    var displayName: String { app }
    var lockKey: String? { nil }
    var isHidden: Bool { true }
    private(set) var query = ""
    private(set) var openChat: String?
    private(set) var composer = ""
    /// Chat name → messages that arrived there.
    private(set) var delivered: [String: [String]] = [:]
    private(set) var log: [String] = []
    var confirmIndexes: [Int] = []
    private var lastElements: [ScreenElement] = []

    init(app: String, bundleID: String, contacts: [String]) {
        self.app = app
        self.bundleID = bundleID
        self.contacts = contacts
    }

    private func elements() -> [ScreenElement] {
        var list: [(String, String, String?)] = [("AXSearchField", "Search", query)]
        let shown = query.isEmpty ? contacts : contacts.filter { ContactMatcher.score(query, $0) > 0.5 || $0.lowercased().contains(query.lowercased()) }
        list += shown.map { ("AXCell", $0, nil) }
        if let openChat {
            list.append(("AXHeading", openChat, nil))
            list += (delivered[openChat] ?? []).map { ("AXStaticText", "You: \($0)", nil) }
            list.append(("AXTextArea", "Type a message", composer))
            list.append(("AXButton", "Send", nil))
        }
        return list.enumerated().map { index, item in
            ScreenElement(id: "e\(index + 1)", role: item.0, label: item.1, value: item.2, frame: CGRect(x: 100, y: 40 + index * 30, width: 300, height: 24),
                          isEnabled: true, isFocused: item.0 == "AXTextArea", isSecure: false, actions: ["AXPress"])
        }
    }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        log.append(String(describing: action))
        func ok(_ summary: String) -> ComputerStep { ComputerStep(action: action, result: ComputerActionResult(succeeded: true, summary: summary), screenshots: []) }
        func failed(_ summary: String) -> ComputerStep { ComputerStep(action: action, result: .failed(summary, nil), screenshots: []) }
        let element: (String) -> ScreenElement? = { id in self.lastElements.first { $0.id == id } }
        switch action {
        case .click(.element(let id)):
            guard let target = element(id) else { return failed("no \(id)") }
            switch target.role {
            case "AXCell": openChat = target.label; composer = ""; return ok("opened \(target.label)")
            case "AXButton":
                guard let openChat, !composer.isEmpty else { return failed("nothing to send") }
                delivered[openChat, default: []].append(composer)
                log.append("SENT to \(openChat): \(composer)")
                composer = ""
                return ok("clicked Send")
            default: return ok("clicked \(target.label)")
            }
        case .setValue(let id, let text), .typeText(let text, let id?):
            guard let target = element(id) else { return failed("no \(id)") }
            if target.role == "AXSearchField" { query = text } else if target.role == "AXTextArea" { composer = text }
            return ok("typed \(text.prefix(30))")
        case .key(let combo) where combo.lowercased() == "enter":
            guard let openChat, !composer.isEmpty else { return failed("nothing to send") }
            delivered[openChat, default: []].append(composer)
            log.append("SENT to \(openChat): \(composer)")
            composer = ""
            return ok("pressed Enter")
        default:
            return ok("did \(action.name)")
        }
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        lastElements = elements()
        return ScreenSummary(appName: app, bundleID: bundleID, windowTitle: app, windowFrame: CGRect(x: 0, y: 0, width: 800, height: 600),
                             elements: lastElements, truncated: false)
    }

    func captureScreens() async throws -> [CompanionScreenCapture] { [] }
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }
    func thumbnail() async -> NSImage? { nil }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { nil }
    func bringToFront() {}
    func finish() async {}
}

/// Parsed element lines from the planner's step input: `e4 radiobutton “Paris” [not selected] @ …`.
struct InputElement {
    let id: String
    let role: String
    let label: String
    let rest: String
}

enum StepInput {
    static func elements(_ input: String) -> [InputElement] {
        input.split(separator: "\n").compactMap { line in
            let text = line.trimmingCharacters(in: .whitespaces)
            guard let match = text.range(of: #"^(e|m)\d+ \S+ “"#, options: .regularExpression),
                  let close = text[match.upperBound...].firstIndex(of: "”") else { return nil }
            let parts = text[..<match.upperBound].split(separator: " ")
            return InputElement(id: String(parts[0]), role: String(parts[1]), label: String(text[match.upperBound..<close]),
                                rest: String(text[text.index(after: close)...]))
        }
    }

    static func goal(_ input: String) -> String {
        input.split(separator: "\n").first { $0.hasPrefix("Goal:") }.map { String($0.dropFirst(5)).trimmingCharacters(in: .whitespaces) } ?? ""
    }

    static func json(_ action: String, check: String = "ok", risk: String = "none", extra: String = "") -> String {
        #"{"check":"\#(check)","activity":"working","risk":"\#(risk)"\#(extra),"action":\#(action)}"#
    }

    static func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
    }
}

/// Follows the chat recipe: search, open the closest name, type, send. `wrongChatFirst` opens someone else first.
@MainActor
final class ChatModel {
    var wrongChatFirst: Bool
    private var openedWrong = false

    init(wrongChatFirst: Bool) { self.wrongChatFirst = wrongChatFirst }

    func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        let input = request.userTranscript
        let goal = StepInput.goal(input)
        let contact = MessageIntent.contact(ofGoal: goal) ?? ""
        let text = WhatsAppRequest.quotedText(goal)?.text ?? ""
        let elements = StepInput.elements(input)
        let header = elements.first { $0.role == "heading" }?.label
        let box = elements.first { $0.role == "textarea" }
        if elements.contains(where: { $0.label == "You: \(text)" }) && header.map({ ContactMatcher.score(contact, $0) >= 0.75 }) == true {
            return (StepInput.json(#"{"type":"done","summary":"Sent to \#(StepInput.escaped(header ?? contact))."}"#), "sim")
        }
        let heldForWrongChat = input.contains("the open chat doesn't show")
        if let header, let box, !(heldForWrongChat && ContactMatcher.score(contact, header) < 0.75) {
            if !box.rest.contains("“\(text)”") {
                return (StepInput.json(#"{"type":"set_value","element":"\#(box.id)","text":"\#(StepInput.escaped(text))"}"#), "sim")
            }
            let send = elements.first { $0.label == "Send" }?.id ?? "e1"
            return (StepInput.json(#"{"type":"click","element":"\#(send)"}"#, risk: "sends",
                                   extra: #","recipient":{"name":"\#(StepInput.escaped(header))","handle":""},"message":"\#(StepInput.escaped(text))""#), "sim")
        }
        let search = elements.first { $0.role == "searchfield" }
        let cells = elements.filter { $0.role == "cell" }
        if wrongChatFirst, !openedWrong, let wrong = cells.first(where: { ContactMatcher.score(contact, $0.label) < 0.75 }) {
            openedWrong = true
            return (StepInput.json(#"{"type":"click","element":"\#(wrong.id)"}"#), "sim")
        }
        if let search, !search.rest.contains("“\(contact)”") {
            return (StepInput.json(#"{"type":"set_value","element":"\#(search.id)","text":"\#(StepInput.escaped(contact))"}"#), "sim")
        }
        if let best = cells.max(by: { ContactMatcher.score(contact, $0.label) < ContactMatcher.score(contact, $1.label) }) {
            return (StepInput.json(#"{"type":"click","element":"\#(best.id)"}"#), "sim")
        }
        return (StepInput.json(#"{"type":"fail","reason":"no such contact"}"#), "sim")
    }
}

/// Answers on-screen questions from a small knowledge table (the reasoning is simulated; the reading,
/// clicking and checking are Luno's real code). Optional "and submit" presses Submit with risk "submits".
@MainActor
final class QuizModel {
    let answers: [String: Set<String>]
    let submitsAtEnd: Bool
    private(set) var steps = 0

    init(questions: [QuizQuestion], submitsAtEnd: Bool) {
        var table: [String: Set<String>] = [:]
        for question in questions { table[question.text] = Set(question.correct.map { question.options[$0] }) }
        answers = table
        self.submitsAtEnd = submitsAtEnd
    }

    func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        steps += 1
        let elements = StepInput.elements(request.userTranscript)
        var current: Set<String> = []
        var allDone = true
        var sawQuestion = false
        for element in elements {
            if element.role == "statictext", let range = element.label.range(of: #"^Q\d+\. "#, options: .regularExpression) {
                current = answers[String(element.label[range.upperBound...])] ?? []
                sawQuestion = true
                continue
            }
            guard ["radiobutton", "checkbox"].contains(element.role) else { continue }
            let selected = element.rest.contains("[selected]")
            let wanted = current.contains(element.label)
            if wanted != selected {
                allDone = false
                // A click that left it unchanged was reported; the model tries again (the controller has already tried every method).
                return (StepInput.json(#"{"type":"click","element":"\#(element.id)"}"#), "sim")
            }
        }
        // A model that can't see the quiz yet looks again instead of claiming it is done.
        if !sawQuestion, steps < 6 { return (StepInput.json(#"{"type":"wait","seconds":0.3}"#), "sim") }
        if allDone, submitsAtEnd, !request.userTranscript.contains("pressed Submit"), let submit = elements.first(where: { $0.label == "Submit" }),
           !request.userTranscript.contains("clicked “Submit”") {
            return (StepInput.json(#"{"type":"click","element":"\#(submit.id)"}"#, risk: "submits"), "sim")
        }
        return (StepInput.json(#"{"type":"done","summary":"Answered every question."}"#), "sim")
    }
}

// MARK: - Long documents

/// Writes outlines and sections like a model would, with optional faults: a section cut off by the output
/// limit (first try), sections half as long as asked, Hindi text, tables.
@MainActor
final class DocumentBrain {
    var truncatesSecondSection = false
    var shortBy: Double = 1
    var hindi = false
    var tables = false
    private(set) var calls = 0
    private var truncated = false

    static let english = ["Electric vehicles", "City planners", "Battery makers", "Charging networks", "Families", "Small businesses", "Engineers", "Researchers"]
    static let verbs = ["are changing", "rely on", "measure", "plan around", "improve", "rethink", "compare", "depend on"]
    static let objects = ["daily commutes and the cost of energy", "the grid at peak hours", "public parking and road design", "how long a battery lasts in summer heat",
                          "the price of electricity at night", "maintenance schedules and spare parts", "air quality near schools", "the time it takes to charge on a highway"]
    static let tails = ["in most large cities", "over the next ten years", "according to public reports", "when costs are counted fairly", "for people who drive every day"]
    static let hindiSentences = ["बिजली से चलने वाली गाड़ियाँ शहरों में तेज़ी से बढ़ रही हैं।", "चार्जिंग स्टेशन अब पेट्रोल पंपों के पास भी मिलते हैं।",
                                 "बैटरी की कीमत हर साल थोड़ी कम हो रही है।", "छोटे शहरों में भी लोग इन्हें अपनाने लगे हैं।"]

    static func sentence(_ seed: Int) -> String {
        "\(english[seed % english.count]) \(verbs[(seed / 3) % verbs.count]) \(objects[(seed / 7) % objects.count]) \(tails[(seed / 11) % tails.count])."
    }

    func paragraph(words: Int, seed: Int) -> String {
        var out: [String] = []
        var count = 0
        var index = seed
        while count < words {
            let next = hindi ? Self.hindiSentences[index % Self.hindiSentences.count] : Self.sentence(index * 13 + 5)
            out.append(next)
            count += next.split(separator: " ").count
            index += 1
        }
        return out.joined(separator: " ")
    }

    func complete(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        calls += 1
        let instructions = request.plannerInstructions ?? ""
        if let range = instructions.range(of: #"Plan exactly (\d+) sections"#, options: .regularExpression) {
            let count = Int(instructions[range].filter(\.isNumber)) ?? 4
            let sections = (1...count).map { #"{"heading":"Part \#($0): \#(Self.english[$0 % 8]) and \#(Self.objects[$0 % 8].split(separator: " ").prefix(3).joined(separator: " "))","covers":"One topic.","table":\#(tables && $0 % 3 == 0)}"# }
            return (#"{"title":"\#(hindi ? "इलेक्ट्रिक गाड़ियाँ" : "Electric vehicles in daily life")","subtitle":"A report","sections":[\#(sections.joined(separator: ","))]}"#, "stub")
        }
        // A short file is one call for the whole document.
        if !request.userTranscript.contains("Write section") {
            let sections = (1...3).map { #"{"heading":"Part \#($0): \#(Self.english[$0 % 8])","paragraphs":["\#(paragraph(words: 90, seed: $0))","\#(paragraph(words: 60, seed: $0 + 20))"]}"# }
            return (#"{"title":"Electric vehicles: a summary","sections":[\#(sections.joined(separator: ","))]}"#, "stub")
        }
        let words = Int((instructions.range(of: #"about (\d+) words"#, options: .regularExpression).map { instructions[$0].filter(\.isNumber) }).flatMap { Int($0) } ?? 300)
        let section = Int(request.userTranscript.range(of: #"Write section (\d+)"#, options: .regularExpression).map { request.userTranscript[$0].filter(\.isNumber) } ?? "1") ?? 1
        if truncatesSecondSection, section == 2, !truncated {
            truncated = true
            return (#"{"paragraphs": ["\#(paragraph(words: 80, seed: section)) and then the output limit cut it"#, "stub")
        }
        let wanted = Int(Double(words) * shortBy)
        let paragraphs = (0..<4).map { paragraph(words: max(20, wanted / 4), seed: section * 10 + $0) }
        var json = #"{"paragraphs":[\#(paragraphs.map { "\"\($0)\"" }.joined(separator: ","))]"#
        if instructions.contains("Include a table") {
            let rows = (1...6).map { #"["Item \#($0)","\#(Self.objects[$0 % 8])","\#(($0 * 37) % 100)"]"# }
            json += #","table":{"columns":["Item","What","Score"],"rows":[\#(rows.joined(separator: ","))]}"#
        }
        return (json + "}", "stub")
    }
}

// MARK: - Watchdog

/// A planner that never answers, answers late, or hangs once.
@MainActor
final class SlowBrain {
    enum Mode { case hangs, late(Double), hangsOnce, fine }
    let mode: Mode
    private var calls = 0
    init(_ mode: Mode) { self.mode = mode }

    func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        calls += 1
        switch mode {
        case .hangs: try await Task.sleep(for: .seconds(3600))
        case .late(let seconds): try await Task.sleep(for: .seconds(seconds))
        case .hangsOnce where calls == 1: try await Task.sleep(for: .seconds(3600))
        default: break
        }
        if calls >= 3 { return (StepInput.json(#"{"type":"done","summary":"Finished."}"#), "slow") }
        return (StepInput.json(#"{"type":"scroll","dy":600}"#), "slow")
    }
}

/// A window whose actions can hang.
@MainActor
final class HangingSurface: ComputerSurface {
    let actionsHang: Bool
    private var counter = 0
    init(actionsHang: Bool) { self.actionsHang = actionsHang }
    var engine: TaskEngine { .background }
    var displayName: String { "Sim" }
    var lockKey: String? { nil }
    var isHidden: Bool { true }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        if actionsHang { try? await Task.sleep(for: .seconds(3600)) }
        counter += 1
        return ComputerStep(action: action, result: ComputerActionResult(succeeded: true, summary: "did \(action.name)"), screenshots: [])
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        counter += 1
        return ScreenSummary(appName: "Sim", bundleID: nil, windowTitle: "Page \(counter)", windowFrame: nil, elements: [
            ScreenElement(id: "e1", role: "AXStaticText", label: "Line \(counter)", value: nil, frame: .zero, isEnabled: true, isFocused: false, isSecure: false, actions: []),
        ], truncated: false)
    }

    func captureScreens() async throws -> [CompanionScreenCapture] { [] }
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }
    func thumbnail() async -> NSImage? { nil }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { nil }
    func bringToFront() {}
    func finish() async {}
}
