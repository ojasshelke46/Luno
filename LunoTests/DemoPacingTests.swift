//
//  DemoPacingTests.swift
//  LunoTests
//
//  Demo Day pacing: [pause N] splitting keeps word cues on their word, the
//  default rhythm, holds (minimum, maximum, the presenter's key), a deadline
//  that shortens pauses but never cuts a line, and speech that waits for the
//  visual it talks about. The conductor runs on a virtual clock.
//

import Foundation
import Testing
@testable import Luno

/// Virtual time: sleepers wake in order as the test steps the clock.
@MainActor
final class VirtualClock: DemoClock {
    private(set) var time = 0.0
    private var sleepers: [(at: Double, wake: CheckedContinuation<Void, Never>)] = []
    func now() -> Double { time }
    func sleep(seconds: Double) async {
        await withCheckedContinuation { sleepers.append((time + max(0, seconds), $0)) }
    }
    /// Moves to the next wake-up and wakes everything due. False when nothing is waiting.
    func step() -> Bool {
        guard let next = sleepers.map(\.at).min() else { return false }
        time = max(time, next)
        let due = sleepers.filter { $0.at <= time }
        sleepers.removeAll { $0.at <= time }
        for sleeper in due { sleeper.wake.resume() }
        return true
    }
}

/// Speaks by sleeping each phrase's length; cues take `cueSeconds` each.
@MainActor
final class RecordingHost: DemoConductorHost {
    let clock: VirtualClock
    var phraseLength: (String) -> Double = { _ in 2 }
    var cueSeconds = 0.5
    var spoken: [(text: String, start: Double, end: Double)] = []
    var cues: [(step: String, start: Double, end: Double)] = []
    var reveals: Set<String> = []
    init(clock: VirtualClock) { self.clock = clock }
    func phraseSeconds(_ text: String, language: String) -> Double? { phraseLength(text) }
    func speak(_ text: String, language: String) async {
        let start = clock.now()
        await clock.sleep(seconds: phraseLength(text))
        spoken.append((text, start, clock.now()))
    }
    func stopSpeaking() {}
    func perform(_ cue: DemoCue) async throws {
        let start = clock.now()
        await clock.sleep(seconds: cueSeconds)
        cues.append((cue.step ?? "", start, clock.now()))
    }
    func isReveal(_ step: String) -> Bool { reveals.contains(step) }
}

@MainActor
struct DemoPacingTests {
    /// Runs a conductor to the end on virtual time; `at` lets the test press the presenter key at a virtual moment.
    static func play(_ lines: [DemoLine], cues: [DemoCue] = [], budget: Double = 600, host configure: (RecordingHost) -> Void = { _ in },
                     pressAt: Double? = nil) async -> (RecordingHost, DemoConductor, Double) {
        let clock = VirtualClock()
        let host = RecordingHost(clock: clock)
        configure(host)
        let conductor = DemoConductor(host: host, clock: clock, rhythm: DemoRhythm())
        var done = false
        let run = Task { await conductor.run(lines: lines, cues: cues, budgetSeconds: budget); done = true }
        var pressed = false
        for _ in 0..<20_000 where !done {
            for _ in 0..<6 { await Task.yield() }
            if let pressAt, !pressed, clock.time >= pressAt { conductor.advance(); pressed = true }
            if !done && !clock.step() { await Task.yield() }
        }
        _ = await run.value
        return (host, conductor, clock.time)
    }

    @Test("[pause N] splits a line into phrases with that much silence, and word cues land on the right phrase")
    func inlinePauses() {
        let phrases = DemoPacing.phrases(of: "Quick side note. [pause 400] 'fix'. [pause 300] 'fix again'. And at 3 am, [pause 500] just 'why'.")
        #expect(phrases.map(\.text) == ["Quick side note.", "'fix'.", "'fix again'.", "And at 3 am,", "just 'why'."])
        #expect(phrases.map(\.gapAfterMilliseconds) == [850, 750, 450, 500, 0])
        let spot = DemoPacing.locate("why", in: phrases, durations: [1, 0.5, 0.8, 1, 1])
        #expect(spot?.phrase == 4 && (spot?.seconds ?? 9) < 1)
        #expect(DemoPacing.locate("again", in: phrases, durations: [1, 1, 1, 1, 1])?.phrase == 2)
        #expect(DemoPacing.spoken("Oh. [pause 600] Hi.") == "Oh. Hi.")
        // An explicit pause keeps even a tiny phrase on its own.
        #expect(DemoPacing.phrases(of: "Oh. [pause 600] An audience.").map(\.text) == ["Oh.", "An audience."])
    }

