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
    /// The 2D visual (diagram, math, chart, code, timeline), when it isn't 3D.
    private(set) var board: Explain2DBoard?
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
    /// True when a beat becomes audible, false when playback pauses, stops or ends: Luno's speaking look follows it.
    var onSpeakingChanged: (Bool) -> Void = { _ in }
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
    /// Effects for building, beats, quiz and saving (nil in tests that don't listen).
    let sounds: ExplainSoundPlaying?
    /// Parts already announced with a pop, so a rebuilt preview only pops for new ones.
    private var partsSounded = 0

    init(speaker: BeatSpeaking?, languageCode: String?, window: ExplainerWindowController, screen: NSScreen,
         busy: BusyRegion = BusyRegion(), drawings: ScreenDrawingController? = nil, screenPointer: ExplainScreenPointer? = nil,
         captures: [CompanionScreenCapture] = [], fallbackRegion: CGRect? = nil, sounds: ExplainSoundPlaying? = nil) {
        self.window = window
        self.sounds = sounds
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
            if beat.isIntro {
                // Spoken while the parts are still streaming: nothing to draw yet, so don't wait for it.
                appendRepaired(beat)
                return
            }
            if assembler.spec.visual == .model3d {
                if !builtFromBeats { buildScene(from: assembler.spec.repairedWhileStreaming(), streaming: true) }
                // No parts by the first beat: nothing to draw. Wait for the end (the reply may be asked for again).
                guard scene != nil else { return }
            } else if board == nil {
                // The 2D content comes before the beats: draw it now, or wait for the end if it isn't all there.
                let partial = assembler.spec.repairedWhileStreaming()
                guard Self.drawable2D(partial) else { return }
                setBoard(partial, complete: false)
            }
            builtFromBeats = true
            appendRepaired(beat)
        case .visual, .other, .ignored:
            break
        }
    }

    /// Puts the window up in its sketching state before the brain answers, titled with the user's own
    /// question until the reply's title arrives: the first token can take seconds, the window shouldn't.
    func showSketching(question: String) {
        guard !window.isShowing else { return }
        let provisional = question.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        openWindow(title: provisional)
    }

    /// Hands a streamed beat to the player as repair would leave it (split long ones, drop broken actions).
    private func appendRepaired(_ beat: SceneSpec.Beat) {
        var single = assembler.spec.repairedWhileStreaming()
        single.beats = [beat]
        single.repair()
        for repairedBeat in single.beats { player.append(repairedBeat) }
        window.model.beatCount = player.beats.count
        player.start()
    }

    /// The final reply's beats that the player doesn't have yet (an intro may already be playing).
    private func appendMissing(_ beats: [SceneSpec.Beat]) {
        for beat in beats.dropFirst(player.beats.count) { player.append(beat) }
    }

    private func openWindow(title: String) {
        let shown = title.isEmpty ? window.model.title : SceneSpec.displayTitle(title)
        if !window.isShowing {
            window.show(title: shown, on: screen, busy: busy)
            sounds?.play(.open)
            sounds?.startSketching()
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
        if spec.parts.count > partsSounded {
            partsSounded = spec.parts.count
            sounds?.play(.reveal)
        }
    }

    private func finish(with spec: SceneSpec) {
        previewTask?.cancel()
        previewTask = nil
        finalSpec = spec
        window.model.sources = spec.sources
        let problems = spec.validate()
        if Self.drawable2D(spec) {
            if let board {
                board.adopt(spec)
            } else {
                setBoard(spec)
                appendMissing(spec.beats)
            }
        } else if spec.visual != .model3d || problems.contains(.noParts) {
            // Undrawable replies: the narration as text (still spoken), never an empty window.
            if scene == nil && board == nil {
                showText(spec)
                appendMissing(spec.beats)
            }
        } else if scene == nil || !builtFromBeats {
            buildScene(from: spec, streaming: false)
            scene?.stopOrbit()
            appendMissing(spec.beats)
        }
        scene?.finishStreaming(beats: spec.beats)
        if scene != nil { appendMissing(spec.beats) }
        window.model.beatCount = player.beats.count
        player.finishBeats()
        player.start()
        if !window.isShowing { openWindow(title: spec.title) }
        onFinished(spec)
    }

    /// A 2D visual with its content (beats may still be coming).
    static func drawable2D(_ spec: SceneSpec) -> Bool {
        spec.visual != .model3d && spec.validate().allSatisfy { $0 == .noBeats }
    }

    private func setBoard(_ spec: SceneSpec, complete: Bool = true) {
        previewTask?.cancel()
        previewTask = nil
        let newBoard = Explain2DBoard(spec: spec, complete: complete)
        if board == nil { sounds?.play(.reveal) }
        board = newBoard
        window.setBoard(newBoard)
    }

    /// When the reply can't be shown as asked and nothing has played yet, what's wrong with it (the caller may ask again).
    func unusableProblems() -> [String]? {
        for event in stream.feed("") { apply(assembler.apply(event)) }
        guard player.beats.isEmpty, scene == nil, board == nil else { return nil }
        guard assembler.sawAnyField else { return ["the reply wasn't one JSON object"] }
        var spec = assembler.spec
        spec.repair()
        let problems = spec.validate()
        let usable = spec.visual == .model3d ? !problems.contains(.noParts) && !problems.contains(.noBeats)
                                             : Self.drawable2D(spec) && !problems.contains(.noBeats)
        guard !usable else { return nil }
        return problems.map { problem in
            switch problem {
            case .noParts: "no parts to draw"
            case .noBeats: "no beats to say"
            case .tooManyTriangles: "too detailed to draw"
            case .missingContent(let visual): "no \(visual.rawValue) content"
            }
        }
    }

    private func showText(_ spec: SceneSpec) {
        sounds?.stopSketching()
        let text = ([spec.title] + spec.beats.map(\.say)).filter { !$0.isEmpty }.joined(separator: "\n\n")
        window.showFallback(text.isEmpty ? ExplainPhrases.couldNotExplain(languageCode: nil) : text)
    }

    // MARK: Beats

    private func beatStarted(_ index: Int, _ beat: SceneSpec.Beat) {
        if firstBeatAt == nil {
            firstBeatAt = Date()
            onFirstBeat()
        }
        onSpeakingChanged(true)
        // The intro plays over the slowly turning preview; real beats take the camera.
        if !beat.isIntro { scene?.stopOrbit() }
        sounds?.stopSketching()
        if let sound = ExplainSoundSynth.sound(for: beat), index > 0 || sound != .beat { sounds?.play(sound) }
        window.perform(beat: beat, index: index)
        if beat.pointsAtScreen, let markSpot { screenPointer?.move(to: markSpot) }
    }

    private func playerChanged(_ state: BeatPlayer.State) {
        if state != .playing { onSpeakingChanged(false) }
        window.model.phase = switch state {
        case .idle: .sketching
        case .playing: .playing
        case .paused: .paused
        case .finished: .finished
        }
        if state == .finished {
            sounds?.play(.finished)
            onPlaybackFinished()
        }
    }

    private func replay() {
        if let spec = board?.spec {
            setBoard(spec)
            player.replay()
            return
        }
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
        sounds?.stopSketching()
        previewTask?.cancel()
        screenPointer?.hide()
    }

    func close() {
        player.stop()
        if let sounds {
            let wasShowing = window.isShowing
            sounds.stopAll()
            if wasShowing { sounds.play(.close) }
        }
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
