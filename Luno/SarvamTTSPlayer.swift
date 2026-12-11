//
//  SarvamTTSPlayer.swift
//  Luno
//
//  Luno's voice: Sarvam Bulbul streaming text-to-speech through the Worker's
//  WS /tts relay (the Sarvam key stays on the Worker).
//
//  Latency design:
//  - One WebSocket is kept warm (pinged every 20 s; Sarvam closes sockets
//    idle for 60 s, which reconnects immediately while the warm window lasts).
//  - Each finished sentence is sent as text + flush the moment the brain
//    produces it; its audio (raw 24 kHz PCM16) is played as it streams in.
//    Sarvam sends a "final" event after each flush, marking the sentence end.
//  - Sentences always play in order. A cached sentence never jumps ahead of
//    one that is still streaming.
//  - Short phrases are cached (memory + disk) so repeats cost no credits.
//
//  Barge-in: Sarvam has no cancel message, so stopping mid-reply silences the
//  audio, closes the socket (its queued audio would otherwise keep arriving)
//  and opens a fresh warm one straight away.
//
//  Failure (socket drop, Sarvam error, no first audio within 2 s): the reply's
//  unplayed sentences are handed to the fallback voice via `onFailure`.
//

import Foundation
import os

// MARK: - Phrase cache

@MainActor
final class SarvamPhraseCache {
    private var memoryCache: [String: Data] = [:]
    private var memoryCacheOrder: [String] = []
    private let maximumMemoryEntries = 120
    private let maximumDiskEntries = 400
    private let diskWriteQueue = DispatchQueue(label: "in.luno.tts-phrase-cache", qos: .utility)
    private let cacheDirectoryURL: URL?

    init(cacheDirectoryURL: URL? = SarvamPhraseCache.defaultCacheDirectoryURL()) {
        self.cacheDirectoryURL = cacheDirectoryURL
        if let cacheDirectoryURL {
            try? FileManager.default.createDirectory(at: cacheDirectoryURL, withIntermediateDirectories: true)
        }
    }

    static func defaultCacheDirectoryURL() -> URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("in.luno.app/sarvam-tts-phrases", isDirectory: true)
    }

    func audio(forKey cacheKey: String) -> Data? {
        if let cachedAudio = memoryCache[cacheKey] { return cachedAudio }
        guard let fileURL = cacheDirectoryURL?.appendingPathComponent("\(cacheKey).pcm"),
              let diskAudio = try? Data(contentsOf: fileURL) else {
            return nil
        }
        rememberInMemory(diskAudio, forKey: cacheKey)
        return diskAudio
    }

    func store(_ pcm16AudioData: Data, forKey cacheKey: String) {
        rememberInMemory(pcm16AudioData, forKey: cacheKey)
        guard let cacheDirectoryURL else { return }
        let fileURL = cacheDirectoryURL.appendingPathComponent("\(cacheKey).pcm")
        let maximumDiskEntries = maximumDiskEntries
        diskWriteQueue.async { @Sendable in
            try? pcm16AudioData.write(to: fileURL, options: .atomic)
            Self.pruneDiskCache(in: cacheDirectoryURL, keepingAtMost: maximumDiskEntries)
        }
    }

    private func rememberInMemory(_ pcm16AudioData: Data, forKey cacheKey: String) {
        if memoryCache[cacheKey] == nil { memoryCacheOrder.append(cacheKey) }
        memoryCache[cacheKey] = pcm16AudioData
        while memoryCacheOrder.count > maximumMemoryEntries {
            memoryCache.removeValue(forKey: memoryCacheOrder.removeFirst())
        }
    }

    nonisolated private static func pruneDiskCache(in directoryURL: URL, keepingAtMost maximumEntries: Int) {
        guard let fileURLs = try? FileManager.default.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: [.contentModificationDateKey]
        ), fileURLs.count > maximumEntries else { return }
        let oldestFirst = fileURLs.sorted { leftURL, rightURL in
            let leftDate = (try? leftURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let rightDate = (try? rightURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return leftDate < rightDate
        }
        for staleURL in oldestFirst.prefix(fileURLs.count - maximumEntries) {
            try? FileManager.default.removeItem(at: staleURL)
        }
    }
}

