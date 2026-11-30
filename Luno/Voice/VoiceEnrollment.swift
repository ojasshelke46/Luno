//
//  VoiceEnrollment.swift
//  Luno
//
//  "Teach Luno your voice": the user reads three sentences (about 30 s in
//  all), Luno makes an on-device voiceprint from them and from then on
//  only passes the user's own voice to speech-to-text. Nothing is uploaded.
//  In Settings → Microphone, and offered once after onboarding.
//

import AVFoundation
import Combine
import SwiftUI

@MainActor
final class VoiceEnrollment: ObservableObject {
    static let sentences = [
        "Hey Luno, what's on my calendar tomorrow morning, and do I have anything after lunch?",
        "Open my notes and read me the last thing I wrote about the college project.",
        "Draw on the screen and explain this diagram to me step by step, slowly.",
    ]
    static let secondsPerSentence = 9.0

    enum Phase: Equatable { case idle, recording(Int), processing, done, failed(String) }

    @Published private(set) var phase: Phase = .idle
    @Published private(set) var recorded: [Int: Double] = [:]
    @Published private(set) var level: CGFloat = 0
    private var clips: [Int: [Float]] = [:]
    private var engine: AVAudioEngine?
    private var collector: SampleCollector?
    private var stopTask: Task<Void, Never>?
    weak var manager: CompanionManager?

    var isComplete: Bool { clips.count == Self.sentences.count }

    func record(_ index: Int) {
        stop()
        let engine = AVAudioEngine()
        // The same microphone and processing as real presses, so the voiceprint matches them.
        MicrophoneDevices.configure(engine, uid: LunoSettings.shared.microphoneDeviceUID, noiseSuppression: LunoSettings.shared.noiseSuppression)
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0 else { phase = .failed("No microphone is available."); return }
        let collector = SampleCollector(format: format) { [weak self] level in
            Task { @MainActor in self?.level = level }
        }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in collector.append(buffer) }
        do { try engine.start() } catch { phase = .failed("The microphone couldn't start."); return }
        self.engine = engine
        self.collector = collector
        phase = .recording(index)
        stopTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.secondsPerSentence))
            guard !Task.isCancelled else { return }
            self?.finishRecording()
        }
    }

    /// "Done" on the sentence being read (or the time ran out).
    func finishRecording() {
        guard case .recording(let index) = phase else { return }
        let samples = collector?.samples() ?? []
        stop()
        let seconds = Double(samples.count) / Double(KaldiFbank.sampleRate)
        guard seconds >= 2 else { phase = .failed("That was too short. Read the whole sentence, then press Done."); return }
        clips[index] = samples
        recorded[index] = seconds
        phase = .idle
        if isComplete { Task { await save() } }
    }

    private func save() async {
        guard let verifier = SpeakerVerifier.shared else { phase = .failed("The voice model isn't available in this build."); return }
        phase = .processing
        let clips = (0..<Self.sentences.count).compactMap { self.clips[$0] }
        let voiceprint = await Task.detached(priority: .userInitiated) { verifier.voiceprint(from: clips) }.value
        guard let voiceprint else { phase = .failed("Luno couldn't hear enough of your voice. Try again somewhere quieter."); return }
        do {
            try manager?.saveVoiceprint(voiceprint)
            phase = .done
            LunoLog.note(LunoLog.controller, "mic", "voiceprint saved from \(voiceprint.sentences) sentences")
        } catch {
            phase = .failed("The voiceprint couldn't be saved.")
        }
    }

    func restart() {
        stop()
        clips.removeAll()
        recorded.removeAll()
        phase = .idle
    }

    func stop() {
        stopTask?.cancel()
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        collector = nil
        level = 0
    }
}

/// Collects 16 kHz mono samples from the microphone tap (audio thread).
nonisolated final class SampleCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var collected: [Float] = []
    private let converter: AVAudioConverter?
    private let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: Double(KaldiFbank.sampleRate), channels: 1, interleaved: false)!
    private let onLevel: @Sendable (CGFloat) -> Void

    init(format: AVAudioFormat, onLevel: @escaping @Sendable (CGFloat) -> Void) {
        converter = AVAudioConverter(from: format, to: target)
        self.onLevel = onLevel
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        guard let converter, let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(buffer.frameLength) * target.sampleRate / buffer.format.sampleRate) + 32) else { return }
        let source = OneShotAudioBufferSource(buffer)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in source.nextBuffer(status: status) }
        guard let channel = output.floatChannelData?[0] else { return }
        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        lock.withLock { collected += samples }
        let rms = sqrt(samples.reduce(0) { $0 + $1 * $1 } / Float(max(samples.count, 1)))
        onLevel(CGFloat(min(1, rms * 12)))
    }

    func samples() -> [Float] { lock.withLock { collected } }
}

/// Settings → Microphone: the three sentences, one at a time.
struct VoiceEnrollmentView: View {
    @ObservedObject var manager: CompanionManager
    @StateObject private var enrollment = VoiceEnrollment()
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack {
                Text("Teach Luno your voice").lunoText(.headline).foregroundStyle(palette.text)
                Spacer()
                if manager.voiceprint != nil && enrollment.phase != .done {
                    LunoChip(title: "Voice saved", systemImage: "checkmark", fill: LunoDS.Colors.lime)
                }
            }
            Text("Read three short sentences (about 30 seconds). Luno keeps a voiceprint on this Mac and then listens only to you: other people and songs nearby are ignored.")
                .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            ForEach(Array(VoiceEnrollment.sentences.enumerated()), id: \.offset) { index, sentence in
                HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                    Image(systemName: enrollment.recorded[index] != nil ? "checkmark.circle.fill" : "\(index + 1).circle")
                        .foregroundStyle(palette.text)
                    Text("\u{201C}\(sentence)\u{201D}").lunoText(.callout).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: LunoDS.Spacing.xs)
                    if enrollment.phase == .recording(index) {
                        LunoButton(title: "Done", kind: .primary, size: .small) { enrollment.finishRecording() }
                    } else {
                        LunoButton(title: enrollment.recorded[index] == nil ? "Read" : "Again", systemImage: "mic.fill", size: .small) { enrollment.record(index) }
                            .disabled(enrollment.phase == .processing)
                    }
                }
            }
            if case .recording = enrollment.phase {
                LunoProgressBar(value: Double(enrollment.level), fill: LunoDS.Colors.researchGreen, height: 10)
            }
            switch enrollment.phase {
            case .processing: Text("Making your voiceprint…").lunoText(.caption).foregroundStyle(palette.secondaryText)
            case .done: Text("Done. Luno now listens only to your voice.").lunoText(.caption).foregroundStyle(palette.text)
            case .failed(let message): Text(message).lunoText(.caption).foregroundStyle(LunoDS.Colors.errorRed)
            default: EmptyView()
            }
            if manager.voiceprint != nil {
                LunoButton(title: "Forget my voice", systemImage: "trash", kind: .danger, size: .small) {
                    manager.forgetVoiceprint()
                    enrollment.restart()
                }
            }
        }
        .onAppear { enrollment.manager = manager }
        .onDisappear { enrollment.stop() }
    }
}
