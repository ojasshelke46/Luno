//
//  DemoDayTests.swift
//  LunoTests
//
//  Demo Day mode: the script files themselves (every cue can fire, every
//  step is known), templating, word timing, the trigger, the mixer's maths,
//  Composio reply decoding, the backup fix, the diagram and the stage's look.
//

import AppKit
import SwiftUI
import Testing
import SceneKit
@testable import Luno

@MainActor
struct DemoDayTests {
    static let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    static func script() throws -> DemoScript { try DemoScript.load(from: repo.appendingPathComponent("demo/demo_day.json")) }
    static func config() throws -> DemoConfig { try DemoConfig.load(from: repo.appendingPathComponent("demo/config.example.json")) }

    static let knownSteps: Set<String> = [
        "music_fade_in", "music_fade_out", "music_duck", "music_restore", "loop_start", "loop_stop", "drumroll_stop", "coder_start_silently",
        "blob_drop", "blob_blink", "blob_look", "blob_shake", "blob_split", "blob_wave", "blob_return", "open_space", "find_text", "circle_found",
        "underline_found", "copy_fix", "email_card", "clear_cards", "create_event", "pr_comment", "pr_label", "commit_drift", "agents_start",
        "coder_exit", "diagram_show", "diagram_node", "diagram_arrows", "diagram_spin", "diagram_hide", "quiz_show", "quiz_hide", "writer_return",
        "scroll_slowly", "coder_return", "coder_badge", "await_merge", "confetti", "agents_line_up", "bow", "final_card",
    ]

    @Test("The run's ten beats load in order and fit 4:00 to 4:30")
    func scriptLoads() throws {
        let script = try Self.script()
        #expect(script.beats.map(\.id) == ["wake", "screen", "inbox", "calendar_github", "roast", "agents", "diagram", "students", "report", "ending"])
        #expect(script.beats.map(\.start) == script.beats.map(\.start).sorted())
        #expect((240...270).contains(script.targetTotalSeconds))
        #expect(script.beats.first { $0.id == "ending" }?.closing?.contains("{{ojas_words}}") == true)
    }