// MARK: - Player

@MainActor
final class SarvamTTSPlayer {
    enum ConnectionState: Equatable {
        case disconnected
        case connecting
        case ready
    }

    struct ReplyCallbacks {
        /// Audio became audible for the first time in this reply.
        var onFirstAudio: () -> Void
        /// Sarvam failed; these sentences (in order) haven't been fully heard.
        var onFailure: (_ unplayedSentences: [UnplayedSentence], _ reason: String) -> Void
        /// Every sentence of the reply has finished playing.
        var onFinished: () -> Void
    }

    /// A sentence handed to the fallback voice, with its start callback (teaching mode).
    struct UnplayedSentence {
        let text: String
        let onStart: (() -> Void)?
    }

    private final class SentenceEntry {
        let text: String
        let cacheKey: String?
        /// Its first audio became audible (teaching mode reveals that sentence's drawings).
        let onStart: (() -> Void)?
        var pcmChunks: [Data] = []
        var isAudioComplete = false
        var nextChunkToSchedule = 0
        var playedChunkCount = 0

        init(text: String, cacheKey: String?, onStart: (() -> Void)?) {
            self.text = text
            self.cacheKey = cacheKey
            self.onStart = onStart
        }

        var isFullyPlayed: Bool { isAudioComplete && playedChunkCount >= pcmChunks.count }
    }

    private final class Reply {
        let ttsLanguageCode: String
        let speaker: String
        let model: SarvamTTSModel
        /// 1 is the user's own voice speed; "slower" replays at less.
        let pace: Double
        let callbacks: ReplyCallbacks
        var entries: [SentenceEntry] = []
        /// Entries sent to Sarvam whose audio hasn't completed, in send order.
        var awaitingNetworkEntries: [SentenceEntry] = []
        var scheduleIndex = 0
        var isTextFinished = false
        var scheduledFirstAudio = false
        var progressTimeoutTask: Task<Void, Never>?
        /// A stalled reply gets one fresh socket before it reports a failure (LunoSpeechOutput then retries Sarvam).
        var retriedOnFreshSocket = false
        /// Failed over; audio already scheduled still plays out and still starts its sentences.
        var handedOver = false

        init(ttsLanguageCode: String, speaker: String, model: SarvamTTSModel, pace: Double, callbacks: ReplyCallbacks) {
            self.ttsLanguageCode = ttsLanguageCode
            self.speaker = speaker
            self.model = model
            self.pace = pace
            self.callbacks = callbacks
        }
    }

    // Configuration
    private(set) var voiceSettings = SarvamVoiceSettings.saved
    var canAuthenticate: () -> Bool = { false }
    var onConnectionStateChange: ((ConnectionState) -> Void)?

    private(set) var connectionState: ConnectionState = .disconnected {
        didSet { if oldValue != connectionState { onConnectionStateChange?(connectionState) } }
    }
    private(set) var lastFailureAt: Date?
    private(set) var lastFailureDescription: String?

    var activeModelName: String { (activeReply?.model ?? voiceSettings.model).displayName }

    func stopGotItSound() { audioOutput.stopGotItSound() }

    func disconnect() {
        reconnectTask?.cancel()
        keepWarmUntil = .distantPast
        tearDownSocket()
        failActiveReply(reason: "signed out or stopped", keepScheduledAudio: false)
    }

    private let backendClient: BackendClient
    private let audioOutput: SpeechAudioOutput
    private let phraseCache: SarvamPhraseCache

    private var webSocketTask: URLSessionWebSocketTask?
    private var connectionGeneration = 0
    private var connectedModel: SarvamTTSModel?
    private var configuredLanguageAndSpeaker: String?
    private var receiveLoopTask: Task<Void, Never>?
    private var keepAlivePingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var keepWarmUntil = Date.distantPast
    private var shouldForceTokenRefreshOnNextConnect = false
    private var activeReply: Reply?
    private var outbox: [String] = []
    private var sendingTask: Task<Void, Never>?

