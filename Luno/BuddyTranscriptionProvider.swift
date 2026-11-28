//
//  BuddyTranscriptionProvider.swift
//  Luno
//
//  Shared protocol surface for voice transcription backends.
//
//  Threading: everything here runs on the main actor EXCEPT audio delivery.
//  AVAudioEngine calls its microphone tap on a realtime audio thread, so
//  audio goes to a separate `BuddyAudioBufferReceiver`, which is nonisolated,
//  thread-safe and must never block or touch main-actor state.
//

import AVFoundation
import Foundation

/// Receives microphone buffers on the realtime audio thread.
nonisolated protocol BuddyAudioBufferReceiver: AnyObject, Sendable {
    func receiveAudioBuffer(_ audioBuffer: AVAudioPCMBuffer)
}

protocol BuddyStreamingTranscriptionSession: AnyObject {
    /// How long the dictation manager waits after key-up for a final
    /// transcript before finishing with the latest partial text.
    var finalTranscriptFallbackDelaySeconds: TimeInterval { get }

    /// Where the microphone tap sends audio (called on the audio thread).
    var audioBufferReceiver: any BuddyAudioBufferReceiver { get }

    func requestFinalTranscript()
    func cancel()
}

protocol BuddyTranscriptionProvider {
    var displayName: String { get }
    var requiresSpeechRecognitionPermission: Bool { get }
    var isConfigured: Bool { get }
    var unavailableExplanation: String? { get }

    /// Must return quickly: the audio engine starts only after this returns,
    /// so a provider that needs a network connection should buffer audio
    /// until it is ready rather than waiting here.
    func startStreamingSession(
        keyterms: [String],
        onTranscriptUpdate: @escaping (String) -> Void,
        onFinalTranscriptReady: @escaping (String) -> Void,
        onError: @escaping (Error) -> Void
    ) async throws -> any BuddyStreamingTranscriptionSession
}

/// Copies a PCM buffer. Used to keep audio for replay into the fallback
/// recognizer if the primary one fails mid-utterance.
nonisolated func copyAudioBuffer(_ sourceBuffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
    guard let copiedBuffer = AVAudioPCMBuffer(pcmFormat: sourceBuffer.format, frameCapacity: sourceBuffer.frameLength) else {
        return nil
    }
    copiedBuffer.frameLength = sourceBuffer.frameLength

    let sourceAudioBuffers = UnsafeMutableAudioBufferListPointer(sourceBuffer.mutableAudioBufferList)
    let copiedAudioBuffers = UnsafeMutableAudioBufferListPointer(copiedBuffer.mutableAudioBufferList)
    for (sourceAudioBuffer, copiedAudioBuffer) in zip(sourceAudioBuffers, copiedAudioBuffers) {
        guard let sourceBytes = sourceAudioBuffer.mData, let destinationBytes = copiedAudioBuffer.mData else { continue }
        memcpy(destinationBytes, sourceBytes, Int(min(sourceAudioBuffer.mDataByteSize, copiedAudioBuffer.mDataByteSize)))
    }
    return copiedBuffer
}
