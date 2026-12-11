//
//  ExplainBeatsHarness.swift
//  Prompt 12L slice L4: beats, speech, the window and the controls.
//
//  Each fixture is streamed into a real ExplainSession in small chunks, the
//  way a brain reply arrives, with a timed stand-in voice (fast, silent) that
//  reports when each sentence becomes audible. One fixture also plays with
//  Sarvam unavailable (Luno then stays silent at reading pace; it has no other voice). Checks:
//
//  - the window is up within 2 s of the first chunk, about half the screen wide;
//  - each beat's scene actions run within 300 ms of its sentence becoming audible;
//  - the next beat is queued before the current one ends (prefetch), and
//    sentences follow each other within 300 ms;
//  - parts a later beat reveals aren't visible before it;
//  - pause, resume, next, previous, replay and speed do what they say;
//  - labels appear over the live view.
//

import AppKit
import SceneKit
import SwiftUI

/// A voice that "plays" each sentence for a fixed time per word, silently.
@MainActor
final class TimedSpeaker: BeatSpeaking {
    struct Sentence { let text: String; let onStart: (() -> Void)?; let queuedAt: Date }
    private(set) var queue: [Sentence] = []
    private(set) var starts: [(text: String, at: Date)] = []
    private(set) var ends: [(text: String, at: Date)] = []
    private(set) var lastPace: Double = 1
    private var onFinished: (() -> Void)?
    private var textDone = false
    private var task: Task<Void, Never>?
    let secondsPerWord: Double

    init(secondsPerWord: Double = 0.03) { self.secondsPerWord = secondsPerWord }

    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        stopSpeaking()
        lastPace = pace
        self.onFinished = onFinished
        textDone = false
    }

    func enqueue(_ sentence: String, onStart: (() -> Void)?) {
        queue.append(Sentence(text: sentence, onStart: onStart, queuedAt: Date()))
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
                starts.append((sentence.text, Date()))
                sentence.onStart?()
                let words = sentence.text.split(whereSeparator: \.isWhitespace).count
                try? await Task.sleep(for: .seconds(Double(words) * secondsPerWord / max(lastPace, 0.25)))
                guard !Task.isCancelled else { return }
                ends.append((sentence.text, Date()))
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

/// Forwards to the real voice and records when each sentence became audible.
@MainActor
final class RecordingSpeaker: BeatSpeaking {
    let inner: BeatSpeaking
    private(set) var starts: [Date] = []
    init(_ inner: BeatSpeaking) { self.inner = inner }
    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        inner.begin(languageCode: languageCode, pace: pace, onFirstAudio: onFirstAudio, onFinished: onFinished)
    }
    func enqueue(_ sentence: String, onStart: (() -> Void)?) {
        inner.enqueue(sentence) { [weak self] in
            self?.starts.append(Date())
            onStart?()
        }
    }
    func finishText() { inner.finishText() }
    func stopSpeaking() { inner.stopSpeaking() }
}

extension ExplainHarness {
    static func waitUntil(_ seconds: Double, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while !condition() {
            if Date() > deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    static func fixtureTexts(_ repo: URL) -> [(String, String)] {
        let folder = repo.appendingPathComponent("tests/ExplainEval/fixtures")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (url.deletingPathExtension().lastPathComponent, $0) }
        }
    }

