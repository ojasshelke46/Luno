//
//  ExplainEvalHarness.swift
//  Prompt 12L slice L8: ExplainEval.
//
//    explain-eval <repo> <report.md> [--live]
//
//  Every subject's question goes through the real router; the reply (the
//  reference reply, with the kinds of slip a model makes, or the signed-in
//  ChatGPT plan with --live) streams in small chunks into a real
//  ExplainSession and explainer window, with a silent stand-in voice. Graders:
//  routed, a visual that fits, window within 2 s, every beat played, nothing
//  broken (no empty or text-only window, every beat end has a picture,
//  labels inside, 3D built in under 1 s), the reply language, and key terms.
//  Unusable replies go through the same retry ladder as the app.
//
//  Never touches the user's data: no database, Keychain or real windows other
//  than its own. --live uses the user's own Codex sign-in.
//

import AppKit
import SceneKit

/// A voice that "plays" each sentence for a fixed time per word, silently.
@MainActor
final class EvalSpeaker: BeatSpeaking {
    private var queue: [(text: String, onStart: (() -> Void)?)] = []
    private var onFinished: (() -> Void)?
    private var textDone = false
    private var task: Task<Void, Never>?
    private var pace = 1.0
    let secondsPerWord = 0.012

    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        stopSpeaking()
        self.pace = pace
        self.onFinished = onFinished
        textDone = false
    }

    func enqueue(_ sentence: String, onStart: (() -> Void)?) {
        queue.append((sentence, onStart))
        if task == nil { run() }
    }

    func finishText() {
        textDone = true
        if task == nil && queue.isEmpty { complete() }
    }

    func stopSpeaking() {
        task?.cancel()
        task = nil
        queue.removeAll()
        onFinished = nil
    }

    private func run() {
        task = Task { [weak self] in
            while let self, !Task.isCancelled, !queue.isEmpty {
                let sentence = queue.removeFirst()
                sentence.onStart?()
                let words = sentence.text.split(whereSeparator: \.isWhitespace).count
                try? await Task.sleep(for: .seconds(Double(words) * secondsPerWord / max(pace, 0.25)))
            }
            guard let self, !Task.isCancelled else { return }
            task = nil
            if textDone { complete() }
        }
    }

    private func complete() {
        let callback = onFinished
        onFinished = nil
        callback?()
    }
}

@main
struct ExplainEval {
    struct Grade {
        let subject: EvalSubject
        var checks: [(name: String, passed: Bool, detail: String)] = []
        var broken = false
        var visual = "–"
        var windowMilliseconds: Int?
        var attempts = 1
        var firstTokenMilliseconds: Int?
        var firstPictureMilliseconds: Int?
        var passed: Bool { checks.allSatisfy(\.passed) }
        var failures: [String] { checks.filter { !$0.passed }.map { $0.detail.isEmpty ? $0.name : "\($0.name): \($0.detail)" } }
        mutating func add(_ name: String, _ passed: Bool, _ detail: String = "") { checks.append((name, passed, detail)) }
    }

    static var repo = URL(fileURLWithPath: ".")

    static func main() async {
        let arguments = CommandLine.arguments
        guard arguments.count >= 3 else { print("usage: explain-eval <repo> <report.md> [--live]"); exit(2) }
        repo = URL(fileURLWithPath: arguments[1])
        let reportPath = arguments[2]
        let live = arguments.contains("--live")
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: repo.appendingPathComponent("Luno/Fonts"))
        let only = ProcessInfo.processInfo.environment["LUNO_EXPLAIN_EVAL_ONLY"].map { Set($0.split(separator: ",").map(String.init)) }
        let subjects = EvalSubjects.all.filter { only?.contains($0.id) ?? true }

