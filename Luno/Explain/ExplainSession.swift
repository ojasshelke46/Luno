//
//  ExplainSession.swift
//  Luno
//
//  Explain Mode (12L): one explanation, from the first streamed byte to the
//  last beat. The reply is decoded as it arrives:
//
//  - the title opens the window at once (sketching state);
//  - the mark is drawn on the real screen and the ghost pointer goes to it;
//  - parts build a preview of the opening view (parts a later beat reveals
//    stay hidden), refreshed at most every 250 ms;
//  - the first beat builds the real scene and starts speaking; later beats
//    are queued behind it, so the voice prepares the next one while this
//    one plays.
//
//  When the reply ends, whatever no beat showed appears, and a reply that
//  can't be drawn becomes text in the same window: never an empty window.
//

import AppKit
import SceneKit

@MainActor
final class ExplainSession {
    let window: ExplainerWindowController
    let player: BeatPlayer
    let screenPointer: ExplainScreenPointer?
    private let drawings: ScreenDrawingController?
    private let captures: [CompanionScreenCapture]
    /// What the user inked or pointed at (pixels of screenshot 1), when the spec gives no box.
    private let fallbackRegion: CGRect?
    private let screen: NSScreen
    private let busy: BusyRegion

    private var stream = ExplainJSONStream()
    private var assembler = SceneSpecAssembler()
    private(set) var scene: ExplainScene?
    private(set) var finalSpec: SceneSpec?
    private var previewTask: Task<Void, Never>?
    private var builtFromBeats = false
    /// The mark's spot on screen (AppKit global), for the ghost pointer.
    private(set) var markSpot: CGPoint?
    private(set) var markIDs: [UUID] = []

    /// Timing, for the latency log and the harness.
    private(set) var startedAt = Date()
    private(set) var firstVisibleAt: Date?
    private(set) var firstBeatAt: Date?
    var onFirstVisible: () -> Void = {}
    var onFirstBeat: () -> Void = {}
    /// Beats already played from a reply that failed part way: the next provider's copies are skipped.
    private var beatsToSkip = 0
    private var beatsSeen = 0
    var onFinished: (SceneSpec) -> Void = { _ in }
    /// The last beat finished speaking (again after a replay).
    var onPlaybackFinished: () -> Void = {}
    /// The brain's reply as it arrived (kept in the chat to play again) and the checker's fixes.
    private(set) var rawReply = ""
    private(set) var fixes: [ExplainRecord.Fix] = []
    /// What was asked, for Simpler, Deeper and the part questions (L6).
    var origin: ExplainOrigin?
    let languageCode: String?

    var record: ExplainRecord? {
        rawReply.isEmpty ? nil : ExplainRecord(reply: rawReply, fixes: fixes, languageCode: languageCode)
    }

    static let previewInterval: Duration = .milliseconds(250)

    init(speaker: BeatSpeaking?, languageCode: String?, window: ExplainerWindowController, screen: NSScreen,
         busy: BusyRegion = BusyRegion(), drawings: ScreenDrawingController? = nil, screenPointer: ExplainScreenPointer? = nil,
         captures: [CompanionScreenCapture] = [], fallbackRegion: CGRect? = nil) {
        self.window = window
        self.languageCode = languageCode
        window.model.languageCode = languageCode
        self.player = BeatPlayer(speaker: speaker, languageCode: languageCode)
        self.screen = screen
        self.busy = busy
        self.drawings = drawings
        self.screenPointer = screenPointer
        self.captures = captures
        self.fallbackRegion = fallbackRegion
        player.onBeat = { [weak self] index, beat in self?.beatStarted(index, beat) }
        player.onStateChange = { [weak self] state in self?.playerChanged(state) }
        window.model.controls = .init(
            togglePause: { [weak self] in self?.player.togglePause() },
            next: { [weak self] in self?.player.next() },
            previous: { [weak self] in self?.player.previous() },
            replay: { [weak self] in self?.replay() },
            setSpeed: { [weak self] speed in
                self?.window.model.speed = speed
                self?.player.setSpeed(speed)
            },
            close: { [weak self] in self?.close() }
        )
    }

