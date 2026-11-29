//
//  PointSnapping.swift
//  Luno
//
//  The brain points from a downscaled screenshot, so its [POINT] is often a
//  few dozen points off the real control. `PointSnapper` moves that raw
//  point to the centre of the nearest on-screen element whose role or text
//  matches the brain's label, using Accessibility elements and OCR text
//  found around the point. If nothing matches within the radius, the raw
//  point is kept.
//
//  Pure and coordinate-agnostic: callers pass the raw point and candidate
//  frames in one shared space (points, top-left origin). The app uses
//  display-local points; bench/pointing replays saved screenshots through
//  the same code.
//

import CoreGraphics
import Foundation

nonisolated struct PointingCandidate: Codable, Equatable, Sendable {
    enum Source: String, Codable, Sendable {
        case accessibility
        case textRecognition
    }

    var source: Source
    /// Points, top-left origin, in the caller's coordinate space.
    var frame: CGRect
    /// Accessibility role such as "AXButton"; nil for recognized text.
    var role: String?
    /// Title, description, value, help or recognized text.
    var texts: [String]
}

nonisolated struct PointSnapResult: Equatable, Sendable {
    let rawPoint: CGPoint
    let snappedPoint: CGPoint
    let matchedCandidate: PointingCandidate?
    let matchedText: String?
    let matchScore: Double

    var didSnap: Bool { matchedCandidate != nil }
    var snapDistance: CGFloat { hypot(snappedPoint.x - rawPoint.x, snappedPoint.y - rawPoint.y) }
}

