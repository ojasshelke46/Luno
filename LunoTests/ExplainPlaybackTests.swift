//
//  ExplainPlaybackTests.swift
//  LunoTests
//
//  Explain Mode (12L) slice L4: the marks drawn on the real screen, where
//  the explainer window goes, the beat player's queue and controls, and the
//  scene's streaming mode (what waits for a beat, what appears at the end).
//

import CoreGraphics
import Foundation
import SceneKit
import Testing
@testable import Luno

@MainActor
final class ManualSpeaker: BeatSpeaking {
    var queued: [(text: String, onStart: (() -> Void)?)] = []
    var begins: [Double] = []
    var finishedText = false
    var stops = 0
    private var onFinished: (() -> Void)?

    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        queued.removeAll()
        begins.append(pace)
        finishedText = false
        self.onFinished = onFinished
    }
    func enqueue(_ sentence: String, onStart: (() -> Void)?) { queued.append((sentence, onStart)) }
    func finishText() { finishedText = true }
    func stopSpeaking() { stops += 1; onFinished = nil }
    /// The sentence at `index` becomes audible.
    func play(_ index: Int) { queued[index].onStart?() }
    func drain() { onFinished?() }
}

@MainActor
struct ExplainPlaybackTests {
    private let image = CGSize(width: 1600, height: 1000)

    // MARK: Screen marks

    @Test(arguments: [CGRect(x: 600, y: 400, width: 200, height: 80), CGRect(x: 10, y: 10, width: 40, height: 30), CGRect(x: 1500, y: 900, width: 90, height: 90)])
    func outlineLoopsRoundTheBoxAndOvershoots(box: CGRect) {
        let points = ExplainScreenMarks.outline(around: box, seed: 3)
        // Every point sits outside the box: the loop never cuts across the thing it marks.
        #expect(points.allSatisfy { !box.insetBy(dx: 2, dy: 2).contains($0) })
        // More than one full turn: the end passes its start, as a pen stroke does.
        let centre = CGPoint(x: box.midX, y: box.midY)
        var turned: Double = 0
        for (first, second) in zip(points, points.dropFirst()) {
            var step = atan2(second.y - centre.y, second.x - centre.x) - atan2(first.y - centre.y, first.x - centre.x)
            if step > .pi { step -= 2 * .pi } else if step < -.pi { step += 2 * .pi }
            turned += step
        }
        #expect(abs(turned) > 2 * .pi)
        // The same seed draws the same loop (a replay looks identical).
        #expect(points == ExplainScreenMarks.outline(around: box, seed: 3))
        #expect(points != ExplainScreenMarks.outline(around: box, seed: 4))
    }

    @Test func spiralEndsOnTheTarget() {
        let centre = CGPoint(x: 300, y: 200)
        let points = ExplainScreenMarks.spiral(at: centre, radius: 40)
        #expect(hypot(points[0].x - centre.x, points[0].y - centre.y) > 35)
        #expect(hypot(points.last!.x - centre.x, points.last!.y - centre.y) < 1)
    }

    @Test func everyMarkKindStaysOnTheScreenshot() {
        let box: [Double] = [1500, 20, 1590, 60]
        for kind in SceneSpec.ScreenMark.Kind.allCases {
            let mark = SceneSpec.ScreenMark(kind: kind, box: box, screen: 1, text: "this button")
            let instructions = ExplainScreenMarks.instructions(for: mark, fallback: nil, imageSize: image)
            #expect(!instructions.isEmpty, "\(kind) drew nothing")
            let bounds = CGRect(origin: .zero, size: image)
            for instruction in instructions {
                for point in [instruction.start, instruction.end] + instruction.points + [instruction.pointer].compactMap({ $0 }) {
                    #expect(bounds.contains(point), "\(kind) leaves the screenshot at \(point)")
                }
            }
        }
    }

    @Test func arrowEndsJustShortOfTheBox() throws {
        let mark = SceneSpec.ScreenMark(kind: .arrow, box: [100, 100, 200, 140], screen: 1)
        let arrow = try #require(ExplainScreenMarks.instructions(for: mark, fallback: nil, imageSize: image).first)
        let box = CGRect(x: 100, y: 100, width: 100, height: 40)
        #expect(!box.contains(arrow.end) && box.insetBy(dx: -14, dy: -14).contains(arrow.end))
        #expect(hypot(arrow.start.x - arrow.end.x, arrow.start.y - arrow.end.y) > 80)
    }

