//
//  SpeechAudioOutput.swift
//  Luno
//
//  Plays text-to-speech audio. `SarvamTTSPlayer` talks to this protocol so
//  tests can use a silent fake; the app uses `AVAudioEngineSpeechAudioOutput`.
//
//  Also owns the "got it" earcon played the instant the hotkey comes up:
//  an original two-note chime synthesized in code (no audio asset).
//

import AVFoundation
import Foundation

@MainActor
protocol SpeechAudioOutput: AnyObject {
    /// Starts the audio engine ahead of time so the first sentence plays instantly.
    func prepare()
    /// Queues 16-bit mono PCM at `SarvamTTSWireFormat.sampleRate`. `onPlayed`
    /// runs on the main actor when it has finished playing (not if stopped).
    func schedulePCM16Audio(_ pcm16AudioData: Data, onStarted: (@MainActor @Sendable () -> Void)?, onPlayed: @escaping @MainActor @Sendable () -> Void) -> Bool
    /// Barge-in: silence now and drop everything queued.
    func stopImmediately()
    func playGotItSound()
    func stopGotItSound()
}

@MainActor
final class AVAudioEngineSpeechAudioOutput: SpeechAudioOutput {
    private let audioEngine = AVAudioEngine()
    private let speechPlayerNode = AVAudioPlayerNode()
    private let earconPlayerNode = AVAudioPlayerNode()
    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: Double(SarvamTTSWireFormat.sampleRate),
        channels: 1,
        interleaved: false
    ) ?? AVAudioFormat()
    private lazy var gotItSoundBuffer: AVAudioPCMBuffer? = GotItSound.makeBuffer(format: playbackFormat)
    /// Bumped by stopImmediately so completions of dropped buffers are ignored
    /// (AVAudioPlayerNode also calls completions when it is stopped).
    var isPlayingReply: Bool { speechPlayerNode.isPlaying }
    private var playbackGeneration = 0
    private var queuedPacketCount = 0
    private var lastOutputUse = ContinuousClock.now
    private var idleTask: Task<Void, Never>?
    private var configurationChangeObserver: NSObjectProtocol?

    init() {
        audioEngine.attach(speechPlayerNode)
        audioEngine.attach(earconPlayerNode)
        audioEngine.connect(speechPlayerNode, to: audioEngine.mainMixerNode, format: playbackFormat)
        audioEngine.connect(earconPlayerNode, to: audioEngine.mainMixerNode, format: playbackFormat)

        // The engine stops when the output device changes (headphones in/out).
        configurationChangeObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange,
            object: audioEngine,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                if let self, self.idleTask != nil { self.prepare() }
            }
        }
    }

    func prepare() {
        lastOutputUse = .now
        if idleTask == nil {
            // A menu bar app may stay open for days. Release the output device
            // after playback drains, independently of the warm network socket.
            idleTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(30))
                    guard let self, !Task.isCancelled else { return }
                    if queuedPacketCount == 0 && lastOutputUse.duration(to: .now) >= .seconds(30) {
                        speechPlayerNode.stop()
                        earconPlayerNode.stop()
                        audioEngine.stop()
                        idleTask = nil
                        return
                    }
                }
            }
        }
        guard !audioEngine.isRunning else { return }
        do {
            audioEngine.prepare()
            try audioEngine.start()
        } catch {
            print("⚠️ Speech audio engine failed to start: \(error.localizedDescription)")
        }
    }

    func schedulePCM16Audio(_ pcm16AudioData: Data, onStarted: (@MainActor @Sendable () -> Void)?, onPlayed: @escaping @MainActor @Sendable () -> Void) -> Bool {
        prepare()
        guard audioEngine.isRunning, !pcm16AudioData.isEmpty, pcm16AudioData.count.isMultiple(of: 2) else { return false }
        // dataPlayedBack includes output-device latency. Split off the first
        // 5 ms so a large first packet doesn't delay the first-audio mark.
        let prefixBytes = onStarted == nil ? pcm16AudioData.count : min(pcm16AudioData.count, SarvamTTSWireFormat.sampleRate / 200 * 2)
        let leading = pcm16AudioData.prefix(prefixBytes)
        guard let first = Self.makeFloatBuffer(fromPCM16: Data(leading), format: playbackFormat) else { return false }
        let generation = playbackGeneration
        let hasRemainder = prefixBytes < pcm16AudioData.count
        let remainder = hasRemainder ? Self.makeFloatBuffer(fromPCM16: Data(pcm16AudioData.dropFirst(prefixBytes)), format: playbackFormat) : nil
        if hasRemainder && remainder == nil { return false }
        queuedPacketCount += 1
        let completePacket: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, playbackGeneration == generation else { return }
            queuedPacketCount -= 1
            lastOutputUse = .now
            onPlayed()
        }
        speechPlayerNode.scheduleBuffer(first, completionCallbackType: .dataPlayedBack, completionHandler: Self.makeCompletionHandler { [weak self] in
            guard self?.playbackGeneration == generation else { return }
            onStarted?()
            if !hasRemainder { completePacket() }
        })
        if let remainder {
            speechPlayerNode.scheduleBuffer(remainder, completionCallbackType: .dataPlayedBack, completionHandler: Self.makeCompletionHandler(completePacket))
        }
        if !isPlayingReply { speechPlayerNode.play() }
        return true
    }

    func stopGotItSound() { earconPlayerNode.stop() }

    func stopImmediately() {
        playbackGeneration += 1
        queuedPacketCount = 0
        speechPlayerNode.stop()
    }

    func playGotItSound() {
        prepare()
        guard audioEngine.isRunning, let gotItSoundBuffer else { return }
        earconPlayerNode.scheduleBuffer(gotItSoundBuffer, at: nil, options: [.interrupts])
        if !earconPlayerNode.isPlaying {
            earconPlayerNode.play()
        }
    }

    /// Built outside the main actor: AVAudioPlayerNode calls completions on
    /// its audio thread, where a main-actor closure would trap under Swift 6.
    nonisolated private static func makeCompletionHandler(
        _ onPlayedOnMainActor: @escaping @MainActor @Sendable () -> Void
    ) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        return { _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { onPlayedOnMainActor() }
            }
        }
    }

    nonisolated static func makeFloatBuffer(fromPCM16 pcm16AudioData: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleCount = pcm16AudioData.count / 2
        guard sampleCount > 0,
              let floatBuffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(sampleCount)),
              let floatSamples = floatBuffer.floatChannelData?[0] else {
            return nil
        }
        floatBuffer.frameLength = AVAudioFrameCount(sampleCount)
        pcm16AudioData.withUnsafeBytes { rawBuffer in
            for sampleIndex in 0..<sampleCount {
                let littleEndianSample = rawBuffer.loadUnaligned(fromByteOffset: sampleIndex * 2, as: Int16.self)
                floatSamples[sampleIndex] = Float(Int16(littleEndian: littleEndianSample)) / 32_768
            }
        }
        return floatBuffer
    }
}

