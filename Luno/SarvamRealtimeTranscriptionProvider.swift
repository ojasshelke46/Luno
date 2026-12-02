//
//  SarvamRealtimeTranscriptionProvider.swift
//  Luno
//
//  Luno's primary listener: Sarvam realtime speech-to-text, streamed through
//  the Worker's WS /stt relay (the Sarvam key never leaves the Worker).
//
//  Latency design:
//  - One WebSocket is kept warm (opened at launch/sign-in, kept for 10
//    minutes after each use, pinged every 20 s) so key-down doesn't pay for a
//    handshake. Unexpected drops reconnect with exponential backoff; Sarvam's
//    60-second idle close reconnects immediately while the warm window lasts.
//  - The session returns immediately at key-down and buffers audio until the
//    socket is ready, so the first word is never lost.
//  - Audio goes out in ~40 ms PCM16 chunks; at key-up the last partial chunk
//    is flushed at once, then speech_end + flush ask Sarvam to finalize.
//
//  Threading: the connection and session live on the main actor. Audio
//  arrives on the realtime audio thread and goes through
//  `SarvamAudioBufferReceiver` → `SarvamOutbox`, whose single serial queue
//  is the only place messages are sent, which keeps them in order.
//

import AVFoundation
import Foundation
import Network
import os

enum SarvamTranscriptionError: LocalizedError {
    case connectionLost(String)
    case connectTimedOut
    case serverError(code: String, message: String)
    /// Speech went out and nothing came back (Prompt 12I bug 1).
    case stalled
    /// No final after key-up within the wait.
    case noFinal

    var errorDescription: String? {
        switch self {
        case .stalled: return "Sarvam heard nothing back for 3 s of speech."
        case .noFinal: return "Sarvam's final didn't arrive in time."
        case .connectionLost(let reason): return "Sarvam connection lost: \(reason)"
        case .connectTimedOut: return "Sarvam didn't connect in time."
        case .serverError(let code, let message): return "Sarvam error \(code): \(message)"
        }
    }
}

// MARK: - Outbox (any thread → one serial send queue)

nonisolated final class SarvamOutbox: @unchecked Sendable {
    private let sendQueue = DispatchQueue(label: "in.luno.sarvam.outbox", qos: .userInteractive)
    /// Everything below is touched only on `sendQueue`.
    private var attachedWebSocketTask: URLSessionWebSocketTask?
    private var pendingMessages: [String] = []
    private var pendingByteCount = 0
    /// About 45 seconds of base64 audio. Beyond this the oldest is dropped;
    /// the fallback recognizer has a full copy of the audio anyway.
    private static let maximumPendingByteCount = 2_000_000

    /// Called (on the send queue) when a send fails. Set once before use.
    var onSendFailure: (@Sendable (Error) -> Void)?

    func enqueue(_ message: String) {
        sendQueue.async { self.sendOrBuffer(message) }
    }

    /// The socket is ready: send everything buffered, in order, then send directly.
    func attach(_ webSocketTask: URLSessionWebSocketTask) {
        sendQueue.async {
            self.attachedWebSocketTask = webSocketTask
            let messagesToFlush = self.pendingMessages
            self.pendingMessages = []
            self.pendingByteCount = 0
            for message in messagesToFlush {
                self.send(message, on: webSocketTask)
            }
        }
    }

    func detachAndDiscardPending() {
        sendQueue.async {
            self.attachedWebSocketTask = nil
            self.pendingMessages = []
            self.pendingByteCount = 0
        }
    }

    /// Drops messages that are still waiting for a socket (e.g. a press that
    /// was cancelled before the connection opened).
    func discardPending() {
        sendQueue.async {
            self.pendingMessages = []
            self.pendingByteCount = 0
        }
    }

    private func sendOrBuffer(_ message: String) {
        if let attachedWebSocketTask {
            send(message, on: attachedWebSocketTask)
            return
        }
        pendingMessages.append(message)
        pendingByteCount += message.utf8.count
        while pendingByteCount > Self.maximumPendingByteCount, !pendingMessages.isEmpty {
            pendingByteCount -= pendingMessages.removeFirst().utf8.count
        }
    }

    private func send(_ message: String, on webSocketTask: URLSessionWebSocketTask) {
        webSocketTask.send(.string(message)) { [weak self] error in
            if let error { self?.onSendFailure?(error) }
        }
    }
}

