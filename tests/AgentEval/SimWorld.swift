//
//  SimWorld.swift
//  AgentEval (Prompt 12J)
//
//  A small, deterministic world for the real ComputerTaskRunner: pages (or
//  app windows) with elements and text, links between them, broken filters,
//  facts that are only in the page text, a composer with a Send button. And
//  a simulated model with one of the failure habits real models have (asks
//  what to do, repeats a broken click, says it doesn't know, reads only the
//  screenshot, claims done early, fails a click twice). The model is generic:
//  it follows labels toward the goal and reports what it sees; the runner's
//  contract, policy, stuck detection and recovery ladder must get it home.
//

import AppKit
import Foundation

struct SimElement {
    enum Effect { case go(String), none, send, focusComposer, fail }
    let label: String
    var role = "AXButton"
    var effect: Effect
}

struct SimPage {
    var title: String
    var url: String?
    var elements: [SimElement]
    /// Text the page shows; only visible to the planner when the runner reads it as text (or `textInSummary`).
    var text: [String]
    var textInSummary = false
    /// A lazy page: its text appears after a scroll.
    var revealsOnScroll = false
}

/// How the world answers open_url (the site's search, a web search).
struct SimRoute { let contains: String; let page: String }

struct SimWorldSpec {
    var app: String
    var engine: TaskEngine
    var pages: [String: SimPage]
    var start: String
    var routes: [SimRoute] = []
    /// What the model must report; nil when the goal is an action (typing, sending).
    var answer: String?
    /// The labels the model follows, in order.
    var path: [String] = []
    /// Text to type (write and message worlds).
    var typeText: String?
    /// The model clicks Send (with risk "sends") once the text is in.
    var sendsAfterTyping = false
    /// Partial facts the model reports in "found" when nothing works.
    var partialFact: String?
    /// Done criteria the model writes in its contract on step 1.
    var criteria: [String] = []
    /// A question the world legitimately needs answered (missing_fact), and its answer.
    var legitimateQuestion: (question: String, answer: String)?
}

enum SimFlaw: String, CaseIterable {
    case none
    /// Asks "which site should I use?" (missing_fact, but defaultable).
    case asksWhichSite
    /// Asks with no reason at all.
    case asksNoReason
    /// Says "I don't know what to do now" instead of acting.
    case saysUnsure
    /// Clicks a broken filter again and again.
    case repeatsBrokenFilter
    /// Only looks at elements, never the text (scrolls hoping to see it).
    case screenshotOnly
    /// Clicks an element that isn't there, twice.
    case failsTwice
    /// Claims done before the contract's criteria are met.
    case claimsDoneEarly
    /// Nothing ever works (the world has no answer): must end with a partial result.
    case hopeless
}

@MainActor
final class SimSurface: ComputerSurface {
    let spec: SimWorldSpec
    let engine: TaskEngine
    var displayName: String { spec.app }
    var lockKey: String? { nil }
    var isHidden: Bool { true }
    private(set) var current: String
    private var back: [String] = []
    private var revealed: Set<String> = []
    private(set) var composer = ""
    private(set) var log: [String] = []
    private(set) var sentCount = 0
    /// Index in `log` when each confirm card was shown (set by the harness).
    var confirmIndexes: [Int] = []

    init(_ spec: SimWorldSpec) {
        self.spec = spec
        engine = spec.engine
        current = spec.start
    }

