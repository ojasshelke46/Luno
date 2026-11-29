//
//  ScreenTextLocator.swift
//  Luno
//
//  Vision OCR on a small crop around the brain's raw point. Each line, and
//  each run of up to four words in it, becomes a pointing candidate with
//  its own box, so "Share" inside the line "Comment  Share  Present" gets
//  the box of that one word.
//
//  Nonisolated: recognition takes tens of milliseconds and runs off the
//  main actor.
//

import CoreGraphics
import Foundation
import Vision

nonisolated enum ScreenTextLocator {
    static let maximumWordsPerPhrase = 4

    /// `imageFrame` is where the image sits in the caller's coordinate space
    /// (points, top-left origin); returned frames are in that space.
    static func candidates(in image: CGImage, imageFrame: CGRect) throws -> [PointingCandidate] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // UI labels aren't sentences; correction "fixes" product names.
        request.usesLanguageCorrection = false
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])

        var candidates: [PointingCandidate] = []
        for observation in request.results ?? [] {
            guard let recognizedText = observation.topCandidates(1).first else { continue }
            let line = recognizedText.string
            candidates.append(candidate(text: line, normalizedBox: observation.boundingBox, imageFrame: imageFrame))

            var wordRanges: [Range<String.Index>] = []
            line.enumerateSubstrings(in: line.startIndex..., options: .byWords) { _, wordRange, _, _ in
                wordRanges.append(wordRange)
            }
            guard wordRanges.count > 1 else { continue }
            for firstWordIndex in wordRanges.indices {
                let lastWordIndexLimit = min(wordRanges.count, firstWordIndex + maximumWordsPerPhrase)
                for lastWordIndex in firstWordIndex..<lastWordIndexLimit where !(firstWordIndex == 0 && lastWordIndex == wordRanges.count - 1) {
                    let phraseRange = wordRanges[firstWordIndex].lowerBound..<wordRanges[lastWordIndex].upperBound
                    guard let phraseBox = try? recognizedText.boundingBox(for: phraseRange)?.boundingBox else { continue }
                    candidates.append(candidate(text: String(line[phraseRange]), normalizedBox: phraseBox, imageFrame: imageFrame))
                }
            }
        }
        return candidates
    }

    /// Vision boxes are normalized with a bottom-left origin.
    static func frame(forNormalizedBox box: CGRect, in imageFrame: CGRect) -> CGRect {
        CGRect(
            x: imageFrame.minX + box.minX * imageFrame.width,
            y: imageFrame.minY + (1 - box.maxY) * imageFrame.height,
            width: box.width * imageFrame.width,
            height: box.height * imageFrame.height
        )
    }

    private static func candidate(text: String, normalizedBox: CGRect, imageFrame: CGRect) -> PointingCandidate {
        PointingCandidate(source: .textRecognition, frame: frame(forNormalizedBox: normalizedBox, in: imageFrame), role: nil, texts: [text])
    }
}
