//
//  Fixtures.swift
//  BrainRescue eval (Prompt 12K)
//
//  Real AppKit windows the real ComputerController drives through
//  Accessibility and posted events: quiz questions with radio buttons and
//  checkboxes, a form, a notes box. Some controls behave like the web radio
//  buttons that broke the quiz: AXPress "succeeds" and nothing changes.
//

import AppKit

/// AXPress reports success and changes nothing (a web radio button whose label takes the press).
final class StubbornButton: NSButton {
    override func accessibilityPerformPress() -> Bool { true }
}

/// Nothing works: Accessibility, clicks and keys all leave it as it is.
final class DeadButton: NSButton {
    override func accessibilityPerformPress() -> Bool { true }
    override func mouseDown(with event: NSEvent) {}
    override func keyDown(with event: NSEvent) {}
}

final class CountingTarget: NSObject {
    var count = 0
    @objc func pressed(_ sender: Any?) { count += 1 }
}

struct QuizQuestion {
    let text: String
    let options: [String]
    /// Indexes of the right options (several for "select all that apply").
    let correct: Set<Int>
    var multiple: Bool { correct.count > 1 }
}

enum QuizBank {
    static let all: [QuizQuestion] = [
        QuizQuestion(text: "What is the capital of France?", options: ["Berlin", "Paris", "Madrid", "Rome"], correct: [1]),
        QuizQuestion(text: "What is 7 × 8?", options: ["54", "64", "56", "48"], correct: [2]),
        QuizQuestion(text: "Which planet is the largest in our solar system?", options: ["Mars", "Saturn", "Venus", "Jupiter"], correct: [3]),
        QuizQuestion(text: "What is the chemical formula of water?", options: ["H2O", "CO2", "O2", "NaCl"], correct: [0]),
        QuizQuestion(text: "Who wrote Hamlet?", options: ["Charles Dickens", "William Shakespeare", "Jane Austen", "Mark Twain"], correct: [1]),
        QuizQuestion(text: "How many continents are there on Earth?", options: ["5", "6", "7", "8"], correct: [2]),
        QuizQuestion(text: "Which gas do plants take in for photosynthesis?", options: ["Oxygen", "Nitrogen", "Helium", "Carbon dioxide"], correct: [3]),
        QuizQuestion(text: "At what temperature in Celsius does water boil at sea level?", options: ["90", "100", "110", "120"], correct: [1]),
        QuizQuestion(text: "Which of these is a prime number?", options: ["9", "15", "13", "21"], correct: [2]),
        QuizQuestion(text: "What is the square root of 81?", options: ["9", "8", "7", "6"], correct: [0]),
        QuizQuestion(text: "Select all the even numbers.", options: ["3", "4", "7", "10"], correct: [1, 3]),
        QuizQuestion(text: "Select all the primary colours of light.", options: ["Red", "Yellow", "Green", "Blue"], correct: [0, 2, 3]),
    ]
}

@MainActor
final class FixtureWindow {
    let window: NSWindow
    private(set) var buttons: [[NSButton]] = []
    private(set) var fields: [String: NSTextField] = [:]
    private(set) var textView: NSTextView?
    let submit = CountingTarget()
    private let content: NSView
    private var y: CGFloat