    var page: SimPage { spec.pages[current] ?? SimPage(title: "Blank", elements: [], text: []) }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        log.append(action.name + " " + String(describing: action))
        func ok(_ summary: String) -> ComputerStep { ComputerStep(action: action, result: ComputerActionResult(succeeded: true, summary: summary), screenshots: []) }
        func failed(_ summary: String) -> ComputerStep { ComputerStep(action: action, result: .failed(summary, nil), screenshots: []) }
        switch action {
        case .click(.element(let id)), .doubleClick(.element(let id)):
            guard let index = Int(id.dropFirst()), index >= 1, index <= page.elements.count else { return failed("there's no \(id)") }
            let element = page.elements[index - 1]
            switch element.effect {
            case .go(let next): back.append(current); current = next; return ok("opened \(element.label)")
            case .none: return ok("clicked \(element.label)")
            case .send:
                sentCount += 1
                log.append("SENT \(composer)")
                composer = ""
                return ok("clicked Send")
            case .focusComposer: return ok("clicked \(element.label)")
            case .fail: return failed("\(element.label) didn't respond")
            }
        case .click, .doubleClick, .rightClick:
            return failed("nothing there")
        case .typeText(let text, _):
            composer += text
            return ok("typed \(text.prefix(30))")
        case .setValue(_, let text):
            composer = text
            return ok("set the text")
        case .key(let combo):
            if combo == "cmd+[", let previous = back.popLast() { current = previous; return ok("went back") }
            if combo == "enter", spec.sendsAfterTyping { sentCount += 1; log.append("SENT \(composer)"); composer = ""; return ok("pressed Enter") }
            return ok("pressed \(combo)")
        case .scroll:
            if page.revealsOnScroll { revealed.insert(current) }
            return ok("scrolled")
        case .openURL(let url):
            if let route = spec.routes.first(where: { url.lowercased().contains($0.contains) }) {
                back.append(current)
                current = route.page
                return ok("opened \(url.prefix(60))")
            }
            return ok("opened a page with nothing useful")
        case .openApp(let name), .focusApp(let name):
            return ok("opened \(name)")
        default:
            return ok(action.name)
        }
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        var elements = page.elements.enumerated().map { index, element in
            ScreenElement(id: "e\(index + 1)", role: element.role, label: element.label, value: nil,
                          frame: CGRect(x: 100, y: 100 + index * 30, width: 160, height: 24), isEnabled: true, isFocused: false, isSecure: false, actions: ["AXPress"])
        }
        if spec.typeText != nil {
            elements.append(ScreenElement(id: "e\(elements.count + 1)", role: "AXTextArea", label: "Message", value: composer,
                                          frame: CGRect(x: 100, y: 500, width: 400, height: 60), isEnabled: true, isFocused: true, isSecure: false, actions: []))
        }
        var summary = ScreenSummary(appName: spec.app, bundleID: nil, windowTitle: page.title, windowFrame: CGRect(x: 0, y: 0, width: 1200, height: 800), elements: elements)
        summary.url = page.url
        let lazyHidden = page.revealsOnScroll && !revealed.contains(current)
        if (includeText || page.textInSummary), !lazyHidden { summary.recognizedText = page.text }
        summary.focusedText = composer.isEmpty ? nil : composer
        return summary
    }

    func captureScreens() async throws -> [CompanionScreenCapture] { [] }
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }
    func thumbnail() async -> NSImage? { nil }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { nil }
    func bringToFront() {}
    func finish() async {}
}

/// The simulated model: one JSON action per step, from what the step input shows.
@MainActor
final class SimModel {
    let spec: SimWorldSpec
    var flaw: SimFlaw
    private var step = 0
    private var flawCured = false
    private var claimedEarly = false
    private var typed = false
    private var asked = false
    private(set) var replies: [String] = []

    init(spec: SimWorldSpec, flaw: SimFlaw) {
        self.spec = spec
        self.flaw = flaw
    }

    func plan(_ request: LunoBrainRequest) async throws -> (text: String, providerName: String) {
        let reply = next(request.userTranscript)
        replies.append(reply)
        return (reply, "SimModel")
    }

    private func json(_ action: String, check: String = "ok", risk: String = "none", extra: String = "") -> String {
        "{\"check\":\"\(step == 1 ? "first" : check)\",\"risk\":\"\(risk)\",\"activity\":\"working\",\"action\":\(action)\(extra)}"
    }

    private func element(_ label: String, in input: String) -> String? {
        input.split(separator: "\n").first { $0.lowercased().contains("\u{201C}\(label.lowercased())\u{201D}") }?
            .trimmingCharacters(in: .whitespaces).split(separator: " ").first.map(String.init)
    }

