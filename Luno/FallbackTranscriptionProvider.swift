//
//  FallbackTranscriptionProvider.swift
//  Luno
//
//  Sarvam first, Apple Speech when Sarvam can't be used: signed out,
//  offline, a recent connection failure, or a failure in the middle of a
//  press. For a mid-press failure, every buffer of the press so far is kept
//  and replayed into Apple Speech, so nothing the user said is lost.
//
//  `ListeningStatus` publishes which engine is active and why, for the cursor
//  indicator, the panel and the latency debug panel.
//

import AVFoundation
import Combine
import Foundation
@preconcurrency import Speech

@MainActor
final class ListeningStatus: ObservableObject {
    enum Engine: Equatable {
        case sarvam
        case appleSpeech

        var displayName: String {
            switch self {
            case .sarvam: return "Sarvam"
            case .appleSpeech: return "Apple Speech"
            }
        }
    }

    @Published fileprivate(set) var activeEngine: Engine = .sarvam
    /// Why the fallback is in use; nil while Sarvam is active.
    @Published fileprivate(set) var fallbackReason: String?
    @Published fileprivate(set) var sarvamConnectionState: SarvamRealtimeConnection.State = .disconnected
    /// The language Sarvam detected on the most recent press (e.g. "hi-IN").
    @Published fileprivate(set) var lastDetectedLanguageCode: String?

    var isUsingFallback: Bool { activeEngine == .appleSpeech }

    var summary: String {
        switch activeEngine {
        case .appleSpeech:
            return "Apple Speech (fallback\(fallbackReason.map { ": \($0)" } ?? ""))"
        case .sarvam:
            switch sarvamConnectionState {
            case .ready: return "Sarvam · warm"
            case .connecting: return "Sarvam · connecting"
            case .disconnected: return "Sarvam · idle"
            }
        }
    }
}

final class FallbackTranscriptionProvider: BuddyTranscriptionProvider {
    let displayName = "Sarvam (Apple Speech fallback)"
    /// Sarvam needs no Speech permission; the fallback asks for it only if
    /// it is ever actually used, so a denial never blocks Sarvam users.
    let requiresSpeechRecognitionPermission = false
    let isConfigured = true
    var unavailableExplanation: String? { nil }

    let listeningStatus = ListeningStatus()
    let primaryProvider: SarvamRealtimeTranscriptionProvider
    private let fallbackProvider = AppleSpeechTranscriptionProvider()

    init(primaryProvider: SarvamRealtimeTranscriptionProvider) {
        self.primaryProvider = primaryProvider
        primaryProvider.onLanguageDetected = { [weak listeningStatus] languageCode in
            listeningStatus?.lastDetectedLanguageCode = languageCode
        }
        primaryProvider.connection.onStateChange = { [weak listeningStatus] newState in
            listeningStatus?.sarvamConnectionState = newState
        }
    }

    func warmUpPrimary() {
        primaryProvider.warmUp()
    }

    /// Reconnects Sarvam with the newly chosen SpeechInputMode.
    func speechInputModeDidChange() {
        primaryProvider.connection.reconnectForSettingsChange()
    }

    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession {
        if let unavailabilityReason = primaryProvider.currentUnavailabilityReason() {
            listeningStatus.activeEngine = .appleSpeech
            listeningStatus.fallbackReason = unavailabilityReason
            try await Self.ensureSpeechRecognitionPermission()
            return try await fallbackProvider.startStreamingSession(
                keyterms: keyterms,
                onTranscriptUpdate: onTranscriptUpdate,
                onFinalTranscriptReady: onFinalTranscriptReady,
                onError: onError
            )
        }

        listeningStatus.activeEngine = .sarvam
        listeningStatus.fallbackReason = nil
        let failoverSession = FailoverTranscriptionSession(
            listeningStatus: listeningStatus,
            fallbackProvider: fallbackProvider,
            onTranscriptUpdate: onTranscriptUpdate,
            onFinalTranscriptReady: onFinalTranscriptReady,
            onError: onError
        )
        try await failoverSession.startPrimary(using: primaryProvider, keyterms: keyterms)
        return failoverSession
    }

    static func ensureSpeechRecognitionPermission() async throws {
        switch SFSpeechRecognizer.authorizationStatus() {
        case .authorized:
            return
        case .notDetermined:
            // @Sendable: the Speech framework calls this on a background queue.
            let authorizationStatus = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { @Sendable status in
                    continuation.resume(returning: status)
                }
            }
            if authorizationStatus == .authorized { return }
        default:
            break
        }
        throw AppleSpeechTranscriptionProviderError(
            message: "Sarvam is unavailable and Apple speech recognition isn't allowed. Turn it on in System Settings → Privacy & Security → Speech Recognition."
        )
    }
}

// MARK: - Audio routing with replay

