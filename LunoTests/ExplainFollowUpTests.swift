//
//  ExplainFollowUpTests.swift
//  LunoTests
//
//  Explain Mode (12L) slice L6: answers about a clicked part land on the
//  scene already built, the quiz is parsed and scored, an explanation kept
//  in the chat plays again with its fixes, and the saved GIF, MP4 and note
//  are well formed.
//

import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import Testing
@testable import Luno

@MainActor
struct ExplainFollowUpTests {
    static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appending(path: "tests/ExplainEval/fixtures/tooth.json")

    static func tooth() throws -> (spec: SceneSpec, text: String) {
        let text = try String(contentsOf: fixture, encoding: .utf8)
        return (try #require(SceneSpec.parse(text)), text)
    }

    @Test("A part answer keeps the scene and drops ids that aren't in it")
    func partAnswerMerges() throws {
        let (spec, _) = try Self.tooth()
        let reply = """
        Sure. {"beats": [
          {"say": "The pulp is the soft centre.", "focus": "pulp", "actions": [{"do": "highlight", "parts": ["pulp", "spark_plug"]}]},
          {"say": "It feeds the tooth.", "focus": "made_up", "actions": [{"do": "label", "parts": ["made_up"]}]},
          {"say": "  "}
        ], "followUps": ["What is a root canal?"]}
        """
        let merged = try #require(ExplainPartQuestion.merged(spec, reply: reply))
        #expect(merged.parts == spec.parts && merged.labels == spec.labels)
        #expect(merged.mark == nil)
        #expect(merged.beats.map(\.say) == ["The pulp is the soft centre.", "It feeds the tooth."])
        #expect(merged.beats[0].actions.first?.targets == ["pulp"])
        #expect(merged.beats[1].focus == nil && merged.beats[1].actions.isEmpty)
        #expect(merged.followUps == ["What is a root canal?"])
        #expect(ExplainPartQuestion.merged(spec, reply: "no idea") == nil)
        #expect(ExplainPartQuestion.merged(spec, reply: #"{"beats": []}"#) == nil)
        #expect(ExplainPartQuestion.prompt(spec: spec, partID: "pulp").contains("The user clicked: pulp (pulp)"))
        #expect(ExplainPartQuestion.question(partName: "pulp", languageCode: "hi-IN").hasSuffix("क्या करता है?"))
    }

    @Test("Quiz questions need a right answer among two to four distinct choices")
    func quizParses() {
        let reply = """
        {"questions": [
          {"q": "What is hardest?", "choices": ["Enamel", "Pulp", "Gum"], "answer": 0, "why": "Enamel is mineral.", "part": "enamel"},
          {"q": "Out of range", "choices": ["a", "b"], "answer": 5},
          {"q": "Duplicates", "choices": ["a", "A"], "answer": 0},
          {"q": "One choice", "choices": ["a"], "answer": 0},
          {"question": "Where are nerves?", "choices": ["Enamel", "Pulp", "Dentin", "Gum", "Root"], "answer": 1, "part": "not_a_part"}
        ]}
        """
        let quiz = ExplainQuiz.parse(reply, partIDs: ["enamel", "pulp"])
        #expect(quiz?.questions.count == 2)
        #expect(quiz?.questions[0].part == "enamel")
        #expect(quiz?.questions[1].choices.count == 4)
        #expect(quiz?.questions[1].part == nil)
        #expect(ExplainQuiz.parse("{}") == nil)
    }

    @Test("A quiz is scored once per question and ends with a summary")
    func quizProgress() throws {
        let quiz = try #require(ExplainQuiz.parse(#"{"questions":[{"q":"a?","choices":["x","y"],"answer":1},{"q":"b?","choices":["x","y"],"answer":0}]}"#))
        var progress = ExplainQuizProgress(quiz: quiz)
        let firstRight = progress.choose(1)
        let chosenTwice = progress.choose(0)
        #expect(firstRight && !chosenTwice)
        #expect(progress.score == 1)
        progress.advance()
        let secondRight = progress.choose(1)
        #expect(!secondRight)
        progress.advance()
        #expect(progress.isFinished && progress.score == 1)
        #expect(ExplainQuizProgress.summary(score: 1, of: 2, languageCode: "en") == "1 of 2 right.")
        #expect(ExplainQuizProgress.feedback(right: true, why: "Because.", languageCode: "mr-IN") == "बरोबर! Because.")
    }

    @Test("A saved explanation comes back with its fixes, through the chat's encoding")
    func recordRoundTrip() throws {
        let (_, text) = try Self.tooth()
        let record = ExplainRecord(reply: text, fixes: [.init(beat: 1, say: "Enamel is very hard."), .init(beat: 40, say: "ignored")], languageCode: "en-IN")
        var extras = ChatMessage.Extras(chips: ["explained: inside a tooth"])
        extras.explanation = record
        let decoded = try JSONDecoder().decode(ChatMessage.Extras.self, from: JSONEncoder().encode(extras))
        let spec = try #require(decoded.explanation?.spec())
        #expect(spec.beats[1].say == "Enamel is very hard.")
        #expect(spec.beats.count == 4)
        // Messages saved before 12L have no explanation field.
        let old = try JSONDecoder().decode(ChatMessage.Extras.self, from: Data(#"{"chips":["memory"],"files":[]}"#.utf8))
        #expect(old.explanation == nil)
        #expect(ExplainRecord(reply: "not json").spec() == nil)
    }

    @Test("Simpler and deeper ask for a different number of beats")
    func depthInstructions() {
        #expect(ExplainDepth.simpler.instruction(languageName: "Hindi").contains("3 to 5 beats"))
        #expect(ExplainDepth.deeper.instruction(languageName: "Hindi").contains("6 to 10 beats"))
    }

    @Test("A new set of beats plays from the start on the same player")
    func playerReplacesBeats() {
        let speaker = ManualSpeaker()
        let player = BeatPlayer(speaker: speaker, languageCode: nil)
        player.append(SceneSpec.Beat(say: "old"))
        player.finishBeats()
        player.start()
        player.replace(with: [SceneSpec.Beat(say: "new one"), SceneSpec.Beat(say: "new two")])
        #expect(player.state == .playing)
        #expect(speaker.queued.map(\.text) == ["new one", "new two"])
        #expect(speaker.finishedText)
    }

    @Test("Notes gets escaped HTML in an escaped AppleScript string")
    func notesEscaping() {
        let html = ExplainSave.notesHTML(title: "how <glass> is made", picture: Data([1, 2, 3]), beats: ["Sand & soda \"melt\"."],
                                         sources: [.init(title: "A book", url: "https://example.org/?a=1&b=2"), .init(title: "Notes", url: nil)])
        #expect(html.contains("<p>Sand &amp; soda &quot;melt&quot;.</p>"))
        #expect(html.contains("&lt;glass&gt;"))
        #expect(html.contains("data:image/jpeg;base64,AQID"))
        #expect(html.contains("href=\"https://example.org/?a=1&amp;b=2\""))
        let script = ExplainSave.notesScript(title: "a \"quoted\" title", html: #"<p>back\slash "q"</p>"#)
        #expect(script.contains(#"body:"<p>back\\slash \"q\"</p>""#))
        #expect(script.hasPrefix("tell application \"Notes\" to make new note"))
    }

    @Test("Exported frames are even-sized, captioned, and become a GIF and an MP4")
    func exports() async throws {
        let (spec, _) = try Self.tooth()
        let frames = ExplainSave.frames(of: spec, size: CGSize(width: 321, height: 241))
        #expect(frames.count == spec.beats.count * ExplainSave.framesPerBeat)
        let first = try #require(frames.first)
        #expect(first.image.width % 2 == 0 && first.image.height % 2 == 0)
        let total = frames.reduce(0) { $0 + $1.duration }
        let expected = spec.beats.reduce(0) { $0 + BeatPlayer.silentDuration(of: $1, pace: 1) }
        #expect(abs(total - expected) < 0.01)

        let gif = try #require(ExplainSave.gif(frames))
        let source = try #require(CGImageSourceCreateWithData(gif as CFData, nil))
        #expect(CGImageSourceGetCount(source) == frames.count)

        let folder = FileManager.default.temporaryDirectory.appending(path: "luno-explain-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let movie = folder.appending(path: "tooth.mp4")
        try await ExplainSave.mp4(frames, to: movie)
        let asset = AVURLAsset(url: movie)
        let duration = try await asset.load(.duration).seconds
        #expect(abs(duration - expected) < 0.5)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        #expect(tracks.count == 1)
    }
}
