// Strips the brain's pointing metadata even when its tag spans several tokens.
import Foundation

nonisolated struct SpeechSentenceChunker {
    private var pending = ""
    private var tagPrefix = ""
    private var insidePointTag = false

    mutating func append(_ chunk: String) -> [String] {
        for character in chunk {
            if insidePointTag {
                if character == "]" { insidePointTag = false }
            } else if character == "[" {
                pending += tagPrefix
                tagPrefix = "["
            } else if !tagPrefix.isEmpty {
                tagPrefix.append(character)
                if tagPrefix == "[POINT:" {
                    insidePointTag = true
                    tagPrefix = ""
                } else if !"[POINT:".hasPrefix(tagPrefix) {
                    pending += tagPrefix
                    tagPrefix = ""
                }
            } else {
                pending.append(character)
            }
        }

        var sentences: [String] = []
        while let boundary = nextBoundary() {
            if let sentence = cleaned(pending[..<boundary]) { sentences.append(sentence) }
            pending.removeSubrange(..<boundary)
        }
        return sentences
    }

    mutating func finish() -> [String] {
        defer { self = Self() }
        return cleaned(pending[...]).map { [$0] } ?? []
    }

    private func nextBoundary() -> String.Index? {
        let prefix = pending.prefix(400)
        for index in prefix.indices {
            let character = pending[index]
            let after = pending.index(after: index)
            if character == "\n" { return after }
            guard ".!?…।！？。".contains(character) else { continue }
            var boundary = after
            while boundary < pending.endIndex && "”’\"'»)]".contains(pending[boundary]) {
                boundary = pending.index(after: boundary)
            }
            guard boundary == pending.endIndex || pending[boundary].isWhitespace else { continue }
            if character == "." {
                // A token can end halfway through a decimal or after a title.
                let word = String(pending[..<index].reversed().prefix { $0.isLetter || $0 == "." }.reversed()).lowercased()
                if ["dr", "mr", "mrs", "ms", "prof", "e.g", "i.e"].contains(word) { continue }
                if after == pending.endIndex && pending[..<index].last?.isNumber == true { continue }
            }
            return boundary
        }
        // Bound requests even when the model produces a long unpunctuated run.
        if pending.count > 400 {
            let limit = pending.index(pending.startIndex, offsetBy: 400)
            if let space = pending[..<limit].lastIndex(where: \.isWhitespace) { return pending.index(after: space) }
            return limit
        }
        return nil
    }

    private func cleaned(_ text: Substring) -> String? {
        let sentence = text.filter { !"*`".contains($0) }.trimmingCharacters(in: .whitespacesAndNewlines)
        return sentence.isEmpty ? nil : sentence
    }
}
