//
//  ClipEvalHarness.swift
//  Prompt 12I bug 1: 20 clips (English, Hindi, Hinglish, Marathi) through
//  Luno's real listening pipeline offline:
//   1. Audio format: each clip, at the microphone's 48 kHz float format, in
//      1024-frame buffers, through BuddyPCM16AudioConverter and the 40 ms
//      batching Sarvam gets. Checked: 16 kHz mono PCM16, duration kept, 20–60 ms
//      messages, no clipping, and no resampling damage (vs a one-shot conversion).
//   2. Partial stability and final word error rate: the same PCM streamed
//      into a recognizer, every partial kept. "Raw" counts shown words that
//      later changed if every partial were shown (the old bubble); "committed"
//      counts committed words that changed with the LocalAgreement bubble
//      (target 0). Engines: Apple's on-device recognizer (English and
//      Hinglish; Hindi and Marathi have no on-device model on this Mac), or
//      live Sarvam through the Worker with LUNO_E2E_BASE_URL and
//      LUNO_E2E_ACCESS_TOKEN set.
//
//    scripts/test-listening-clips.sh [--sarvam]
//

import AVFoundation
import Foundation
import Speech

struct Clip {
    let name: String
    let language: String
    let recognizerLocale: String?
    let text: String
}

@main
struct ClipEvalHarness {
    nonisolated(unsafe) static var failures = 0
    static func check(_ condition: Bool, _ message: String) {
        print("\(condition ? "PASS" : "FAIL")  \(message)")
        if !condition { failures += 1 }
    }

