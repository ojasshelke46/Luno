// End-to-end harness for Luno's Sarvam listening path, compiled together with
// the app's real BackendClient / SarvamRealtimeConnection / session code by
// scripts/test-stt-pipeline.sh and driven by worker/test/stt-relay-e2e.mjs.
//
// It simulates two push-to-talk presses against the local Worker (which
// relays to a mock Sarvam): a cold press that starts before the socket is
// ready, then a warm press on the same socket. Each press streams 1.2 s of
// 48 kHz microphone-format audio at real-time pace, then "releases the key".
// Results are printed as one JSON line per press for the orchestrator.

import AVFoundation
import Foundation

@MainActor
final class PressResult {
    var partialTexts: [String] = []
    var finalText: String?
    var errorDescription: String?
    var detectedLanguageCode: String?
    var keyUpToFinalMilliseconds: Int?
    var keyDownToFirstPartialMilliseconds: Int?
}

@main
struct STTPipelineHarness {
    static func main() async {
        guard let baseURLString = ProcessInfo.processInfo.environment["LUNO_E2E_BASE_URL"],
              let baseURL = URL(string: baseURLString),
              let accessToken = ProcessInfo.processInfo.environment["LUNO_E2E_ACCESS_TOKEN"] else {
            print(#"{"fatal":"LUNO_E2E_BASE_URL and LUNO_E2E_ACCESS_TOKEN are required"}"#)
            exit(2)
        }

        let backendClient = BackendClient(baseURL: baseURL)
        backendClient.accessTokenProvider = { _ in accessToken }
        let connection = SarvamRealtimeConnection(backendClient: backendClient)
        connection.canAuthenticate = { true }

        // Cold press: the session starts while the socket is still connecting.
        await runPress(named: "cold", connection: connection)

        // Let the connection settle, then a warm press on the same socket.
        try? await Task.sleep(for: .milliseconds(300))
        await runPress(named: "warm", connection: connection)

        // The mock kills the socket at the start of the third press: the
        // session must report an error (which is what triggers the Apple
        // Speech fallback in the app) and the connection must come back.
        try? await Task.sleep(for: .milliseconds(200))
        await runPress(named: "dropped", connection: connection)

        let reconnectWaitStartedAt = ContinuousClock.now
        while connection.state != .ready && milliseconds(from: reconnectWaitStartedAt) < 5000 {
            try? await Task.sleep(for: .milliseconds(10))
        }
        print(#"{"press":"reconnect","state":"\#(connection.state)","milliseconds":\#(milliseconds(from: reconnectWaitStartedAt))}"#)

        await runPress(named: "after_reconnect", connection: connection)
        exit(0)
    }

    static func runPress(named pressName: String, connection: SarvamRealtimeConnection) async {
        let pressResult = PressResult()
        let keyDownAt = ContinuousClock.now
        var keyUpAt: ContinuousClock.Instant?
        let connectionStateAtKeyDown = connection.state

        let session = SarvamRealtimeTranscriptionSession(
            connection: connection,
            onTranscriptUpdate: { partialText in
                if pressResult.partialTexts.isEmpty {
                    pressResult.keyDownToFirstPartialMilliseconds = milliseconds(from: keyDownAt)
                }
                pressResult.partialTexts.append(partialText)
            },
            onFinalTranscriptReady: { finalText in
                pressResult.finalText = finalText
                if let keyUpAt { pressResult.keyUpToFinalMilliseconds = milliseconds(from: keyUpAt) }
            },
            onError: { error in pressResult.errorDescription = error.localizedDescription },
            onLanguageDetected: { languageCode in pressResult.detectedLanguageCode = languageCode }
        )
        session.start()

        // 1.2 s of audio as 1024-frame 48 kHz float buffers, like AVAudioEngine's tap.
        let microphoneFormat = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let bufferFrameCount: AVAudioFrameCount = 1024
        let bufferCount = Int((1.2 * 48_000) / Double(bufferFrameCount))
        var samplePhase: Float = 0
        for _ in 0..<bufferCount {
            let audioBuffer = AVAudioPCMBuffer(pcmFormat: microphoneFormat, frameCapacity: bufferFrameCount)!
            audioBuffer.frameLength = bufferFrameCount
            let samples = audioBuffer.floatChannelData![0]
            for sampleIndex in 0..<Int(bufferFrameCount) {
                samples[sampleIndex] = 0.2 * sin(samplePhase)
                samplePhase += 2 * .pi * 220 / 48_000
            }
            session.audioBufferReceiver.receiveAudioBuffer(audioBuffer)
            try? await Task.sleep(for: .milliseconds(21))
        }

        keyUpAt = ContinuousClock.now
        session.requestFinalTranscript()

        let waitStartedAt = ContinuousClock.now
        while pressResult.finalText == nil && pressResult.errorDescription == nil && milliseconds(from: waitStartedAt) < 3000 {
            try? await Task.sleep(for: .milliseconds(2))
        }

        let resultObject: [String: Any?] = [
            "press": pressName,
            "connection_state_at_key_down": "\(connectionStateAtKeyDown)",
            "partials": pressResult.partialTexts,
            "final": pressResult.finalText,
            "language": pressResult.detectedLanguageCode,
            "error": pressResult.errorDescription,
            "key_down_to_first_partial_ms": pressResult.keyDownToFirstPartialMilliseconds,
            "key_up_to_final_ms": pressResult.keyUpToFinalMilliseconds,
        ]
        let jsonData = try! JSONSerialization.data(withJSONObject: resultObject.mapValues { $0 ?? NSNull() })
        print(String(data: jsonData, encoding: .utf8)!)
    }

    static func milliseconds(from instant: ContinuousClock.Instant) -> Int {
        let components = instant.duration(to: .now).components
        return Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
    }
}