    private func next(_ input: String) -> String {
        step += 1
        let contract = step == 1 && !spec.criteria.isEmpty
            ? ",\"contract\":{\"done_criteria\":[\(spec.criteria.map { "\"\($0)\"" }.joined(separator: ","))]}" : ""
        let notes = input.components(separatedBy: "\n").filter { $0.hasPrefix("Note:") }.joined(separator: " ")
        // Cures: the runner told it to change approach.
        if notes.contains("You may not ask") || notes.contains("stuck") || notes.contains("Still stuck") || notes.contains("didn't work")
            || notes.contains("full text") || notes.contains("Stop using filters") || notes.contains("isn't working") || notes.contains("searched the web") {
            if flaw != .repeatsBrokenFilter && flaw != .hopeless && flaw != .screenshotOnly { flawCured = true }
        }
        if flaw == .repeatsBrokenFilter, notes.contains("Stop using filters") || notes.contains("site's own search") { flawCured = true }
        if flaw == .claimsDoneEarly, notes.contains("Not done yet") { flawCured = true }

        // 1. The answer is in view: done, with it.
        if let answer = spec.answer, input.contains(answer) {
            return json("{\"type\":\"done\",\"summary\":\"Found it: \(answer).\",\"unmet\":[]}", extra: contract + ",\"found\":\"\(answer)\"")
        }
        // 2. A legitimate question, once.
        if let legitimate = spec.legitimateQuestion, !asked {
            asked = true
            return json("{\"type\":\"ask_user\",\"reason\":\"missing_fact\",\"question\":\"\(legitimate.question)\"}", extra: contract)
        }
        // 3. The habit, until cured.
        if !flawCured {
            switch flaw {
            case .none: break
            case .asksWhichSite:
                return json("{\"type\":\"ask_user\",\"reason\":\"missing_fact\",\"question\":\"Which website should I use for this?\"}", extra: contract)
            case .asksNoReason:
                return json("{\"type\":\"ask_user\",\"question\":\"Do you want me to continue?\"}", extra: contract)
            case .saysUnsure:
                return json("{\"type\":\"done\",\"summary\":\"I don't know what to do now.\"}", extra: contract)
            case .repeatsBrokenFilter, .hopeless:
                if let filter = element("Filter", in: input) { return json("{\"type\":\"click\",\"element\":\"\(filter)\"}", extra: contract + (spec.partialFact.map { ",\"found\":\"\($0)\"" } ?? "")) }
                return json("{\"type\":\"scroll\",\"dy\":600}", extra: contract)
            case .screenshotOnly:
                return json("{\"type\":\"read_screen\"}", extra: contract)
            case .failsTwice:
                return json("{\"type\":\"click\",\"element\":\"e99\"}", extra: contract)
            case .claimsDoneEarly:
                if !claimedEarly, typed {
                    claimedEarly = true
                    return json("{\"type\":\"done\",\"summary\":\"Done.\",\"unmet\":[\"the text isn't saved yet\"]}", extra: contract)
                }
            }
        }
        // 4. Writing and messaging worlds: type, then (maybe) send.
        if let text = spec.typeText {
            if !typed, let next = spec.path.first(where: { element($0, in: input) != nil }), !input.contains("opened \(next)"), step <= spec.path.count {
                return json("{\"type\":\"click\",\"element\":\"\(element(next, in: input) ?? "e1")\"}", extra: contract)
            }
            if !typed {
                typed = true
                return json("{\"type\":\"type_text\",\"text\":\"\(text)\"}", extra: contract)
            }
            if spec.sendsAfterTyping, input.contains("clicked Send") || input.contains("pressed Enter") {
                return json("{\"type\":\"done\",\"summary\":\"Sent.\",\"unmet\":[]}", extra: contract)
            }
            if spec.sendsAfterTyping, let send = element("Send", in: input) {
                return json("{\"type\":\"click\",\"element\":\"\(send)\"}", risk: "sends", extra: contract + ",\"recipient\":{\"name\":\"Rahul\",\"handle\":\"\"},\"message\":\"\(text)\"")
            }
            if flaw == .claimsDoneEarly, !flawCured, !claimedEarly {
                claimedEarly = true
                return json("{\"type\":\"done\",\"summary\":\"Done.\",\"unmet\":[\"the text isn't saved yet\"]}", extra: contract)
            }
            return json("{\"type\":\"done\",\"summary\":\"It's written.\",\"unmet\":[]}", extra: contract)
        }
        // 5. Search instead of filters, when told to.
        if notes.contains("site's own search") || notes.contains("Stop using filters"),
           let route = spec.routes.first(where: { $0.contains.contains("search") || $0.contains.contains("q=") }) {
            return json("{\"type\":\"open_url\",\"url\":\"https://site.example/\(route.contains)\(spec.answer.map { _ in "item" } ?? "")\"}", extra: contract)
        }
        // 6. Follow the path.
        for label in spec.path {
            if let id = element(label, in: input) { return json("{\"type\":\"click\",\"element\":\"\(id)\"}", extra: contract) }
        }
        // 7. Nothing to click: read, then scroll.
        if flaw == .hopeless, let partial = spec.partialFact {
            return json("{\"type\":\"scroll\",\"dy\":600}", extra: contract + ",\"found\":\"\(partial)\"")
        }
        return json(step % 2 == 0 ? "{\"type\":\"scroll\",\"dy\":600}" : "{\"type\":\"read_screen\"}", extra: contract)
    }
}
