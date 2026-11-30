//
//  SpeakerVerifier.swift
//  Luno
//
//  "Only my voice": an on-device speaker embedding (WeSpeaker ResNet34,
//  converted to CoreML; CC BY 4.0, credited in THIRD_PARTY_NOTICES.md) and
//  the user's voiceprint, the average embedding of the enrollment sentences.
//  Audio and embeddings never leave the Mac.
//

import CoreML
import Foundation

/// The enrolled voice: a unit-length 256-number embedding, saved locally.
nonisolated struct Voiceprint: Codable, Equatable, Sendable {
    var embedding: [Float]
    var sentences: Int
    var enrolledAt: Date

    /// Application Support for the app; a throwaway folder for test harnesses, which never touch the user's voiceprint.
    static var defaultURL: URL {
        guard Bundle.main.bundleIdentifier == "in.luno.app" else {
            return FileManager.default.temporaryDirectory.appendingPathComponent("luno-harness-voiceprint-\(getpid()).json")
        }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/Voice/voiceprint.json")
    }

    static func load(from url: URL = defaultURL) -> Voiceprint? {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(Voiceprint.self, from: $0) }
    }

    func save(to url: URL = defaultURL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: [.atomic, .completeFileProtection])
    }

    static func delete(at url: URL = defaultURL) { try? FileManager.default.removeItem(at: url) }
}

/// Embeds 16 kHz audio. Thread-safe: MLModel prediction may run on any queue.
nonisolated final class SpeakerVerifier: @unchecked Sendable {
    private let model: MLModel
    /// Shorter clips say too little about a voice to judge.
    static let minimumSeconds = 0.5

    init(modelURL: URL) throws {
        let configuration = MLModelConfiguration()
        configuration.computeUnits = .all
        model = try MLModel(contentsOf: modelURL, configuration: configuration)
    }

    /// The compiled model: in the app bundle (Xcode compiles the .mlpackage), or LUNO_SPEAKER_MODEL for harnesses.
    static func bundledModelURL() -> URL? {
        if let path = ProcessInfo.processInfo.environment["LUNO_SPEAKER_MODEL"] { return URL(fileURLWithPath: path) }
        return Bundle.main.url(forResource: "WeSpeakerResNet34", withExtension: "mlmodelc")
    }

    static let shared: SpeakerVerifier? = bundledModelURL().flatMap { try? SpeakerVerifier(modelURL: $0) }

    /// A unit-length embedding, or nil when the clip is too short.
    func embedding(of samples: [Float]) -> [Float]? {
        guard Double(samples.count) >= Self.minimumSeconds * Double(KaldiFbank.sampleRate) else { return nil }
        // At most 30 s (the model's longest input).
        let clipped = samples.count > 30 * KaldiFbank.sampleRate ? Array(samples.suffix(30 * KaldiFbank.sampleRate)) : samples
        let features = KaldiFbank.features(clipped)
        let frames = features.count / KaldiFbank.melBins
        guard frames >= 50, let input = try? MLMultiArray(shape: [1, NSNumber(value: frames), NSNumber(value: KaldiFbank.melBins)], dataType: .float32) else { return nil }
        let pointer = input.dataPointer.bindMemory(to: Float.self, capacity: features.count)
        features.withUnsafeBufferPointer { pointer.update(from: $0.baseAddress!, count: features.count) }
        guard let output = try? model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["fbank": MLFeatureValue(multiArray: input)])),
              let array = output.featureValue(for: "embedding")?.multiArrayValue else { return nil }
        let values = (0..<array.count).map { array[$0].floatValue }
        return Self.normalised(values)
    }

    static func normalised(_ vector: [Float]) -> [Float] {
        let length = sqrt(vector.reduce(0) { $0 + $1 * $1 })
        return length > 0 ? vector.map { $0 / length } : vector
    }

    static func similarity(_ first: [Float], _ second: [Float]) -> Float {
        guard first.count == second.count else { return 0 }
        return zip(first, second).reduce(0) { $0 + $1.0 * $1.1 }
    }

    /// The voiceprint from several enrollment clips: their average, normalised.
    func voiceprint(from clips: [[Float]]) -> Voiceprint? {
        let embeddings = clips.compactMap(embedding(of:))
        guard embeddings.count >= 2 else { return nil }
        var sum = [Float](repeating: 0, count: embeddings[0].count)
        for embedding in embeddings { for index in sum.indices { sum[index] += embedding[index] } }
        return Voiceprint(embedding: Self.normalised(sum), sentences: embeddings.count, enrolledAt: Date())
    }

    /// Settings → Microphone sensitivity (0 lenient … 1 strict) as a similarity threshold.
    /// Short windows of the same voice score about 0.5–0.8, other voices about 0–0.35.
    static func threshold(sensitivity: Double) -> Float {
        Float(0.22 + 0.3 * min(max(sensitivity, 0), 1))
    }
}