    static let keepWarmDurationSeconds: TimeInterval = 10 * 60
    static let keepAlivePingInterval: Duration = .seconds(20)
    /// No audio this long after a sentence went out: the socket is retried once, then the reply reports a failure.
    /// 2 s fell back too often on slower connections (the relay adds a hop), cutting Sarvam off mid-reply.
    static let firstAudioTimeoutSeconds = 3.0
    /// Sarvam audio already scheduled and not yet heard (a retry waits for it to finish).
    private(set) var playingChunkCount = 0
    var isPlayingAudio: Bool { playingChunkCount > 0 }
    private static let logger = Logger(subsystem: "in.luno.app", category: "sarvam-tts")

    init(backendClient: BackendClient, audioOutput: SpeechAudioOutput, phraseCache: SarvamPhraseCache = SarvamPhraseCache()) {
        self.backendClient = backendClient
        self.audioOutput = audioOutput
        self.phraseCache = phraseCache
    }

    /// Signed in with the backend set up: Sarvam can be asked again after a failure.
    var canRetry: Bool { backendClient.isConfigured && canAuthenticate() }

    /// Why a new reply can't use Sarvam now, or nil if it can.
    func unavailabilityReason() -> String? {
        if !backendClient.isConfigured { return "backend not set up" }
        if !canAuthenticate() { return "signed out" }
        if connectionState != .ready, let lastFailureAt, Date().timeIntervalSince(lastFailureAt) < 20 {
            return lastFailureDescription ?? "Sarvam voice unavailable"
        }
        return nil
    }

    func warmUp() {
        keepWarmUntil = max(keepWarmUntil, Date().addingTimeInterval(Self.keepWarmDurationSeconds))
        audioOutput.prepare()
        connectIfNeeded()
    }

    func playGotItSound() {
        audioOutput.playGotItSound()
    }

    /// The audio this sentence was spoken with at the normal pace in the current voice, if it's still held
    /// (saved explainer videos reuse it so they sound like what the user heard).
    func cachedAudio(for sentenceText: String, ttsLanguageCode: String) -> Data? {
        let voice = voiceSettings.voice(forTTSLanguageCode: ttsLanguageCode)
        if let cacheKey = SarvamPhraseCacheKey.key(for: sentenceText, model: voice.model, speaker: voice.speaker, ttsLanguageCode: ttsLanguageCode),
           let cached = phraseCache.audio(forKey: cacheKey) {
            return cached
        }
        return recentSpeech[Self.recentSpeechKey(sentenceText, model: voice.model, speaker: voice.speaker, ttsLanguageCode: ttsLanguageCode)]
    }

    /// Sentences too long for the phrase cache, kept in memory (newest last) for a while after they're spoken.
    private var recentSpeech: [String: Data] = [:]
    private var recentSpeechOrder: [String] = []
    private var recentSpeechBytes = 0
    /// About eight minutes of 24 kHz speech.
    private static let recentSpeechByteLimit = 24 * 1024 * 1024

    private static func recentSpeechKey(_ text: String, model: SarvamTTSModel, speaker: String, ttsLanguageCode: String) -> String {
        [model.rawValue, speaker, ttsLanguageCode, text.trimmingCharacters(in: .whitespacesAndNewlines)].joined(separator: "|")
    }

    private func rememberRecentSpeech(_ audio: Data, text: String, in reply: Reply) {
        guard reply.pace == 1, !audio.isEmpty else { return }
        let key = Self.recentSpeechKey(text, model: reply.model, speaker: reply.speaker, ttsLanguageCode: reply.ttsLanguageCode)
        if let previous = recentSpeech[key] {
            recentSpeechBytes -= previous.count
            recentSpeechOrder.removeAll { $0 == key }
        }
        recentSpeech[key] = audio
        recentSpeechOrder.append(key)
        recentSpeechBytes += audio.count
        while recentSpeechBytes > Self.recentSpeechByteLimit, !recentSpeechOrder.isEmpty {
            let oldest = recentSpeechOrder.removeFirst()
            recentSpeechBytes -= recentSpeech.removeValue(forKey: oldest)?.count ?? 0
        }
    }

