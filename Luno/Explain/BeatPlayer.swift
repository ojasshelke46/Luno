//
//  BeatPlayer.swift
//  Luno
//
//  Explain Mode (12L): plays the narration beat by beat. The beat being
//  spoken and the next one are with the voice, so it synthesises the next
//  beat while this one plays (the prefetch); later beats wait, so the
//  verifier can still correct them. A beat's actions run when its sentence
//  becomes audible, so what moves on screen is what is being said. Beats
//  can keep arriving while earlier ones play.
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
    /// Bumped by every `begin`: a different number means someone else's reply has the voice.
    var replyID: Int { get }
    /// A reply is under way (its `onFinished` hasn't run and it wasn't stopped).
    var isSpeaking: Bool { get }
}

extension BeatSpeaking {
    // Voices that can't tell (test doubles) are trusted to call `onFinished`.
    var replyID: Int { 0 }
    var isSpeaking: Bool { true }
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
    /// Beats before this index are queued on the voice.
    private var queuedUpTo = 0
    private var textFinishedSent = false
    /// The beat being heard, or about to be (queueing runs `lookahead` past it).
    private var anchor = 0
    /// How many beats past the current one are with the voice.
    static let lookahead = 1
    /// Bumped on every restart, so callbacks from an old queue are ignored.
    private var generation = 0
    private var clockTask: Task<Void, Never>?
    private var voiceWatchTask: Task<Void, Never>?
    /// How often the player checks that its reply still has the voice.
    static let voiceWatchInterval: Duration = .milliseconds(400)

    /// Reading pace for the silent clock, words per second.
    nonisolated static let silentWordsPerSecond = 2.6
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
        if speaker != nil { queueMore() } else if clockTask == nil { setState(.finished) }
    }

    /// Changes a beat that hasn't reached the voice yet. False when it's queued or heard already.
    @discardableResult
    func revise(_ index: Int, say: String) -> Bool {
        guard beats.indices.contains(index), index >= queuedUpTo || state == .idle else { return false }
        beats[index].say = say
        return true
    }

    /// A beat added after the reply ended (a correction): played after the rest.
    func appendLate(_ beat: SceneSpec.Beat) {
        beatsComplete = false
        append(beat)
        finishBeats()
    }

    // MARK: Controls

    func start() { if state == .idle { play(from: 0) } }

    func play(from index: Int) {
        // Nothing to say yet (a streamed beat that repair dropped): stay idle so the
        // first real beat starts the voice properly, or finish if none will come.
        guard !beats.isEmpty else {
            if beatsComplete { setState(.finished) }
            return
        }
        let start = min(max(index, 0), beats.count - 1)
        stopQueue()
        generation += 1
        let thisGeneration = generation
        currentIndex = start - 1
        anchor = start
        queuedUpTo = start
        textFinishedSent = false
        setState(.playing)
        if let speaker {
            speaker.begin(languageCode: languageCode, pace: pace, onFirstAudio: { _ in }) { [weak self] in
                guard let self, generation == thisGeneration else { return }
                setState(.finished)
            }
            watchVoice(reply: speaker.replyID, generation: thisGeneration)
            queueMore()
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

    /// New beats on the same scene (an answer about a clicked part): played from the start.
    func replace(with newBeats: [SceneSpec.Beat]) {
        stop()
        beats = newBeats
        beatsComplete = true
        currentIndex = -1
        play(from: 0)
    }

    // MARK: Queue

    private func queueMore() {
        guard let speaker else { return }
        let thisGeneration = generation
        while queuedUpTo < beats.count, queuedUpTo <= anchor + Self.lookahead {
            let index = queuedUpTo
            speaker.enqueue(beats[index].say) { [weak self] in
                guard let self, generation == thisGeneration else { return }
                begin(beat: index)
            }
            queuedUpTo += 1
        }
        if beatsComplete, queuedUpTo == beats.count, !textFinishedSent {
            textFinishedSent = true
            speaker.finishText()
        }
    }

    private func begin(beat index: Int) {
        guard beats.indices.contains(index) else { return }
        currentIndex = index
        anchor = index
        onBeat(index, beats[index])
        // The next beat goes to the voice now, so it's ready when this one ends.
        if speaker != nil { queueMore() }
    }

    /// Seconds a beat stays up without a voice.
    nonisolated static func silentDuration(of beat: SceneSpec.Beat, pace: Double) -> Double {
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
        voiceWatchTask?.cancel()
        voiceWatchTask = nil
        speaker?.stopSpeaking()
    }

    /// Another line (a quiz question, a follow-up, a spoken note) can take the shared voice, and the
    /// replaced reply's `onFinished` never runs. Without this the player would stay "playing", and
    /// Luno would look like it's speaking, forever. The other speech is left alone.
    private func watchVoice(reply: Int, generation thisGeneration: Int) {
        voiceWatchTask?.cancel()
        voiceWatchTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.voiceWatchInterval)
                guard let self, !Task.isCancelled, generation == thisGeneration, state == .playing, let speaker else { return }
                if speaker.replyID != reply || !speaker.isSpeaking {
                    generation += 1
                    voiceWatchTask = nil
                    // All of it was handed to the voice: it's over. Otherwise it was cut short: resumable.
                    setState(textFinishedSent ? .finished : .paused)
                    return
                }
            }
        }
    }

    private func setState(_ newState: State) {
        guard state != newState else { return }
        state = newState
        onStateChange(newState)
    }
}