    // MARK: Streaming in

    /// A chunk of the brain's reply.
    func feed(_ text: String) {
        rawReply += text
        for event in stream.feed(text) {
            apply(assembler.apply(event))
        }
    }

    /// The whole spec at once (saved explanations, fixtures).
    func load(_ spec: SceneSpec) {
        var repaired = spec
        repaired.repair()
        openWindow(title: repaired.title)
        if let mark = repaired.mark { drawMark(mark) }
        finish(with: repaired)
    }

    /// A provider failed part way and the next starts over: decode afresh, keep what's playing.
    func restartStream() {
        stream = ExplainJSONStream()
        assembler = SceneSpecAssembler()
        rawReply = ""
        beatsToSkip = player.beats.count
        beatsSeen = 0
    }

    /// A correction from the verifier: silently if the beat hasn't reached the voice, else said at the end.
    func apply(_ report: ExplainVerifier.Report, languageCode: String?) {
        for fix in report.fixes {
            fixes.append(.init(beat: fix.beat, say: fix.say))
            if let count = finalSpec?.beats.count, fix.beat < count { finalSpec?.beats[fix.beat].say = fix.say }
            if !player.revise(fix.beat, say: fix.say) {
                player.appendLate(SceneSpec.Beat(say: ExplainVerifier.correction(fix, languageCode: languageCode)))
                window.model.beatCount = player.beats.count
            }
        }
        if !report.sources.isEmpty {
            let known = Set(window.model.sources.map(\.title))
            window.model.sources += report.sources.filter { !known.contains($0.title) }
            finalSpec?.sources = window.model.sources
        }
    }

    /// The reply ended (or was cut off): show what there is.
    func finish() {
        for event in stream.feed("") { apply(assembler.apply(event)) }
        var spec = assembler.spec
        spec.repair()
        finish(with: spec)
    }

    private func apply(_ update: SceneSpecAssembler.Update) {
        switch update {
        case .title(let title):
            openWindow(title: title)
        case .mark(let mark):
            drawMark(mark)
        case .part:
            openWindow(title: assembler.spec.title)
            schedulePreview()
        case .beat(let beat):
            beatsSeen += 1
            guard beatsSeen > beatsToSkip else { return }
            openWindow(title: assembler.spec.title)
            guard assembler.spec.visual == .model3d else { return }
            if !builtFromBeats { buildScene(from: assembler.spec.repairedWhileStreaming(), streaming: true) }
            builtFromBeats = true
            // The beat as repair would leave it (split long ones, drop broken actions).
            var single = assembler.spec.repairedWhileStreaming()
            single.beats = [beat]
            single.repair()
            for repairedBeat in single.beats { player.append(repairedBeat) }
            window.model.beatCount = player.beats.count
            player.start()
        case .visual, .other, .ignored:
            break
        }
    }

    private func openWindow(title: String) {
        let shown = title.isEmpty ? window.model.title : SceneSpec.displayTitle(title)
        if !window.isShowing {
            window.show(title: shown, on: screen, busy: busy)
            markVisible()
        } else if !shown.isEmpty {
            window.model.title = shown
        }
    }

    private func markVisible() {
        guard firstVisibleAt == nil else { return }
        firstVisibleAt = Date()
        onFirstVisible()
    }

    // MARK: The scene

    private func schedulePreview() {
        guard !builtFromBeats, previewTask == nil, assembler.spec.visual == .model3d else { return }
        previewTask = Task { [weak self] in
            try? await Task.sleep(for: Self.previewInterval)
            guard let self, !Task.isCancelled else { return }
            previewTask = nil
            guard !builtFromBeats else { return }
            buildScene(from: assembler.spec.repairedWhileStreaming(), streaming: true)
            // A slow turn while it builds, so the preview reads as alive.
            scene?.startOrbit(degreesPerSecond: 8)
        }
    }