// MARK: - Audio receiver (audio thread)

nonisolated final class SarvamAudioBufferReceiver: BuddyAudioBufferReceiver, @unchecked Sendable {
    private let outbox: SarvamOutbox
    /// Only used on the audio thread.
    private let pcm16AudioConverter = BuddyPCM16AudioConverter(targetSampleRate: Double(SarvamRealtimeConnectionParameters.sampleRate))
    private let lock = NSLock()
    private var batchedPCM16AudioData = Data()
    private var isAcceptingAudio = true
    /// Debug (Prompt 12I bug 1): a copy of exactly what's sent, when "Save what Luno hears" is on.
    private let recorder: ListeningDebugRecorder?

    init(outbox: SarvamOutbox, recorder: ListeningDebugRecorder? = nil) {
        self.outbox = outbox
        self.recorder = recorder
    }

    func receiveAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        guard let pcm16AudioData = pcm16AudioConverter.convertToPCM16Data(from: audioBuffer) else { return }

        // Enqueue while holding the lock so audio chunks and the key-up
        // messages can never be reordered.
        lock.lock()
        defer { lock.unlock() }
        guard isAcceptingAudio else { return }
        batchedPCM16AudioData.append(pcm16AudioData)
        if batchedPCM16AudioData.count >= SarvamRealtimeConnectionParameters.audioBatchByteCount {
            recorder?.appendSentAudio(batchedPCM16AudioData)
            outbox.enqueue(SarvamRealtimeClientMessage.audioInput(pcm16AudioData: batchedPCM16AudioData))
            batchedPCM16AudioData = Data()
        }
    }

    /// Key-up: send the last partial chunk immediately, then the end-of-speech
    /// messages, and accept no more audio.
    func finishUtterance() {
        lock.lock()
        defer { lock.unlock() }
        guard isAcceptingAudio else { return }
        isAcceptingAudio = false
        if !batchedPCM16AudioData.isEmpty {
            recorder?.appendSentAudio(batchedPCM16AudioData)
            outbox.enqueue(SarvamRealtimeClientMessage.audioInput(pcm16AudioData: batchedPCM16AudioData))
            batchedPCM16AudioData = Data()
        }
        outbox.enqueue(SarvamRealtimeClientMessage.speechEnd)
        outbox.enqueue(SarvamRealtimeClientMessage.flush)
    }

    func stopAcceptingAudio() {
        lock.lock()
        defer { lock.unlock() }
        isAcceptingAudio = false
        batchedPCM16AudioData = Data()
    }
}

// MARK: - Connection (main actor)

@MainActor
final class SarvamRealtimeConnection {
    enum State: Equatable {
        case disconnected
        case connecting
        case ready
    }

    private(set) var state: State = .disconnected {
        didSet { if oldValue != state { onStateChange?(state) } }
    }
    var onStateChange: ((State) -> Void)?

    let outbox = SarvamOutbox()

    /// Returns false while signed out, so the connection doesn't retry
    /// pointlessly. Set by the provider.
    var canAuthenticate: () -> Bool = { false }

    private(set) var isNetworkAvailable = true
    private(set) var lastFailureAt: Date?
    private(set) var lastFailureDescription: String?
    /// Highest utterance index seen on this socket; a new press ignores
    /// anything at or below it (late events from the previous press).
    private(set) var highestUtteranceIndexSeen = -1