    @Test func noBoxUsesTheInkedRegionOrDrawsNothing() {
        let mark = SceneSpec.ScreenMark(kind: .outline, box: nil, screen: 1)
        #expect(ExplainScreenMarks.instructions(for: mark, fallback: nil, imageSize: image).isEmpty)
        let inked = CGRect(x: 400, y: 300, width: 120, height: 60)
        #expect(ExplainScreenMarks.pointerSpot(for: mark, fallback: inked, imageSize: image) == CGPoint(x: 460, y: 330))
        // A bad box (zero size) falls back too.
        let broken = SceneSpec.ScreenMark(kind: .outline, box: [10, 10, 10, 50], screen: 1)
        #expect(ExplainScreenMarks.box(for: broken, fallback: inked, imageSize: image) == inked)
    }

    // MARK: Window placement

    @Test func windowTakesTheEmptierHalf() {
        let screen = CGRect(x: 0, y: 0, width: 1512, height: 945)
        let size = ExplainerPlacement.size(for: screen)
        #expect(abs(size.width - 756) < 1)
        // Nothing busy: the right.
        #expect(ExplainerPlacement.frame(screen: screen, busy: BusyRegion()).maxX > screen.midX + 200)
        // The inked thing on the right: the left, even if the focused window is on the left.
        let inked = CGRect(x: 1100, y: 400, width: 200, height: 120)
        let focused = CGRect(x: 0, y: 0, width: 900, height: 945)
        let left = ExplainerPlacement.frame(screen: screen, busy: BusyRegion(hard: [inked], soft: [focused]))
        #expect(left.minX < screen.midX && !left.intersects(inked))
        // Only a focused window: the side it covers less.
        #expect(ExplainerPlacement.frame(screen: screen, busy: BusyRegion(soft: [focused])).midX > screen.midX)
        // A small screen still fits.
        let small = CGRect(x: 0, y: 0, width: 1024, height: 640)
        #expect(small.contains(ExplainerPlacement.frame(screen: small, busy: BusyRegion())))
    }

    // MARK: Beat player

    private func beat(_ text: String) -> SceneSpec.Beat { SceneSpec.Beat(say: text) }

    @Test func beatsQueueAheadAndActWhenAudible() {
        let speaker = ManualSpeaker()
        let player = BeatPlayer(speaker: speaker, languageCode: "hi-IN")
        var started: [Int] = []
        player.onBeat = { index, _ in started.append(index) }
        player.append(beat("one"))
        player.start()
        player.append(beat("two"))
        player.append(beat("three"))
        // The first and the next are with the voice before anything is heard; the third waits (it can still be corrected).
        #expect(speaker.queued.map(\.text) == ["one", "two"])
        #expect(started.isEmpty)
        #expect(player.revise(2, say: "three, corrected"))
        #expect(!player.revise(1, say: "too late"))
        // Hearing one keeps two queued; hearing two sends three (corrected) to the voice.
        speaker.play(0)
        #expect(speaker.queued.map(\.text) == ["one", "two"])
        speaker.play(1)
        #expect(speaker.queued.map(\.text) == ["one", "two", "three, corrected"])
        #expect(started == [0, 1] && player.currentIndex == 1)
        player.finishBeats()
        #expect(speaker.finishedText)
        speaker.play(2)
        speaker.drain()
        #expect(player.state == .finished)
    }

    @Test func controlsRestartFromTheRightBeat() {
        let speaker = ManualSpeaker()
        let player = BeatPlayer(speaker: speaker, languageCode: nil)
        for text in ["a", "b", "c", "d"] { player.append(beat(text)) }
        player.finishBeats()
        player.start()
        speaker.play(0); speaker.play(1); speaker.play(2)
        player.pause()
        #expect(player.state == .paused && speaker.stops > 0)
        player.resume()
        #expect(speaker.queued.map(\.text).first == "c")
        speaker.play(0)
        player.previous()
        #expect(speaker.queued.first?.text == "b")
        speaker.play(0)
        player.next()
        #expect(speaker.queued.first?.text == "c")
        player.replay()
        #expect(speaker.queued.first?.text == "a")
        player.setSpeed(1.5)
        #expect(speaker.begins.last == 1.5)
    }

