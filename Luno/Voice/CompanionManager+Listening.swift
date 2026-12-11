//
//  CompanionManager+Listening.swift
//  Luno
//
//  Listening only to the user: the voice gate's settings for each press,
//  media paused while the keys are held, the missed-key-up watchdog, and the
//  transcript filter with its "didn't catch that" chip.
//

import AppKit

extension CompanionManager {
    /// Wired once from init.
    func configureListening() {
        buddyDictationManager.voiceGateSettings = { [weak self] in self?.makeVoiceGateSettings() }
        mediaDucker.browser = browserBridge
    }

    func makeVoiceGateSettings() -> VoiceGateSettings {
        let settings = LunoSettings.shared
        var gate = VoiceGateSettings()
        if settings.onlyMyVoice, let voiceprint, SpeakerVerifier.shared != nil {
            gate.voiceprint = voiceprint.embedding
            gate.speakerThreshold = SpeakerVerifier.threshold(sensitivity: settings.speakerSensitivity)
        }
        return gate
    }

    /// Key down: pause what's playing and watch for a lost key-up.
    func listeningBegan(dictating: Bool) {
        mediaRestoreTask?.cancel()
        if LunoSettings.shared.lowerSoundsWhileTalking {
            mediaDucker.pausesPlayers = LunoSettings.shared.pauseMediaWhileTalking
            mediaDucker.duck()
        }
        guard !holdingTalkFromHub else { return }
        let keys = dictating ? HeldKeysWatchdog.keys(for: LunoSettings.shared.dictateShortcut)
                             : HeldKeysWatchdog.keys(for: LunoSettings.shared.talkShortcut)
        heldKeysWatchdog.watch(keys) { [weak self] reason in
            guard let self else { return }
            LunoLog.note(LunoLog.controller, "mic", "closing the microphone: \(reason)")
            self.endPressAfterMissedRelease(dictating: dictating)
        }
    }

    /// Key up: the user is done speaking, so other sounds come straight back.
    func listeningEnded() {
        heldKeysWatchdog.stop()
        mediaRestoreTask?.cancel()
        mediaDucker.restore()
    }

    /// The transcript filter for a finished press. True: act on it.
    func acceptsTranscript(_ transcript: String, dictating: Bool) -> Bool {
        let report = buddyDictationManager.lastVoiceGateReport
        let verdict = TranscriptFilter.verdict(transcript, report: report)
        guard case .reject(let reason) = verdict else { return true }
        // Dictation keeps short text ("ok") on purpose; only noise and other voices are dropped.
        if dictating, reason == .tooShort || reason == .noise { return true }
        LunoLog.note(LunoLog.router, "router", "transcript dropped: \(reason.log)", detail: transcript)
        showNotHeardChip()
        return false
    }

    /// Says how to talk to Luno, in the language last spoken (12L).
    func showNotHeardChip() {
        notHeardChip = ExplainPhrases.notHeard(languageCode: lastSpokenLanguageCode)
        notHeardChipTask?.cancel()
        notHeardChipTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.notHeardChip = nil
        }
    }

    /// Teach Luno your voice: saves the voiceprint and starts using it.
    func saveVoiceprint(_ voiceprint: Voiceprint) throws {
        try voiceprint.save(to: voiceprintURL)
        self.voiceprint = voiceprint
    }

    func forgetVoiceprint() {
        Voiceprint.delete(at: voiceprintURL)
        voiceprint = nil
    }
}
