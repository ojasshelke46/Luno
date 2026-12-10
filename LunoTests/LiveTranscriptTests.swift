//
//  LiveTranscriptTests.swift
//  LunoTests
//
//  Prompt 12I bug 1: the live transcript's committed words never jump, the
//  language is locked after the first second, the audio Sarvam gets is
//  16 kHz mono PCM16 in ~40 ms messages, and late events from an earlier
//  press are ignored.
//

import AVFoundation
import Foundation
import Testing
@testable import Luno

@MainActor
struct LiveTranscriptTests {
    /// Sarvam-style "fast" partials for "Settings mein jaake dark mode on karo": guesses that change.
    static let jittery = [
        "Settings",
        "Settings may",
        "Settings mein jake",
        "Settings mein jaake dark",
        "Settings mein jaake dark mod",
        "Settings mein jaake dark mode on",
        "Settings mein jaake dark mode on karo",
    ]

    @Test func commitsOnlyWhatTwoPartialsAgreeOn() {
        var stabilizer = TranscriptStabilizer()
        #expect(stabilizer.ingest("Settings") == ("", "Settings"))
        #expect(stabilizer.ingest("Settings may") == ("Settings", "may"))
        #expect(stabilizer.ingest("Settings mein jake") == ("Settings", "mein jake"))
        #expect(stabilizer.ingest("Settings mein jaake dark") == ("Settings mein", "jaake dark"))
        // A later guess that rewrites committed words doesn't change them on screen.
        #expect(stabilizer.ingest("Setting main jaake dark mode").committed == "Settings mein")
        #expect(stabilizer.disagreementsWithCommitted == 1)
        // Punctuation and case don't count as disagreement.
        var punctuated = TranscriptStabilizer()
        _ = punctuated.ingest("hello world")
        #expect(punctuated.ingest("Hello, world how").committed == "Hello, world")
    }

    @Test func committedWordsNeverChangeOnScreen() {
        #expect(TranscriptStabilizer.committedChanges(Self.jittery) == 0)
        // Live Sarvam, 10 Dec: a later guess adds a comma or jumps back to a shorter version and regrows.
        // Settled words keep exactly how they were first shown.
        let sarvam = ["Ex", "Explain", "Ex", "Explain", "Explain,", "Explain, this", "Explain,", "Explain, this", "Explain, this diagram",
                      "Explain, this diagram to", "Explain, this diagram to me", "Explain, this diagram to me step-by-step.", "Explain, this diagram to me step-"]
        #expect(TranscriptStabilizer.committedChanges(sarvam) == 0)
        var shown = TranscriptStabilizer()
        var firstShown: String?
        for partial in sarvam {
            _ = shown.ingest(partial)
            if firstShown == nil { firstShown = shown.committedWords.first }
        }
        #expect(firstShown == "Explain," && shown.committedWords.first == firstShown, "the first-shown spelling stays")
        let restarting = ["Send", "Send mom", "S", "Send", "Send mom", "Send mom, mom, a message saying,", "Send mom,", "Send mom, mom, a message saying, I will be late."]
        #expect(TranscriptStabilizer.committedChanges(restarting) == 0)
        #expect(TranscriptStabilizer.rawDisplayChanges(Self.jittery) >= 3, "the old bubble showed 'may', 'jake' and 'mod' and then changed them")
        let flipping = ["main", "मैं settings", "मैं settings में", "Main settings mein jaake", "Main settings mein jaake dark mode"]
        #expect(TranscriptStabilizer.committedChanges(flipping) == 0)
    }

    @Test func liveTranscriptParts() {
        let shown = LiveTranscript(utteranceID: 3, committed: "Settings mein", tail: "jaake dark", isFinal: false)
        #expect(shown.text == "Settings mein jaake dark" && !shown.isEmpty)
        #expect(LiveTranscript(utteranceID: 3).isEmpty)
    }

    @Test func languageIsLockedAfterTheFirstSecond() {
        var auto = LanguageLock(chosen: "auto")
        #expect(auto.observe("hi-IN", elapsed: 0.3) == "hi-IN")
        #expect(auto.observe("en-IN", elapsed: 0.6) == "en-IN")      // not locked yet
        #expect(auto.observe("hi-IN", elapsed: 0.9) == "hi-IN")
        #expect(auto.observe("en-IN", elapsed: 1.4) == "hi-IN")      // locked: the first second said hi-IN twice
        #expect(auto.observe("en-IN", elapsed: 2.0) == "hi-IN" && auto.flipsIgnored == 2)
        var chosen = LanguageLock(chosen: "mr-IN")
        #expect(chosen.observe("hi-IN", elapsed: 0.1) == "mr-IN" && chosen.flipsIgnored == 1)
        var nothingEarly = LanguageLock(chosen: nil)
        #expect(nothingEarly.finish(finalCode: "en-IN") == "en-IN")
        var tie = LanguageLock(chosen: "unknown")
        _ = tie.observe("en-IN", elapsed: 0.2)
        _ = tie.observe("hi-IN", elapsed: 0.5)
        #expect(tie.finish(finalCode: "hi-IN") == "en-IN", "a tie goes to the first heard")
    }