    @Test("Every cue names a known step or a sound that exists, and every word cue's word is in its line")
    func everyCueCanFire() throws {
        let script = try Self.script()
        let sounds = Set((try FileManager.default.contentsOfDirectory(atPath: Self.repo.appendingPathComponent("demo/sfx").path))
            .filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) })
        for beat in script.beats {
            for cue in beat.cues + script.mergeMoment + script.finale {
                if let step = cue.step { #expect(Self.knownSteps.contains(step), "\(beat.id): unknown step \(step)") }
                if let sound = cue.sound { #expect(sounds.contains(sound), "\(beat.id): no sound \(sound).wav") }
                if let word = cue.word {
                    let line = beat.lines.indices.contains(cue.line) ? beat.lines[cue.line].text : ""
                    #expect(DemoText.wordTime(word, in: line, duration: 10) != nil, "\(beat.id): \"\(word)\" isn't in line \(cue.line)")
                }
            }
        }
    }

    @Test("Every variable a line uses is one prewarm or the trigger fills")
    func variablesAreKnown() throws {
        let filled: Set<String> = ["error_line", "unread_count", "deck_sender_line", "source_count", "ojas_words"]
        for beat in try Self.script().beats {
            for text in beat.lines.map(\.text) + [beat.closing ?? ""] {
                #expect(Set(DemoText.unfilledVariables(in: text)).isSubset(of: filled), "\(beat.id): \(DemoText.unfilledVariables(in: text))")
            }
        }
        let text = DemoText.fill("He has {{unread_count}} unread, line {{error_line}}.", ["unread_count": "41", "error_line": "28"])
        #expect(text == "He has 41 unread, line 28.")
        #expect(DemoText.unfilledVariables(in: "said {{ojas_words}} words") == ["ojas_words"])
    }

    @Test("The example config loads, lists what still needs filling, and has every beat switch")
    func configLoads() throws {
        let config = try Self.config()
        #expect(config.unfilled.contains("presenter.gmail"))
        #expect(config.unfilled.contains("senders.deck.email"))
        #expect(!config.unfilled.contains("github.owner"))
        for beat in try Self.script().beats { #expect(config.isBeatEnabled(beat.id)) }
        #expect(config.number("audio.duck_db", default: 0) == -12)
        #expect(config.strings("trigger_phrases").contains("what can you do"))
    }

    @Test("The trigger is loose about wording and strict about meaning", arguments: [
        ("Hey Luno, what can you do?", true), ("what all can you do", true), ("Luno, show them what you can do", true),
        ("show us what you can do", true), ("so what exactly can you do", true), ("what are you capable of", true),
        ("Hey Luna, tell me what you can", true), ("tell me what you can do", true), ("so what can you", true),
        ("what can I do about this error", false), ("can you do my homework", false), ("what time is it", false),
        ("what can you see on my screen", false),
    ])
    func trigger(_ transcript: String, _ expected: Bool) throws {
        #expect(DemoText.isTrigger(transcript, phrases: try Self.config().strings("trigger_phrases")) == expected)
    }

    @Test("Words are counted the way they're said")
    func wordCount() {
        #expect(DemoText.wordCount("Hey Luno, what can you do?") == 6)
        #expect(DemoText.wordCount("  what's up  ") == 2)
    }

    @Test("A word's time grows through the line, sits inside the audio, and pauses at punctuation")
    func wordTiming() {
        let line = "Your voice goes through Sarvam, my brain makes a plan, the agents fan out, and everything comes back to your screen."
        let times = ["voice", "Sarvam", "brain", "agents", "screen"].compactMap { DemoText.wordTime($0, in: line, duration: 8) }
        #expect(times.count == 5 && times == times.sorted() && times.allSatisfy { (0..<8).contains($0) })
        // Whole words only: "fix" is not found inside "fixes".
        #expect(DemoText.wordTime("fix", in: "it fixes things", duration: 3) == nil)
        // The first "fix", right after the opening quote.
        #expect((DemoText.wordTime("fix", in: "'fix'. 'fix again'.", duration: 3) ?? 9) < 0.2)
    }

    @Test("The mixer's decibels and ramps")
    func mixMaths() {
        #expect(abs(DemoMix.gain(decibels: -12) - 0.251) < 0.001)
        #expect(DemoMix.gain(decibels: 0) == 1)
        let halfway = DemoMix.step(1, towards: 0.25, elapsed: 0.075, seconds: 0.15)
        #expect(abs(halfway - 0.625) < 0.001)
        #expect(DemoMix.step(0.25, towards: 1, elapsed: 1, seconds: 0.4) == 1)
    }

    @Test("Composio replies read from JSON or server-sent events, and messages are found wherever they're nested")
    func composioDecoding() throws {
        let sse = Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":3,\"result\":{\"content\":[{\"type\":\"text\",\"text\":\"{}\"}]}}\n\n".utf8)
        #expect((DemoComposio.decode(sse)?["id"] as? Int) == 3)
        #expect((DemoComposio.decode(Data(#"{"jsonrpc":"2.0","id":1,"result":{}}"#.utf8))?["id"] as? Int) == 1)
        let wrapped = try #require(JSONValue.parse(#"{"data": {"results": [{"response": {"data": {"messages": [{"subject": "Deck?", "messageId": "m1"}], "resultSizeEstimate": 41}}}]}}"#))
        #expect(DemoJSON.messages(in: wrapped).first?["subject"] == .string("Deck?"))
        #expect(DemoJSON.firstNumber("resultSizeEstimate", in: wrapped) == 41)
        #expect(DemoJSON.firstString("messageId", in: wrapped) == "m1")
    }

    @Test("The quiz parses from a reply with extra words, and needs three questions")
    func quizParsing() {
        let reply = #"Here you go: {"title": "Scheduling", "questions": [{"q": "A?", "a": "1"}, {"q": "B?", "a": "2"}, {"q": "C?", "a": "3"}]} Good luck!"#
        #expect(DemoLecture.parseQuiz(reply)?.questions.map(\.prompt) == ["A?", "B?", "C?"])
        #expect(DemoLecture.parseQuiz(#"{"questions": [{"q": "A?", "a": "1"}]}"#) == nil)
        #expect(DemoLecture.fallbackQuiz.questions.count == 3)
    }

    @Test("The lecture has a marked key idea for the cursor to underline")
    func lectureHasKeyIdea() {
        let text = DemoLecture.text(of: Self.repo.appendingPathComponent("demo/fixtures/lecture.pdf"))
        #expect(text.contains("Key idea"))
        #expect(text.contains("Round Robin") && text.contains("Priority"))
    }

    @Test("Calendar times: the next Saturday at ten, for four hours")
    func calendarTimes() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        let friday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 20)))
        #expect(DemoDirector.nextWeekday(7, time: "10:00", from: friday, calendar: calendar) == "2026-12-12T10:00:00")
        let saturday = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: 8)))
        #expect(DemoDirector.nextWeekday(7, time: "10:00", from: saturday, calendar: calendar) == "2026-12-12T10:00:00")
        #expect(DemoDirector.hours(from: "10:00", to: "14:00") == 4)
    }

    @Test("The backup fix turns the planted line back into the original, and refuses a file without it")
    func backupFix() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-demo-fix-\(UUID().uuidString)")
        let file = folder.appendingPathComponent("Luno/NotchHub/NotchHubController.swift")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let original = try String(contentsOf: Self.repo.appendingPathComponent("Luno/NotchHub/NotchHubController.swift"), encoding: .utf8)
        #expect(original.contains(DemoDirector.fixedLine))
        let planted = original.replacingOccurrences(of: DemoDirector.fixedLine,
                                                    with: "        // A big launch gets an extra squish so the mascot feels busy.\n" + DemoDirector.plantedLine)
        try planted.write(to: file, atomically: true, encoding: .utf8)
        try DemoDirector.applyKnownFix(in: folder)
        #expect(try String(contentsOf: file, encoding: .utf8) == original)
        #expect(throws: DemoError.self) { try DemoDirector.applyKnownFix(in: folder) }
    }

    @Test("The diagram builds six hidden blocks whose arrows wait to be drawn")
    func diagram() throws {
        let nodes = ["voice", "sarvam", "brain", "tools", "agents", "screen"].map { DemoDiagramNode(id: $0, label: $0.capitalized, color: "#FFD22E") }
        let spec = try #require(DemoDiagram.spec(nodes: nodes, title: "how I work"))
        #expect(spec.parts.count == 6 && spec.flows.count == 6 && spec.labels.count == 6)
        let diagram = DemoDiagram()
        #expect(diagram.prepare(nodes: nodes, title: "how I work"))
        let scene = try #require(diagram.scene)
        #expect(scene.flowNodes.values.allSatisfy { $0.opacity == 0 })
        #expect(nodes.allSatisfy { !scene.isVisible($0.id) })
    }

    @Test("The overshoot curve starts at 0, passes 1, and settles at 1")
    func overshoot() {
        let curve = DemoDiagram.overshoot()
        #expect(abs(curve(0)) < 0.0001 && abs(curve(1) - 1) < 0.0001)
        #expect((0...20).map { curve(Float($0) / 20) }.max()! > 1.05)
    }

    @Test("Sarvam is the only voice: with Sarvam unavailable a reply is silent, still starts its sentences, and finishes")
    func silentWithoutSarvam() async throws {
        let sarvam = SarvamTTSPlayer(backendClient: BackendClient(baseURL: nil), audioOutput: RecordingSpeechOutput(),
                                     phraseCache: SarvamPhraseCache(cacheDirectoryURL: nil))
        let output = LunoSpeechOutput(sarvam: sarvam)
        var started = 0, finished = false, otherVoices: [String] = []
        output.begin(languageCode: "en-IN", onFirstAudio: { otherVoices.append($0) }, onFinished: { finished = true })
        output.enqueue("One two three.", onStart: { started += 1 })
        output.finishText()
        let deadline = ContinuousClock.now + .seconds(5)
        while !finished, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(finished && started == 1 && otherVoices.isEmpty)
    }

    @Test("Before any setup, every line of the show is still said: nothing dropped, no FILL_ME, no {{braces}}")
    func everyLineIsSaidBeforeSetup() throws {
        let director = DemoDirector()
        try director.reload()
        let script = try Self.script()
        let lines = director.soundCheckLines()
        #expect(lines.count == script.beats.flatMap(\.lines).count + 1)
        for (text, _) in lines {
            #expect(!text.contains("{{") && !text.contains("FILL_ME"), "\(text.prefix(60))")
        }
        #expect(lines.contains { $0.0.contains("line 28") })
        let speech = lines.map { DemoPacing.spoken($0.0) }.joined(separator: " ").split(separator: " ").count
        // About 3:30 of speech at Sarvam's pace (2.6 to 2.8 words a second), music and gaps around it.
        #expect((480...650).contains(speech), "\(speech) words")
    }

    @Test("Lines go to Sarvam whole, never as tiny sentences")
    func linesGoWhole() throws {
        let roast = try #require(try Self.script().beats.first { $0.id == "roast" }?.lines.first?.text)
        #expect(DemoVoice.chunks(of: roast) == [roast])
        let long = Array(repeating: "This sentence is here to make a long line.", count: 25).joined(separator: " ")
        let chunks = DemoVoice.chunks(of: long)
        #expect(chunks.count > 1 && chunks.allSatisfy { $0.count <= 450 && $0.count > 100 })
        #expect(chunks.joined(separator: " ") == long)
    }

    @Test("No other speech engine anywhere in the app's code")
    func noOtherVoiceInTheApp() throws {
        let banned = ["AVSpeechSynthesizer", "AVSpeechUtterance", "NSSpeechSynthesizer", "/usr/bin/say"]
        let app = Self.repo.appendingPathComponent("Luno")
        let files = FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
        #expect(files.count > 50)
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            for name in banned { #expect(!text.contains(name), "\(file.lastPathComponent) uses \(name)") }
        }
    }

    @Test("Demo lines carry their language, not a second voice; one Sarvam voice in config")
    func oneSarvamVoice() throws {
        let script = try Self.script()
        let kannada = try #require(script.beats.flatMap(\.lines).first { $0.language == "kn-IN" })
        #expect(kannada.text.unicodeScalars.contains { (0x0C80...0x0CFF).contains($0.value) })
        let config = try Self.config()
        #expect(config.string("voice.model") == "bulbul:v3" && !config.string("voice.speaker").isEmpty)
        #expect(config.value("voices") == nil)
        #expect(SarvamVoiceCatalog.bulbulV3Speakers.contains(config.string("voice.speaker")))
    }

    @Test("The stage draws: blob, helpers with badges, cards, quiz and final card")
    func stageSnapshot() throws {
        let model = DemoStageModel()
        model.size = CGSize(width: 1512, height: 982)
        model.blobVisible = true
        model.blobPosition = model.blobHome
        model.agents = ([.research, .writer, .coder] as [SubagentKind]).enumerated().map { index, kind in
            var agent = DemoAgentState(kind: kind, position: CGPoint(x: 560 + CGFloat(index) * 190, y: 300))
            agent.isVisible = true
            agent.isWorking = true
            if kind == .coder { agent.badgeText = "PR #12" }
            return agent
        }
        model.cards = [DemoEmailCard(sender: "Sender One", subject: "Can you send the deck?", summary: "Before Monday if you can.", rotation: -2.5),
                       DemoEmailCard(sender: "Sender Two", subject: "Hackathon deadline Sunday", summary: "Submissions close at midnight.", rotation: 1.8)]
        model.quiz = DemoLecture.fallbackQuiz
        model.quizRevealed = true
        model.circleRect = CGRect(x: 120, y: 620, width: 300, height: 40)
        model.circleProgress = 1
        model.timer = DemoTimerInfo(beat: "agents", target: 120, actual: 126)
        model.showsTimer = true
        let renderer = ImageRenderer(content: DemoStageView(model: model).background(Color(white: 0.85)))
        renderer.scale = 1
        let image = try #require(renderer.nsImage)
        #expect(image.size.width == 1512)
        if let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("luno-demo-stage.png"))
        }
        let final = ImageRenderer(content: DemoFinalCard().padding(40).background(Color(white: 0.85)))
        if let tiff = final.nsImage?.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
            try png.write(to: FileManager.default.temporaryDirectory.appendingPathComponent("luno-demo-final.png"))
        }
    }

    @Test("A failed Composio call shows its reason, not the JSON envelope round it")
    func composioFailureReason() {
        let notion = #"{"successful":false,"data":{"results":[{"response":{"successful":false,"data":{"message":"No Notion page or database found with exact title 'FILL_ME'."}}}]}}"#
        #expect(DemoJSON.failureReason(in: notion) == "No Notion page or database found with exact title 'FILL_ME'.")
        let gmail = #"{"successful":false,"data":{"results":[{"error":"The tool response payload is too large"}]}}"#
        #expect(DemoJSON.failureReason(in: gmail) == "The tool response payload is too large")
        #expect(DemoJSON.failureReason(in: "plain words") == "plain words")
        #expect(DemoDirector.unreadCountFallback == "dozens of")
    }
}