    private let backendClient: BackendClient
    private let networkPathMonitor = NWPathMonitor()
    private var webSocketTask: URLSessionWebSocketTask?
    private var connectionGeneration = 0
    private var receiveLoopTask: Task<Void, Never>?
    private var keepAlivePingTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var reconnectAttempt = 0
    private var keepWarmUntil = Date.distantPast
    private var connectedSpeechInputMode: SpeechInputMode?
    private var connectStartedAt: Date?
    private var lastServerErrorWasInactivityTimeout = false
    private var shouldForceTokenRefreshOnNextConnect = false
    private var isReconnectingForSettingsChange = false
    private weak var activeSession: SarvamRealtimeTranscriptionSession?

    static let keepWarmDurationSeconds: TimeInterval = 10 * 60
    static let keepAlivePingInterval: Duration = .seconds(20)
    private static let logger = Logger(subsystem: "in.luno.app", category: "sarvam")

    init(backendClient: BackendClient) {
        self.backendClient = backendClient

        outbox.onSendFailure = { [weak self] error in
            let failureDescription = error.localizedDescription
            Task { @MainActor in
                guard let self else { return }
                self.handleConnectionLost(generation: self.connectionGeneration, reason: "send failed: \(failureDescription)", isIdleClose: false)
            }
        }

        networkPathMonitor.pathUpdateHandler = { @Sendable [weak self] networkPath in
            let isSatisfied = networkPath.status == .satisfied
            Task { @MainActor in self?.networkAvailabilityChanged(isAvailable: isSatisfied) }
        }
        networkPathMonitor.start(queue: DispatchQueue(label: "in.luno.sarvam.network-path"))
    }

    var isWithinKeepWarmWindow: Bool { Date() < keepWarmUntil }

    /// Opens the connection now and keeps it warm for the next 10 minutes.
    func warmUp() {
        keepWarmUntil = max(keepWarmUntil, Date().addingTimeInterval(Self.keepWarmDurationSeconds))
        connectIfNeeded()
    }

    // MARK: Sessions

    /// Registers the press and returns the utterance index below which events
    /// belong to an earlier press.
    func beginSession(_ session: SarvamRealtimeTranscriptionSession) -> Int {
        activeSession = session
        warmUp()
        return highestUtteranceIndexSeen
    }

    func endSession(_ session: SarvamRealtimeTranscriptionSession) {
        guard activeSession === session else { return }
        activeSession = nil
        if isReconnectingForSettingsChange {
            reconnectForSettingsChange()
        }
    }

    /// Reconnects with the current SpeechInputMode, after any press in flight.
    func reconnectForSettingsChange() {
        guard state != .disconnected || webSocketTask != nil else { return }
        guard connectedSpeechInputMode != SpeechInputMode.savedPreference else { return }
        if activeSession != nil {
            isReconnectingForSettingsChange = true
            return
        }
        isReconnectingForSettingsChange = false
        tearDownSocket()
        connectIfNeeded()
    }

    // MARK: Connecting