    init(title: String, height: CGFloat = 760) {
        window = NSWindow(contentRect: CGRect(x: 80, y: 80, width: 560, height: height), styleMask: [.titled], backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        content = NSView(frame: CGRect(x: 0, y: 0, width: 560, height: height))
        window.contentView = content
        y = height - 30
    }

    func label(_ text: String) {
        let field = NSTextField(labelWithString: text)
        field.frame = CGRect(x: 20, y: y - 18, width: 520, height: 18)
        content.addSubview(field)
        y -= 26
    }

    /// One question: its options in their own group (radios in one view are exclusive).
    /// `kinds`: per option, "normal", "stubborn" or "dead".
    func question(_ number: Int, _ question: QuizQuestion, kinds: [String]) {
        label("Q\(number). \(question.text)")
        let group = NSView(frame: CGRect(x: 30, y: y - 24 * CGFloat(question.options.count), width: 500, height: 24 * CGFloat(question.options.count)))
        var row: [NSButton] = []
        for (index, option) in question.options.enumerated() {
            let kind = kinds.indices.contains(index) ? kinds[index] : "normal"
            let button: NSButton = kind == "dead" ? DeadButton() : kind == "stubborn" ? StubbornButton() : NSButton()
            button.setButtonType(question.multiple ? .switch : .radio)
            button.title = option
            button.state = .off
            if !question.multiple { button.target = self; button.action = #selector(radioPressed(_:)) }
            button.frame = CGRect(x: 0, y: group.frame.height - 24 * CGFloat(index + 1), width: 480, height: 22)
            group.addSubview(button)
            row.append(button)
        }
        content.addSubview(group)
        buttons.append(row)
        y -= group.frame.height + 14
    }

    @objc private func radioPressed(_ sender: NSButton) {
        // AppKit groups radios that share a superview and action; make it explicit for subclasses too.
        for row in buttons where row.contains(sender) { for button in row where button !== sender { button.state = .off } }
    }

    func textField(_ placeholder: String) {
        let field = NSTextField(frame: CGRect(x: 20, y: y - 26, width: 400, height: 24))
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        content.addSubview(field)
        fields[placeholder] = field
        y -= 36
    }

    func notesBox() {
        let scroll = NSScrollView(frame: CGRect(x: 20, y: y - 300, width: 520, height: 300))
        let view = NSTextView(frame: scroll.bounds)
        view.setAccessibilityLabel("Note body")
        scroll.documentView = view
        content.addSubview(scroll)
        textView = view
        y -= 310
    }

    func submitButton(_ title: String = "Submit") {
        let button = NSButton(title: title, target: submit, action: #selector(CountingTarget.pressed(_:)))
        button.frame = CGRect(x: 20, y: y - 32, width: 120, height: 30)
        content.addSubview(button)
        y -= 40
    }

    func show() {
        window.orderFrontRegardless()
    }

    func close() { window.orderOut(nil); window.close() }

    /// Selected option indexes per question.
    var selections: [Set<Int>] { buttons.map { Set($0.enumerated().filter { $0.element.state == .on }.map(\.offset)) } }
}

// MARK: - The fixture runs in its own process
//
// Accessibility calls into the caller's own process are answered on the
// caller's thread, so driving a window in this process would run AppKit off
// the main thread. Each fixture is a child process (this binary with
// --fixture), driven like any other app, and asked over a pipe for its state.

enum FixtureServer {
    /// The child's main loop: one JSON command per stdin line, one JSON reply per stdout line.
    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Thread.detachNewThread {
            while let line = readLine() {
                let data: Data = DispatchQueue.main.sync {
                    MainActor.assumeIsolated {
                        let command = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any] ?? [:]
                        return (try? JSONSerialization.data(withJSONObject: handle(command))) ?? Data("{}".utf8)
                    }
                }
                FileHandle.standardOutput.write(data + Data("\n".utf8))
            }
            exit(0)
        }
        app.run()
        exit(0)
    }

    @MainActor private static var fixture: FixtureWindow?

    @MainActor
    private static func handle(_ command: [String: Any]) -> [String: Any] {
        switch command["cmd"] as? String ?? "" {
        case "window":
            fixture = FixtureWindow(title: command["title"] as? String ?? "Fixture", height: command["height"] as? Double ?? 760)
        case "question":
            let bank = QuizBank.all[command["bank"] as? Int ?? 0]
            fixture?.question(command["number"] as? Int ?? 1, bank, kinds: command["kinds"] as? [String] ?? [])
        case "textField": fixture?.textField(command["label"] as? String ?? "Field")
        case "notesBox": fixture?.notesBox()
        case "submit": fixture?.submitButton()
        case "show":
            fixture?.show()
            return ["window": fixture?.window.windowNumber ?? 0]
        case "close":
            fixture?.close()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { exit(0) }
        default: break
        }
        guard let fixture else { return [:] }
        return [
            "selections": fixture.selections.map { $0.sorted() },
            "submits": fixture.submit.count,
            "fields": fixture.fields.mapValues(\.stringValue),
            "notes": fixture.textView?.string ?? "",
        ]
    }
}

/// The harness's handle on a fixture child process.
@MainActor
final class RemoteFixture {
    let title: String
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private var buffer = Data()
    private var last: [String: Any] = [:]
    private(set) var windowNumber = 0
    var pid: pid_t { process.processIdentifier }

    init(title: String, height: Double = 760) {
        self.title = title
        process.executableURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
        process.arguments = ["--fixture"]
        process.standardInput = input
        process.standardOutput = output
        try? process.run()
        send(["cmd": "window", "title": title, "height": height])
    }

    @discardableResult
    private func send(_ command: [String: Any]) -> [String: Any] {
        guard process.isRunning, let data = try? JSONSerialization.data(withJSONObject: command) else { return last }
        input.fileHandleForWriting.write(data + Data("\n".utf8))
        // One reply line; the child answers within milliseconds.
        while !buffer.contains(UInt8(ascii: "\n")) {
            let chunk = output.fileHandleForReading.availableData
            if chunk.isEmpty { return last }
            buffer.append(chunk)
        }
        let end = buffer.firstIndex(of: UInt8(ascii: "\n"))!
        let line = buffer[buffer.startIndex..<end]
        buffer.removeSubrange(buffer.startIndex...end)
        last = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] ?? last
        return last
    }

    func question(_ number: Int, _ question: QuizQuestion, kinds: [String]) {
        send(["cmd": "question", "number": number, "bank": QuizBank.all.firstIndex { $0.text == question.text } ?? 0, "kinds": kinds])
    }
    func textField(_ label: String) { send(["cmd": "textField", "label": label]) }
    func notesBox() { send(["cmd": "notesBox"]) }
    func submitButton() { send(["cmd": "submit"]) }

    /// Shows the window and waits until the window server and Accessibility know it.
    func show() async {
        windowNumber = send(["cmd": "show"])["window"] as? Int ?? 0
        for _ in 0..<40 where NSRunningApplication(processIdentifier: pid) == nil || BackgroundWindows.mainWindow(of: pid) == nil {
            try? await Task.sleep(for: .milliseconds(50))
        }
        try? await Task.sleep(for: .milliseconds(150))
    }

    var running: NSRunningApplication? { NSRunningApplication(processIdentifier: pid) }

    private var state: [String: Any] { send(["cmd": "state"]) }
    var selections: [Set<Int>] { (state["selections"] as? [[Int]] ?? []).map(Set.init) }
    var submitCount: Int { state["submits"] as? Int ?? 0 }
    func field(_ label: String) -> String { (state["fields"] as? [String: String])?[label] ?? "" }
    var notes: String { state["notes"] as? String ?? "" }

    func close() {
        send(["cmd": "close"])
        try? input.fileHandleForWriting.close()
        let deadline = Date().addingTimeInterval(1)
        while process.isRunning, Date() < deadline { usleep(10_000) }
        if process.isRunning { process.terminate() }
    }
}