    /// Reconnects if the model changed (the model is part of the socket URL).
    func voiceSettingsDidChange(_ newVoiceSettings: SarvamVoiceSettings) {
        voiceSettings = newVoiceSettings
        lastFailureAt = nil
        if activeReply == nil {
            if let connectedModel, connectedModel != newVoiceSettings.model { tearDownSocket() }
            connectIfNeeded()
        }
    }

    // MARK: Replies

    func beginReply(ttsLanguageCode: String, pace: Double = 1, callbacks: ReplyCallbacks) {
        stopImmediately()
        warmUp()
        let voice = voiceSettings.voice(forTTSLanguageCode: ttsLanguageCode)
        activeReply = Reply(
            ttsLanguageCode: ttsLanguageCode,
            speaker: voice.speaker,
            model: voice.model,
            pace: pace,
            callbacks: callbacks
        )
    }

    func enqueueSentence(_ sentenceText: String, onStart: (() -> Void)? = nil) {
        guard let reply = activeReply else { return }
        // Cached phrases were made at the normal pace.
        let cacheKey = reply.pace == 1 ? SarvamPhraseCacheKey.key(for: sentenceText, model: reply.model, speaker: reply.speaker, ttsLanguageCode: reply.ttsLanguageCode) : nil
        let entry = SentenceEntry(text: sentenceText, cacheKey: cacheKey, onStart: onStart)
        reply.entries.append(entry)

        if let cacheKey, let cachedAudio = phraseCache.audio(forKey: cacheKey) {
            entry.pcmChunks = [cachedAudio]
            entry.isAudioComplete = true
            scheduleReadyAudio(for: reply)
            return
        }

        if connectedModel != nil && connectedModel != reply.model {
            // The socket was opened for a different model: reconnect for this reply.
            tearDownSocket()
        }
        sendForSynthesis(entry, in: reply)
        if reply.progressTimeoutTask == nil { watchForProgress(reply) }
    }

    private func sendForSynthesis(_ entry: SentenceEntry, in reply: Reply) {
        connectIfNeeded()
        let languageAndSpeaker = "\(reply.ttsLanguageCode)|\(reply.speaker)|\(reply.pace)"
        if configuredLanguageAndSpeaker != languageAndSpeaker {
            send(SarvamTTSWireFormat.configMessage(ttsLanguageCode: reply.ttsLanguageCode, speaker: reply.speaker, paceMultiplier: reply.pace))
            configuredLanguageAndSpeaker = languageAndSpeaker
        }
        send(SarvamTTSWireFormat.textMessage(entry.text))
        send(SarvamTTSWireFormat.flushMessage)
        reply.awaitingNetworkEntries.append(entry)
    }

    private func watchForProgress(_ reply: Reply, seconds: Double = SarvamTTSPlayer.firstAudioTimeoutSeconds) {
        reply.progressTimeoutTask?.cancel()
        reply.progressTimeoutTask = nil
        guard !reply.awaitingNetworkEntries.isEmpty else { return }
        reply.progressTimeoutTask = Task { [weak self, weak reply] in
            try? await Task.sleep(for: .seconds(seconds))
            guard let self, let reply, !Task.isCancelled, self.activeReply === reply else { return }
            self.recoverStalledReply(reply)
        }
    }

    /// No audio in time. A socket that sat idle while the brain wrote a long reply can stop answering without
    /// closing: resend what hasn't started on a fresh socket once, before reporting the failure.
    private func recoverStalledReply(_ reply: Reply) {
        let stalled = reply.awaitingNetworkEntries
        guard !reply.retriedOnFreshSocket, !stalled.isEmpty, stalled.allSatisfy({ $0.pcmChunks.isEmpty }) else {
            handleConnectionLost(generation: connectionGeneration, reason: "Sarvam audio timed out", isIdleClose: false)
            return
        }
        reply.retriedOnFreshSocket = true
        Self.logger.notice("Sarvam audio stalled; resending \(stalled.count) sentence(s) on a fresh socket")
        tearDownSocket()
        reply.awaitingNetworkEntries.removeAll()
        for entry in stalled { sendForSynthesis(entry, in: reply) }
        // The new socket needs its handshake too.
        watchForProgress(reply, seconds: Self.firstAudioTimeoutSeconds + 2.5)
    }

