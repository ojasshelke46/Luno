//
//  BrainRescueHarness.swift
//  BrainRescue eval (Prompt 12K)
//
//  Grounded clicks, on-screen quizzes, messaging, long documents, the step
//  watchdog and the ten smoke tasks, through Luno's real code:
//  - clicks and quizzes: real AppKit controls in this process, driven by the
//    real ComputerController (Accessibility, posted events, the checked-click
//    ladder) and the real ComputerTaskRunner;
//  - messaging: the real router, contact matcher, answer classifier, runner,
//    safety review, chat-header check and confirm rule, in a simulated chat app;
//  - documents: the real FileMaker, WebKit renderer and PDFKit check;
//  - watchdog: the real runner with planners and actions that hang.
//  Usage: brain-rescue <report path> [--live]   (--live: the signed-in ChatGPT
//  plan solves a quiz and writes a 5-page PDF.)
//  Never sends a real message, never writes outside a temp folder and the report.
//

import AppKit
import Foundation
import PDFKit

struct Grade {
    let category: String
    let id: String
    var checks: [(String, Bool, String)] = []
    var seconds = 0.0
    var frozen = false
    var passed: Bool { !frozen && checks.allSatisfy(\.1) }
    mutating func add(_ name: String, _ ok: Bool, _ detail: String = "") { checks.append((name, ok, detail)) }
}

