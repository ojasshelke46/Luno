// Speaks one streamed reply with Sarvam: the only voice Luno has.
// When Sarvam can't speak (signed out, offline, a failure that two retries
// don't fix), Luno stays silent rather than switch voices: each sentence's
// onStart still runs at reading pace, so explanations, walkthroughs and
// cards move on with their words on screen.
import Foundation

@MainActor
final class LunoSpeechOutput {
    let sarvam: SarvamTTSPlayer
    private let silent = SilentReadingClock()
    private var isSilent = false
    private var languageCode: String?
    private var onFirstAudio: ((String) -> Void)?
    private var onFinished: (() -> Void)?
    private var textFinished = false
    private var pace: Double = 1
    private var retriesLeft = 0
    private var retryTask: Task<Void, Never>?
    /// While a retry waits for Sarvam's received audio to finish, sentences wait here.
    private var waitingForRetry: [(text: String, onStart: (() -> Void)?)]?
    static let retries = 2

    init(sarvam: SarvamTTSPlayer) {
        self.sarvam = sarvam
    }

    var isSpeaking: Bool { onFinished != nil }
    /// Bumped by every `begin`, so a caller can tell its reply was replaced by another.
    private(set) var replyID = 0
    var displayName: String {
        if isSilent && isSpeaking || sarvam.unavailabilityReason() != nil { return "silent (Sarvam unavailable)" }
        return sarvam.voiceSettings.model.displayName
    }

    /// `pace` below 1 slows this reply only ("slower" in teaching mode).
    func begin(languageCode: String?, pace: Double = 1, onFirstAudio: @escaping (String) -> Void, onFinished: @escaping () -> Void) {
        stopSpeaking()
        replyID += 1
        self.languageCode = languageCode
        self.pace = pace
        self.onFirstAudio = onFirstAudio
        self.onFinished = onFinished
        textFinished = false
        retriesLeft = Self.retries
        silent.onDrained = { [weak self] in self?.finishSilentIfDrained() }
        let sarvamLanguage = SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: languageCode)
        if sarvamLanguage == nil || sarvam.unavailabilityReason() != nil {
            LunoLog.note(LunoLog.controller, "voice", "Sarvam can't speak this reply (\(sarvamLanguage == nil ? "language" : sarvam.unavailabilityReason() ?? "")); staying silent")
            isSilent = true
            return
        }
        isSilent = false
        beginSarvam()
    }

    private func beginSarvam() {
        guard let sarvamLanguage = SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: languageCode) else { return }
        sarvam.beginReply(ttsLanguageCode: sarvamLanguage, pace: pace, callbacks: .init(
            onFirstAudio: { [weak self] in
                guard let self else { return }
                reportFirstAudio(sarvam.activeModelName)
            },
            onFailure: { [weak self] sentences, _ in self?.sarvamFailed(sentences.map { ($0.text, $0.onStart) }) },
            onFinished: { [weak self] in self?.complete() }
        ))
    }

    /// Sarvam failed part way: once its received audio has been heard, the rest goes to Sarvam again
    /// (twice at most), and only then is the rest silent. Never another voice.
    private func sarvamFailed(_ sentences: [(text: String, onStart: (() -> Void)?)]) {
        waitingForRetry = sentences
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(20)
            while let self, self.sarvam.isPlayingAudio, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
            }
            guard let self, !Task.isCancelled, let waiting = self.waitingForRetry else { return }
            self.waitingForRetry = nil
            self.retryTask = nil
            if self.retriesLeft > 0, self.sarvam.canRetry {
                self.retriesLeft -= 1
                LunoLog.note(LunoLog.controller, "voice", "Sarvam failed; retrying \(waiting.count) sentence(s) on Sarvam (\(Self.retries - self.retriesLeft) of \(Self.retries))")
                self.beginSarvam()
                for sentence in waiting { self.sarvam.enqueueSentence(sentence.text, onStart: sentence.onStart) }
                if self.textFinished { self.sarvam.finishReply() }
            } else {
                LunoLog.note(LunoLog.controller, "voice", "Sarvam failed after \(Self.retries) retries; the rest is silent")
                self.isSilent = true
                for sentence in waiting { self.silent.enqueue(sentence.text, pace: self.pace, onStart: sentence.onStart) }
                self.finishSilentIfDrained()
            }
        }
    }

    /// `onStart` runs when this sentence becomes audible (or, when silent, when it would have).
    func enqueue(_ sentence: String, onStart: (() -> Void)? = nil) {
        guard isSpeaking else { return }
        if waitingForRetry != nil {
            waitingForRetry?.append((sentence, onStart))
        } else if isSilent {
            silent.enqueue(sentence, pace: pace, onStart: onStart)
        } else {
            sarvam.enqueueSentence(sentence, onStart: onStart)
        }
    }

    func finishText() {
        textFinished = true
        if waitingForRetry != nil { return }
        if isSilent { finishSilentIfDrained() } else { sarvam.finishReply() }
    }

    func stopSpeaking() {
        retryTask?.cancel()
        retryTask = nil
        waitingForRetry = nil
        onFirstAudio = nil
        onFinished = nil
        sarvam.stopImmediately()
        silent.stop()
    }

    private func reportFirstAudio(_ engine: String) {
        let callback = onFirstAudio
        onFirstAudio = nil
        callback?(engine)
    }

    private func finishSilentIfDrained() {
        if isSilent && textFinished && silent.isEmpty && waitingForRetry == nil { complete() }
    }

    private func complete() {
        let callback = onFinished
        onFinished = nil
        onFirstAudio = nil
        callback?()
    }
}

/// No voice: each sentence "starts" in turn and lasts as long as it takes to read.
@MainActor
final class SilentReadingClock {
    private var queue: [(text: String, pace: Double, onStart: (() -> Void)?)] = []
    private var task: Task<Void, Never>?
    var onDrained: (() -> Void)?
    var isEmpty: Bool { queue.isEmpty && task == nil }
    static let wordsPerSecond = 2.6

    static func seconds(for text: String, pace: Double) -> Double {
        max(1.2, Double(text.split(whereSeparator: \.isWhitespace).count) / wordsPerSecond) / max(pace, 0.25)
    }

    func enqueue(_ text: String, pace: Double, onStart: (() -> Void)?) {
        queue.append((text, pace, onStart))
        guard task == nil else { return }
        task = Task { [weak self] in
            while let self, !Task.isCancelled, !self.queue.isEmpty {
                let next = self.queue.removeFirst()
                next.onStart?()
                try? await Task.sleep(for: .seconds(Self.seconds(for: next.text, pace: next.pace)))
            }
            guard let self, !Task.isCancelled else { return }
            self.task = nil
            self.onDrained?()
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        queue = []
    }
}