    private func buildScene(from spec: SceneSpec, streaming: Bool) {
        guard !spec.parts.isEmpty else { return }
        previewTask?.cancel()
        previewTask = nil
        let built = ExplainScene(spec: spec, streaming: streaming)
        scene = built
        window.setScene(built)
    }

    private func finish(with spec: SceneSpec) {
        previewTask?.cancel()
        previewTask = nil
        finalSpec = spec
        window.model.sources = spec.sources
        let problems = spec.validate()
        if spec.visual != .model3d || problems.contains(.noParts) {
            // 2D visuals and undrawable replies: the narration as text, never an empty window.
            if scene == nil { showText(spec) }
        } else if scene == nil || !builtFromBeats {
            buildScene(from: spec, streaming: false)
            scene?.stopOrbit()
            for beat in spec.beats { player.append(beat) }
        }
        scene?.finishStreaming(beats: spec.beats)
        if player.beats.isEmpty, !spec.beats.isEmpty, scene != nil { for beat in spec.beats { player.append(beat) } }
        window.model.beatCount = player.beats.count
        player.finishBeats()
        player.start()
        if !window.isShowing { openWindow(title: spec.title) }
        onFinished(spec)
    }

    private func showText(_ spec: SceneSpec) {
        let text = ([spec.title] + spec.beats.map(\.say)).filter { !$0.isEmpty }.joined(separator: "\n\n")
        window.showFallback(text.isEmpty ? ExplainPhrases.couldNotExplain(languageCode: nil) : text)
    }

    // MARK: Beats

    private func beatStarted(_ index: Int, _ beat: SceneSpec.Beat) {
        if firstBeatAt == nil {
            firstBeatAt = Date()
            onFirstBeat()
        }
        scene?.stopOrbit()
        window.perform(beat: beat, index: index)
        if beat.pointsAtScreen, let markSpot { screenPointer?.move(to: markSpot) }
    }

    private func playerChanged(_ state: BeatPlayer.State) {
        window.model.phase = switch state {
        case .idle: .sketching
        case .playing: .playing
        case .paused: .paused
        case .finished: .finished
        }
        if state == .finished { onPlaybackFinished() }
    }

    private func replay() {
        // Back to the opening view: rebuild, then play from the start.
        if let spec = finalSpec ?? scene?.spec, spec.visual == .model3d, !spec.parts.isEmpty {
            let rebuilt = ExplainScene(spec: spec, streaming: false)
            scene = rebuilt
            window.setScene(rebuilt)
        }
        player.replay()
    }

    /// An answer about a clicked part: new beats on the scene already built.
    func continueWith(_ spec: SceneSpec) {
        finalSpec = spec
        window.model.beatCount = spec.beats.count
        window.model.beatIndex = 0
        player.replace(with: spec.beats)
    }

    /// Stops this explanation but leaves the window up for the next one (Simpler, Deeper).
    func retire() {
        player.stop()
        previewTask?.cancel()
        screenPointer?.hide()
    }

    func close() {
        player.stop()
        previewTask?.cancel()
        screenPointer?.hide()
        window.close()
    }

    // MARK: The mark on the real screen

    private func drawMark(_ mark: SceneSpec.ScreenMark) {
        guard captures.indices.contains(mark.screen - 1) else { return }
        let capture = captures[mark.screen - 1]
        let imageSize = CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels)
        let fallback = mark.screen == 1 ? fallbackRegion : nil
        if let drawings {
            for instruction in ExplainScreenMarks.instructions(for: mark, fallback: fallback, imageSize: imageSize) {
                if let id = drawings.draw(instruction, captures: captures) { markIDs.append(id) }
            }
        }
        if let spot = ExplainScreenMarks.pointerSpot(for: mark, fallback: fallback, imageSize: imageSize) {
            let local = DrawingGeometry.displayPoint(ofPixel: spot, pixelSize: imageSize, displaySize: capture.displayFrame.size)
            markSpot = CGPoint(x: capture.displayFrame.minX + local.x, y: capture.displayFrame.maxY - local.y)
            if let markSpot { screenPointer?.move(to: markSpot) }
        }
    }
}