    func finishReply() {
        guard let reply = activeReply else { return }
        reply.isTextFinished = true
        finishReplyIfComplete(reply)
    }

    /// Barge-in: silence now, drop the rest of the reply.
    func stopImmediately() {
        audioOutput.stopImmediately()
        playingChunkCount = 0
        guard let reply = activeReply else { return }
        reply.progressTimeoutTask?.cancel()
        activeReply = nil
        if !reply.awaitingNetworkEntries.isEmpty {
            // Sarvam can't cancel queued synthesis; a fresh socket drops it.
            tearDownSocket()
            connectIfNeeded()
        }
    }

    // MARK: Playback ordering

    private func scheduleReadyAudio(for reply: Reply) {
        guard activeReply === reply else { return }
        while reply.scheduleIndex < reply.entries.count {
            let entry = reply.entries[reply.scheduleIndex]
            while entry.nextChunkToSchedule < entry.pcmChunks.count {
                let chunk = entry.pcmChunks[entry.nextChunkToSchedule]
                let startsEntry = entry.nextChunkToSchedule == 0
                entry.nextChunkToSchedule += 1
                var onStarted: (@MainActor @Sendable () -> Void)?
                let startsReply = !reply.scheduledFirstAudio
                if startsReply || (startsEntry && entry.onStart != nil) {
                    reply.scheduledFirstAudio = true
                    // The reply's first audio and each sentence's first audio (teaching mode).
                    onStarted = { [weak self, weak reply, weak entry] in
                        guard let reply, self?.activeReply === reply || reply.handedOver else { return }
                        if startsReply { reply.callbacks.onFirstAudio() }
                        if startsEntry { entry?.onStart?() }
                    }
                }
                playingChunkCount += 1
                let scheduled = audioOutput.schedulePCM16Audio(chunk, onStarted: onStarted) { [weak self, weak reply, weak entry] in
                    guard let self else { return }
                    playingChunkCount = max(playingChunkCount - 1, 0)
                    guard let reply, let entry else { return }
                    entry.playedChunkCount += 1
                    self.finishReplyIfComplete(reply)
                }
                if !scheduled {
                    playingChunkCount = max(playingChunkCount - 1, 0)
                    tearDownSocket()
                    failActiveReply(reason: "could not play Sarvam audio", keepScheduledAudio: false)
                    return
                }
            }
            guard entry.isAudioComplete else { break }
            reply.scheduleIndex += 1
        }
    }

    private func finishReplyIfComplete(_ reply: Reply) {
        guard activeReply === reply, reply.isTextFinished else { return }
        guard reply.entries.allSatisfy(\.isFullyPlayed) else { return }
        reply.progressTimeoutTask?.cancel()
        activeReply = nil
        reply.callbacks.onFinished()
    }

    /// `keepScheduledAudio`: sentences whose audio has all arrived keep playing (no cut mid-word); the rest go
    /// to the retry, which waits for them (`isPlayingAudio`).
    private func failActiveReply(reason: String, keepScheduledAudio: Bool = true) {
        guard let reply = activeReply else { return }
        reply.progressTimeoutTask?.cancel()
        activeReply = nil
        var unplayed = reply.entries.filter { !($0.isAudioComplete && $0.nextChunkToSchedule >= $0.pcmChunks.count) }
        // A sentence whose audio stopped part way is said again in full rather than finished from the middle,
        // so the audio is stopped then and everything not yet heard is handed over.
        if keepScheduledAudio && !unplayed.contains(where: { $0.nextChunkToSchedule > 0 }) {
            reply.handedOver = true
        } else {
            audioOutput.stopImmediately()
            playingChunkCount = 0
            unplayed = reply.entries.filter { !$0.isFullyPlayed }
        }
        let unplayedSentences = unplayed.map { UnplayedSentence(text: $0.text, onStart: $0.onStart) }
        Self.logger.error("Sarvam TTS reply failed: \(reason, privacy: .public)")
        reply.callbacks.onFailure(unplayedSentences, reason)
    }