    /// 1.2 s of a 440 Hz tone at the microphone's usual 48 kHz stereo float, in 1024-frame buffers.
    static func microphoneBuffers(seconds: Double = 1.2, rate: Double = 48_000, channels: AVAudioChannelCount = 2) -> [AVAudioPCMBuffer] {
        let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: channels, interleaved: false)!
        var buffers: [AVAudioPCMBuffer] = []
        var frame = 0
        let total = Int(seconds * rate)
        while frame < total {
            let count = min(1024, total - frame)
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1024)!
            buffer.frameLength = AVAudioFrameCount(count)
            for channel in 0..<Int(channels) {
                for index in 0..<count { buffer.floatChannelData![channel][index] = 0.4 * sinf(2 * .pi * 440 * Float(frame + index) / Float(rate)) }
            }
            buffers.append(buffer)
            frame += count
        }
        return buffers
    }

    @Test func audioReachesSarvamAs16kMonoPCM16() throws {
        let converter = BuddyPCM16AudioConverter(targetSampleRate: Double(SarvamRealtimeConnectionParameters.sampleRate))
        var pcm = Data(), batch = Data(), chunks: [Int] = []
        for buffer in Self.microphoneBuffers() {
            batch.append(try #require(converter.convertToPCM16Data(from: buffer)))
            if batch.count >= SarvamRealtimeConnectionParameters.audioBatchByteCount { pcm.append(batch); chunks.append(batch.count); batch = Data() }
        }
        let report = AudioFormatReport.measure(pcm16: pcm, sampleRate: 16_000, chunkSizes: chunks)
        #expect(abs(report.seconds - 1.2) < 0.03, "duration kept: \(report.seconds) s")
        #expect(report.isHealthy && (40...45).contains(report.medianChunkMilliseconds), "\(report)")
        // The tone is still 440 Hz after resampling: count zero crossings (2 per cycle).
        let samples: [Int16] = pcm.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let crossings = zip(samples, samples.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let hertz = Double(crossings) / 2 / report.seconds
        #expect(abs(hertz - 440) < 6, "frequency kept: \(hertz) Hz")
        #expect(abs(report.rms - 0.4 / 2.0.squareRoot()) < 0.01, "level kept: rms \(report.rms)")
        // A WAV of it says 16 kHz, mono, 16-bit.
        let wav = BuddyWAVFileBuilder.buildWAVData(fromPCM16MonoAudio: pcm, sampleRate: 16_000)
        let rate = wav.subdata(in: 24..<28).withUnsafeBytes { $0.load(as: UInt32.self) }
        let channels = wav.subdata(in: 22..<24).withUnsafeBytes { $0.load(as: UInt16.self) }
        let bits = wav.subdata(in: 34..<36).withUnsafeBytes { $0.load(as: UInt16.self) }
        #expect(rate == 16_000 && channels == 1 && bits == 16)
    }

    @Test func lateEventsFromAnEarlierPressAreIgnored() {
        // The socket is shared: the next press ignores Sarvam utterances it already saw.
        var assembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: 4)
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 4, text: "old words", languageCode: "en-IN")) == .ignored)
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 5, text: "new", languageCode: "en-IN")) == .textUpdated("new"))
    }

    @Test func wordErrorRate() {
        #expect(WordErrorRate.compute(reference: "Settings mein jaake dark mode on karo", hypothesis: "settings mein jake dark mode on karo") == (1, 7))
        #expect(WordErrorRate.compute(reference: "good morning", hypothesis: "Good morning.") == (0, 2))
        #expect(WordErrorRate.compute(reference: "a b c", hypothesis: "") == (3, 3))
    }

    @Test func debugRecorderKeepsTheLastTen() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-listening-\(UUID().uuidString.prefix(6))")
        defer { try? FileManager.default.removeItem(at: folder) }
        for id in 1...12 {
            let recorder = ListeningDebugRecorder(utteranceID: id, directory: folder)
            recorder.appendSentAudio(Data(repeating: 1, count: 1_280))
            recorder.note("partial", text: "hello", language: "en-IN", utteranceIndex: 0)
            let base = try #require(recorder.save())
            #expect(FileManager.default.fileExists(atPath: base.appendingPathExtension("wav").path))
            Thread.sleep(forTimeInterval: 0.002)
        }
        let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(files.filter { $0.hasSuffix(".wav") }.count <= 10 && files.filter { $0.hasSuffix(".json") }.count <= 10)
    }
}
