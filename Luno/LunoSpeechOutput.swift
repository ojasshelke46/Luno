//
//  LunoSpeechOutput.swift
//  Luno
//
//  How Luno talks back. The real voice will be Sarvam Bulbul streamed over
//  a WebSocket through our Cloudflare Worker. Until that exists, and later
//  whenever it fails, Luno speaks with the macOS system voice, which works
//  fully offline.
//

import AVFoundation
import Foundation

@MainActor
protocol LunoSpeechOutput: AnyObject {
    var displayName: String { get }
    var isSpeaking: Bool { get }

    /// Starts speaking `text` and returns as soon as audio is audible (or
    /// speech was cancelled), not when it finishes. That return point is
    /// what the latency log records as "speech started".
    func speak(_ text: String) async

    func stopSpeaking()
}

@MainActor
final class SystemVoiceSpeechOutput: NSObject, LunoSpeechOutput {
    let displayName = "macOS system voice"

    private let speechSynthesizer = AVSpeechSynthesizer()

    /// Resumed when the current utterance begins playing, so `speak` can
    /// return at the moment sound starts. Tied to one utterance so a late
    /// callback from a cancelled utterance can't resume a newer one.
    private var pendingSpeechStartContinuation: CheckedContinuation<Void, Never>?
    private var pendingUtteranceIdentifier: ObjectIdentifier?

    override init() {
        super.init()
        speechSynthesizer.delegate = self
    }

    var isSpeaking: Bool {
        speechSynthesizer.isSpeaking
    }

    func speak(_ text: String) async {
        stopSpeaking()

        let utterance = AVSpeechUtterance(string: text)
        await withCheckedContinuation { continuation in
            pendingSpeechStartContinuation = continuation
            pendingUtteranceIdentifier = ObjectIdentifier(utterance)
            speechSynthesizer.speak(utterance)
        }
    }

    func stopSpeaking() {
        if speechSynthesizer.isSpeaking {
            speechSynthesizer.stopSpeaking(at: .immediate)
        }
        resumePendingSpeechStart(forUtteranceIdentifier: pendingUtteranceIdentifier)
    }

    fileprivate func resumePendingSpeechStart(forUtteranceIdentifier utteranceIdentifier: ObjectIdentifier?) {
        guard utteranceIdentifier == pendingUtteranceIdentifier else { return }
        pendingSpeechStartContinuation?.resume()
        pendingSpeechStartContinuation = nil
        pendingUtteranceIdentifier = nil
    }
}

extension SystemVoiceSpeechOutput: AVSpeechSynthesizerDelegate {
    // AVSpeechSynthesizer calls its delegate off the main actor, so each
    // callback hops back to the main actor before touching state.

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        let utteranceIdentifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.resumePendingSpeechStart(forUtteranceIdentifier: utteranceIdentifier)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        let utteranceIdentifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.resumePendingSpeechStart(forUtteranceIdentifier: utteranceIdentifier)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        let utteranceIdentifier = ObjectIdentifier(utterance)
        Task { @MainActor in
            self.resumePendingSpeechStart(forUtteranceIdentifier: utteranceIdentifier)
        }
    }
}