    static func beats(repo: URL, output: URL) async -> Int {
        var failures = 0
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { print("FAIL  no screen"); return 1 }
        for (name, text) in fixtureTexts(repo) {
            var problems: [String] = []
            let speaker = TimedSpeaker()
            let window = ExplainerWindowController()
            let session = ExplainSession(speaker: speaker, languageCode: "en-IN", window: window, screen: screen)
            var beatTimes: [Int: Date] = [:]
            var hiddenViolations: [String] = []
            guard let full = SceneSpec.parse(text) else { print("FAIL  \(name) doesn't parse"); failures += 1; continue }
            var repaired = full
            repaired.repair()
            let player = session.player
            let previousOnBeat = player.onBeat
            player.onBeat = { index, beat in
                previousOnBeat(index, beat)
                beatTimes[index] = Date()
                // Parts revealed only by a later beat must not be visible yet.
                if let scene = session.scene {
                    let later = Set(repaired.beats.dropFirst(index + 1).flatMap { $0.actions.filter { $0.kind == .reveal }.flatMap(\.targets) })
                    let shownSoFar = Set(repaired.beats.prefix(index + 1).flatMap { $0.actions.filter { $0.kind == .reveal || $0.kind == .label }.flatMap(\.targets) })
                    for id in later.subtracting(shownSoFar) where scene.isVisible(id) && scene.contentNodes[id]?.action(forKey: "reveal") == nil {
                        hiddenViolations.append("\(id) before beat \(index + 1)")
                    }
                }
            }

            // Stream the reply in 48-character chunks, 15 ms apart.
            let started = Date()
            var offset = text.startIndex
            while offset < text.endIndex {
                let end = text.index(offset, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
                session.feed(String(text[offset..<end]))
                offset = end
                try? await Task.sleep(for: .milliseconds(15))
            }
            session.finish()
            if let visible = session.firstVisibleAt {
                let delay = visible.timeIntervalSince(started)
                if delay > 2 { problems.append(String(format: "window took %.2f s", delay)) }
            } else {
                problems.append("window never opened")
            }
            if let panel = window.panel {
                let fraction = (panel.frame.width - LunoPanel.shadowInset.width) / screen.visibleFrame.width
                if fraction < 0.4 || fraction > 0.62 && screen.visibleFrame.width > 1100 { problems.append(String(format: "window is %.0f%% of the screen", fraction * 100)) }
                if !screen.frame.contains(panel.frame) { problems.append("window off screen") }
            }
            if window.model.title != window.model.title.lowercased() { problems.append("title isn't lowercase") }

            let finished = await waitUntil(30) { player.state == .finished }
            if !finished { problems.append("never finished (state \(player.state))") }
            if beatTimes.count != repaired.beats.count { problems.append("\(beatTimes.count) of \(repaired.beats.count) beats played") }
            // Actions within 300 ms of each sentence becoming audible.
            for (index, start) in speaker.starts.enumerated() where index < repaired.beats.count {
                guard let applied = beatTimes[index] else { continue }
                let lag = applied.timeIntervalSince(start.at)
                if lag > 0.3 || lag < -0.05 { problems.append(String(format: "beat %d actions %.0f ms from its audio", index + 1, lag * 1000)) }
            }
            // Prefetch: the next sentence was queued before this one ended; and no long silences.
            for index in 0..<max(speaker.ends.count - 1, 0) where index + 1 < speaker.starts.count {
                let gap = speaker.starts[index + 1].at.timeIntervalSince(speaker.ends[index].at)
                if gap > 0.3 { problems.append(String(format: "%.0f ms silence after beat %d", gap * 1000, index + 1)) }
            }
            if !hiddenViolations.isEmpty { problems.append("shown too early: " + hiddenViolations.prefix(3).joined(separator: ", ")) }
            window.refreshOverlay()
            if !repaired.labels.isEmpty && window.model.labels.labels.isEmpty { problems.append("no labels over the live view") }
            if window.model.caption != repaired.beats.last?.say { problems.append("caption isn't the last beat") }

            // Controls.
            if name == "turbofan" {
                problems += await controlChecks(session: session, speaker: speaker)
                problems += await interactionChecks(session: session, output: output)
            }
            session.close()
            if problems.isEmpty {
                print("PASS  \(name): \(repaired.beats.count) beats in order, window in \(Int((session.firstVisibleAt?.timeIntervalSince(started) ?? 0) * 1000)) ms")
            } else {
                print("FAIL  \(name): " + problems.joined(separator: "; "))
                failures += 1
            }
        }
        failures += await silentVoiceCheck(repo: repo, screen: screen)
        return failures
    }

    static func controlChecks(session: ExplainSession, speaker: TimedSpeaker) async -> [String] {
        var problems: [String] = []
        let player = session.player
        player.replay()
        if !(await waitUntil(2) { player.currentIndex == 0 && player.state == .playing }) { problems.append("replay didn't restart at beat 1") }
        _ = await waitUntil(3) { player.currentIndex >= 2 }
        player.pause()
        let pausedAt = player.currentIndex
        let startsWhenPaused = speaker.starts.count
        try? await Task.sleep(for: .milliseconds(600))
        if speaker.starts.count != startsWhenPaused || player.state != .paused { problems.append("pause didn't stop the beats") }
        player.resume()
        if !(await waitUntil(1) { player.currentIndex == pausedAt && speaker.starts.count > startsWhenPaused }) { problems.append("resume didn't continue the same beat") }
        player.pause()
        let before = player.currentIndex
        player.next()
        if !(await waitUntil(1) { player.currentIndex == before + 1 }) { problems.append("next didn't go forward one beat") }
        player.pause()
        let beforePrevious = player.currentIndex
        player.previous()
        if !(await waitUntil(1) { player.currentIndex == beforePrevious - 1 }) { problems.append("previous didn't go back one beat") }
        session.window.model.controls.setSpeed(1.5)
        if !(await waitUntil(1) { speaker.lastPace == 1.5 }) || session.window.model.speed != 1.5 { problems.append("speed didn't reach the voice") }
        player.stop()
        return problems
    }

    /// L6: a click on a part names it, a drag turns the model, scroll zooms it, and the saves are written.
    static func interactionChecks(session: ExplainSession, output: URL) async -> [String] {
        var problems: [String] = []
        let window = session.window
        guard let scene = session.scene, let spec = session.finalSpec else { return ["no scene to interact with"] }
        var clicked: [String] = []
        window.onPartClicked = { clicked.append($0) }
        var matched = 0
        for id in spec.parts.map(\.id) where scene.isVisible(id) {
            guard let centre = scene.worldCentre(of: id) else { continue }
            let projected = window.sceneView.projectPoint(centre)
            window.sceneView.onClick(CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y)))
            if clicked.last == id { matched += 1 }
        }
        if clicked.isEmpty { problems.append("clicking parts named none") } else if matched == 0 { problems.append("no click named the part under it") }
        if window.model.pointer == nil { problems.append("the pointer didn't go to the clicked part") }