    @Test("The default rhythm: 450 ms after a sentence, 350 after a colon or dash, 700 between lines, 1200 after a reveal")
    func defaultRhythm() async {
        let phrases = DemoPacing.phrases(of: "He has mail: three matter. The rest can wait — later today. Done here.")
        #expect(phrases.map(\.gapAfterMilliseconds) == [350, 450, 350, 450, 0])
        let (host, _, _) = await Self.play([DemoLine(text: "First line here."), DemoLine(text: "Second line here.")],
                                           cues: [DemoCue(atMilliseconds: 0, step: "open_space")], host: { $0.reveals = ["open_space"] })
        // The reveal (0.5 s) lands, then 1.2 s, then the first line; 2 s of speech, 0.7 s between lines.
        #expect(abs(host.spoken[0].start - 1.7) < 0.06)
        #expect(abs(host.spoken[1].start - (host.spoken[0].end + 0.7)) < 0.06)
    }

    @Test("A hold waits its minimum, ends early on the presenter's key, and never passes its maximum")
    func holds() async {
        let line = DemoLine(text: "Hands off the keyboard.", hold: DemoHold(minimumMilliseconds: 1_800, maximumMilliseconds: 3_500, until: "presenter"))
        let next = DemoLine(text: "Thank you all.")
        let (alone, _, _) = await Self.play([line, next])
        #expect(abs(alone.spoken[1].start - (alone.spoken[0].end + 3.5 + 0.7)) < 0.06)
        // Pressed at 2.5 s into the hold (line ends at 2 s): it ends then, not at 3.5 s.
        let (early, _, _) = await Self.play([line, next], pressAt: 4.5)
        #expect(abs(early.spoken[1].start - (4.5 + 0.7)) < 0.1)
        // Pressed before the minimum: the hold still lasts 1.8 s.
        let (tooEarly, _, _) = await Self.play([line, next], pressAt: 2.3)
        #expect(tooEarly.spoken[1].start >= 2 + 1.8 + 0.7 - 0.06)
    }

    @Test("A deadline shortens pauses but never cuts a line")
    func neverCutsALine() async {
        let lines = (0..<4).map { DemoLine(text: "Sentence number \($0) is here. [pause 2000] And it goes on.", pauseAfterMilliseconds: 1_500) }
        let (host, conductor, time) = await Self.play(lines, budget: 3)
        #expect(host.spoken.count == 8)
        #expect(!conductor.events.contains { $0.kind == .cutOff })
        #expect(conductor.events.contains { $0.kind == .compressed })
        // 8 phrases of 2 s; the pauses that remain are at most 150 ms each after the budget.
        #expect(time < 16 + 2.5 + 0.2 * 12)
    }

    @Test("Speech about a visual waits until it has landed and settled")
    func speechWaitsForVisuals() async {
        let line = DemoLine(text: "The cards are here. Look at the first one.")
        let card = DemoCue(word: "here", offsetMilliseconds: 0, step: "email_card", parameters: ["settle_ms": .number(400)])
        let (host, _, _) = await Self.play([line], cues: [card], host: { $0.cueSeconds = 1.5 })
        let landed = try? #require(host.cues.first { $0.step == "email_card" })
        #expect(host.spoken.count == 2)
        if let landed { #expect(host.spoken[1].start >= landed.end + 0.4 - 0.01) }
    }

    @Test("A gate never holds the voice longer than its maximum, and says so")
    func gatesHaveALimit() async {
        let line = DemoLine(text: "Here it comes. Now it's here.")
        let slow = DemoCue(atMilliseconds: 0, step: "open_space", parameters: ["settle_ms": .number(0)])
        let (host, conductor, _) = await Self.play([line], cues: [slow], host: { $0.cueSeconds = 30 })
        #expect(host.spoken.count == 2)
        #expect(conductor.events.contains { $0.kind == .overlap })
        #expect(host.spoken[0].start <= 6.1)
    }

    @Test("Every beat's budget leaves room for its speech, pauses and holds")
    func budgetsFit() throws {
        let script = try DemoScript.load(from: DemoDayTests.repo.appendingPathComponent("demo/demo_day.json"))
        // Fitted to a 4:09 show: Sarvam's normal speed and a lighter rhythm than the built-in defaults.
        #expect(script.pace == 1.0 && script.gapBetweenBeatsMilliseconds == 1_000)
        #expect(script.rhythm.afterSentenceMilliseconds == 350 && script.rhythm.betweenLinesMilliseconds == 500)
        for beat in script.beats {
            let lines = beat.lines.filter { $0.when == nil || ["writer_done", "coder_live"].contains($0.when!) }
            let needed = DemoPacing.budgetSeconds(lines: lines.map { ($0.text, $0.pauseBeforeMilliseconds, $0.pauseAfterMilliseconds, $0.hold) },
                                                  speechSeconds: { DemoPacing.estimatedSeconds($0, pace: script.pace) }, rhythm: script.rhythm, margin: 0)
            #expect(beat.maxDuration >= needed, "\(beat.id): max_duration \(beat.maxDuration) s < \(Int(needed)) s needed")
        }
        let wake = try #require(script.beats.first)
        #expect(wake.lines[0].hold == DemoHold(minimumMilliseconds: 1_800, maximumMilliseconds: 3_500, until: "presenter"))
    }
}