    // MARK: Server events

    private func handle(_ serverEvent: SarvamTTSServerEvent, generation: Int) {
        guard generation == connectionGeneration else { return }

        switch serverEvent {
        case .audio(let pcm16AudioData):
            guard let reply = activeReply, let entry = reply.awaitingNetworkEntries.first else { return }
            watchForProgress(reply)
            entry.pcmChunks.append(pcm16AudioData)
            scheduleReadyAudio(for: reply)

        case .sentenceAudioComplete:
            guard let reply = activeReply, !reply.awaitingNetworkEntries.isEmpty else { return }
            let entry = reply.awaitingNetworkEntries[0]
            guard !entry.pcmChunks.isEmpty else {
                handleConnectionLost(generation: generation, reason: "Sarvam returned empty audio", isIdleClose: false)
                return
            }
            reply.awaitingNetworkEntries.removeFirst()
            watchForProgress(reply)
            entry.isAudioComplete = true
            let sentenceAudio = entry.pcmChunks.reduce(into: Data()) { $0.append($1) }
            if let cacheKey = entry.cacheKey {
                phraseCache.store(sentenceAudio, forKey: cacheKey)
            } else {
                rememberRecentSpeech(sentenceAudio, text: entry.text, in: reply)
            }
            scheduleReadyAudio(for: reply)
            finishReplyIfComplete(reply)

        case .error(let code, let message):
            handleConnectionLost(generation: generation, reason: "Sarvam TTS \(code): \(message)", isIdleClose: code == 408 && activeReply == nil)

        case .unrecognized:
            break
        }
    }

    // MARK: Connection

    private func send(_ message: String) {
        outbox.append(message)
        drainOutbox()
    }

    private func drainOutbox() {
        guard let webSocketTask, !outbox.isEmpty, sendingTask == nil else { return }
        let generation = connectionGeneration
        sendingTask = Task {
            do {
                while generation == connectionGeneration && !outbox.isEmpty {
                    let message = outbox.removeFirst()
                    try await webSocketTask.send(.string(message))
                }
                if generation == connectionGeneration { sendingTask = nil }
            } catch {
                handleConnectionLost(generation: generation, reason: error.localizedDescription, isIdleClose: false)
            }
        }
    }

    private func connectIfNeeded() {
        guard connectionState == .disconnected, backendClient.isConfigured, canAuthenticate() else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        connectionState = .connecting
        connectionGeneration += 1
        let generation = connectionGeneration
        let model = activeReply?.model ?? voiceSettings.model
        let forceTokenRefresh = shouldForceTokenRefreshOnNextConnect
        shouldForceTokenRefreshOnNextConnect = false
        connectedModel = model
        let connectStartedAt = Date()

        Task {
            do {
                let newWebSocketTask = try await backendClient.openWebSocket(
                    path: "/tts",
                    queryItems: SarvamTTSWireFormat.queryItems(for: model),
                    forceTokenRefresh: forceTokenRefresh
                )
                guard generation == connectionGeneration else {
                    newWebSocketTask.cancel(with: .goingAway, reason: nil)
                    return
                }
                webSocketTask = newWebSocketTask
                drainOutbox()
                startReceiveLoop(on: newWebSocketTask, generation: generation)
                // A WebSocket-level ping's pong proves the handshake finished.
                newWebSocketTask.sendPing(pongReceiveHandler: Self.makePongHandler { [weak self] pingError in
                    guard let self, generation == self.connectionGeneration else { return }
                    if let pingError {
                        self.handleConnectionLost(generation: generation, reason: pingError.localizedDescription, isIdleClose: false)
                    } else {
                        self.connectionState = .ready
                        self.reconnectAttempt = 0
                        self.lastFailureAt = nil
                        self.lastFailureDescription = nil
                        self.startKeepAlivePings(generation: generation)
                        Self.logger.info("Sarvam TTS socket ready in \(Int(Date().timeIntervalSince(connectStartedAt) * 1000))ms (\(model.rawValue, privacy: .public))")
                    }
                })
            } catch {
                handleConnectionLost(generation: generation, reason: error.localizedDescription, isIdleClose: false)
            }
        }
    }