/// Sends microphone audio to whichever recognizer is active, and keeps a
/// copy of the press so far so a failover can replay it.
nonisolated private final class SwitchingAudioBufferReceiver: BuddyAudioBufferReceiver, @unchecked Sendable {
    private let lock = NSLock()
    private var currentReceiver: (any BuddyAudioBufferReceiver)?
    private var recordedBuffersForReplay: [AVAudioPCMBuffer] = []
    private var recordedSeconds: Double = 0
    private var isRecordingForReplay = true
    /// Keep at most this much audio for replay (a very long press).
    private static let maximumReplaySeconds = 90.0

    func setReceiver(_ receiver: any BuddyAudioBufferReceiver) {
        lock.lock()
        defer { lock.unlock() }
        currentReceiver = receiver
    }

    func receiveAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        currentReceiver?.receiveAudioBuffer(audioBuffer)

        guard isRecordingForReplay, let copiedBuffer = copyAudioBuffer(audioBuffer) else { return }
        recordedBuffersForReplay.append(copiedBuffer)
        recordedSeconds += Double(audioBuffer.frameLength) / max(audioBuffer.format.sampleRate, 1)
        while recordedSeconds > Self.maximumReplaySeconds, !recordedBuffersForReplay.isEmpty {
            let droppedBuffer = recordedBuffersForReplay.removeFirst()
            recordedSeconds -= Double(droppedBuffer.frameLength) / max(droppedBuffer.format.sampleRate, 1)
        }
    }

    /// Switches to the fallback and replays everything recorded so far into
    /// it first. Done under the lock so live audio can't jump ahead of the
    /// replayed audio.
    func switchToReceiver(_ newReceiver: any BuddyAudioBufferReceiver) {
        lock.lock()
        defer { lock.unlock() }
        for recordedBuffer in recordedBuffersForReplay {
            newReceiver.receiveAudioBuffer(recordedBuffer)
        }
        recordedBuffersForReplay = []
        recordedSeconds = 0
        isRecordingForReplay = false
        currentReceiver = newReceiver
    }

    func stopRecordingForReplay() {
        lock.lock()
        defer { lock.unlock() }
        isRecordingForReplay = false
        recordedBuffersForReplay = []
        recordedSeconds = 0
    }
}

// MARK: - One press with failover

private final class FailoverTranscriptionSession: BuddyStreamingTranscriptionSession {
    /// Long enough for a replayed Apple Speech pass after a late failover.
    /// Normal Sarvam finals arrive long before this and end the wait early.
    let finalTranscriptFallbackDelaySeconds: TimeInterval = 3.0

    var audioBufferReceiver: any BuddyAudioBufferReceiver { switchingAudioBufferReceiver }
    private let switchingAudioBufferReceiver = SwitchingAudioBufferReceiver()

    private let listeningStatus: ListeningStatus
    private let fallbackProvider: AppleSpeechTranscriptionProvider
    private let onTranscriptUpdate: (String) -> Void
    private let onFinalTranscriptReady: (String) -> Void
    private let onError: (Error) -> Void

    private var activeInnerSession: (any BuddyStreamingTranscriptionSession)?
    private var isUsingFallback = false
    private var hasRequestedFinal = false
    private var hasFinished = false

    init(
        listeningStatus: ListeningStatus,
        fallbackProvider: AppleSpeechTranscriptionProvider,
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) {
        self.listeningStatus = listeningStatus
        self.fallbackProvider = fallbackProvider
        self.onTranscriptUpdate = onTranscriptUpdate
        self.onFinalTranscriptReady = onFinalTranscriptReady
        self.onError = onError
    }

    func startPrimary(using primaryProvider: SarvamRealtimeTranscriptionProvider, keyterms: [String]) async throws {
        let primarySession = try await primaryProvider.startStreamingSession(
            keyterms: keyterms,
            onTranscriptUpdate: { [weak self] transcriptText in
                guard let self, !self.isUsingFallback, !self.hasFinished else { return }
                self.onTranscriptUpdate(transcriptText)
            },
            onFinalTranscriptReady: { [weak self] finalText in
                guard let self, !self.isUsingFallback, !self.hasFinished else { return }
                self.hasFinished = true
                self.switchingAudioBufferReceiver.stopRecordingForReplay()
                self.onFinalTranscriptReady(finalText)
            },
            onError: { [weak self] error in
                guard let self else { return }
                Task { await self.failOverToAppleSpeech(after: error) }
            }
        )
        activeInnerSession = primarySession
        switchingAudioBufferReceiver.setReceiver(primarySession.audioBufferReceiver)
    }

    private func failOverToAppleSpeech(after primaryError: Error) async {
        guard !isUsingFallback, !hasFinished else { return }
        isUsingFallback = true
        listeningStatus.activeEngine = .appleSpeech
        listeningStatus.fallbackReason = primaryError.localizedDescription
        print("🎙️ Sarvam failed mid-press (\(primaryError.localizedDescription)); replaying audio into Apple Speech")

        do {
            try await FallbackTranscriptionProvider.ensureSpeechRecognitionPermission()
            let fallbackSession = try await fallbackProvider.startStreamingSession(
                keyterms: [],
                onTranscriptUpdate: { [weak self] transcriptText in
                    guard let self, !self.hasFinished else { return }
                    self.onTranscriptUpdate(transcriptText)
                },
                onFinalTranscriptReady: { [weak self] finalText in
                    guard let self, !self.hasFinished else { return }
                    self.hasFinished = true
                    self.onFinalTranscriptReady(finalText)
                },
                onError: { [weak self] error in
                    guard let self, !self.hasFinished else { return }
                    self.hasFinished = true
                    self.onError(error)
                }
            )
            guard !hasFinished else {
                fallbackSession.cancel()
                return
            }
            activeInnerSession = fallbackSession
            switchingAudioBufferReceiver.switchToReceiver(fallbackSession.audioBufferReceiver)
            if hasRequestedFinal {
                fallbackSession.requestFinalTranscript()
            }
        } catch {
            guard !hasFinished else { return }
            hasFinished = true
            onError(error)
        }
    }

    func requestFinalTranscript() {
        hasRequestedFinal = true
        activeInnerSession?.requestFinalTranscript()
    }

    func cancel() {
        hasFinished = true
        switchingAudioBufferReceiver.stopRecordingForReplay()
        activeInnerSession?.cancel()
        activeInnerSession = nil
    }
}