    @Test func oldQueueCallbacksAreIgnored() {
        let speaker = ManualSpeaker()
        let player = BeatPlayer(speaker: speaker, languageCode: nil)
        var started: [Int] = []
        player.onBeat = { index, _ in started.append(index) }
        for text in ["a", "b", "c"] { player.append(beat(text)) }
        player.start()
        let stale = speaker.queued[1].onStart
        player.replay()
        stale?()
        #expect(started.isEmpty)
    }

    @Test func startingBeforeAnyBeatStillBeginsTheVoiceAndFinishes() {
        // A streamed beat that repair drops (empty "say") can start the player with nothing in it.
        let speaker = ManualSpeaker()
        let player = BeatPlayer(speaker: speaker, languageCode: nil)
        player.start()
        #expect(player.state == .idle)
        player.append(beat("one"))
        player.start()
        #expect(speaker.begins.count == 1)
        player.finishBeats()
        speaker.play(0)
        #expect(speaker.finishedText)
        speaker.drain()
        #expect(player.state == .finished)
        // A reply that ends with no beats at all finishes rather than waiting forever.
        let empty = BeatPlayer(speaker: ManualSpeaker(), languageCode: nil)
        empty.finishBeats()
        empty.start()
        #expect(empty.state == .finished)
    }

    @Test func silentPlayerAdvancesOnItsOwn() async {
        let player = BeatPlayer(speaker: nil, languageCode: nil)
        var started: [Int] = []
        player.onBeat = { index, _ in started.append(index) }
        player.append(beat("one"))
        player.append(beat("two"))
        player.finishBeats()
        player.start()
        try? await Task.sleep(for: .milliseconds(80))
        #expect(started == [0])
        #expect(BeatPlayer.silentDuration(of: beat("a few words here"), pace: 1) >= 1.6)
    }

    // MARK: Streaming

    private let streamingSpec = """
    {"title":"Two Parts","parts":[{"id":"base","geometry":{"type":"box","size":[1,0.2,1]}},
     {"id":"top","hidden":true,"geometry":{"type":"sphere","radius":0.3},"position":[0,0.5,0]},
     {"id":"spare","hidden":true,"geometry":{"type":"sphere","radius":0.1},"position":[0.6,0.5,0]}],
     "labels":[{"text":"base","part":"base"},{"text":"top","part":"top"}],
     "beats":[{"say":"This is the base.","actions":[{"do":"label","parts":["base"]}]},
              {"say":"And this is the top.","actions":[{"do":"reveal","parts":["top"]},{"do":"label","parts":["top"]}]}]}
    """

    @Test func hiddenPartsWaitForTheirBeat() throws {
        var spec = try #require(SceneSpec.parse(streamingSpec))
        #expect(spec.parts.first { $0.id == "top" }?.startsHidden == true)
        spec.repair()
        // "top" is revealed by a beat; "spare" never is, so it isn't left hidden forever.
        #expect(spec.parts.first { $0.id == "top" }?.startsHidden == true)
        #expect(spec.parts.first { $0.id == "spare" }?.startsHidden == false)
        #expect(spec.title == "two parts")
    }

    @Test func streamingSceneHoldsLabelsUntilABeatNamesThem() throws {
        // Streamed (parse would repair the whole reply): everything up to the first beat.
        var stream = ExplainJSONStream()
        var assembler = SceneSpecAssembler()
        for event in stream.feed(streamingSpec) { _ = assembler.apply(event) }
        var partial = assembler.spec
        partial.beats = Array(partial.beats.prefix(1))
        let scene = ExplainScene(spec: partial.repairedWhileStreaming(), streaming: true)
        #expect(!scene.isVisible("top") && !scene.isVisible("spare"))
        #expect(scene.visibleLabels().isEmpty)
        scene.perform(partial.beats[0], animated: false)
        #expect(scene.visibleLabels().map(\.text) == ["base"])
        let full = try #require(SceneSpec.parse(streamingSpec))
        scene.finishStreaming(beats: full.beats)
        // "spare" was never shown by any beat: it appears at the end (its reveal runs).
        #expect(scene.contentNodes["spare"]?.action(forKey: "reveal") != nil)
        #expect(scene.contentNodes["top"]?.action(forKey: "reveal") == nil && !scene.isVisible("top"))
    }
}
