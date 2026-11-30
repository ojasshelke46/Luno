//
//  ListeningHarness.swift
//  Prompt 12G part 1: only the user's voice gets through. The real VoiceGate,
//  the real speaker model (Core ML), Apple's sound classifier and the
//  transcript filter, fed with mixed recordings: "me" (one macOS voice,
//  enrolled with Luno's three enrollment sentences) asking about the
//  weather, another person talking first, and a song with sung lyrics
//  playing the whole time. Also: the filterbank against torchaudio, room
//  noise, a song alone, another man's voice, the missed-key-up watchdog and
//  the volume duck. Nothing here opens the microphone or changes the Mac's volume.
//
//    scripts/test-voice.sh
//

@preconcurrency import AVFoundation
import Foundation
import Speech

/// Collects what the gate sends on, as positions in the mix.
final class CapturingReceiver: BuddyAudioBufferReceiver, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var forwarded: [Int] = []
    let positions: [String: Int]
    init(positions: [String: Int]) { self.positions = positions }
    static func key(_ buffer: AVAudioPCMBuffer) -> String {
        let channel = buffer.floatChannelData![0]
        return (0..<16).map { String(format: "%.6f", channel[$0 * 37 % Int(buffer.frameLength)]) }.joined(separator: ",")
    }
    func receiveAudioBuffer(_ audioBuffer: AVAudioPCMBuffer) {
        let position = positions[Self.key(audioBuffer)] ?? -1
        lock.withLock { forwarded.append(position) }
    }
}

