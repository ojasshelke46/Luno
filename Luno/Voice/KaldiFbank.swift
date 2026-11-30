//
//  KaldiFbank.swift
//  Luno
//
//  The 80-bin log mel filterbank the speaker model was trained on, computed
//  the way Kaldi (and torchaudio.compliance.kaldi.fbank) does: 25 ms Hamming
//  frames every 10 ms, DC removal, 0.97 pre-emphasis, a 512-point power
//  spectrum, 80 triangular mel bins from 20 Hz to 8 kHz, natural log, then
//  each bin's mean over the utterance subtracted. Checked against torchaudio
//  by scripts/test-voice.sh.
//

import Accelerate
import Foundation

nonisolated enum KaldiFbank {
    static let sampleRate = 16_000
    static let frameLength = 400
    static let frameShift = 160
    static let fftSize = 512
    static let melBins = 80
    private static let spectrumBins = fftSize / 2 + 1

    private static func mel(_ frequency: Double) -> Double { 1127 * log(1 + frequency / 700) }

    /// Mel weights, [melBins][spectrumBins] flattened row-major (the Nyquist column is zero, as in torchaudio).
    static let melWeights: [Float] = {
        let binWidth = Double(sampleRate) / Double(fftSize)
        let low = mel(20), high = mel(Double(sampleRate) / 2)
        let delta = (high - low) / Double(melBins + 1)
        var weights = [Float](repeating: 0, count: melBins * spectrumBins)
        for bin in 0..<melBins {
            let left = low + Double(bin) * delta, center = left + delta, right = center + delta
            for index in 0..<(fftSize / 2) {
                let value = mel(binWidth * Double(index))
                let weight = max(0, min((value - left) / (center - left), (right - value) / (right - center)))
                weights[bin * spectrumBins + index] = Float(weight)
            }
        }
        return weights
    }()

    /// The mel weights transposed, [spectrumBins][melBins], for the matrix product.
    private static let melWeightsTransposed: [Float] = {
        var transposed = [Float](repeating: 0, count: melBins * spectrumBins)
        for bin in 0..<melBins { for index in 0..<spectrumBins { transposed[index * melBins + bin] = melWeights[bin * spectrumBins + index] } }
        return transposed
    }()

    private static let window: [Float] = (0..<frameLength).map { 0.54 - 0.46 * cos(2 * Float.pi * Float($0) / Float(frameLength - 1)) }

    /// Real DFT as two matrices, [fftSize][spectrumBins]: exact, and fast enough for seconds of audio with BLAS.
    private static let (cosine, sine): ([Float], [Float]) = {
        var cosine = [Float](repeating: 0, count: fftSize * spectrumBins), sine = cosine
        for sample in 0..<fftSize {
            for bin in 0..<spectrumBins {
                let angle = 2 * Double.pi * Double(sample * bin) / Double(fftSize)
                cosine[sample * spectrumBins + bin] = Float(cos(angle))
                sine[sample * spectrumBins + bin] = Float(sin(angle))
            }
        }
        return (cosine, sine)
    }()

    static func frameCount(samples: Int) -> Int { samples < frameLength ? 0 : 1 + (samples - frameLength) / frameShift }

    /// Mean-normalised features, frames × 80, row-major. `samples` are 16 kHz mono in -1…1.
    static func features(_ samples: [Float]) -> [Float] {
        let frames = frameCount(samples: samples.count)
        guard frames > 0 else { return [] }
        // Frames, prepared and zero-padded to the FFT size.
        var framed = [Float](repeating: 0, count: frames * fftSize)
        for frame in 0..<frames {
            var chunk = samples[(frame * frameShift)..<(frame * frameShift + frameLength)].map { $0 * 32768 }
            let mean = chunk.reduce(0, +) / Float(frameLength)
            for index in chunk.indices { chunk[index] -= mean }
            var emphasised = chunk
            emphasised[0] = chunk[0] - 0.97 * chunk[0]
            for index in 1..<frameLength { emphasised[index] = chunk[index] - 0.97 * chunk[index - 1] }
            for index in 0..<frameLength { framed[frame * fftSize + index] = emphasised[index] * window[index] }
        }
        // Power spectrum: (frames × 512) · (512 × 257), real and imaginary parts.
        var real = [Float](repeating: 0, count: frames * spectrumBins), imaginary = real
        vDSP_mmul(framed, 1, cosine, 1, &real, 1, vDSP_Length(frames), vDSP_Length(spectrumBins), vDSP_Length(fftSize))
        vDSP_mmul(framed, 1, sine, 1, &imaginary, 1, vDSP_Length(frames), vDSP_Length(spectrumBins), vDSP_Length(fftSize))
        var power = [Float](repeating: 0, count: frames * spectrumBins)
        vDSP.multiply(real, real, result: &power)
        vDSP.add(multiplication: (imaginary, imaginary), power, result: &power)
        // Mel energies: (frames × 257) · (257 × 80), via the transposed weights.
        var energies = [Float](repeating: 0, count: frames * melBins)
        vDSP_mmul(power, 1, melWeightsTransposed, 1, &energies, 1, vDSP_Length(frames), vDSP_Length(melBins), vDSP_Length(spectrumBins))
        let epsilon = Float.ulpOfOne
        for index in energies.indices { energies[index] = log(max(energies[index], epsilon)) }
        // Subtract each bin's mean over the utterance.
        for bin in 0..<melBins {
            var sum: Float = 0
            for frame in 0..<frames { sum += energies[frame * melBins + bin] }
            let mean = sum / Float(frames)
            for frame in 0..<frames { energies[frame * melBins + bin] -= mean }
        }
        return energies
    }
}