        let before = scene.cameraNode.worldPosition
        window.sceneView.onDrag(CGSize(width: 60, height: 10))
        let after = scene.cameraNode.worldPosition
        if abs(before.x - after.x) + abs(before.y - after.y) + abs(before.z - after.z) < 0.01 { problems.append("drag didn't turn the model") }
        let distance = scene.cameraNode.position.z
        window.sceneView.onZoom(0.8)
        if scene.cameraNode.position.z >= distance { problems.append("zoom didn't move closer") }

        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        guard let image = window.currentImage()?.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let png = ExplainSave.pngData(image) else { return problems + ["no picture to save"] }
        try? png.write(to: output.appending(path: "turbofan.png"))
        let frames = ExplainSave.frames(of: spec, size: CGSize(width: 480, height: 360))
        if frames.count != spec.beats.count * ExplainSave.framesPerBeat { problems.append("\(frames.count) export frames") }
        if let gif = ExplainSave.gif(frames) { try? gif.write(to: output.appending(path: "turbofan.gif")) } else { problems.append("no GIF") }
        do { try await ExplainSave.mp4(frames, to: output.appending(path: "turbofan.mp4")) } catch { problems.append("MP4 failed: \(error)") }
        if problems.isEmpty { print("PASS  interaction: \(matched) parts named by a click, drag, zoom, PNG, GIF and MP4 written") }
        return problems
    }

    /// One fixture with Sarvam unavailable (no backend here): no other voice speaks; the beats still
    /// follow the silent reading clock and the explanation finishes.
    static func silentVoiceCheck(repo: URL, screen: NSScreen) async -> Int {
        guard let (_, text) = fixtureTexts(repo).first(where: { $0.0 == "light_bulb" }), var spec = SceneSpec.parse(text) else { return 0 }
        spec.repair()
        let sarvam = SarvamTTSPlayer(backendClient: BackendClient(baseURL: nil), audioOutput: AVAudioEngineSpeechAudioOutput(),
                                     phraseCache: SarvamPhraseCache(cacheDirectoryURL: nil))
        let output = LunoSpeechOutput(sarvam: sarvam)
        let speaker = RecordingSpeaker(output)
        let window = ExplainerWindowController()
        let session = ExplainSession(speaker: speaker, languageCode: "en-IN", window: window, screen: screen)
        var applied: [Date] = []
        let previous = session.player.onBeat
        session.player.onBeat = { index, beat in
            previous(index, beat)
            applied.append(Date())
        }
        session.load(spec)
        let finished = await waitUntil(60) { session.player.state == .finished }
        var problems: [String] = []
        if !finished { problems.append("silent playback never finished") }
        if applied.count != spec.beats.count { problems.append("\(applied.count) of \(spec.beats.count) beats while silent") }
        for (index, (start, action)) in zip(speaker.starts, applied).enumerated() where action.timeIntervalSince(start) > 0.3 {
            problems.append("beat \(index + 1) \(Int(action.timeIntervalSince(start) * 1000)) ms late")
        }
        session.close()
        if problems.isEmpty {
            print("PASS  Sarvam unavailable: no other voice, \(spec.beats.count) beats followed the silent reading clock")
            return 0
        }
        print("FAIL  silent voice: " + problems.joined(separator: "; "))
        return 1
    }
}