    private func connectIfNeeded() {
        guard state == .disconnected else { return }
        guard isNetworkAvailable, backendClient.isConfigured, canAuthenticate() else { return }

        reconnectTask?.cancel()
        reconnectTask = nil
        state = .connecting
        connectionGeneration += 1
        let generation = connectionGeneration
        let speechInputMode = SpeechInputMode.savedPreference
        let forceTokenRefresh = shouldForceTokenRefreshOnNextConnect
        shouldForceTokenRefreshOnNextConnect = false
        connectStartedAt = Date()
        lastServerErrorWasInactivityTimeout = false

        Task {
            do {
                let newWebSocketTask = try await backendClient.openWebSocket(
                    path: "/stt",
                    queryItems: SarvamRealtimeConnectionParameters.queryItems(for: speechInputMode),
                    forceTokenRefresh: forceTokenRefresh
                )
                guard generation == connectionGeneration else {
                    newWebSocketTask.cancel(with: .goingAway, reason: nil)
                    return
                }
                webSocketTask = newWebSocketTask
                connectedSpeechInputMode = speechInputMode
                startReceiveLoop(on: newWebSocketTask, generation: generation)
            } catch {
                handleConnectionLost(generation: generation, reason: error.localizedDescription, isIdleClose: false)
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
                    if let serverEvent = SarvamRealtimeServerEvent.decode(messageData) {
                        handle(serverEvent, generation: generation, webSocketTask: webSocketTask)
                    }
                } catch {
                    guard generation == connectionGeneration else { return }
                    let handshakeStatusCode = (webSocketTask.response as? HTTPURLResponse)?.statusCode
                    if handshakeStatusCode == 401 { shouldForceTokenRefreshOnNextConnect = true }
                    // Sarvam closes idle sockets after 60 s without audio (code 1008).
                    let isIdleClose = lastServerErrorWasInactivityTimeout || webSocketTask.closeCode == .policyViolation
                    let reason = handshakeStatusCode.map { "handshake HTTP \($0)" } ?? error.localizedDescription
                    handleConnectionLost(generation: generation, reason: reason, isIdleClose: isIdleClose)
                    return
                }
            }
        }
    }

    private func handle(_ serverEvent: SarvamRealtimeServerEvent, generation: Int, webSocketTask: URLSessionWebSocketTask) {
        guard generation == connectionGeneration else { return }

        switch serverEvent {
        case .sessionBegan:
            state = .ready
            reconnectAttempt = 0
            lastFailureAt = nil
            lastFailureDescription = nil
            highestUtteranceIndexSeen = -1
            outbox.attach(webSocketTask)
            startKeepAlivePings(generation: generation)
            let connectMilliseconds = connectStartedAt.map { Int(Date().timeIntervalSince($0) * 1000) } ?? -1
            Self.logger.info("Sarvam STT socket ready in \(connectMilliseconds)ms (mode \(self.connectedSpeechInputMode?.rawValue ?? "?", privacy: .public))")

        case .partialTranscript(let utteranceIndex, _, _), .finalTranscript(let utteranceIndex, _, _):
            highestUtteranceIndexSeen = max(highestUtteranceIndexSeen, utteranceIndex)
            activeSession?.handle(serverEvent)

        case .error(let code, let message, let isFatal):
            Self.logger.error("Sarvam error \(code, privacy: .public) fatal=\(isFatal): \(message, privacy: .public)")
            if code == "inactivity_timeout" {
                lastServerErrorWasInactivityTimeout = true
            } else if isFatal {
                activeSession?.connectionFailed(SarvamTranscriptionError.serverError(code: code, message: message))
            }

        case .speechStarted, .speechEnded, .pong, .sessionEnded, .unrecognized:
            break
        }
    }

    private func startKeepAlivePings(generation: Int) {
        keepAlivePingTask?.cancel()
        keepAlivePingTask = Task {
            while generation == connectionGeneration {
                try? await Task.sleep(for: Self.keepAlivePingInterval)
                guard !Task.isCancelled, generation == connectionGeneration else { return }
                if activeSession == nil {
                    outbox.enqueue(SarvamRealtimeClientMessage.ping)
                }
            }
        }
    }

    // MARK: Losing the connection

    private func handleConnectionLost(generation: Int, reason: String, isIdleClose: Bool) {
        guard generation == connectionGeneration else { return }
        tearDownSocket()

        if isIdleClose {
            Self.logger.info("Sarvam closed the idle socket")
        } else {
            lastFailureAt = Date()
            lastFailureDescription = reason
            Self.logger.error("Sarvam STT connection lost: \(reason, privacy: .public)")
        }
        activeSession?.connectionFailed(SarvamTranscriptionError.connectionLost(reason))
        scheduleReconnect(immediately: isIdleClose)
    }

    private func tearDownSocket() {
        connectionGeneration += 1
        receiveLoopTask?.cancel()
        keepAlivePingTask?.cancel()
        webSocketTask?.cancel(with: .goingAway, reason: nil)
        webSocketTask = nil
        outbox.detachAndDiscardPending()
        highestUtteranceIndexSeen = -1
        state = .disconnected
    }

    private func scheduleReconnect(immediately: Bool) {
        guard isWithinKeepWarmWindow || activeSession != nil else { return }
        guard isNetworkAvailable, backendClient.isConfigured, canAuthenticate() else { return }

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

    private func networkAvailabilityChanged(isAvailable: Bool) {
        guard isAvailable != isNetworkAvailable else { return }
        isNetworkAvailable = isAvailable
        if isAvailable {
            reconnectAttempt = 0
            if isWithinKeepWarmWindow { connectIfNeeded() }
        } else {
            handleConnectionLost(generation: connectionGeneration, reason: "network offline", isIdleClose: false)
        }
    }
}