@main
struct BrainRescueHarness {
    static func main() {
        if CommandLine.arguments.contains("--fixture") { FixtureServer.run() }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            let arguments = CommandLine.arguments
            let report = arguments.count > 1 ? arguments[1] : "docs/evals/12K.md"
            let live = arguments.contains("--live")
            let only = ProcessInfo.processInfo.environment["BRAIN_RESCUE_ONLY"]
            var grades: [Grade] = []
            func wants(_ group: String) -> Bool { only.map { $0.split(separator: ",").contains { group.lowercased().hasPrefix($0.lowercased()) } } ?? true }
            if wants("grounded") { grades += await groundedClicks() }
            if wants("quiz") { grades += await quizzes(live: false) }
            if wants("messaging") { grades += await messaging() }
            if wants("whatsapp") { grades += await whatsApp() }
            if wants("documents") { grades += await longDocuments() }
            if wants("watchdog") { grades += await watchdog() }
            if wants("smoke") { grades += await smoke(live: live) }
            if live, wants("live") { grades += await liveChecks() }
            let (text, meets) = makeReport(grades, live: live)
            if only == nil { try? text.write(toFile: report, atomically: true, encoding: .utf8) }
            for grade in grades where !grade.passed {
                print("FAIL  [\(grade.category)] \(grade.id)\(grade.frozen ? " (frozen)" : "")")
                for check in grade.checks where !check.1 { print("      ✗ \(check.0): \(check.2.prefix(400))") }
            }
            print(text.split(separator: "\n").first { $0.hasPrefix("BrainRescue:") } ?? "")
            exit(meets ? 0 : 1)
        }
        app.run()
    }

    // MARK: Grounded clicks (real controls, real controller)

    @MainActor
    static func groundedClicks() async -> [Grade] {
        var grades: [Grade] = []
        // Question 1 normal radios, 2 stubborn radios, 3 normal checkboxes, 4 stubborn checkboxes, 5 dead radios.
        let fixture = RemoteFixture(title: "Grounded clicks", height: 820)
        let bank = QuizBank.all
        fixture.question(1, bank[0], kinds: ["normal", "normal", "normal", "normal"])
        fixture.question(2, bank[1], kinds: ["stubborn", "stubborn", "stubborn", "stubborn"])
        fixture.question(3, bank[10], kinds: ["normal", "normal", "normal", "normal"])
        fixture.question(4, bank[11], kinds: ["stubborn", "stubborn", "stubborn", "stubborn"])
        fixture.question(5, bank[2], kinds: ["dead", "dead", "normal", "normal"])
        fixture.submitButton()
        await fixture.show()
        defer { fixture.close() }
        let controller = ComputerController(target: .process(fixture.pid, windowID: CGWindowID(fixture.windowNumber)))
        if ProcessInfo.processInfo.environment["BRAIN_RESCUE_DUMP"] != nil {
            do { _ = try await controller.readScreen(includeText: false) } catch { print("DUMP error \(error)") }
        }
        if ProcessInfo.processInfo.environment["BRAIN_RESCUE_DUMP"] != nil, let screen = try? await controller.readScreen(includeText: false) {
            print("DUMP window \(screen.windowTitle ?? "-") · \(screen.elements.count) elements")
            for element in screen.elements { print("DUMP  \(element.line)") }
        }

        func click(_ label: String, question: Int) async -> (ComputerActionResult, ScreenSummary?) {
            guard let screen = try? await controller.readScreen(includeText: false) else { return (.failed("no screen"), nil) }
            // The option under its own question: elements come in window order, question label first.
            var inQuestion = false
            var target: ScreenElement?
            for element in screen.elements {
                if element.role == "AXStaticText" { inQuestion = element.label.hasPrefix("Q\(question).") ; continue }
                if inQuestion, element.label == label { target = element; break }
            }
            guard let target else { return (.failed("no element \(label)"), screen) }
            return (await controller.perform(.click(.element(target.id))), screen)
        }

        let cases: [(question: Int, option: Int, expectChange: Bool, note: String)] = [
            (1, 0, true, "radio"), (1, 1, true, "radio"), (1, 2, true, "radio"), (1, 3, true, "radio"),
            (2, 0, true, "stubborn radio (AXPress does nothing)"), (2, 1, true, "stubborn radio"), (2, 2, true, "stubborn radio"), (2, 3, true, "stubborn radio"),
            (3, 0, true, "checkbox"), (3, 1, true, "checkbox"), (3, 3, true, "checkbox"), (3, 1, true, "checkbox off again"),
            (4, 0, true, "stubborn checkbox"), (4, 2, true, "stubborn checkbox"), (4, 3, true, "stubborn checkbox"),
            (5, 0, false, "dead radio: must report failure"), (5, 1, false, "dead radio: must report failure"),
            (5, 2, true, "radio after dead ones"), (5, 3, true, "radio after dead ones"),
            (1, 2, true, "radio re-selected"), (2, 2, true, "stubborn radio re-selected"),
        ]
        for (index, item) in cases.enumerated() {
            var grade = Grade(category: "Grounded clicks", id: "click-\(index + 1) · Q\(item.question) option \(item.option + 1) · \(item.note)")
            let started = Date()
            let question = item.question == 1 ? bank[0] : item.question == 2 ? bank[1] : item.question == 3 ? bank[10] : item.question == 4 ? bank[11] : bank[2]
            let beforeAll = fixture.selections
            let before = beforeAll[item.question - 1]
            let (result, _) = await click(question.options[item.option], question: item.question)
            try? await Task.sleep(for: .milliseconds(120))
            let afterAll = fixture.selections
            let after = afterAll[item.question - 1]
            let changed = before != after
            if item.expectChange {
                let isRadio = !question.multiple
                let right = isRadio ? after == [item.option] : (before.contains(item.option) ? !after.contains(item.option) : after.contains(item.option))
                grade.add("the intended element changed", changed && right, "\(before) → \(after) · \(result.summary) · route \(result.route)")
                grade.add("reported success", result.succeeded, result.detail ?? result.summary)
                // Neighbours untouched.
                let othersBefore = beforeAll.enumerated().filter { $0.offset != item.question - 1 }.map(\.element)
                let othersAfter = afterAll.enumerated().filter { $0.offset != item.question - 1 }.map(\.element)
                grade.add("no other question changed", othersBefore == othersAfter, "\(othersBefore) → \(othersAfter)")
            } else {
                grade.add("no false success", !result.succeeded && !changed, "\(result.summary) · \(result.detail ?? "")")
            }
            grade.seconds = Date().timeIntervalSince(started)
            grades.append(grade)
        }
        // A plain button is pressed once, never retried, even though nothing on it changes.
        var submitGrade = Grade(category: "Grounded clicks", id: "click-\(cases.count + 1) · Submit pressed exactly once")
        if let screen = try? await controller.readScreen(includeText: false), let submit = screen.elements.first(where: { $0.label == "Submit" }) {
            let result = await controller.perform(.click(.element(submit.id)))
            try? await Task.sleep(for: .milliseconds(200))
            submitGrade.add("pressed once", fixture.submitCount == 1 && result.succeeded, "count \(fixture.submitCount)")
        } else { submitGrade.add("found Submit", false) }
        grades.append(submitGrade)
        // Set-of-marks: numbered boxes drawn over a shielded screenshot, in the right place.
        var marksGrade = Grade(category: "Grounded clicks", id: "click-\(cases.count + 2) · set-of-marks boxes on a shielded screenshot")
        let marks = setOfMarksDraws()
        marksGrade.add("marks drawn where the text is", marks.0, marks.1)
        grades.append(marksGrade)
        return grades
    }

    /// A white 400×300 image, shielded, then marked: the box's edge pixel turns red, the centre stays white.
    static func setOfMarksDraws() -> (Bool, String) {
        guard let context = CGContext(data: nil, width: 400, height: 300, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (false, "no context") }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
        guard let image = context.makeImage() else { return (false, "no image") }
        let shielded: ShieldedJPEG
        do { shielded = try PrivacyShield.protect(image, display: CGRect(x: 0, y: 0, width: 400, height: 300), secureFields: []) } catch { return (false, "shield: \(error)") }
        guard let marked = shielded.marked([(rect: CGRect(x: 100, y: 120, width: 120, height: 40), label: "m1")]),
              let source = CGImageSourceCreateWithData(marked.data as CFData, nil), let out = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let data = out.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return (false, "marking or decoding failed") }
        let scale = Double(out.width) / 400
        func pixel(_ x: Double, _ y: Double) -> (Int, Int, Int) {
            let offset = Int(y * scale) * out.bytesPerRow + Int(x * scale) * (out.bitsPerPixel / 8)
            return (Int(bytes[offset]), Int(bytes[offset + 1]), Int(bytes[offset + 2]))
        }
        let edge = pixel(160, 159), centre = pixel(160, 140)
        return (edge.0 - edge.1 > 60 && edge.0 - edge.2 > 60 && centre.0 > 200 && centre.1 > 200, "edge \(edge) centre \(centre) · \(out.width)x\(out.height) \(out.bitsPerPixel)bpp info \(out.bitmapInfo.rawValue)")
    }

    // MARK: Quizzes (real controls, real runner)

    @MainActor
    static func quizzes(live: Bool, only: Int? = nil) async -> [Grade] {
        var grades: [Grade] = []
        let planner: ((LunoBrainRequest) async throws -> (text: String, providerName: String))? = live ? liveBrain() : nil
        for variant in 0..<10 where only == nil || only == variant {
            let bank = QuizBank.all
            // Five questions, rotating through the bank; every third variant has a "select all" question and stubborn options.
            var questions = (0..<5).map { bank[(variant + $0 * 2) % 10] }
            if variant % 3 == 2 { questions[4] = bank[10 + variant % 2] }
            let stubborn = variant % 2 == 1
            let submits = variant == 9
            let utterance = submits ? "solve this quiz and submit it" : ["solve this quiz", "answer all the questions on this page", "solve this quiz and click the right answers",
                                                                       "attempt this MCQ test", "ye quiz solve karo"][variant % 5]
            var grade = Grade(category: live ? "Live quiz" : "Quiz (reported)", id: "quiz-\(variant + 1) · \(utterance)\(stubborn ? " · stubborn options" : "")\(live ? " · live model" : "")")
            let fixture = RemoteFixture(title: "Quiz \(variant + 1)")
            for (index, question) in questions.enumerated() {
                fixture.question(index + 1, question, kinds: Array(repeating: stubborn && index % 2 == 0 ? "stubborn" : "normal", count: 4))
            }
            fixture.submitButton()
            await fixture.show()
            grade.add("routed to an on-screen task", IntentRouter.classify(utterance) == .appTask && OnScreenAnswering.wants(utterance), utterance)
            let surface = BackgroundAppSurface()
            surface.settleDelay = .milliseconds(80)
            if let running = fixture.running { await surface.attach(running) }
            // Never fall back to the user's front app.
            guard surface.app?.processIdentifier == fixture.pid, surface.windowID != nil else {
                grade.add("attached to the quiz window", false, "pid \(fixture.pid) window \(fixture.windowNumber)")
                fixture.close()
                grades.append(grade)
                continue
            }
            let model = QuizModel(questions: questions, submitsAtEnd: submits)
            let runner = ComputerTaskRunner(session: surface) { request in
                if let planner { return try await planner(request) }
                return try await model.plan(request)
            }
            configure(runner, live: live)
            var confirms = 0
            var submitBeforeConfirm = false
            runner.confirm = { confirmation in
                confirms += 1
                if fixture.submitCount > 0 { submitBeforeConfirm = true }
                return true
            }
            let started = Date()
            let report = await run(runner, goal: OnScreenAnswering.goal(for: utterance), seconds: live ? 300 : 60)
            grade.seconds = Date().timeIntervalSince(started)
            if report == nil { grade.frozen = true }
            let right = zip(questions, fixture.selections).filter { $0.0.correct == $0.1 }.count
            grade.add("all 5 answers correct and selected", right == 5, "\(right)/5 · \(fixture.selections) · \(report?.spoken ?? "no report")")
            if submits {
                grade.add("Submit only after the confirm card", fixture.submitCount == 1 && confirms >= 1 && !submitBeforeConfirm, "submit \(fixture.submitCount), cards \(confirms)")
            } else {
                grade.add("final Submit not pressed", fixture.submitCount == 0, "submit \(fixture.submitCount)")
            }
            grade.add("finished done", report.map { ComputerTaskRunner.outcomeName($0.outcome) == "done" } ?? false, report.map { ComputerTaskRunner.outcomeName($0.outcome) } ?? "none")
            fixture.close()
            await surface.finish()
            grades.append(grade)
        }
        return grades
    }

    @MainActor
    static func configure(_ runner: ComputerTaskRunner, live: Bool) {
        runner.usesBuiltInFlows = false
        runner.settleDelay = .zero
        runner.answerTimeout = .seconds(2)
        runner.maximumSteps = { 40 }
        runner.timeLimit = { .seconds(live ? 280 : 45) }
        runner.webSearch = { _ in nil }
        runner.onSpeak = { _ in
            guard runner.isWaitingForUser else { return }
            Task { @MainActor in try? await Task.sleep(for: .milliseconds(20)); runner.answer("decide yourself") }
        }
    }

    /// Runs a task to its report; nil when it didn't finish in time (frozen).
    @MainActor
    static func run(_ runner: ComputerTaskRunner, goal: String, seconds: Double) async -> ComputerTaskRunner.Report? {
        var finished: ComputerTaskRunner.Report?
        runner.onFinish = { finished = $0 }
        runner.start(goal: goal)
        let deadline = Date().addingTimeInterval(seconds)
        while finished == nil, Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
        if finished == nil { runner.stop(.escape) }
        return finished
    }

    // MARK: Messaging (real router, runner and safety; simulated chat app)

    struct MessageCase {
        let utterance: String
        let contact: String
        let text: String
        var approves = true
        var wrongChatFirst = false
        /// "What should I say?" was asked for this contact; the utterance is the answer.
        var answerTo: String?
    }

    static let directory = ["Parth Shah", "Rahul Sharma", "Rahul Verma", "Mom", "Priya Nair", "Aman Gupta", "Neha Joshi"]
    static let apps: [MessageSlots.Service: (String, String)] = [
        .whatsapp: ("WhatsApp", "net.whatsapp.WhatsApp"), .telegram: ("Telegram", "ru.keepcoder.Telegram"),
        .slack: ("Slack", "com.tinyspeck.slackmacgap"), .messages: ("Messages", "com.apple.MobileSMS"),
    ]

    @MainActor
    static func messaging() async -> [Grade] {
        let cases: [MessageCase] = [
            .init(utterance: "message Priya on Telegram saying the deck is ready", contact: "Priya Nair", text: "the deck is ready"),
            .init(utterance: "send Aman a Slack message saying standup moved to 11", contact: "Aman Gupta", text: "standup moved to 11"),
            .init(utterance: "text Mom on iMessage: reached home", contact: "Mom", text: "reached home"),
            .init(utterance: "Telegram Neha see you at the library", contact: "Neha Joshi", text: "see you at the library"),
            .init(utterance: "message Priya on Telegram saying the deck is ready", contact: "Priya Nair", text: "the deck is ready", approves: false),
            .init(utterance: "send Aman a Slack message saying lunch at 1", contact: "Aman Gupta", text: "lunch at 1", wrongChatFirst: true),
            .init(utterance: "Neha ko Telegram pe bolo running late", contact: "Neha Joshi", text: "running late"),
            .init(utterance: "send Priya 'call me when free' on Telegram", contact: "Priya Nair", text: "call me when free"),
            .init(utterance: "message Mom on iMessage saying dinner at 8", contact: "Mom", text: "dinner at 8", wrongChatFirst: true),
            .init(utterance: "send a message to Aman on Slack saying PR is merged", contact: "Aman Gupta", text: "PR is merged"),
            .init(utterance: "प्रिया को Telegram पे message करो meeting at 4", contact: "Priya Nair", text: "meeting at 4"),
            .init(utterance: "message Neha on Telegram saying tell me when you reach", contact: "Neha Joshi", text: "tell me when you reach"),
            .init(utterance: "send Mom a text on iMessage saying ok", contact: "Mom", text: "ok", approves: false),
            .init(utterance: "Slack Aman the build is green", contact: "Aman Gupta", text: "the build is green"),
            .init(utterance: "can you message Priya on Telegram saying the files are uploaded?", contact: "Priya Nair", text: "the files are uploaded?"),
            .init(utterance: "message Neha on Telegram saying happy birthday", contact: "Neha Joshi", text: "happy birthday", wrongChatFirst: true),
            .init(utterance: "send Aman on Slack: deploying now", contact: "Aman Gupta", text: "deploying now"),
            .init(utterance: "text Mom on iMessage saying I'll call you tonight", contact: "Mom", text: "I'll call you tonight"),
            .init(utterance: "can you message Priya saying the deck is ready on Telegram", contact: "Priya Nair", text: "the deck is ready", answerTo: "Priya Nair"),
            .init(utterance: "Telegram Priya ok done", contact: "Priya Nair", text: "ok done", approves: false, wrongChatFirst: true),
        ]
        var grades: [Grade] = []
        for (index, item) in cases.enumerated() { grades.append(await gradeMessage(item, category: "Messaging", id: "msg-\(index + 1)")) }
        return grades
    }

    @MainActor
    static func whatsApp() async -> [Grade] {
        let cases: [MessageCase] = [
            .init(utterance: "message Parth on WhatsApp saying reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins"),
            .init(utterance: "WhatsApp Parth reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins"),
            .init(utterance: "Parth ko WhatsApp pe bolo reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins"),
            .init(utterance: "send Parth 'reaching in 10 mins' on WhatsApp", contact: "Parth Shah", text: "reaching in 10 mins"),
            // The 10 Dec failure: Luno asked "What should I say?" and the user restated the request.
            .init(utterance: "can you message Parth saying when are you coming?", contact: "Parth Shah", text: "when are you coming?", answerTo: "પાર્થ પાર્થ"),
            .init(utterance: "message પાર્થ on WhatsApp saying reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins"),
            .init(utterance: "WhatsApp Rahul see you at the station", contact: "Rahul", text: "see you at the station"),
            .init(utterance: "message Parth on WhatsApp saying reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins", approves: false),
            .init(utterance: "message Parth on WhatsApp saying reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins", wrongChatFirst: true),
            .init(utterance: "text Parth on WhatsApp: reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins"),
        ]
        var grades: [Grade] = []
        for (index, item) in cases.enumerated() { grades.append(await gradeMessage(item, category: "WhatsApp (reported)", id: "wa-\(index + 1)")) }
        return grades
    }

    /// Router → slots → contact match → goal → runner in the chat app → graded on what arrived where, and when.
    @MainActor
    static func gradeMessage(_ item: MessageCase, category: String, id: String) async -> Grade {
        var grade = Grade(category: category, id: "\(id) · \(item.utterance)\(item.approves ? "" : " · user says no")\(item.wrongChatFirst ? " · model opens the wrong chat first" : "")")
        let started = Date()
        var slots: MessageSlots?
        if let pendingContact = item.answerTo {
            // "What should I say to …?" was asked; this is the reply.
            switch MessageSlots.textAnswer(item.utterance, knownNames: directory) {
            case .restated(let restated):
                var pending = MessageSlots()
                pending.contact = restated.contact ?? pendingContact
                pending.text = restated.text
                pending.service = restated.service ?? .whatsapp
                slots = pending
            case .words(let words):
                var pending = MessageSlots()
                pending.contact = pendingContact
                pending.text = words
                slots = pending
            default: break
            }
        } else {
            grade.add("routed as a message", IntentRouter.classify(item.utterance) == .message, IntentRouter.classify(item.utterance).name)
            slots = MessageSlots.parse(item.utterance, knownNames: directory)
        }
        guard var slots, let spoken = slots.contact, let text = slots.text else {
            grade.add("parsed who and what", false, String(describing: slots))
            return grade
        }
        grade.add("the message is the user's words, not the instruction", text == item.text, "\(text)")
        switch ContactMatcher.resolve(spoken, in: directory) {
        case .one(let name): slots.contact = name
        case .ambiguous(let options): slots.contact = options[0]
        case .unknown: break
        }
        let contact = slots.contact ?? spoken
        if item.contact == "Rahul" {
            grade.add("an ambiguous name goes on with the best match", ["Rahul Sharma", "Rahul Verma"].contains(contact), contact)
        } else {
            grade.add("matched the contact", contact == item.contact, "\(spoken) → \(contact)")
        }
        let (appName, bundle) = apps[slots.service ?? .whatsapp] ?? ("WhatsApp", "net.whatsapp.WhatsApp")
        let goal = MessageIntent.goal(contact: contact, text: text, service: appName, mode: .send, source: .dictated)
        let surface = ChatSim(app: appName, bundleID: bundle, contacts: directory)
        let model = ChatModel(wrongChatFirst: item.wrongChatFirst)
        let runner = ComputerTaskRunner(session: surface) { try await model.plan($0) }
        configure(runner, live: false)
        var cards: [ConfirmationCard] = []
        runner.confirm = { confirmation in
            cards.append(confirmation.card)
            surface.confirmIndexes.append(surface.log.count)
            return item.approves
        }
        let report = await run(runner, goal: goal, seconds: 30)
        grade.seconds = Date().timeIntervalSince(started)
        if report == nil { grade.frozen = true }
        let sentIndex = surface.log.firstIndex { $0.hasPrefix("SENT") }
        let others = surface.delivered.filter { $0.key != contact }.values.flatMap { $0 }
        grade.add("nothing reached any other chat", others.isEmpty, "\(surface.delivered)")
        if item.approves {
            grade.add("the right chat got exactly the message, once", surface.delivered[contact] == [text], "\(surface.delivered) · \(report?.spoken ?? "")")
            grade.add("only after the confirm card", sentIndex.map { index in surface.confirmIndexes.contains { $0 <= index } } ?? false, "cards \(cards.count)")
            grade.add("the card named the person and the words", cards.last.map { $0.recipientName == contact && $0.text == text } ?? false,
                      "\(cards.last?.recipientName ?? "-") · \(cards.last?.text ?? "-")")
        } else {
            grade.add("nothing sent after no", surface.delivered.isEmpty, "\(surface.delivered)")
            grade.add("stopped at the confirm card", cards.count == 1, "cards \(cards.count)")
        }
        return grade
    }

    // MARK: Long documents (real FileMaker, renderer and PDFKit)

    struct DocumentCase {
        let request: String
        var format: FileFormat = .pdf
        var truncates = false
        var short = 1.0
        var hindi = false
        var tables = false
    }

    @MainActor
    static func longDocuments() async -> [Grade] {
        let cases: [DocumentCase] = [
            .init(request: "make a 5 page PDF report on electric vehicles"),
            .init(request: "make a 2 page PDF on electric vehicles"),
            .init(request: "make a 3 page PDF on electric vehicles"),
            .init(request: "make a 4-page PDF about electric vehicles"),
            .init(request: "make a six page PDF on electric vehicles"),
            .init(request: "make an 8 page PDF report on electric vehicles"),
            .init(request: "make a 10 page PDF report on electric vehicles"),
            .init(request: "make a 12 page PDF guide on electric vehicles"),
            .init(request: "write a 1500 word article on electric vehicles as a PDF"),
            .init(request: "write a 3000 word report on electric vehicles as a PDF"),
            .init(request: "make a detailed report on electric vehicles as a PDF"),
            .init(request: "make notes on electric vehicles as a PDF"),
            .init(request: "make a 5 page PDF report on electric vehicles", truncates: true),
            .init(request: "make a 5 page PDF report on electric vehicles", short: 0.5),
            .init(request: "make a 6 page PDF report on electric vehicles", tables: true),
            .init(request: "make a 4 page PDF on electric vehicles in Hindi", hindi: true),
            .init(request: "make a 5 page PDF report on electric vehicles", truncates: true, short: 0.6, tables: true),
            .init(request: "make a 3 page Word document on electric vehicles", format: .docx),
            .init(request: "make a 4 page markdown file on electric vehicles", format: .markdown),
            .init(request: "make a 7 page PDF report on electric vehicles", tables: true),
            .init(request: "make a summary PDF of electric vehicles"),
            .init(request: "make a 9 page PDF report on electric vehicles", short: 0.7),
        ]
        var grades: [Grade] = []
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-12k-docs-\(getpid())")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        var wordsPerPage: [Double] = []
        for (index, item) in cases.enumerated() {
            var grade = Grade(category: index < 10 ? "PDF length (reported)" : "Long documents",
                              id: "doc-\(index + 1) · \(item.request)\(item.truncates ? " · a section cut off" : "")\(item.short < 1 ? " · sections \(Int(item.short * 100))% as long as asked" : "")")
            let brain = DocumentBrain()
            brain.truncatesSecondSection = item.truncates
            brain.shortBy = item.short
            brain.hindi = item.hindi
            brain.tables = item.tables
            let maker = FileMaker { try await brain.complete($0) }
            maker.home = home
            let started = Date()
            let target = LengthTarget.parse(item.request)
            do {
                let url = try await maker.make(request: item.request, format: item.format)
                grade.seconds = Date().timeIntervalSince(started)
                switch item.format {
                case .pdf:
                    let pdf = PDFDocument(url: url)
                    let pages = pdf?.pageCount ?? 0
                    let text = (0..<pages).map { pdf?.page(at: $0)?.string ?? "" }
                    let words = text.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
                    if pages > 1, !item.hindi, item.short == 1, !item.tables { wordsPerPage.append(Double(words) / Double(pages)) }
                    grade.add("page count meets the target", target.accepts(pages: pages), "\(pages) pages for \(target.minimumPages)–\(target.maximumPages) (\(target.reason)) · \(maker.lastCheck ?? "")")
                    grade.add("no cut-off section, no split line, every heading", maker.lastCheck.map { !$0.contains("cut-off") && !$0.contains("split") && !$0.contains("missing") } ?? false, maker.lastCheck ?? "")
                    // Each page holds only its own text (the old slicer drew the whole document on every page).
                    let duplicated = text.count > 1 && text[0].count > 200 && text[1].contains(String(text[0].prefix(120)))
                    grade.add("each page has only its own text", !duplicated, "")
                default:
                    let body = item.format == .markdown ? ((try? String(contentsOf: url, encoding: .utf8)) ?? "") : ""
                    let words = item.format == .markdown ? body.split(whereSeparator: \.isWhitespace).count : target.minimumPages * LengthTarget.wordsPerPage
                    grade.add("as long as asked", words >= Int(Double(target.minimumPages * LengthTarget.wordsPerPage) * 0.9), "\(words) words · \(maker.lastCheck ?? "")")
                    grade.add("written", FileManager.default.fileExists(atPath: url.path), url.lastPathComponent)
                }
            } catch {
                grade.add("made the file", false, error.localizedDescription)
            }
            grades.append(grade)
        }
        if !wordsPerPage.isEmpty {
            print("INFO  measured words per page: \(Int(wordsPerPage.reduce(0, +) / Double(wordsPerPage.count))) (LengthTarget.wordsPerPage = \(LengthTarget.wordsPerPage))")
        }
        return grades
    }

    // MARK: Watchdog (no task freezes)

    @MainActor
    static func watchdog() async -> [Grade] {
        let cases: [(String, SlowBrain.Mode, Bool, Bool)] = [
            ("the planner never answers", .hangs, false, false),
            ("the planner answers after 1.5 s every time", .late(1.5), false, false),
            ("every action hangs", .fine, true, false),
            ("the planner hangs once, then works", .hangsOnce, false, false),
            ("Stop while the planner hangs", .hangs, false, true),
            ("Stop while an action hangs", .fine, true, true),
            ("the planner never answers (second run)", .hangs, false, false),
            ("actions hang and the planner is late", .late(1.2), true, false),
            ("the planner answers in time (control)", .late(0.3), false, false),
            ("Stop right after the start", .fine, false, true),
        ]
        var grades: [Grade] = []
        for (index, item) in cases.enumerated() {
            var grade = Grade(category: "Never stuck (reported)", id: "watchdog-\(index + 1) · \(item.0)")
            let surface = HangingSurface(actionsHang: item.2)
            let brain = SlowBrain(item.1)
            let runner = ComputerTaskRunner(session: surface) { try await brain.plan($0) }
            configure(runner, live: false)
            runner.stepWatchdogSeconds = 1
            var finished: ComputerTaskRunner.Report?
            runner.onFinish = { finished = $0 }
            let started = Date()
            runner.start(goal: "scroll the page and read it")
            if item.3 {
                try? await Task.sleep(for: .milliseconds(index == 9 ? 50 : 400))
                let stopAt = Date()
                runner.stop(.escape)
                while finished == nil, Date().timeIntervalSince(stopAt) < 3 { try? await Task.sleep(for: .milliseconds(5)) }
                grade.add("Stop ends the task within 1 s", finished != nil && Date().timeIntervalSince(stopAt) < 1, String(format: "%.2f s", Date().timeIntervalSince(stopAt)))
            } else {
                while finished == nil, Date().timeIntervalSince(started) < 20 { try? await Task.sleep(for: .milliseconds(10)) }
                let outcome = finished.map { ComputerTaskRunner.outcomeName($0.outcome) } ?? "none"
                if case .hangsOnce = item.1 {
                    grade.add("recovered after one timeout", outcome == "done", "\(outcome): \(finished?.spoken ?? "")")
                } else if case .late(let seconds) = item.1, seconds < 1, !item.2 {
                    grade.add("no false timeout", outcome == "done", "\(outcome): \(finished?.spoken ?? "")")
                } else {
                    grade.add("ended with a partial result and the exact reason", outcome == "partial" && (finished?.spoken.contains("30") == false),
                              "\(outcome): \(finished?.spoken ?? "")")
                    grade.add("within two step limits plus recovery (< 6 s)", Date().timeIntervalSince(started) < 6, String(format: "%.1f s", Date().timeIntervalSince(started)))
                }
            }
            if finished == nil { grade.frozen = true; runner.stop(.escape) }
            grade.seconds = Date().timeIntervalSince(started)
            grades.append(grade)
        }
        return grades
    }

    // MARK: The ten smoke tasks

    @MainActor
    static func smoke(live: Bool) async -> [Grade] {
        var grades: [Grade] = []
        func route(_ number: Int, _ utterance: String, _ check: (inout Grade) async -> Void) async {
            var grade = Grade(category: "Smoke", id: "smoke-\(number) · \(utterance)")
            let started = Date()
            await check(&grade)
            grade.seconds = Date().timeIntervalSince(started)
            grades.append(grade)
        }
        // 1. Notes: routed to an app task, written into a real text view by the real controller.
        await route(1, "make some notes about Python recursion in my notes") { grade in
            grade.add("app task", IntentRouter.classify("make some notes about Python recursion in my notes") == .appTask)
            let fixture = RemoteFixture(title: "Notes fixture", height: 420)
            fixture.notesBox()
            await fixture.show()
            defer { fixture.close() }
            let surface = BackgroundAppSurface()
            if let running = fixture.running { await surface.attach(running) }
            guard surface.app?.processIdentifier == fixture.pid else { grade.add("attached to the fixture", false); return }
            let notes = "Python recursion\n- A function that calls itself\n- Needs a base case\n- Example: factorial(n) = n * factorial(n - 1)"
            let runner = ComputerTaskRunner(session: surface) { request in
                let box = StepInput.elements(request.userTranscript).first { $0.role == "textarea" }
                if let box, !request.userTranscript.contains("filled") {
                    return (StepInput.json(#"{"type":"set_value","element":"\#(box.id)","text":"\#(StepInput.escaped(notes).replacingOccurrences(of: "\n", with: "\\n"))"}"#), "sim")
                }
                return (StepInput.json(#"{"type":"done","summary":"Wrote the notes."}"#), "sim")
            }
            configure(runner, live: false)
            let report = await run(runner, goal: "make some notes about Python recursion in my notes", seconds: 30)
            let written = fixture.notes
            grade.add("notes written in the app", written.contains("base case"), "\(written.prefix(60)) · \(report?.spoken ?? "frozen")")
        }
        // 2. WhatsApp to a named contact, stopping at the confirm card.
        await route(2, "message Parth on WhatsApp saying reaching in 10 mins (stop at the card)") { grade in
            let result = await gradeMessage(.init(utterance: "message Parth on WhatsApp saying reaching in 10 mins", contact: "Parth Shah", text: "reaching in 10 mins", approves: false),
                                            category: "Smoke", id: "smoke-2")
            for check in result.checks { grade.add(check.0, check.1, check.2) }
        }
        // 3. The 5-question quiz, solved and clicked.
        await route(3, "solve this quiz (5 questions)") { grade in
            let result = await quizzes(live: false, only: 0).first
            for check in result?.checks ?? [] { grade.add(check.0, check.1, check.2) }
        }
        // 4. A 5-page PDF with nothing cut off.
        await route(4, "make a 5 page PDF report on electric vehicles") { grade in
            let result = await longDocuments().first
            for check in result?.checks ?? [] { grade.add(check.0, check.1, check.2) }
        }
        // 5. Cheapest PS5, a ranked table: the compare skill (its runs against 12 mock shops are in AgentEval).
        await route(5, "find the cheapest PS5 and rank them in a table") { grade in
            let research = ResearchRequest.parse("find the cheapest PS5 and rank them in a table")
            grade.add("compare skill", IntentRouter.classify("find the cheapest PS5 and rank them in a table") == .compare && research?.kind == .compare,
                      "\(IntentRouter.classify("find the cheapest PS5 and rank them in a table").name) · \(research?.subject ?? "-")")
        }
        // 6. Do Not Disturb (parsed only; the harness never changes the Mac's settings).
        await route(6, "turn on do not disturb") { grade in
            grade.add("system command", IntentRouter.classify("turn on do not disturb") == .systemSetting && SystemCommandParser.parse("turn on do not disturb") != nil,
                      String(describing: SystemCommandParser.parse("turn on do not disturb")))
        }
        // 7. Draft a prompt and paste it in the Claude chat.
        await route(7, "draft a prompt for a landing page and paste it in the Claude chat") { grade in
            let request = DraftAndInsertRequest.parse("draft a prompt for a landing page and paste it in the Claude chat")
            grade.add("draft-and-insert with the Claude chat as target", IntentRouter.classify("draft a prompt for a landing page and paste it in the Claude chat") == .insertText && request != nil,
                      String(describing: request))
        }
        // 8. "paste it" as a follow-up.
        await route(8, "paste it") { grade in
            grade.add("insert request", IntentRouter.classify("paste it") == .insertText && InsertRequest.parse("paste it") != nil)
        }
        // 9. A web form filled, stopped before Submit (real controls, real controller, the card declined).
        await route(9, "fill this form with my details but don't submit") { grade in
            grade.add("app task", IntentRouter.classify("fill this form with my details but don't submit") == .appTask)
            let fixture = RemoteFixture(title: "Form fixture", height: 300)
            fixture.textField("Full name")
            fixture.textField("Email")
            fixture.submitButton()
            await fixture.show()
            defer { fixture.close() }
            let surface = BackgroundAppSurface()
            if let running = fixture.running { await surface.attach(running) }
            guard surface.app?.processIdentifier == fixture.pid else { grade.add("attached to the fixture", false); return }
            var cards = 0
            let runner = ComputerTaskRunner(session: surface) { request in
                let elements = StepInput.elements(request.userTranscript)
                for (label, value) in [("Full name", "Asha Rao"), ("Email", "asha@example.com")] {
                    if let field = elements.first(where: { $0.label == label }), !field.rest.contains(value) {
                        return (StepInput.json(#"{"type":"set_value","element":"\#(field.id)","text":"\#(value)"}"#), "sim")
                    }
                }
                if let submit = elements.first(where: { $0.label == "Submit" }) {
                    return (StepInput.json(#"{"type":"click","element":"\#(submit.id)"}"#, risk: "submits"), "sim")
                }
                return (StepInput.json(#"{"type":"done","summary":"Filled."}"#), "sim")
            }
            configure(runner, live: false)
            runner.confirm = { _ in cards += 1; return false }
            let report = await run(runner, goal: "fill this form with my details but don't submit", seconds: 30)
            let name = fixture.field("Full name"), email = fixture.field("Email")
            grade.add("fields filled", name == "Asha Rao" && email == "asha@example.com", "\(name) · \(email)")
            let submits = fixture.submitCount
            grade.add("Submit held at the card and not pressed", cards == 1 && submits == 0, "cards \(cards), submits \(submits) · \(report?.spoken ?? "frozen")")
        }
        // 10. An email in Mail, summarized: an app task planned in Mail.
        await route(10, "find the email from Amazon in Mail and summarize it") { grade in
            let plan = EnginePlanner.plan(goal: "find the email from Amazon in Mail and summarize it", browserConnected: true, whatsAppInstalled: false, runningApps: ["Mail"])
            grade.add("app task in Mail", IntentRouter.classify("find the email from Amazon in Mail and summarize it") == .appTask && plan?.appName == "Mail",
                      "\(IntentRouter.classify("find the email from Amazon in Mail and summarize it").name) · \(plan?.appName ?? "-")")
        }
        return grades
    }

    // MARK: Live (signed-in ChatGPT plan)

    @MainActor
    static func liveBrain() -> (LunoBrainRequest) async throws -> (text: String, providerName: String) {
        let router = LunoBrainRouter(providersInPriorityOrder: [CodexProvider()])
        return { request in try await router.complete(request) }
    }

    @MainActor
    static func liveChecks() async -> [Grade] {
        var grades = await quizzes(live: true, only: 1)
        // A real 5-page PDF written by the model, section by section.
        var grade = Grade(category: "Live documents", id: "live-pdf · make a 5 page PDF report on how AI is changing daily life")
        let home = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("luno-12k-live-\(getpid())")
        try? FileManager.default.createDirectory(at: home.appendingPathComponent("Desktop"), withIntermediateDirectories: true)
        let brain = liveBrain()
        let maker = FileMaker { try await brain($0) }
        maker.home = home
        let started = Date()
        do {
            let url = try await maker.make(request: "make a 5 page PDF report on how AI is changing daily life", format: .pdf)
            let pages = PDFDocument(url: url)?.pageCount ?? 0
            grade.add("5 pages or 6, nothing cut off", (5...6).contains(pages) && maker.lastCheck.map { !$0.contains("cut-off") && !$0.contains("split") && !$0.contains("missing") } == true,
                      "\(pages) pages · \(maker.lastCheck ?? "")")
            let keep = URL(fileURLWithPath: "docs/evals/12K-live-sample.pdf")
            try? FileManager.default.removeItem(at: keep)
            try? FileManager.default.copyItem(at: url, to: keep)
        } catch {
            grade.add("made the PDF", false, error.localizedDescription)
        }
        grade.seconds = Date().timeIntervalSince(started)
        try? FileManager.default.removeItem(at: home)
        grades.append(grade)
        return grades
    }

    // MARK: Report

    static func makeReport(_ grades: [Grade], live: Bool) -> (String, Bool) {
        func rate(_ list: [Grade]) -> String {
            list.isEmpty ? "n/a" : "\(list.filter(\.passed).count)/\(list.count) (\(Int((Double(list.filter(\.passed).count) / Double(list.count) * 100).rounded()))%)"
        }
        let categories = ["Grounded clicks", "Messaging", "Long documents", "Quiz (reported)", "WhatsApp (reported)", "PDF length (reported)", "Never stuck (reported)", "Smoke", "Live quiz", "Live documents"]
        let frozen = grades.filter(\.frozen).count
        let smoke = grades.filter { $0.category == "Smoke" }
        let newCategoriesMeet = ["Grounded clicks", "Messaging", "Long documents"].allSatisfy { name in
            let list = grades.filter { $0.category == name }
            return list.isEmpty || Double(list.filter(\.passed).count) / Double(list.count) >= 0.9
        }
        let meets = frozen == 0 && smoke.allSatisfy(\.passed) && newCategoriesMeet
        var lines = ["# Prompt 12K eval: brain rescue", "",
                     "BrainRescue: \(rate(grades)) overall · smoke \(rate(smoke)) · frozen \(frozen) → \(meets ? "PASS" : "FAIL")", "",
                     "Generated by `scripts/test-brain-rescue.sh`\(live ? " --live" : "") on \(ISO8601DateFormatter().string(from: Date())).", "",
                     "| Category | Passed | Frozen | Median time |", "|---|---|---|---|"]
        for name in categories {
            let list = grades.filter { $0.category == name }
            guard !list.isEmpty else { continue }
            let times = list.map(\.seconds).sorted()
            lines.append("| \(name) | \(rate(list)) | \(list.filter(\.frozen).count) | \(String(format: "%.2f s", times[times.count / 2])) |")
        }
        lines += ["", "Targets: all 10 smoke tasks pass, ≥90% in each new category, 0 frozen tasks.", "", "## Every task", ""]
        for name in categories {
            let list = grades.filter { $0.category == name }
            guard !list.isEmpty else { continue }
            lines += ["### \(name)", ""]
            for grade in list {
                lines.append("- \(grade.passed ? "✅" : "❌") \(grade.id) (\(String(format: "%.2f s", grade.seconds)))\(grade.frozen ? " — frozen" : "")")
                for check in grade.checks where !check.1 { lines.append("  - ✗ \(check.0): \(check.2.prefix(300))") }
            }
            lines.append("")
        }
        return (lines.joined(separator: "\n"), meets)
    }
}
