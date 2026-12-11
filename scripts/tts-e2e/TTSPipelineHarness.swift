// A simulated release drives the production brain, sentence queue, relay,
// Core Audio playback and latency log. No app launch or permissions required.
import Foundation

@main
struct TTSPipelineHarness {
    static func require(_ condition: Bool, _ message: String) {
        guard condition else { print("FAIL  \(message)"); exit(1) }
    }

    static func wait(seconds: Int = 6, for condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(seconds)
        while !condition() {
            require(ContinuousClock.now < deadline, "timed out waiting for playback")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    static func main() async throws {
        let environment = ProcessInfo.processInfo.environment
        let client = BackendClient(baseURL: URL(string: environment["LUNO_E2E_BASE_URL"]!)!)
        client.accessTokenProvider = { _ in environment["LUNO_E2E_ACCESS_TOKEN"]! }
        let audio = AVAudioEngineSpeechAudioOutput()
        let sarvam = SarvamTTSPlayer(backendClient: client, audioOutput: audio,
                                    phraseCache: SarvamPhraseCache(cacheDirectoryURL: nil))
        sarvam.canAuthenticate = { true }
        var settings = SarvamVoiceSettings(model: .bulbulV3, bulbulV2Speaker: "anushka", bulbulV3Speaker: "priya")
        sarvam.voiceSettingsDidChange(settings)
        let output = LunoSpeechOutput(sarvam: sarvam)
        sarvam.warmUp()
        try await wait { sarvam.connectionState == .ready }

        var chunker = SpeechSentenceChunker()
        require(chunker.append("OK.") == ["OK."], "emit a short first sentence immediately")
        require(chunker.append(" प्रेस [Enter]। [PO") == ["प्रेस [Enter]।"], "preserve a bracketed key name")
        require(chunker.append("INT:12,34:button:screen1]").isEmpty && chunker.finish().isEmpty, "strip split pointing tag")

        require(chunker.append("It costs 2.").isEmpty && chunker.append("50.") == [], "hold ambiguous decimal at token end")
        require(chunker.finish() == ["It costs 2.50."], "flush numeric sentence at end of stream")
        require(SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: "or-IN") == "od-IN", "map Odia")
        require(SarvamVoiceCatalog.ttsLanguageCode(forSpokenLanguageCode: "fr-FR") == nil, "use native voice for unsupported language")

        let timer = LunoTurnTimer()
        timer.mark(.hotkeyReleased)
        sarvam.playGotItSound()
        // Allow time for a transcript and screen capture without touching the microphone or desktop.
        try await Task.sleep(for: .milliseconds(150))
        var finished = false
        var brainComplete = false
        var firstSentence: String?
        output.begin(languageCode: "hi-IN") { engine in
            require(engine == "Bulbul v3" && !brainComplete, "answer should play while brain is still streaming")
            timer.mark(.firstAudio)
        } onFinished: { finished = true }
        let router = LunoBrainRouter(providersInPriorityOrder: [StubBrainProvider()])
        _ = try await router.streamReply(for: LunoBrainRequest(userTranscript: "hello", screenCaptures: [], conversationHistory: [], replyLanguageCode: "hi-IN")) { token in
            for sentence in chunker.append(token) {
                if firstSentence == nil { firstSentence = sentence }
                output.enqueue(sentence)
            }
        }
        brainComplete = true
        chunker.finish().forEach { output.enqueue($0) }
        output.finishText()
        try await wait { finished }
        let elapsed = LatencyLog.shared.turns.first?.keyUpToFirstAudioMilliseconds
        require(elapsed != nil && elapsed! < 1000, "first answer audio within one second")
        print("PASS  simulated release → first answer playback \(elapsed!) ms, before brain completion")

        finished = false
        output.begin(languageCode: "hi-IN", onFirstAudio: { require($0 == "Bulbul v3", "cached voice") }, onFinished: { finished = true })
        output.enqueue(firstSentence!)
        output.finishText()
        try await wait { finished }

        var interruptedAudioStarted = false
        output.begin(languageCode: "hi-IN", onFirstAudio: { _ in interruptedAudioStarted = true }, onFinished: {
            require(false, "cancelled reply must never finish the replacement turn")
        })
        output.enqueue("Interrupt me.")
        output.enqueue("Queued speech.")
        output.finishText()
        try await wait { interruptedAudioStarted }
        let pressed = ContinuousClock.now
        output.stopSpeaking()
        let stopTime = pressed.duration(to: .now)
        require(!audio.isPlayingReply && !output.isSpeaking && stopTime < .milliseconds(100), "synchronously stop the playback node and flush queued speech")
        try await wait { sarvam.connectionState == .ready }
        print("PASS  playback node stopped in \(stopTime), queued speech discarded and in-flight socket replaced")

        settings.model = .bulbulV2
        sarvam.voiceSettingsDidChange(settings)
        finished = false
        // Sarvam is the only voice: a rejected reply is asked of Sarvam twice more, then finishes silent.
        var otherVoiceStarts = 0
        var sentenceStarted = false
        output.begin(languageCode: "hi-IN", onFirstAudio: { _ in otherVoiceStarts += 1 }, onFinished: { finished = true })
        output.enqueue("नमस्ते।", onStart: { sentenceStarted = true })
        output.finishText()
        try await wait(seconds: 20) { finished }
        require(otherVoiceStarts == 0, "a rejected Sarvam reply must never be spoken by another voice")
        require(sentenceStarted, "a silent sentence still starts its actions at reading pace")
        print("PASS  rejected Sarvam reply retried twice, then finished silent: no other voice")
        // A provider can complete a flush without yielding playable samples.
        // Preserve the missing sentence for fallback and skip already-heard audio.
        settings.model = .bulbulV3
        sarvam.voiceSettingsDidChange(settings)
        var cachedPlaybackStarted = false
        var replay: [String]?
        sarvam.beginReply(ttsLanguageCode: "hi-IN", callbacks: .init(
            onFirstAudio: { cachedPlaybackStarted = true },
            onFailure: { sentences, _ in replay = sentences.map(\.text) },
            onFinished: { require(false, "empty provider audio must trigger fallback") }
        ))
        sarvam.enqueueSentence(firstSentence!)
        try await wait { cachedPlaybackStarted }
        try await Task.sleep(for: .milliseconds(400))
        sarvam.enqueueSentence("Missing audio.")
        sarvam.finishReply()
        try await wait { replay != nil }
        require(replay == ["Missing audio."], "only the unfinished sentence should be handed to fallback")
        print("PASS  empty final after a played sentence preserved the unfinished text for fallback")
        // A socket that stops answering (seen live after a long idle while the brain wrote) gets one fresh
        // socket before any failure is reported, so the reply stays in the Sarvam voice.
        var stallFinished = false
        var stallFailed = false
        var stallAudio = false
        sarvam.beginReply(ttsLanguageCode: "hi-IN", callbacks: .init(
            onFirstAudio: { stallAudio = true },
            onFailure: { _, _ in stallFailed = true },
            onFinished: { stallFinished = true }
        ))
        sarvam.enqueueSentence("Stall once.")
        sarvam.finishReply()
        try await wait { stallFinished || stallFailed }
        require(stallFinished && !stallFailed && stallAudio, "a stalled socket should be retried once and finish in the Sarvam voice")
        print("PASS  a socket that stopped answering was replaced and the sentence played in the Sarvam voice")
        sarvam.disconnect()
    }
}