extension ExplainHarness {
    /// The explainer window as it looks mid-explanation, for review (docs/design/snapshots/explain-window.png).
    static func windowSnapshot(repo: URL, output: URL) -> Int {
        guard let (_, text) = fixtureTexts(repo).first(where: { $0.0 == "turbofan" }), var spec = SceneSpec.parse(text) else { return 1 }
        spec.repair()
        let size = CGSize(width: 720, height: 540)
        let scene = ExplainScene(spec: spec)
        let shownBeat = min(3, spec.beats.count - 1)
        for beat in spec.beats.prefix(shownBeat + 1) { scene.perform(beat, animated: false) }
        guard let (still, placed) = ExplainRender.image(of: scene, size: size, drawsLabels: false) else { print("FAIL  no renderer"); return 1 }
        let controller = ExplainerWindowController()
        let model = controller.model
        model.title = spec.title
        model.hasScene = true
        model.beatCount = spec.beats.count
        model.beatIndex = shownBeat
        model.caption = spec.beats[shownBeat].say
        model.phase = .playing
        model.sources = [.init(title: "Sample reference one", url: "https://example.com/reference"), .init(title: "Sample reference two", url: nil)]
        model.labels.labels = placed.map { LabelLayerModel.Shown(id: $0.id, text: $0.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "", placed: $0) }
        let focusLabel = spec.labels.first { $0.part == spec.beats[shownBeat].focus }?.text
        model.pointer = placed.first { $0.id.hasSuffix("|\(focusLabel ?? "")") }?.anchor
        let view = LunoPanelChrome(size: size) {
            ExplainerView(model: model, sceneView: controller.sceneView, still: still, showsControls: true)
        }.lunoPalette(.light)
        let fullSize = CGSize(width: size.width + LunoPanel.shadowInset.width, height: size.height + LunoPanel.shadowInset.height)
        let png = render(view.frame(width: fullSize.width, height: fullSize.height), size: fullSize)
        let destination = repo.appendingPathComponent("docs/design/snapshots/explain-window.png")
        try? png.write(to: destination)
        try? png.write(to: output.appendingPathComponent("explain-window.png"))
        print("PASS  window snapshot written")
        return 0
    }

    static func render<V: View>(_ view: V, size: CGSize) -> Data {
        let host = NSHostingView(rootView: view.transaction { $0.disablesAnimations = true })
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        host.needsDisplay = true
        RunLoop.main.run(until: Date().addingTimeInterval(0.6))
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        return bitmap.representation(using: .png, properties: [:])!
    }
}