// MARK: - One push-to-talk press (main actor)

final class SarvamRealtimeTranscriptionSession: BuddyStreamingTranscriptionSession {
    /// Max wait for Sarvam's final after key-up before using the last partial.
    let finalTranscriptFallbackDelaySeconds: TimeInterval = 1.5
    /// If the socket isn't ready this long after key-down, fail over.
    static let connectTimeoutSeconds = 2.5

    var audioBufferReceiver: any BuddyAudioBufferReceiver { sarvamAudioBufferReceiver }
    private let sarvamAudioBufferReceiver: SarvamAudioBufferReceiver
    private let connection: SarvamRealtimeConnection
    private let onTranscriptUpdate: (String) -> Void
    private let onFinalTranscriptReady: (String) -> Void
    private let onError: (Error) -> Void
    private let onLanguageDetected: (String) -> Void

    private var transcriptAssembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: -1)
    private var hasEnded = false
    private var connectTimeoutTask: Task<Void, Never>?
    /// Settings → Language, or Auto locked to the first second's language (Prompt 12I bug 1).
    private var languageLock = LanguageLock(chosen: UserDefaults.standard.string(forKey: "spokenLanguage"))
    private var startedAt = Date()
    private let recorder: ListeningDebugRecorder?
    private static var nextDebugID = 0

    init(
        connection: SarvamRealtimeConnection,
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void,
        onLanguageDetected: @escaping (String) -> Void
    ) {
        self.connection = connection
        Self.nextDebugID += 1
        let recorder = ListeningDebugRecorder.isEnabled ? ListeningDebugRecorder(utteranceID: Self.nextDebugID) : nil
        self.recorder = recorder
        self.sarvamAudioBufferReceiver = SarvamAudioBufferReceiver(outbox: connection.outbox, recorder: recorder)
        self.onTranscriptUpdate = onTranscriptUpdate
        self.onFinalTranscriptReady = onFinalTranscriptReady
        self.onError = onError
        self.onLanguageDetected = onLanguageDetected
    }

    func start() {
        let ignoreUtterancesUpToIndex = connection.beginSession(self)
        transcriptAssembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: ignoreUtterancesUpToIndex)
        startedAt = Date()
        recorder?.note("start", language: languageLock.chosen)
        connection.outbox.enqueue(SarvamRealtimeClientMessage.speechStart)

        if connection.state != .ready {
            connectTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(Self.connectTimeoutSeconds))
                guard let self, !Task.isCancelled, !self.hasEnded, self.connection.state != .ready else { return }
                self.connectionFailed(SarvamTranscriptionError.connectTimedOut)
            }
        }
    }

    func handle(_ serverEvent: SarvamRealtimeServerEvent) {
        guard !hasEnded else { return }
        connectTimeoutTask?.cancel()
        // Every partial and final with its time and language: in the debug log, and saved when the toggle is on.
        switch serverEvent {
        case .partialTranscript(let index, let text, let language), .finalTranscript(let index, let text, let language):
            let kind: String = { if case .finalTranscript = serverEvent { return "final" } else { return "partial" } }()
            let milliseconds = Int(Date().timeIntervalSince(startedAt) * 1000)
            LunoLog.note(LunoLog.controller, "listening", "sarvam \(kind) +\(milliseconds) ms · utterance \(index) · \(language ?? "-") · \(text.count) chars", detail: text)
            recorder?.note(kind, text: text, language: language, utteranceIndex: index)
        default: break
        }

        switch transcriptAssembler.ingest(serverEvent) {
        case .ignored:
            return
        case .textUpdated(let assembledText):
            reportDetectedLanguage()
            onTranscriptUpdate(assembledText)
        case .finalTextReady(let finalText):
            reportDetectedLanguage()
            end()
            onFinalTranscriptReady(finalText)
        }
    }

    func requestFinalTranscript() {
        guard !hasEnded else { return }
        transcriptAssembler.requestFinal()
        sarvamAudioBufferReceiver.finishUtterance()
    }

    func cancel() {
        guard !hasEnded else { return }
        if connection.state == .ready {
            // Close the utterance on the server so the next press starts clean.
            sarvamAudioBufferReceiver.finishUtterance()
        } else {
            sarvamAudioBufferReceiver.stopAcceptingAudio()
            connection.outbox.discardPending()
        }
        end()
    }

    /// The connection dropped or never opened; the fallback provider takes over.
    func connectionFailed(_ error: Error) {
        guard !hasEnded else { return }
        sarvamAudioBufferReceiver.stopAcceptingAudio()
        end()
        onError(error)
    }

    private func reportDetectedLanguage() {
        guard let detectedLanguageCode = transcriptAssembler.detectedLanguageCode else { return }
        // The utterance's language is locked after its first second: a late flip doesn't change the reply language.
        let flipsBefore = languageLock.flipsIgnored
        if let language = languageLock.observe(detectedLanguageCode, elapsed: Date().timeIntervalSince(startedAt)) {
            if languageLock.flipsIgnored > flipsBefore {
                LunoLog.note(LunoLog.controller, "listening", "language flip ignored: \(detectedLanguageCode) (locked to \(language))")
                recorder?.note("language_flip_ignored", language: detectedLanguageCode)
            }
            onLanguageDetected(language)
        }
    }

    private func end() {
        hasEnded = true
        connectTimeoutTask?.cancel()
        connection.endSession(self)
        recorder?.note("end", text: transcriptAssembler.assembledText, language: languageLock.locked)
        recorder?.save()
    }
}