nonisolated enum PointSnapper {
    /// How far (in points) from the raw point a matching element may be.
    /// The brain's error on a 1280 px screenshot is usually under ~60 pt.
    static let defaultSearchRadius: CGFloat = 80
    /// Below this, a candidate's text doesn't count as the label.
    static let minimumMatchScore = 0.6
    /// Bigger than this is a container (toolbar, list, window), not a target.
    static let maximumTargetSize = CGSize(width: 520, height: 220)

    /// Where to look for Accessibility elements.
    static func accessibilitySearchRect(around rawPoint: CGPoint, radius: CGFloat = defaultSearchRadius) -> CGRect {
        CGRect(x: rawPoint.x - radius, y: rawPoint.y - radius, width: radius * 2, height: radius * 2)
    }

    /// Where to run OCR: wider than tall, so words that straddle the radius
    /// are still read whole.
    static func textRecognitionRect(around rawPoint: CGPoint, radius: CGFloat = defaultSearchRadius) -> CGRect {
        CGRect(x: rawPoint.x - radius - 140, y: rawPoint.y - radius - 20, width: radius * 2 + 280, height: radius * 2 + 40)
    }

    static func snap(
        rawPoint: CGPoint,
        label: String,
        candidates: [PointingCandidate],
        radius: CGFloat = defaultSearchRadius
    ) -> PointSnapResult {
        let query = LabelQuery(label: label)
        var best: (candidate: PointingCandidate, text: String?, score: Double, rank: Double, area: CGFloat)?

        for candidate in candidates {
            let frame = candidate.frame.standardized
            guard frame.width >= 2, frame.height >= 2,
                  frame.width <= maximumTargetSize.width, frame.height <= maximumTargetSize.height else { continue }
            let distance = distanceFromPoint(rawPoint, to: frame)
            guard distance <= radius else { continue }
            let (score, text) = matchScore(query: query, candidate: candidate)
            guard score >= minimumMatchScore else { continue }

            // Closer and better-matching wins. Accessibility frames are the
            // whole control (OCR boxes are only its text), so they get a
            // small edge when both describe the same thing.
            let sourceBonus = candidate.source == .accessibility ? 0.05 : 0
            let rank = score - 0.3 * Double(distance / radius) + sourceBonus
            let area = frame.width * frame.height
            if let current = best {
                let isClearlyBetter = rank > current.rank + 0.001
                let isTieButTighter = abs(rank - current.rank) <= 0.001 && area < current.area
                guard isClearlyBetter || isTieButTighter else { continue }
            }
            best = (candidate, text, score, rank, area)
        }

        guard let best else {
            return PointSnapResult(rawPoint: rawPoint, snappedPoint: rawPoint, matchedCandidate: nil, matchedText: nil, matchScore: 0)
        }
        let frame = best.candidate.frame.standardized
        return PointSnapResult(
            rawPoint: rawPoint,
            snappedPoint: CGPoint(x: frame.midX, y: frame.midY),
            matchedCandidate: best.candidate,
            matchedText: best.text,
            matchScore: best.score
        )
    }

    static func distanceFromPoint(_ point: CGPoint, to frame: CGRect) -> CGFloat {
        let horizontalGap = max(frame.minX - point.x, 0, point.x - frame.maxX)
        let verticalGap = max(frame.minY - point.y, 0, point.y - frame.maxY)
        return hypot(horizontalGap, verticalGap)
    }

    // MARK: - Label matching

    /// The brain's label split into the words that must appear on the
    /// control ("Share") and the words that describe what kind of control it
    /// is ("button"), which hint at an Accessibility role instead.
    struct LabelQuery {
        let contentWords: [(word: String, weight: Double)]
        let roleHints: Set<String>

        init(label: String) {
            var contentWords: [(String, Double)] = []
            var roleHints: Set<String> = []
            for word in PointSnapper.normalizedWords(label) {
                if let roles = PointSnapper.roleHintsByWord[word] {
                    roleHints.formUnion(roles)
                    // "search" and "menu" are often also the visible text.
                    if PointSnapper.roleWordsThatAreAlsoText.contains(word) { contentWords.append((word, 0.5)) }
                } else if PointSnapper.fillerWords.contains(word) {
                    continue
                } else {
                    contentWords.append((word, PointSnapper.weakWords.contains(word) ? 0.35 : 1))
                }
            }
            self.contentWords = contentWords
            self.roleHints = roleHints
        }
    }

    static func matchScore(query: LabelQuery, candidate: PointingCandidate) -> (score: Double, text: String?) {
        let roleMatches = candidate.role.map { query.roleHints.contains($0) } ?? false
        let hasTextWords = query.contentWords.contains { $0.weight >= 1 }

        var bestTextScore = 0.0
        var bestText: String?
        for text in candidate.texts {
            let textScore = textMatchScore(query: query, text: text)
            if textScore > bestTextScore {
                bestTextScore = textScore
                bestText = text
            }
        }

        if !hasTextWords {
            // A label like "search field" names only a kind of control.
            // Matching text still separates "File menu" from "Edit".
            guard roleMatches else { return (bestTextScore, bestText) }
            return (max(bestTextScore, minimumMatchScore + 0.3 * bestTextScore), bestText ?? candidate.role)
        }
        let roleBonus = roleMatches ? 0.15 : 0
        return (min(1, bestTextScore + roleBonus), bestText)
    }

    static func textMatchScore(query: LabelQuery, text: String) -> Double {
        let candidateWords = normalizedWords(text)
        guard !query.contentWords.isEmpty, !candidateWords.isEmpty else { return 0 }
        var matchedWeight = 0.0
        var totalWeight = 0.0
        var matchedCandidateWordIndices: Set<Int> = []
        for (word, weight) in query.contentWords {
            totalWeight += weight
            if let index = candidateWords.indices.first(where: { !matchedCandidateWordIndices.contains($0) && wordsMatch(word, candidateWords[$0]) }) {
                matchedCandidateWordIndices.insert(index)
                matchedWeight += weight
            }
        }
        guard matchedWeight > 0 else { return 0 }
        let recall = matchedWeight / totalWeight
        let precision = Double(matchedCandidateWordIndices.count) / Double(candidateWords.count)
        return recall * (0.6 + 0.4 * precision)
    }

    /// Exact, plural/prefix ("download" ~ "downloads"), or one or two typos
    /// for long words (OCR misreads).
    static func wordsMatch(_ labelWord: String, _ candidateWord: String) -> Bool {
        if labelWord == candidateWord { return true }
        let shorter = labelWord.count <= candidateWord.count ? labelWord : candidateWord
        let longer = labelWord.count <= candidateWord.count ? candidateWord : labelWord
        if shorter.count >= 4, longer.hasPrefix(shorter), Double(shorter.count) / Double(longer.count) >= 0.75 { return true }
        let allowedEdits = longer.count >= 9 ? 2 : (longer.count >= 5 ? 1 : 0)
        guard allowedEdits > 0, longer.count - shorter.count <= allowedEdits else { return false }
        return editDistance(labelWord, candidateWord, limit: allowedEdits) <= allowedEdits
    }

    static func normalizedWords(_ text: String) -> [String] {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
    }

    private static func editDistance(_ first: String, _ second: String, limit: Int) -> Int {
        let firstCharacters = Array(first)
        let secondCharacters = Array(second)
        var previousRow = Array(0...secondCharacters.count)
        for (firstIndex, firstCharacter) in firstCharacters.enumerated() {
            var currentRow = [firstIndex + 1] + Array(repeating: 0, count: secondCharacters.count)
            for (secondIndex, secondCharacter) in secondCharacters.enumerated() {
                let substitutionCost = firstCharacter == secondCharacter ? 0 : 1
                currentRow[secondIndex + 1] = min(previousRow[secondIndex + 1] + 1, currentRow[secondIndex] + 1, previousRow[secondIndex] + substitutionCost)
            }
            if currentRow.min() ?? 0 > limit { return limit + 1 }
            previousRow = currentRow
        }
        return previousRow[secondCharacters.count]
    }

    private static let buttonRoles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXDisclosureTriangle", "AXDockItem", "AXMenuBarItem"]
    private static let textInputRoles: Set<String> = ["AXTextField", "AXSearchField", "AXTextArea", "AXComboBox"]

    static let roleHintsByWord: [String: Set<String>] = [
        "button": buttonRoles, "btn": buttonRoles, "icon": buttonRoles.union(["AXImage"]),
        "tab": ["AXRadioButton", "AXTab"],
        "menu": ["AXMenuBarItem", "AXMenuItem", "AXMenuButton", "AXPopUpButton"],
        "field": textInputRoles, "textbox": textInputRoles, "input": textInputRoles, "box": textInputRoles,
        "search": textInputRoles, "searchbar": textInputRoles,
        "checkbox": ["AXCheckBox"], "toggle": ["AXCheckBox", "AXSwitch"], "switch": ["AXCheckBox", "AXSwitch"],
        "link": ["AXLink"], "slider": ["AXSlider"],
        "dropdown": ["AXPopUpButton", "AXComboBox", "AXMenuButton"], "popup": ["AXPopUpButton"], "picker": ["AXPopUpButton", "AXComboBox"],
        "row": ["AXRow", "AXCell"], "cell": ["AXCell"],
    ]
    static let roleWordsThatAreAlsoText: Set<String> = ["search", "menu"]
    static let fillerWords: Set<String> = [
        "the", "a", "an", "this", "that", "your", "my", "on", "in", "at", "of", "to", "for", "with", "and",
        "here", "top", "bottom", "left", "right", "corner", "upper", "lower", "bar", "area", "control", "option",
    ]
    /// Describe the target but often aren't printed on it ("Downloads folder").
    static let weakWords: Set<String> = ["folder", "file", "app", "application", "window", "page", "item", "label", "text", "list", "panel", "toolbar", "sidebar", "section", "settings", "setting", "preferences", "options", "pane"]
}