    /// Built outside the main actor: URLSession calls this on its own queue.
    nonisolated private static func makePongHandler(
        _ onPongOnMainActor: @escaping @MainActor @Sendable (Error?) -> Void
    ) -> @Sendable (Error?) -> Void {
        return { pingError in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { onPongOnMainActor(pingError) }
            }
        }
    }

    private func startReceiveLoop(on webSocketTask: URLSessionWebSocketTask, generation: Int) {
        receiveLoopTask?.cancel()
        receiveLoopTask = Task {
            while generation == connectionGeneration {
                do {
                    let message = try await webSocketTask.receive()
                    let messageData: Data
                    switch message {
                    case .string(let messageText): messageData = Data(messageText.utf8)
                    case .data(let binaryData): messageData = binaryData
                    @unknown default: continue
                    }
                    if let serverEvent = SarvamTTSServerEvent.decode(messageData) {
                        handle(serverEvent, generation: generation)
                    }
                } catch {
                    guard generation == connectionGeneration else { return }
                    let handshakeStatusCode = (webSocketTask.response as? HTTPURLResponse)?.statusCode
                    let reason = handshakeStatusCode.map { "handshake HTTP \($0)" } ?? error.localizedDescription
                    handleConnectionLost(generation: generation, reason: reason, isIdleClose: false)
                    return
                }
            }
        }
    }

    private func startKeepAlivePings(generation: Int) {
        keepAlivePingTask?.cancel()
        keepAlivePingTask = Task {
            while generation == connectionGeneration {
                try? await Task.sleep(for: Self.keepAlivePingInterval)
                guard !Task.isCancelled, generation == connectionGeneration else { return }
                if activeReply == nil && Date() >= keepWarmUntil {
                    tearDownSocket()
                    return
                }
                if activeReply?.awaitingNetworkEntries.isEmpty ?? true { send(SarvamTTSWireFormat.pingMessage) }
            }
        }
    }

    private func handleConnectionLost(generation: Int, reason: String, isIdleClose: Bool) {
        guard generation == connectionGeneration else { return }
        if (webSocketTask?.response as? HTTPURLResponse)?.statusCode == 401 {
            shouldForceTokenRefreshOnNextConnect = true
        }
        tearDownSocket()
        if !isIdleClose {
            lastFailureAt = Date()
            lastFailureDescription = reason
        }
        if let reply = activeReply, !reply.awaitingNetworkEntries.isEmpty {
            failActiveReply(reason: reason)
        }
        scheduleReconnect(immediately: isIdleClose)
    }

    private func tearDownSocket() {
        connectionGeneration += 1
        sendingTask?.cancel()
        sendingTask = nil
        outbox.removeAll()
        receiveLoopTask?.cancel()
        keepAlivePingTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        connectedModel = nil
        configuredLanguageAndSpeaker = nil
        connectionState = .disconnected
    }

    private func scheduleReconnect(immediately: Bool) {
        guard Date() < keepWarmUntil, backendClient.isConfigured, canAuthenticate() else { return }
        let delaySeconds = immediately
            ? 0
            : SarvamReconnectBackoff.delaySeconds(forAttempt: reconnectAttempt, randomUnit: Double.random(in: 0...1))
        if !immediately { reconnectAttempt += 1 }
        reconnectTask?.cancel()
        reconnectTask = Task {
            try? await Task.sleep(for: .seconds(delaySeconds))
            guard !Task.isCancelled else { return }
            connectIfNeeded()
        }
    }
}