// MARK: - Provider

final class SarvamRealtimeTranscriptionProvider: BuddyTranscriptionProvider {
    let displayName = "Sarvam"
    let requiresSpeechRecognitionPermission = false
    var isConfigured: Bool { backendClient.isConfigured }
    var unavailableExplanation: String? { currentUnavailabilityReason() }

    let connection: SarvamRealtimeConnection
    /// Called with Sarvam's detected language code (e.g. "hi-IN").
    var onLanguageDetected: ((String) -> Void)?

    private let backendClient: BackendClient
    private let authManager: AuthManager
    /// After a failure, use the fallback for this long unless the socket recovers.
    private let failureCooldownSeconds: TimeInterval = 20

    init(backendClient: BackendClient, authManager: AuthManager) {
        self.backendClient = backendClient
        self.authManager = authManager
        self.connection = SarvamRealtimeConnection(backendClient: backendClient)
        connection.canAuthenticate = { [weak authManager] in
            if case .signedIn = authManager?.state { return true }
            return false
        }
    }

    /// Why a new press can't use Sarvam right now, or nil if it can.
    func currentUnavailabilityReason() -> String? {
        if !backendClient.isConfigured { return "backend not set up" }
        if case .signedIn = authManager.state {} else { return "signed out" }
        if !connection.isNetworkAvailable { return "offline" }
        if connection.state != .ready,
           let lastFailureAt = connection.lastFailureAt,
           Date().timeIntervalSince(lastFailureAt) < failureCooldownSeconds {
            return connection.lastFailureDescription ?? "Sarvam unavailable"
        }
        return nil
    }

    func warmUp() {
        connection.warmUp()
    }

    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession {
        // keyterms aren't sent: saaras:v3-realtime rejects them.
        let session = SarvamRealtimeTranscriptionSession(
            connection: connection,
            onTranscriptUpdate: onTranscriptUpdate,
            onFinalTranscriptReady: onFinalTranscriptReady,
            onError: onError,
            onLanguageDetected: { [weak self] languageCode in self?.onLanguageDetected?(languageCode) }
        )
        session.start()
        return session
    }
}