@main
struct ListeningHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }
    static func info(_ line: String) { print("INFO  \(line)") }

    static let rate = 48_000.0
    static let chunk = 1024

    static func load(_ path: String, rate: Double = rate) -> [Float] {
        let file = try! AVAudioFile(forReading: URL(fileURLWithPath: path))
        let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try! file.read(into: source)
        let target = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let converter = AVAudioConverter(from: file.processingFormat, to: target)!
        let output = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: AVAudioFrameCount(Double(file.length) * rate / file.processingFormat.sampleRate) + 1024)!
        let once = OneShotAudioBufferSource(source)
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in once.nextBuffer(status: status) }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }

    /// A song: chords, a kick and a hi-hat, under the sung lyrics.
    static func backing(seconds: Double) -> [Float] {
        let count = Int(seconds * rate)
        var out = [Float](repeating: 0, count: count)
        let chords: [[Double]] = [[220, 277.2, 329.6], [196, 246.9, 293.7], [174.6, 220, 261.6], [196, 246.9, 329.6]]
        for index in 0..<count {
            let time = Double(index) / rate
            let chord = chords[Int(time / 1.0) % chords.count]
            var value = chord.reduce(0.0) { $0 + sin(2 * .pi * $1 * time) + 0.3 * sin(4 * .pi * $1 * time) } / 6
            let beat = time.truncatingRemainder(dividingBy: 0.5)
            value += 0.8 * sin(2 * .pi * 55 * beat) * exp(-beat * 18)
            value += 0.08 * Double.random(in: -1...1) * exp(-(time + 0.25).truncatingRemainder(dividingBy: 0.5) * 60)
            out[index] = Float(value * 0.35)
        }
        return out
    }

    static func place(_ clip: [Float], at seconds: Double, gain: Float, into mix: inout [Float]) -> Range<Int> {
        let start = Int(seconds * rate)
        for (offset, sample) in clip.enumerated() where start + offset < mix.count { mix[start + offset] += sample * gain }
        return start..<min(start + clip.count, mix.count)
    }

    /// Where a clip actually has voice (not its leading and trailing silence).
    static func voiced(_ clip: [Float], at seconds: Double) -> Range<Int> {
        let threshold: Float = 0.02
        let first = clip.firstIndex { abs($0) > threshold } ?? 0, last = clip.lastIndex { abs($0) > threshold } ?? clip.count
        let start = Int(seconds * rate)
        return (start + first)..<(start + last)
    }

    /// Feeds the mix through a gate in microphone-sized buffers; returns the report and which buffers went through.
    static func run(_ mix: [Float], settings: VoiceGateSettings, verifier: SpeakerVerifier?) -> (VoiceGateReport, [Int], [Float]) {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        var buffers: [(AVAudioPCMBuffer, Int)] = []
        var positions: [String: Int] = [:]
        for start in stride(from: 0, to: mix.count - chunk, by: chunk) {
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(chunk))!
            buffer.frameLength = AVAudioFrameCount(chunk)
            for index in 0..<chunk { buffer.floatChannelData![0][index] = mix[start + index] }
            // An inaudible per-buffer marker (≈ -120 dBFS), so silent buffers stay tellable apart in the bookkeeping.
            buffer.floatChannelData![0][0] += Float(start / chunk + 1) * 1e-6
            positions[CapturingReceiver.key(buffer)] = start
            buffers.append((buffer, start))
        }
        let receiver = CapturingReceiver(positions: positions)
        let gate = VoiceGate(downstream: receiver, settings: settings, verifier: verifier)
        for (buffer, _) in buffers { gate.receiveAudioBuffer(buffer) }
        let report = gate.finish()
        var forwardedAudio: [Float] = []
        for position in receiver.forwarded where position >= 0 { forwardedAudio += mix[position..<(position + chunk)] }
        return (report, receiver.forwarded, forwardedAudio)
    }

    /// Share of a voiced range that went through.
    static func coverage(_ range: Range<Int>, _ forwarded: [Int]) -> Double {
        let sent = forwarded.filter { $0 >= 0 && $0 + chunk > range.lowerBound && $0 < range.upperBound }.count * chunk
        return min(1, Double(sent) / Double(max(range.count, 1)))
    }

    static func transcribe(_ samples: [Float]) async -> String? {
        guard SFSpeechRecognizer.authorizationStatus() == .authorized, let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
              recognizer.supportsOnDeviceRecognition, !samples.isEmpty else { return nil }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count))!
        buffer.frameLength = AVAudioFrameCount(samples.count)
        for (index, sample) in samples.enumerated() { buffer.floatChannelData![0][index] = sample }
        request.append(buffer)
        request.endAudio()
        return await withCheckedContinuation { continuation in
            var resumed = false
            recognizer.recognitionTask(with: request) { result, error in
                guard !resumed, result?.isFinal == true || error != nil else { return }
                resumed = true
                continuation.resume(returning: result?.bestTranscription.formattedString)
            }
        }
    }

    static func main() async {
        let folder = CommandLine.arguments[1]
        let path = { (name: String) in "\(folder)/\(name).wav" }
        guard let verifier = SpeakerVerifier.shared else { print("FAIL  the speaker model didn't load (LUNO_SPEAKER_MODEL)"); exit(1) }

        // MARK: Filterbank and model against torchaudio
        do {
            let data = try! Data(contentsOf: URL(fileURLWithPath: "scripts/voice-e2e/fixtures/fbank-reference.json"))
            let reference = try! JSONSerialization.jsonObject(with: data) as! [String: Any]
            let samples = (reference["samples"] as! [NSNumber]).map(\.floatValue)
            let features = KaldiFbank.features(samples)
            let rows = reference["fbank_rows"] as! [Int], expected = reference["fbank"] as! [[NSNumber]]
            var worst: Float = 0
            for (row, values) in zip(rows, expected) {
                for (bin, value) in values.enumerated() { worst = max(worst, abs(features[row * KaldiFbank.melBins + bin] - value.floatValue)) }
            }
            check(features.count / KaldiFbank.melBins == reference["frames"] as! Int && worst < 0.01,
                  String(format: "the Swift filterbank matches torchaudio (%d frames, largest difference %.4f)", features.count / 80, worst))
            let embedding = verifier.embedding(of: samples) ?? []
            let original = SpeakerVerifier.normalised((reference["embedding"] as! [NSNumber]).map(\.floatValue))
            let cosine = SpeakerVerifier.similarity(embedding, original)
            check(cosine > 0.995, String(format: "the app's embedding matches the converted model in Python (cosine %.4f)", cosine))
        }

        // MARK: Enrollment
        let enrollment = (0..<3).map { load(path("me_enroll_\($0)"), rate: 16_000) }
        guard let voiceprint = verifier.voiceprint(from: enrollment) else { print("FAIL  no voiceprint"); exit(1) }
        check(voiceprint.sentences == 3, "enrolled \"me\" from the three enrollment sentences (\(String(format: "%.0f", enrollment.reduce(0) { $0 + Double($1.count) } / 16_000)) s)")
        var settings = VoiceGateSettings()
        settings.voiceprint = voiceprint.embedding
        settings.speakerThreshold = SpeakerVerifier.threshold(sensitivity: 0.5)

        let me = load(path("me_weather")), other = load(path("other_woman")), otherMan = load(path("other_man")), singing = load(path("song_vocals"))
        let seconds = 8.0
        var song = backing(seconds: seconds)
        _ = place(singing, at: 0.2, gain: 0.5, into: &song)
        _ = place(load(path("song_vocals")), at: 4.2, gain: 0.5, into: &song)

        // MARK: The prompt's test: a song, another person, then my question
        do {
            var mix = song.map { $0 * 0.5 }
            _ = place(other, at: 0.3, gain: 0.55, into: &mix)
            _ = place(me, at: 3.6, gain: 1.0, into: &mix)
            let mine = voiced(me, at: 3.6), theirs = voiced(other, at: 0.3)
            let (report, forwarded, audio) = run(mix, settings: settings, verifier: verifier)
            let myShare = coverage(mine, forwarded), theirShare = coverage(theirs, forwarded)
            info(String(format: "song + other person + me: sent %.1f s of %.1f s heard; my question %.0f%% through, the other person %.0f%%, music in %.0f%% of windows",
                        report.forwardedSeconds, report.heardSeconds, myShare * 100, theirShare * 100, report.musicShare * 100))
            info("speaker scores per 0.8 s piece: " + report.speakerScores.map { String(format: "%.2f", $0) }.joined(separator: " "))
            check(myShare >= 0.8, String(format: "my question got through (%.0f%%)", myShare * 100))
            check(theirShare <= 0.2, String(format: "the other person was dropped (%.0f%% through)", theirShare * 100))
            check(TranscriptFilter.verdict("What's the weather in Pune today?", report: report) == .accept, "the transcript filter accepts my question")
            if let heard = await transcribe(audio) {
                info("Apple Speech on what was sent: \"\(heard)\"")
                check(heard.lowercased().contains("weather") && !heard.lowercased().contains("match"), "only my words were transcribed")
            } else {
                info("Apple Speech isn't authorised for this terminal: transcript check skipped (the audio coverage above is the measure)")
            }
        }

        // MARK: Someone else and a song, I say nothing
        do {
            var mix = song.map { $0 * 0.5 }
            _ = place(other, at: 1.0, gain: 0.8, into: &mix)
            let (report, _, _) = run(mix, settings: settings, verifier: verifier)
            let verdict = TranscriptFilter.verdict("Did you see the match yesterday? It was amazing.", report: report)
            check(report.forwardedSeconds < 0.3 && verdict == .reject(.otherSpeaker),
                  String(format: "another person alone: %.1f s sent, transcript dropped (%@)", report.forwardedSeconds, "\(verdict)"))
        }

        // MARK: Another man
        do {
            var mix = [Float](repeating: 0, count: Int(7 * rate))
            _ = place(otherMan, at: 0.3, gain: 1, into: &mix)
            _ = place(me, at: 3.8, gain: 1, into: &mix)
            let (report, forwarded, _) = run(mix, settings: settings, verifier: verifier)
            let myShare = coverage(voiced(me, at: 3.8), forwarded), theirShare = coverage(voiced(otherMan, at: 0.3), forwarded)
            info("another man then me, speaker scores: " + report.speakerScores.map { String(format: "%.2f", $0) }.joined(separator: " "))
            check(myShare >= 0.8 && theirShare <= 0.2, String(format: "another man's voice dropped (%.0f%% through), mine kept (%.0f%%)", theirShare * 100, myShare * 100))
        }

        // MARK: A song alone, no voiceprint
        do {
            let (report, _, _) = run(song.map { $0 * 0.8 }, settings: VoiceGateSettings(), verifier: nil)
            let verdict = TranscriptFilter.verdict("Dancing all night under the city lights", report: report)
            info(String(format: "song alone: music in %.0f%% of windows, speech in %.0f%%", report.musicShare * 100, report.speechShare * 100))
            check(report.heardMostlyMusic && verdict == .reject(.music), "a song's lyrics are not taken as a request (\(verdict))")
            check(TranscriptFilter.verdict("what's the weather today", report: report) == .accept, "but a question over the same music still is")
        }

        // MARK: Room noise
        do {
            let noise = (0..<Int(4 * rate)).map { _ in Float.random(in: -0.004...0.004) }
            let (report, _, _) = run(noise, settings: VoiceGateSettings(), verifier: nil)
            check(report.forwardedSeconds < 0.3, String(format: "room noise alone sends nothing to Sarvam (%.2f s)", report.forwardedSeconds))
        }

        // MARK: No voiceprint: the gate never drops speech
        do {
            var mix = [Float](repeating: 0, count: Int(4 * rate))
            _ = place(me, at: 0.5, gain: 1, into: &mix)
            let (_, forwarded, _) = run(mix, settings: VoiceGateSettings(), verifier: nil)
            check(coverage(voiced(me, at: 0.5), forwarded) >= 0.95, "without a voiceprint every spoken word is sent")
        }

        // MARK: Lower volume while talking
        do {
            let ducker = MediaDucker()
            var volume: Float = 0.8
            ducker.readVolume = { volume }
            ducker.writeVolume = { volume = $0 }
            var scripts: [String] = []
            ducker.isRunning = { $0 == "com.spotify.client" }
            ducker.runScript = { source in await MainActor.run { scripts.append(source) }; return source.contains("pause") ? "paused" : "" }
            ducker.duck()
            check(abs(volume - 0.16) < 0.001, "holding the keys lowers the volume to 20% (0.80 → \(String(format: "%.2f", volume)))")
            ducker.restore()
            try? await Task.sleep(for: .milliseconds(100))
            check(abs(volume - 0.8) < 0.001 && scripts.isEmpty, "letting go brings it straight back, and nothing was paused by default")
            ducker.pausesPlayers = true
            ducker.duck()
            try? await Task.sleep(for: .milliseconds(100))
            volume = 0.5   // the user turned it up meanwhile
            ducker.restore()
            try? await Task.sleep(for: .milliseconds(100))
            check(volume == 0.5, "a volume the user changed while talking is left alone")
            check(scripts.contains { $0.contains("Spotify") && $0.contains("pause") } && scripts.contains { $0.contains("Spotify\" to play") },
                  "with \"Also pause\" on, Spotify paused and resumed")
            check(MediaDucker.systemVolume() != nil, "the Mac's output volume is readable (\(String(format: "%.2f", MediaDucker.systemVolume() ?? -1)))")
        }

        print(failures == 0 ? "All listening checks passed" : "\(failures) listening check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