/// Luno's own "got it" chime: two short rising notes with soft edges,
/// about 130 ms, quiet. Generated here so no audio file ships with the app.
nonisolated enum GotItSound {
    static func makeBuffer(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let notes: [(frequency: Double, startSeconds: Double, durationSeconds: Double)] = [
            (frequency: 784, startSeconds: 0.000, durationSeconds: 0.060), // G5
            (frequency: 1175, startSeconds: 0.050, durationSeconds: 0.080), // D6
        ]
        let totalSeconds = 0.135
        let frameCount = AVAudioFrameCount(totalSeconds * sampleRate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let samples = buffer.floatChannelData?[0] else {
            return nil
        }
        buffer.frameLength = frameCount

        for frameIndex in 0..<Int(frameCount) {
            let time = Double(frameIndex) / sampleRate
            var sampleValue = 0.0
            for note in notes where time >= note.startSeconds && time < note.startSeconds + note.durationSeconds {
                let noteTime = time - note.startSeconds
                // 4 ms attack, exponential decay: a soft "tick", not a beep.
                let attack = min(1, noteTime / 0.004)
                let decay = exp(-noteTime / (note.durationSeconds * 0.35))
                let tone = sin(2 * .pi * note.frequency * noteTime) + 0.25 * sin(4 * .pi * note.frequency * noteTime)
                sampleValue += tone * attack * decay
            }
            samples[frameIndex] = Float(sampleValue * 0.12)
        }
        return buffer
    }
}