        var grades: [Grade] = []
        for (index, subject) in subjects.enumerated() {
            let grade = await gradeOffline(subject, slip: index % slips.count)
            print("\(grade.passed ? "PASS" : "FAIL")  \(subject.id) (\(grade.visual))" + (grade.passed ? "" : ": " + grade.failures.joined(separator: "; ")))
            grades.append(grade)
        }
        let controls = EvalSubjects.controls.map { control in
            (control, !ExplainRouter.wants(control.question, hasInk: control.hasInk))
        }
        var liveGrades: [Grade] = []
        if live {
            let liveIDs = ProcessInfo.processInfo.environment["LUNO_EXPLAIN_EVAL_LIVE"].map { Set($0.split(separator: ",").map(String.init)) }
                ?? Set(EvalSubjects.all.filter(\.snapshot).map(\.id))
            liveGrades = await runLive(EvalSubjects.all.filter { liveIDs.contains($0.id) })
        }
        let report = makeReport(grades, controls: controls, live: liveGrades, ranLive: live)
        try? FileManager.default.createDirectory(at: URL(fileURLWithPath: reportPath).deletingLastPathComponent(), withIntermediateDirectories: true)
        try? report.markdown.write(toFile: reportPath, atomically: true, encoding: .utf8)
        print(report.summary)
        exit(report.meetsTargets ? 0 : 1)
    }

    // MARK: Reference replies

    /// JSON written in a fixed key order (the order the instructions ask for, so the window can start early).
    indirect enum JSON {
        case string(String), number(Double), bool(Bool), array([JSON]), object([(String, JSON)])

        var text: String {
            switch self {
            case .string(let value):
                var escaped = ""
                for scalar in value.unicodeScalars {
                    switch scalar {
                    case "\"": escaped += "\\\""
                    case "\\": escaped += "\\\\"
                    case "\n": escaped += "\\n"
                    default: escaped.unicodeScalars.append(scalar)
                    }
                }
                return "\"\(escaped)\""
            case .number(let value):
                return value == value.rounded() && abs(value) < 1e12 ? String(Int(value)) : String(format: "%.3f", value)
            case .bool(let value): return value ? "true" : "false"
            case .array(let items): return "[" + items.map(\.text).joined(separator: ", ") + "]"
            case .object(let fields): return "{\n" + fields.map { "\"\($0.0)\": \($0.1.text)" }.joined(separator: ",\n") + "\n}"
            }
        }
    }

    static func vector(_ values: [Double]) -> JSON { .array(values.map { .number($0) }) }
    static func strings(_ values: [String]) -> JSON { .array(values.map { .string($0) }) }
    static func action(_ kind: String, _ key: String, _ value: JSON) -> JSON { .object([("do", .string(kind)), (key, value)]) }

    static func geometry(_ shape: String, main: Bool) -> JSON {
        let scale = main ? 1.0 : 0.5
        switch shape {
        case "sphere": return .object([("type", .string("sphere")), ("radius", .number(0.38 * scale))])
        case "cylinder": return .object([("type", .string("cylinder")), ("radius", .number(0.28 * scale)), ("height", .number(0.7 * scale))])
        case "cone": return .object([("type", .string("cone")), ("radiusTop", .number(0)), ("radiusBottom", .number(0.34 * scale)), ("height", .number(0.7 * scale))])
        case "torus": return .object([("type", .string("torus")), ("ring", .number(0.34 * scale)), ("pipe", .number(0.1 * scale))])
        case "capsule": return .object([("type", .string("capsule")), ("radius", .number(0.16 * scale)), ("height", .number(0.7 * scale))])
        default: return .object([("type", .string("box")), ("size", vector([0.7 * scale, 0.5 * scale, 0.4 * scale]))])
        }
    }

    static func reference(_ subject: EvalSubject) -> String {
        var fields: [(String, JSON)] = []
        if subject.hasInk { fields.append(("mark", .object([("type", .string("outline"))]))) }
        switch subject.content {
        case .model(let title, let parts, let flow, let beats):
            // Part 0 in the middle, the rest around it, facing the camera.
            let positions: [[Double]] = parts.indices.map { index in
                guard index > 0 else { return [0, 0, 0] }
                let angle = Double.pi / 2 - 2 * Double.pi * Double(index - 1) / Double(max(parts.count - 1, 1))
                return [0.72 * cos(angle), 0.55 * sin(angle), 0.15]
            }
            fields = [("title", .string(title)), ("visual", .string("model3d"))] + fields
            fields.append(("materials", .object(parts.map { ($0.id, .object([("color", .string($0.color)), ("finish", .string("clay"))])) })))
            fields.append(("parts", .array(parts.enumerated().map { index, part in
                var object: [(String, JSON)] = [("id", .string(part.id)), ("name", .string(part.name)), ("geometry", geometry(part.shape, main: index == 0)),
                                                ("material", .string(part.id)), ("position", vector(positions[index]))]
                if index > 0 { object.append(("hidden", .bool(true))) }
                return .object(object)
            })))
            fields.append(("labels", .array(parts.map { .object([("text", .string($0.name)), ("part", .string($0.id))]) })))
            if flow { fields.append(("flows", .array([.object([("id", .string("flow")), ("path", .array(positions.map { vector($0) })), ("color", .string("#3A7BD5"))])]))) }
            fields.append(("beats", .array(beats.enumerated().map { index, say in
                var actions: [JSON] = []
                var focus: String?
                if index == 0 {
                    actions.append(action("label", "parts", strings([parts[0].id])))
                    focus = parts[0].id
                } else if index < parts.count {
                    // The last beat also brings in any parts left over.
                    let introduced = index == beats.count - 1 ? parts[index...].map(\.id) : [parts[index].id]
                    actions.append(action("reveal", "parts", strings(introduced)))
                    actions.append(action("label", "parts", strings(introduced)))
                    focus = parts[index].id
                } else {
                    actions.append(action("highlight", "parts", strings(parts.map(\.id))))
                }
                if flow && index == beats.count - 1 { actions.append(action("flow", "flow", .string("flow"))) }
                var beat: [(String, JSON)] = [("say", .string(say))]
                if let focus { beat.append(("focus", .string(focus))) }
                beat.append(("actions", .array(actions)))
                return .object(beat)
            })))

        case .diagram(let title, let nodes, let cycle, let beats):
            let positions: [[Double]] = nodes.indices.map { index in
                if cycle {
                    let angle = Double.pi / 2 - 2 * Double.pi * Double(index) / Double(nodes.count)
                    return [0.75 * cos(angle), 0.75 * sin(angle), 0]
                }
                let x = nodes.count == 1 ? 0 : -0.8 + 1.6 * Double(index) / Double(nodes.count - 1)
                return [x, index.isMultiple(of: 2) ? 0.15 : -0.15, 0]
            }
            let palette = ["#7FB3D5", "#F2C46D", "#9CCB86", "#F0A3B5", "#C3B1E1", "#F6AEA9"]
            fields = [("title", .string(title)), ("visual", .string("diagram2d"))] + fields
            fields.append(("materials", .object(nodes.indices.map { ("m\($0)", .object([("color", .string(palette[$0 % palette.count]))])) })))
            fields.append(("parts", .array(nodes.enumerated().map { index, name in
                var object: [(String, JSON)] = [("id", .string("n\(index)")), ("name", .string(name)),
                                                ("geometry", .object([("type", .string("box")), ("size", vector([0.4, 0.2, 0.1]))])),
                                                ("material", .string("m\(index)")), ("position", vector(positions[index]))]
                if index > 0 { object.append(("hidden", .bool(true))) }
                return .object(object)
            })))
            fields.append(("labels", .array(nodes.enumerated().map { .object([("text", .string($1)), ("part", .string("n\($0)"))]) })))
            let path = cycle ? positions + [positions[0]] : positions
            fields.append(("flows", .array([.object([("id", .string("flow")), ("path", .array(path.map { vector($0) })), ("color", .string("#3A7BD5"))])])))
            fields.append(("beats", .array(beats.enumerated().map { index, say in
                let node = min(index, nodes.count - 1)
                var actions: [JSON] = []
                if index > 0 && index < nodes.count {
                    let introduced = index == beats.count - 1 ? (index..<nodes.count).map { "n\($0)" } : ["n\(index)"]
                    actions.append(action("reveal", "parts", strings(introduced)))
                }
                if index == beats.count - 1 { actions.append(action("flow", "flow", .string("flow"))) }
                return .object([("say", .string(say)), ("focus", .string("n\(node)")), ("actions", .array(actions))])
            })))

        case .math(let title, let steps, let beats):
            fields = [("title", .string(title)), ("visual", .string("math"))] + fields
            fields.append(("steps", .array(steps.map { .object([("expr", .string($0.expr)), ("note", .string($0.note))]) })))
            fields.append(("beats", .array(beats.enumerated().map { index, say in
                .object([("say", .string(say)), ("actions", .array([action("step", "index", .number(Double(min(index, steps.count - 1))))]))])
            })))

        case .chart(let title, let kind, let categories, let series, let xLabel, let yLabel, let beats):
            fields = [("title", .string(title)), ("visual", .string("chart"))] + fields
            fields.append(("chart", .object([("kind", .string(kind)), ("categories", strings(categories)),
                                             ("series", .array(series.map { .object([("name", .string($0.name)), ("values", vector($0.values))]) })),
                                             ("xLabel", .string(xLabel)), ("yLabel", .string(yLabel))])))
            fields.append(("beats", .array(beats.map { beat in
                var object: [(String, JSON)] = [("say", .string(beat.say))]
                if let step = beat.step { object.append(("actions", .array([action("step", "index", .number(Double(step)))]))) }
                return .object(object)
            })))

        case .code(let title, let language, let lines, let steps, let beats):
            fields = [("title", .string(title)), ("visual", .string("code"))] + fields
            fields.append(("code", .object([("language", .string(language)), ("lines", strings(lines)),
                                            ("steps", .array(steps.map { .object([("line", .number(Double($0.line))), ("note", .string($0.note))]) }))])))
            fields.append(("beats", .array(beats.enumerated().map { index, say in
                .object([("say", .string(say)), ("actions", .array([action("step", "index", .number(Double(min(index, steps.count - 1))))]))])
            })))

        case .timeline(let title, let events, let beats):
            fields = [("title", .string(title)), ("visual", .string("timeline"))] + fields
            fields.append(("events", .array(events.map { .object([("when", .string($0.when)), ("title", .string($0.title)), ("detail", .string($0.detail))]) })))
            fields.append(("beats", .array(beats.enumerated().map { index, say in
                .object([("say", .string(say)), ("actions", .array([action("step", "index", .number(Double(min(index, events.count - 1))))]))])
            })))
        }
        return JSON.object(fields).text
    }

    /// The slips a model makes in otherwise good replies; each subject gets one in turn.
    static let slips = ["clean", "fenced with a lead-in", "title case and a part that doesn't exist", "trailing commas", "a closing remark"]

    static func withSlip(_ reply: String, _ slip: Int) -> String {
        switch slip {
        case 1: return "Here's the scene:\n```json\n\(reply)\n```"
        case 2:
            // A title in Title Case, and a beat and label naming a part that was never defined.
            var text = reply
            if let range = text.range(of: #""title": "[^"]*""#, options: .regularExpression) {
                let title = String(text[range]).dropFirst(10).dropLast()
                text.replaceSubrange(range, with: "\"title\": \"\(title.capitalized)\"")
            }
            text = text.replacingOccurrences(of: "\"beats\": [", with: "\"beats\": [\n{\"say\": \"\", \"actions\": [{\"do\": \"reveal\", \"parts\": [\"ghost\"]}]},")
            return text.replacingOccurrences(of: "\"labels\": [", with: "\"labels\": [{\"text\": \"ghost\", \"part\": \"ghost\"}, ")
        case 3:
            var text = reply.replacingOccurrences(of: "]\n}", with: "],\n}")
            if let last = text.lastIndex(of: "}") { text.replaceSubrange(last...last, with: ",\n}") }
            return text
        case 4: return reply + "\n\nHope that helps! Ask me if you want to go deeper."
        default: return reply
        }
    }

    static func unusable(_ subject: EvalSubject, attempt: Int) -> String {
        attempt == 0
            ? "Sure! Here's a quick explanation: it's a fascinating topic with several parts working together."
            : #"{"title": "a first try", "visual": "model3d", "beats": [{"say": "Let me show you."}, {"say": "Here it is."}]}"#
    }

    // MARK: One subject

    @MainActor
    static func stream(_ text: String, into session: ExplainSession) async {
        var offset = text.startIndex
        while offset < text.endIndex {
            let end = text.index(offset, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
            session.feed(String(text[offset..<end]))
            offset = end
            try? await Task.sleep(for: .milliseconds(6))
        }
    }

    @MainActor
    static func gradeOffline(_ subject: EvalSubject, slip: Int) async -> Grade {
        let replies = (0..<subject.unusableReplies).map { unusable(subject, attempt: $0) } + [withSlip(reference(subject), subject.unusableReplies > 0 ? 0 : slip)]
        var attempt = 0
        return await grade(subject) { session, _ in
            let reply = replies[min(attempt, replies.count - 1)]
            attempt += 1
            await stream(reply, into: session)
            return true
        }
    }

    /// Runs the ladder with `reply` filling each session, then grades what's on screen.
    @MainActor
    static func grade(_ subject: EvalSubject, reply: (ExplainSession, _ previousProblems: [String]?) async -> Bool) async -> Grade {
        var grade = Grade(subject: subject)
        grade.add("routed", ExplainRouter.wants(subject.question, hasInk: subject.hasInk), "the router sent it to the voice answer")
        guard let screen = NSScreen.main ?? NSScreen.screens.first else {
            grade.add("screen", false, "no screen")
            return grade
        }
        let window = ExplainerWindowController()
        let speaker = EvalSpeaker()
        let started = Date()
        var played: Set<Int> = []
        func newSession() -> ExplainSession {
            let session = ExplainSession(speaker: speaker, languageCode: subject.language.code, window: window, screen: screen)
            played = []
            // Beats start while the reply is still streaming, so they are counted from the first one.
            let previous = session.player.onBeat
            session.player.onBeat = { index, beat in
                previous(index, beat)
                played.insert(index)
            }
            return session
        }
        var session = newSession()
        // As the app does: the window goes up, sketching, before the reply starts.
        session.showSketching(question: subject.question)
        var firstVisible: Date?
        var attempts = 0
        var previousProblems: [String]?
        while true {
            attempts += 1
            let ok = await reply(session, previousProblems)
            // A retry keeps the window an earlier try opened.
            if firstVisible == nil { firstVisible = session.firstVisibleAt }
            if !ok { break }
            if attempts <= CompanionManager.explainRetries, let problems = session.unusableProblems() {
                session.retire()
                previousProblems = problems
                session = newSession()
                continue
            }
            break
        }
        grade.attempts = attempts
        session.finish()
        if subject.unusableReplies > 0 { grade.add("retried", attempts == subject.unusableReplies + 1, "\(attempts) tries for \(subject.unusableReplies) unusable replies") }

        if let visible = firstVisible ?? session.firstVisibleAt {
            grade.windowMilliseconds = Int(visible.timeIntervalSince(started) * 1000)
            grade.add("window within 2 s", visible.timeIntervalSince(started) <= 2, "\(grade.windowMilliseconds ?? 0) ms")
        } else {
            grade.add("window within 2 s", false, "never opened")
        }
        guard let spec = session.finalSpec else {
            grade.broken = true
            grade.add("not broken", false, window.model.fallbackText != nil ? "fell back to text" : "nothing drawn")
            session.close()
            return grade
        }
        grade.visual = spec.visual.rawValue
        grade.add("visual fits", subject.allowed.contains(spec.visual.rawValue), "drew \(spec.visual.rawValue), expected \(subject.allowed.joined(separator: " or "))")
        let finished = await ExplainEvalWait.until(30) { session.player.state == .finished }
        grade.add("every beat played", finished && played.count == spec.beats.count,
                  "\(played.count) of \(spec.beats.count) beats, player \(session.player.state) with \(session.player.beats.count)")

        var problems: [String] = []
        if !window.model.hasContent || !window.isShowing { problems.append("empty window") }
        if window.model.fallbackText != nil { problems.append("text instead of a picture") }
        if !spec.validate().isEmpty { problems.append("\(spec.validate())") }
        if let panel = window.panel, !screen.frame.contains(panel.frame) { problems.append("window off screen") }
        problems += pictureProblems(spec, session: session, subject: subject)
        grade.broken = !problems.isEmpty
        grade.add("not broken", problems.isEmpty, problems.joined(separator: ", "))

        let narration = spec.beats.map(\.say).joined(separator: " ")
        grade.add("language", languageMatches(narration, subject.language), "narration isn't in \(subject.language.rawValue)")
        let haystack = (session.rawReply + " " + narration).lowercased()
        // Compared as Unicode text, not characters: a Devanagari stem sits inside a conjunct ("पडद" in "पडद्याला").
        let matched = subject.keyTerms.filter { group in group.contains { haystack.range(of: $0.lowercased(), options: .literal) != nil } }.count
        let needed = (subject.keyTerms.count * 2 + 2) / 3
        grade.add("key terms", matched >= needed, "\(matched) of \(subject.keyTerms.count) term groups")
        session.close()
        return grade
    }

    // MARK: Pictures

    /// Share of pixels that differ from the canvas (read from the corner) and share of the edge they touch.
    static func coverage(_ image: NSImage) -> (inked: Double, edge: Double) {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return (0, 1) }
        let width = 160, height = max(1, 160 * cgImage.height / max(cgImage.width, 1))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (0, 1) }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let canvas = (Int(pixels[0]), Int(pixels[1]), Int(pixels[2]))
        var inked = 0, edge = 0, edgeInked = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let distance = abs(Int(pixels[offset]) - canvas.0) + abs(Int(pixels[offset + 1]) - canvas.1) + abs(Int(pixels[offset + 2]) - canvas.2)
                let isInk = distance > 38
                if isInk { inked += 1 }
                if x == 0 || y == 0 || x == width - 1 || y == height - 1 {
                    edge += 1
                    if isInk { edgeInked += 1 }
                }
            }
        }
        return (Double(inked) / Double(width * height), Double(edgeInked) / Double(max(edge, 1)))
    }

    /// Every beat end is rendered: none may be blank, run off the frame, or put a label outside or on top of another.
    @MainActor
    static func pictureProblems(_ spec: SceneSpec, session: ExplainSession, subject: EvalSubject) -> [String] {
        var problems: [String] = []
        let snapshots = repo.appendingPathComponent("docs/evals/12L-snapshots")
        if spec.visual == .model3d {
            let size = CGSize(width: 640, height: 420)
            let started = Date()
            let scene = ExplainScene(spec: spec)
            let buildTime = Date().timeIntervalSince(started)
            if buildTime > 1 { problems.append(String(format: "3D took %.2f s to build", buildTime)) }
            for (index, beat) in spec.beats.enumerated() {
                scene.perform(beat, animated: false)
                guard let (image, labels) = ExplainRender.image(of: scene, size: size, scale: 1) else { problems.append("no renderer"); break }
                let (inked, edge) = coverage(image)
                if inked < 0.03 { problems.append("beat \(index + 1) nearly empty") }
                if edge > 0.2 { problems.append("beat \(index + 1) runs off the frame") }
                if LabelLayout.overlaps(labels) { problems.append("beat \(index + 1) labels overlap") }
                if !labels.allSatisfy({ CGRect(origin: .zero, size: size).contains($0.frame) }) { problems.append("beat \(index + 1) label outside") }
                if index == spec.beats.count - 1, subject.snapshot, let png = ExplainRender.pngData(image) {
                    try? png.write(to: snapshots.appendingPathComponent("eval-\(subject.id).png"))
                }
            }
        } else if let board = session.board {
            let size = CGSize(width: 720, height: 540)
            for index in spec.beats.indices {
                guard let image = ExplainSave.boardImage(board.replayed(through: index), size: size, scale: 1) else { problems.append("beat \(index + 1) didn't render"); continue }
                if coverage(image).inked < 0.01 { problems.append("beat \(index + 1) nearly blank") }
                if index == spec.beats.count - 1, subject.snapshot,
                   let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = ExplainSave.pngData(cgImage) {
                    try? png.write(to: snapshots.appendingPathComponent("eval-\(subject.id).png"))
                }
            }
        } else {
            problems.append("no 2D board")
        }
        return Array(Set(problems)).sorted()
    }

    static func languageMatches(_ text: String, _ language: EvalSubject.Language) -> Bool {
        let letters = text.unicodeScalars.filter { CharacterSet.letters.contains($0) }
        guard !letters.isEmpty else { return false }
        let devanagari = Double(letters.filter { (0x0900...0x097F).contains($0.value) }.count) / Double(letters.count)
        switch language {
        case .hindi, .marathi: return devanagari >= 0.5
        case .english: return devanagari == 0
        case .hinglish:
            // Latin letters, and some Hindi words rather than plain English.
            let markers = ["hai", "hain", "ka", "ki", "ke", "se", "mein", "ko", "aur", "jo", "kaise", "hota", "hoti", "karta", "karti"]
            let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
            return devanagari == 0 && markers.filter(words.contains).count >= 2
        }
    }

    // MARK: Live

    @MainActor
    static func runLive(_ subjects: [EvalSubject]) async -> [Grade] {
        let codex = CodexProvider()
        let router = LunoBrainRouter(providersInPriorityOrder: [codex])
        var grades: [Grade] = []
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { return [] }
        for subject in subjects {
            print("live: \(subject.id) · \(subject.question)")
            let context = subject.inkedThing.map { "(This is a test without a screenshot. The thing the user inked is \($0).)" }
                ?? "(This is a test without a screenshot: explain the thing the question names.)"
            var request = LunoBrainRequest(userTranscript: "\(context)\nQuestion: \(subject.question)", screenCaptures: [], conversationHistory: [],
                                           replyLanguageCode: subject.language.code)
            request.plannerInstructions = ExplainInstructions.system(languageName: ExplainInstructions.languageName(for: subject.language.code, transcript: subject.question),
                                                                     visualHint: ExplainRouter.visualHint(subject.question))
            request.effort = "low"
            request.maxOutputTokens = ExplainRequest.maxOutputTokens
            var origin = ExplainOrigin(question: subject.question, languageCode: subject.language.code, brainRequest: request, screen: screen, busy: BusyRegion())
            var attempt = 0
            var firstToken: Int?
            var firstPicture: Int?
            let started = Date()
            var grade = await grade(subject) { session, previousProblems in
                if attempt > 0, let previousProblems {
                    origin = CompanionManager.retryOrigin(origin, attempt: attempt - 1, problems: previousProblems)
                }
                attempt += 1
                do {
                    _ = try await router.streamPlain(origin.brainRequest,
                        onFirstToken: { _ in if firstToken == nil { firstToken = Int(Date().timeIntervalSince(started) * 1000) } },
                        onRestart: { session.restartStream() },
                        onChunk: {
                            session.feed($0)
                            if firstPicture == nil, session.scene != nil || session.board != nil {
                                firstPicture = Int(Date().timeIntervalSince(started) * 1000)
                            }
                        })
                    return true
                } catch {
                    print("live: \(subject.id) failed: \(error.localizedDescription)")
                    return false
                }
            }
            grade.firstTokenMilliseconds = firstToken
            grade.firstPictureMilliseconds = firstPicture
            print("\(grade.passed ? "PASS" : "FAIL")  live \(subject.id) (\(grade.visual))" + (grade.passed ? "" : ": " + grade.failures.joined(separator: "; ")))
            grades.append(grade)
        }
        return grades
    }
}

enum ExplainEvalWait {
    @MainActor
    static func until(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }
}