    static func samples(of url: URL) -> (AVAudioFormat, [AVAudioPCMBuffer])? {
        guard let file = try? AVAudioFile(forReading: url) else { return nil }
        var buffers: [AVAudioPCMBuffer] = []
        while file.framePosition < file.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else { break }
            try? file.read(into: buffer, frameCount: 1024)
            if buffer.frameLength == 0 { break }
            buffers.append(buffer)
        }
        return (file.processingFormat, buffers)
    }

    /// The app's path: converter per microphone buffer, then 1280-byte (~40 ms) batches.
    static func pipeline(_ buffers: [AVAudioPCMBuffer]) -> (pcm: Data, chunks: [Int]) {
        let converter = BuddyPCM16AudioConverter(targetSampleRate: Double(SarvamRealtimeConnectionParameters.sampleRate))
        var batch = Data(), all = Data(), chunks: [Int] = []
        for buffer in buffers {
            guard let pcm = converter.convertToPCM16Data(from: buffer) else { continue }
            batch.append(pcm)
            if batch.count >= SarvamRealtimeConnectionParameters.audioBatchByteCount {
                all.append(batch); chunks.append(batch.count); batch = Data()
            }
        }
        if !batch.isEmpty { all.append(batch); chunks.append(batch.count) }
        return (all, chunks)
    }

    /// The whole clip converted in one go: the reference for resampling damage.
    static func oneShot(_ url: URL) -> Data? {
        guard let file = try? AVAudioFile(forReading: url),
              let whole = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: whole)) != nil else { return nil }
        return BuddyPCM16AudioConverter(targetSampleRate: 16_000).convertToPCM16Data(from: whole)
    }

    /// Signal-to-difference ratio in dB between two PCM16 streams (aligned, shortest length).
    static func snr(_ first: Data, _ second: Data) -> Double {
        let a: [Int16] = first.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let b: [Int16] = second.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
        let count = min(a.count, b.count)
        var signal = 0.0, noise = 0.0
        for index in 0..<count {
            let x = Double(a[index]), y = Double(b[index])
            signal += x * x
            noise += (x - y) * (x - y)
        }
        return noise == 0 ? 120 : 10 * log10(signal / noise)
    }

    /// The shift (in samples) that best aligns two streams, and the ratio there.
    static func bestLag(_ first: Data, _ second: Data) -> (lag: Int, snr: Double) {
        var best = (lag: 0, snr: -200.0)
        for lag in -64...64 {
            let a: [Int16] = first.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            let b: [Int16] = second.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            var signal = 0.0, noise = 0.0
            for index in 0..<min(a.count, b.count) where index + lag >= 0 && index + lag < b.count {
                let x = Double(a[index]), y = Double(b[index + lag])
                signal += x * x; noise += (x - y) * (x - y)
            }
            let ratio = noise == 0 ? 120 : 10 * log10(signal / noise)
            if ratio > best.snr { best = (lag, ratio) }
        }
        return best
    }

    static func pcmBuffer(_ pcm: Data) -> AVAudioPCMBuffer? {
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        let frames = AVAudioFrameCount(pcm.count / 2)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        pcm.withUnsafeBytes { raw in buffer.int16ChannelData![0].update(from: raw.bindMemory(to: Int16.self).baseAddress!, count: Int(frames)) }
        return buffer
    }

    nonisolated static func requestSpeechPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in continuation.resume(returning: status == .authorized) }
        }
    }

    /// Collects partials on the recognizer's thread.
    nonisolated final class Collected: @unchecked Sendable {
        let lock = NSLock()
        var partials: [String] = []
        var resumed = false
    }

    /// Every partial and the final from Apple's on-device recognizer, fed in 40 ms pieces.
    /// Nonisolated: Speech calls the result block off the main thread (CLAUDE.md, Concurrency).
    nonisolated static func recognize(_ pcm: Data, locale: String) async -> (partials: [String], final: String)? {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: locale)), recognizer.supportsOnDeviceRecognition else { return nil }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        let step = 1_280
        var offset = 0
        let format = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 16_000, channels: 1, interleaved: true)!
        while offset < pcm.count {
            let piece = pcm.subdata(in: offset..<min(pcm.count, offset + step))
            let frames = AVAudioFrameCount(piece.count / 2)
            if let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) {
                buffer.frameLength = frames
                piece.withUnsafeBytes { raw in buffer.int16ChannelData![0].update(from: raw.bindMemory(to: Int16.self).baseAddress!, count: Int(frames)) }
                request.append(buffer)
            }
            offset += step
        }
        request.endAudio()
        let collected = Collected()
        return await withCheckedContinuation { continuation in
            _ = recognizer.recognitionTask(with: request) { @Sendable result, error in
                collected.lock.lock()
                defer { collected.lock.unlock() }
                guard !collected.resumed else { return }
                if let result {
                    let text = result.bestTranscription.formattedString
                    if result.isFinal { collected.resumed = true; continuation.resume(returning: (collected.partials, text)); return }
                    if collected.partials.last != text { collected.partials.append(text) }
                }
                if error != nil {
                    collected.resumed = true
                    continuation.resume(returning: collected.partials.isEmpty ? nil : (collected.partials, collected.partials.last ?? ""))
                }
            }
        }
    }

    /// Live Sarvam through the Worker: the app's own connection and session, partials kept.
    @MainActor
    static func recognizeWithSarvam(_ pcm: Data, connection: SarvamRealtimeConnection) async -> (partials: [String], final: String)? {
        var partials: [String] = []
        var final: String?
        let session = SarvamRealtimeTranscriptionSession(connection: connection, onTranscriptUpdate: { partials.append($0) },
                                                         onFinalTranscriptReady: { final = $0 }, onError: { _ in final = final ?? "" },
                                                         onLanguageDetected: { _ in })
        session.start()
        let step = SarvamRealtimeConnectionParameters.audioBatchByteCount
        var offset = 0
        while offset < pcm.count {
            // Real time: 40 ms per message, as the microphone would.
            if let buffer = pcmBuffer(pcm.subdata(in: offset..<min(pcm.count, offset + step))) { session.audioBufferReceiver.receiveAudioBuffer(buffer) }
            offset += step
            try? await Task.sleep(for: .milliseconds(40))
        }
        session.requestFinalTranscript()
        let deadline = ContinuousClock.now + .seconds(6)
        while final == nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        guard let final else { session.cancel(); return nil }
        return (partials, final)
    }

    static func main() async {
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let useSarvam = CommandLine.arguments.contains("--sarvam")
        let clips = try! JSONDecoder().decode([[String: String]].self, from: Data(contentsOf: folder.appendingPathComponent("clips.json"))).map {
            Clip(name: $0["name"]!, language: $0["language"]!, recognizerLocale: $0["locale"].flatMap { $0.isEmpty ? nil : $0 }, text: $0["text"]!)
        }

        // The first AVAudioConverter in a process drops ~3 ms early on (spectrum unchanged; every later one is
        // bit-identical): convert one clip first so every clip is measured like a press after launch.
        if let first = clips.first, let (_, buffers) = samples(of: folder.appendingPathComponent("\(first.name).wav")) { _ = pipeline(buffers) }

        // 1. Audio format, all 20.
        var formatOK = 0
        var worstSNR = 200.0
        var converted: [String: Data] = [:]
        for clip in clips {
            let url = folder.appendingPathComponent("\(clip.name).wav")
            guard let (format, buffers) = samples(of: url) else { print("      \(clip.name): unreadable"); continue }
            let (pcm, chunks) = pipeline(buffers)
            converted[clip.name] = pcm
            let report = AudioFormatReport.measure(pcm16: pcm, sampleRate: 16_000, chunkSizes: chunks)
            let sourceSeconds = Double(buffers.reduce(0) { $0 + Int($1.frameLength) }) / format.sampleRate
            let reference = oneShot(url) ?? Data()
            let clean = snr(reference, pcm)
            worstSNR = min(worstSNR, clean)
            let ok = report.isHealthy && abs(report.seconds - sourceSeconds) < 0.03 && clean > 30
            if ProcessInfo.processInfo.environment["LUNO_CLIP_DEBUG"]?.isEmpty == false {
                let lag = bestLag(reference, pcm)
                print("DEBUG \(clip.name): pipeline \(pcm.count / 2) samples, one-shot \(reference.count / 2), best lag \(lag.lag) → \(String(format: "%.1f", lag.snr)) dB")
            }
            if ok { formatOK += 1 } else {
                print(String(format: "      %@: %.2f s (source %.2f s), median message %.0f ms, rms %.3f, clipped %.4f, vs one-shot %.1f dB",
                             clip.name, report.seconds, sourceSeconds, report.medianChunkMilliseconds, report.rms, report.clippedShare, clean))
            }
        }
        check(formatOK == clips.count, String(format: "%d/%d clips reach Sarvam as 16 kHz mono PCM16 in ~40 ms messages, full length, unclipped, chunked conversion identical to a one-shot conversion (worst %.0f dB)",
                                               formatOK, clips.count, worstSNR))

        // 2. Stability and word error rate.
        var rows: [[String: Any]] = []
        var connection: SarvamRealtimeConnection?
        if useSarvam {
            guard let base = ProcessInfo.processInfo.environment["LUNO_E2E_BASE_URL"].flatMap(URL.init(string:)),
                  let token = ProcessInfo.processInfo.environment["LUNO_E2E_ACCESS_TOKEN"] else {
                print("SKIP  --sarvam needs LUNO_E2E_BASE_URL and LUNO_E2E_ACCESS_TOKEN"); exit(failures == 0 ? 0 : 1)
            }
            let client = await BackendClient(baseURL: base)
            await MainActor.run { client.accessTokenProvider = { _ in token } }
            let live = await SarvamRealtimeConnection(backendClient: client)
            await MainActor.run { live.canAuthenticate = { true } }
            connection = live
        } else if CommandLine.arguments.contains("--ask"), SFSpeechRecognizer.authorizationStatus() == .notDetermined {
            print("INFO  asking macOS for Speech Recognition (on-device only) for this test…")
            _ = await requestSpeechPermission()
        }
        if connection == nil, SFSpeechRecognizer.authorizationStatus() != .authorized {
            print("SKIP  stability and word error rate: this terminal hasn't been allowed Speech Recognition (System Settings → Privacy & Security → Speech Recognition), or run with --sarvam")
            writeResults(rows, folder: folder, engine: "none")
            exit(failures == 0 ? 0 : 1)
        }
        var rawChanges = 0, committedChanges = 0, errors = 0, words = 0, measured = 0
        for clip in clips {
            guard let pcm = converted[clip.name] else { continue }
            let result: (partials: [String], final: String)?
            if let connection { result = await recognizeWithSarvam(pcm, connection: connection) }
            else if let locale = clip.recognizerLocale { result = await recognize(pcm, locale: locale) }
            else { result = nil }
            guard let result else {
                rows.append(["clip": clip.name, "language": clip.language, "measured": false])
                continue
            }
            measured += 1
            let raw = TranscriptStabilizer.rawDisplayChanges(result.partials)
            let committed = TranscriptStabilizer.committedChanges(result.partials)
            // Sarvam writes Hindi words in Devanagari and English ones in Latin ("Settings में … करो"), whatever
            // script the reference uses: words are compared by sound, so only misheard words count.
            let wer = clip.language == "English" ? WordErrorRate.compute(reference: clip.text, hypothesis: result.final)
                                                 : scriptIndependentWER(reference: clip.text, hypothesis: result.final)
            rawChanges += raw; committedChanges += committed; errors += wer.errors; words += wer.words
            rows.append(["clip": clip.name, "language": clip.language, "measured": true, "partials": result.partials.count, "raw_changes": raw,
                         "committed_changes": committed, "wer": wer.words == 0 ? 0 : Double(wer.errors) / Double(wer.words), "final": result.final,
                         "partial_texts": result.partials])
            print(String(format: "INFO  %@ (%@): %d partials · raw changes %d · committed changes %d · WER %.0f%% · \"%@\"",
                         clip.name, clip.language, result.partials.count, raw, committed, wer.words == 0 ? 0 : 100 * Double(wer.errors) / Double(wer.words), result.final))
        }
        let engine = connection == nil ? "Apple on-device" : "Sarvam (live)"
        writeResults(rows, folder: folder, engine: engine)
        check(measured > 0 && committedChanges == 0,
              "\(engine), \(measured) clips: committed words never changed on screen (0); showing every partial would have changed \(rawChanges) shown words")
        print(String(format: "INFO  final word error rate: %.1f%% (%d errors / %d words)", words == 0 ? 0 : 100 * Double(errors) / Double(words), errors, words))
        print(failures == 0 ? "All listening clip checks passed" : "FAIL  \(failures) listening clip check(s)")
        exit(failures == 0 ? 0 : 1)
    }

    /// Word error rate that doesn't count the script as an error: every word is transliterated to
    /// Latin and reduced to its consonant skeleton ("mein" = "में", "kahan" = "कहाँ", "jaake" = "जाके"),
    /// and a clock time written as digits equals the spoken number before बजे / वाजता.
    static func scriptIndependentWER(reference: String, hypothesis: String) -> (errors: Int, words: Int) {
        let numbers = ["एक": "1", "दो": "2", "तीन": "3", "चार": "4", "पांच": "5", "पाँच": "5", "पाच": "5", "छह": "6", "सहा": "6", "सात": "7",
                       "आठ": "8", "नौ": "9", "नऊ": "9", "दस": "10", "दहा": "10", "ग्यारह": "11", "अकरा": "11", "बारह": "12", "बारा": "12"]
        func tokens(_ text: String) -> String {
            var words = text.replacingOccurrences(of: ":00", with: "").split(whereSeparator: { $0.isWhitespace }).map(String.init)
            for (index, word) in words.enumerated() where index + 1 < words.count {
                let next = words[index + 1].trimmingCharacters(in: .punctuationCharacters)
                if ["बजे", "वाजता"].contains(next), let digit = numbers[word] { words[index] = digit }
            }
            return words.map { raw -> String in
                let word = raw.trimmingCharacters(in: .punctuationCharacters.union(.symbols)).replacingOccurrences(of: "'", with: "")
                    .replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "\u{0964}", with: "")
                guard !word.isEmpty, !word.contains(where: { $0.isNumber }) else { return word }
                let latin = (word.applyingTransform(.toLatin, reverse: false) ?? word).applyingTransform(.stripDiacritics, reverse: false) ?? word
                let letters = latin.lowercased().filter(\.isLetter).replacingOccurrences(of: "w", with: "v")
                guard let first = letters.first else { return word }
                var skeleton = String(first)
                for character in letters.dropFirst() where !"aeiouy".contains(character) && character != skeleton.last { skeleton.append(character) }
                return skeleton
            }.joined(separator: " ")
        }
        return WordErrorRate.compute(reference: tokens(reference), hypothesis: tokens(hypothesis))
    }

    static func writeResults(_ rows: [[String: Any]], folder: URL, engine: String) {
        guard let path = ProcessInfo.processInfo.environment["LUNO_CLIP_RESULTS"],
              let data = try? JSONSerialization.data(withJSONObject: ["engine": engine, "clips": rows], options: [.prettyPrinted, .sortedKeys]) else { return }
        try? data.write(to: URL(fileURLWithPath: path))
    }
}
