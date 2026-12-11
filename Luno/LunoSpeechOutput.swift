// Routes one streamed reply to Sarvam or the offline system voice.
// Both engines queue sentences and can be interrupted synchronously on key down.
import AVFoundation

@MainActor
final class LunoSpeechOutput {
    let sarvam: SarvamTTSPlayer
    private let system = SystemVoiceSpeechOutput()
    private var usingSystem = false
    private var languageCode: String?
    private var onFirstAudio: ((String) -> Void)?
    private var onFinished: (() -> Void)?
    private var textFinished = false
    private var pace: Double = 1
    /// After Sarvam fails mid-reply, its audio already received plays out first; sentences wait here meanwhile.
    private var waitingForSarvamAudio: [(text: String, onStart: (() -> Void)?)]?
    private var drainWatchTask: Task<Void, Never>?
    /// Test harnesses time real system speech without making a sound.
    var systemVoiceVolume: Float = 1

    init(sarvam: SarvamTTSPlayer) {
        self.sarvam = sarvam
    }

    var isSpeaking: Bool { onFinished != nil }
    /// Bumped by every `begin`, so a caller can tell its reply was replaced by another.
    private(set) var replyID = 0
    var displayName: String {
        if usingSystem && isSpeaking || sarvam.unavailabilityReason() != nil { return "macOS system voice" }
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
        let sarvamLanguage = SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: languageCode)
        usingSystem = sarvamLanguage == nil || sarvam.unavailabilityReason() != nil

        system.onStarted = { [weak self] in self?.reportFirstAudio("macOS system voice") }
        system.onDrained = { [weak self] in self?.finishSystemIfDrained() }
        guard !usingSystem, let sarvamLanguage else { return }
        sarvam.beginReply(ttsLanguageCode: sarvamLanguage, pace: pace, callbacks: .init(
            onFirstAudio: { [weak self] in
                guard let self else { return }
                reportFirstAudio(sarvam.activeModelName)
            },
            onFailure: { [weak self] sentences, _ in
                guard let self else { return }
                usingSystem = true
                waitingForSarvamAudio = []
                for sentence in sentences { enqueue(sentence.text, onStart: sentence.onStart) }
                handOverWhenSarvamIsQuiet()
            },
            onFinished: { [weak self] in self?.complete() }
        ))
    }

    /// `onStart` runs when this sentence becomes audible, on either engine.
    func enqueue(_ sentence: String, onStart: (() -> Void)? = nil) {
        guard isSpeaking else { return }
        if usingSystem, waitingForSarvamAudio != nil {
            waitingForSarvamAudio?.append((sentence, onStart))
        } else if usingSystem {
            system.enqueue(sentence, languageCode: languageCode, pace: pace, volume: systemVoiceVolume, onStart: onStart)
        } else {
            sarvam.enqueueSentence(sentence, onStart: onStart)
        }
    }

    func finishText() {
        textFinished = true
        if usingSystem { finishSystemIfDrained() } else { sarvam.finishReply() }
    }

    func stopSpeaking() {
        drainWatchTask?.cancel()
        drainWatchTask = nil
        waitingForSarvamAudio = nil
        onFirstAudio = nil
        onFinished = nil
        sarvam.stopImmediately()
        system.stop()
    }

    private func reportFirstAudio(_ engine: String) {
        let callback = onFirstAudio
        onFirstAudio = nil
        callback?(engine)
    }

    private func finishSystemIfDrained() {
        if usingSystem && textFinished && system.isEmpty && waitingForSarvamAudio == nil { complete() }
    }

    /// The system voice starts once Sarvam's last received audio has been heard, so the two never overlap
    /// and nothing already arriving is cut off.
    private func handOverWhenSarvamIsQuiet() {
        drainWatchTask?.cancel()
        drainWatchTask = Task { [weak self] in
            let deadline = ContinuousClock.now + .seconds(20)
            while let self, self.sarvam.isPlayingAudio, ContinuousClock.now < deadline, !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(40))
            }
            guard let self, !Task.isCancelled, let waiting = self.waitingForSarvamAudio else { return }
            self.waitingForSarvamAudio = nil
            self.drainWatchTask = nil
            for sentence in waiting {
                self.system.enqueue(sentence.text, languageCode: self.languageCode, pace: self.pace, volume: self.systemVoiceVolume, onStart: sentence.onStart)
            }
            self.finishSystemIfDrained()
        }
    }

    private func complete() {
        let callback = onFinished
        onFinished = nil
        onFirstAudio = nil
        callback?()
    }
}

@MainActor
private final class SystemVoiceSpeechOutput: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    // Retain utterances until playback ends. Late delegate events from a
    // stopped reply cannot affect the replacement reply.
    private var queued: [ObjectIdentifier: (utterance: AVSpeechUtterance, onStart: (() -> Void)?)] = [:]
    var onStarted: (() -> Void)?
    var onDrained: (() -> Void)?
    var isEmpty: Bool { queued.isEmpty }

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func enqueue(_ sentence: String, languageCode: String?, pace: Double = 1, volume: Float = 1, onStart: (() -> Void)? = nil) {
        let utterance = AVSpeechUtterance(string: sentence)
        utterance.volume = volume
        if let languageCode { utterance.voice = AVSpeechSynthesisVoice(language: languageCode) }
        // The synthesizer's rate scale is far from linear: squaring makes 0.75 clearly slower.
        if pace != 1 { utterance.rate = AVSpeechUtteranceDefaultSpeechRate * Float(pace * pace) }
        queued[ObjectIdentifier(utterance)] = (utterance, onStart)
        synthesizer.speak(utterance)
    }

    func stop() {
        queued.removeAll()
        synthesizer.stopSpeaking(at: .immediate)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            guard let entry = queued[identifier] else { return }
            onStarted?()
            entry.onStart?()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        remove(utterance)
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        remove(utterance)
    }

    nonisolated private func remove(_ utterance: AVSpeechUtterance) {
        let identifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            if queued.removeValue(forKey: identifier) != nil && queued.isEmpty { onDrained?() }
        }
    }
}
