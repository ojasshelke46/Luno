//
//  BeatPlayer.swift
//  Luno
//
//  Explain Mode (12L): plays the narration beat by beat. Every beat's
//  sentence is queued on the voice as soon as it's known, so the voice
//  synthesises the next beat while this one plays (the prefetch). A beat's
//  actions run when its sentence becomes audible, so what moves on screen
//  is what is being said. Beats can keep arriving while earlier ones play.
//
//  Pause, previous, next and replay restart the queue from a beat; speed
//  changes the pace from the next restart. With no voice (muted, or a
//  test), beats advance on a reading-pace clock instead.
//

import Foundation

/// The voice a beat player speaks through (`LunoSpeechOutput` in the app).
@MainActor
protocol BeatSpeaking: AnyObject {
    func begin(languageCode: String?, pace: Double, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void)
    func enqueue(_ sentence: String, onStart: (() -> Void)?)
    func finishText()
    func stopSpeaking()
}

extension LunoSpeechOutput: BeatSpeaking {}

@MainActor
final class BeatPlayer {
    enum State: Equatable { case idle, playing, paused, finished }

    private(set) var beats: [SceneSpec.Beat] = []
    private(set) var state: State = .idle
    /// The beat being spoken (or last spoken).
    private(set) var currentIndex: Int = -1
    private(set) var pace: Double = 1
    /// No more beats will arrive.
    private(set) var beatsComplete = false

    /// A beat became audible: run its actions, captions and pointer.
    var onBeat: (Int, SceneSpec.Beat) -> Void = { _, _ in }
    var onStateChange: (State) -> Void = { _ in }

    private let speaker: BeatSpeaking?
    private let languageCode: String?
    /// Beats from `queueStart` up to here are queued on the voice.
    private var queuedUpTo = 0
    /// Bumped on every restart, so callbacks from an old queue are ignored.
    private var generation = 0
    private var clockTask: Task<Void, Never>?

    /// Reading pace for the silent clock, words per second.
    static let silentWordsPerSecond = 2.6
    static let speeds: [Double] = [0.75, 1, 1.25, 1.5]

    init(speaker: BeatSpeaking?, languageCode: String?) {
        self.speaker = speaker
        self.languageCode = languageCode
    }

    // MARK: Beats arriving

    func append(_ beat: SceneSpec.Beat) {
        beats.append(beat)
        guard state == .playing else {
            // A finished queue picks up a late beat.
            if state == .finished && !beatsComplete { play(from: beats.count - 1) }
            return
        }
        if speaker != nil { queueMore() } else if clockTask == nil { advanceSilently(generation: generation) }
    }

    /// The reply is over: no more beats.
    func finishBeats() {
        beatsComplete = true
        guard state == .playing else { return }
        if let speaker { speaker.finishText() } else if clockTask == nil { setState(.finished) }
    }

    // MARK: Controls

    func start() { if state == .idle { play(from: 0) } }

    func play(from index: Int) {
        guard !beats.isEmpty else { setState(.playing); return }
        let start = min(max(index, 0), beats.count - 1)
        stopQueue()
        generation += 1
        let thisGeneration = generation
        currentIndex = start - 1
        queuedUpTo = start
        setState(.playing)
        if let speaker {
            speaker.begin(languageCode: languageCode, pace: pace, onFirstAudio: { _ in }) { [weak self] in
                guard let self, generation == thisGeneration else { return }
                setState(.finished)
            }
            queueMore()
            if beatsComplete { speaker.finishText() }
        } else {
            advanceSilently(generation: thisGeneration)
        }
    }

    func pause() {
        guard state == .playing else { return }
        stopQueue()
        generation += 1
        setState(.paused)
    }

    /// Carries on from the beat that was interrupted.
    func resume() {
        guard state == .paused || state == .finished else { return }
        play(from: state == .finished ? 0 : max(currentIndex, 0))
    }

    func togglePause() { state == .playing ? pause() : resume() }
    func next() { play(from: currentIndex + 1 < beats.count ? currentIndex + 1 : currentIndex) }
    func previous() { play(from: max(currentIndex - 1, 0)) }
    func replay() { play(from: 0) }

    func setSpeed(_ newPace: Double) {
        pace = newPace
        // The voice reads the pace when a reply begins: restart this beat at the new speed.
        if state == .playing { play(from: max(currentIndex, 0)) }
    }

    func stop() {
        stopQueue()
        generation += 1
        setState(.idle)
    }

    // MARK: Queue

    private func queueMore() {
        guard let speaker else { return }
        let thisGeneration = generation
        while queuedUpTo < beats.count {
            let index = queuedUpTo
            speaker.enqueue(beats[index].say) { [weak self] in
                guard let self, generation == thisGeneration else { return }
                begin(beat: index)
            }
            queuedUpTo += 1
        }
    }

    private func begin(beat index: Int) {
        guard beats.indices.contains(index) else { return }
        currentIndex = index
        onBeat(index, beats[index])
    }

    /// Seconds a beat stays up without a voice.
    static func silentDuration(of beat: SceneSpec.Beat, pace: Double) -> Double {
        let words = beat.say.split(whereSeparator: \.isWhitespace).count
        return max(1.6, Double(words) / silentWordsPerSecond) / max(pace, 0.25)
    }

    private func advanceSilently(generation thisGeneration: Int) {
        clockTask?.cancel()
        clockTask = Task { [weak self] in
            while let self, generation == thisGeneration, !Task.isCancelled {
                let index = currentIndex + 1
                guard beats.indices.contains(index) else {
                    clockTask = nil
                    if beatsComplete { setState(.finished) }
                    return
                }
                begin(beat: index)
                try? await Task.sleep(for: .seconds(Self.silentDuration(of: beats[index], pace: pace)))
            }
        }
    }

    private func stopQueue() {
        clockTask?.cancel()
        clockTask = nil
        speaker?.stopSpeaking()
    }

    private func setState(_ newState: State) {
        guard state != newState else { return }
        state = newState
        onStateChange(newState)
    }
}
