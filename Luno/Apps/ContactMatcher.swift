//
//  ContactMatcher.swift
//  Luno
//
//  Finds the person the user named among their contacts and the chat names
//  Luno has seen, across spellings and scripts: "Rahul" = "राहुल", "Aman
//  Sharma" = "aman", "Prriya" = "Priya". Devanagari is transliterated to a
//  plain Latin key and both sides are normalised (aa/a, ee/i, w/v, doubled
//  letters), then compared by edit distance.
//

import Contacts
import Foundation

nonisolated enum ContactMatcher {
    struct Match: Equatable, Sendable {
        let name: String
        let score: Double
    }

    // MARK: Transliteration

    // Tables by Unicode scalar: a Swift Character is a whole syllable ("रा"), so the
    // transliteration walks scalars (consonant, vowel sign, virama) instead.
    private static let consonants: [UInt32: String] = [
        0x915: "k", 0x916: "kh", 0x917: "g", 0x918: "gh", 0x919: "n", 0x91A: "ch", 0x91B: "chh", 0x91C: "j", 0x91D: "jh", 0x91E: "n",
        0x91F: "t", 0x920: "th", 0x921: "d", 0x922: "dh", 0x923: "n", 0x924: "t", 0x925: "th", 0x926: "d", 0x927: "dh", 0x928: "n",
        0x92A: "p", 0x92B: "ph", 0x92C: "b", 0x92D: "bh", 0x92E: "m", 0x92F: "y", 0x930: "r", 0x932: "l", 0x933: "l", 0x935: "v",
        0x936: "sh", 0x937: "sh", 0x938: "s", 0x939: "h", 0x958: "q", 0x959: "kh", 0x95A: "g", 0x95B: "z", 0x95C: "r", 0x95D: "rh", 0x95E: "f",
    ]
    private static let vowels: [UInt32: String] = [
        0x905: "a", 0x906: "a", 0x907: "i", 0x908: "i", 0x909: "u", 0x90A: "u", 0x90F: "e", 0x910: "ai", 0x913: "o", 0x914: "au",
        0x90B: "ri", 0x911: "o",
    ]
    private static let signs: [UInt32: String] = [
        0x93E: "a", 0x93F: "i", 0x940: "i", 0x941: "u", 0x942: "u", 0x947: "e", 0x948: "ai", 0x94B: "o", 0x94C: "au", 0x943: "ri", 0x949: "o",
        0x902: "n", 0x901: "n", 0x903: "h",
    ]
    private static let virama: UInt32 = 0x94D
    private static let nukta: UInt32 = 0x93C

    /// True for a letter of any Indic script Luno transliterates (Devanagari through Malayalam).
    static func isIndic(_ scalar: Unicode.Scalar) -> Bool { (0x0900...0x0D7F).contains(scalar.value) }

    /// Gujarati, Bengali, Gurmukhi, Odia, Tamil, Telugu, Kannada and Malayalam
    /// follow Devanagari's layout block by block (ISCII order), so a letter's
    /// offset in its block is the same letter in Devanagari: "પાર્થ" → "पार्थ".
    /// Speech-to-text writes names in whichever script it heard (12K: "Parth"
    /// came back in Gujarati and matched nobody).
    static func devanagari(_ scalar: Unicode.Scalar) -> Unicode.Scalar {
        guard (0x0980...0x0D7F).contains(scalar.value) else { return scalar }
        return Unicode.Scalar(0x0900 + (scalar.value & 0x7F)) ?? scalar
    }

    /// Any Indic script to plain Latin letters, with the inherent "a" dropped at a word's end ("राहुल" → "rahul").
    static func latin(_ text: String) -> String {
        // Nukta forms (क़, ज़, ड़…) as single scalars where Unicode has them.
        let scalars = Array(text.precomposedStringWithCanonicalMapping.unicodeScalars).map(devanagari).filter { $0.value != nukta }
        var out = ""
        var index = 0
        while index < scalars.count {
            let value = scalars[index].value
            if let consonant = consonants[value] {
                out += consonant
                let next = index + 1 < scalars.count ? scalars[index + 1].value : nil
                if next == virama { index += 2; continue }
                if let next, let sign = signs[next], !(next == 0x902 || next == 0x901 || next == 0x903) {
                    out += sign
                    index += 2
                    continue
                }
                // The inherent "a", except at the end of a word.
                let endsWord = next == nil || !(consonants[next!] != nil || vowels[next!] != nil || signs[next!] != nil)
                if !endsWord { out += "a" }
            } else if let vowel = vowels[value] {
                out += vowel
            } else if let sign = signs[value] {
                out += sign
            } else if value != virama {
                out.unicodeScalars.append(scalars[index])
            }
            index += 1
        }
        return out
    }

    /// A spelling-insensitive key: Latin letters only, common variants folded.
    static func key(_ name: String) -> String {
        var text = latin(name).lowercased().folding(options: .diacriticInsensitive, locale: nil)
        text = text.filter { $0.isLetter || $0 == " " }
        for (from, to) in [("aa", "a"), ("ee", "i"), ("oo", "u"), ("w", "v"), ("ph", "f"), ("z", "j"), ("y", "i"), ("q", "k")] {
            text = text.replacingOccurrences(of: from, with: to)
        }
        // Doubled letters ("prriya", "anna" vs "ana").
        var folded = ""
        for character in text where folded.last != character || character == " " { folded.append(character) }
        return folded.split(separator: " ").joined(separator: " ")
    }

    static func editDistance(_ first: String, _ second: String) -> Int {
        let a = Array(first), b = Array(second)
        if a.isEmpty { return b.count }
        if b.isEmpty { return a.count }
        var previous = Array(0...b.count)
        for i in 1...a.count {
            var current = [i] + [Int](repeating: 0, count: b.count)
            for j in 1...b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count]
    }

    /// How well a spoken name fits a contact, 0…1. Every spoken word must fit a word of the contact.
    static func score(_ spoken: String, _ contact: String) -> Double {
        let wanted = key(spoken).split(separator: " ").map(String.init), have = key(contact).split(separator: " ").map(String.init)
        guard !wanted.isEmpty, !have.isEmpty else { return 0 }
        var total = 0.0
        for word in wanted {
            let best = have.map { candidate -> Double in
                if candidate == word { return 1 }
                if candidate.hasPrefix(word), word.count >= 3 { return 0.9 }
                let distance = editDistance(word, candidate)
                let allowed = word.count >= 6 ? 2 : word.count >= 4 ? 1 : 0
                return distance <= allowed ? 1 - Double(distance) / Double(max(word.count, candidate.count)) : 0
            }.max() ?? 0
            if best == 0 { return 0 }
            total += best
        }
        // A full-name match beats a first-name match ("Rahul Sharma" said, "Rahul Sharma" saved).
        let coverage = Double(wanted.count) / Double(have.count)
        return total / Double(wanted.count) * (0.85 + 0.15 * min(coverage, 1))
    }

    /// Contacts that fit, best first.
    static func rank(_ spoken: String, in names: [String]) -> [Match] {
        var seen = Set<String>()
        return names.compactMap { name -> Match? in
            guard seen.insert(name.lowercased()).inserted else { return nil }
            let value = score(spoken, name)
            return value >= 0.7 ? Match(name: name, score: value) : nil
        }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.name.count < $1.name.count }
    }

    enum Resolution: Equatable, Sendable {
        /// Nobody matched: use the name as said.
        case unknown(String)
        case one(String)
        /// Several fit about as well: ask which.
        case ambiguous([String])
    }

    static func resolve(_ spoken: String, in names: [String]) -> Resolution {
        let matches = rank(spoken, in: names)
        guard let best = matches.first else { return .unknown(spoken) }
        let close = matches.filter { best.score - $0.score < 0.06 }
        return close.count > 1 ? .ambiguous(Array(close.prefix(4).map(\.name))) : .one(best.name)
    }
}

/// The names Luno can match against: macOS Contacts (with permission) and
/// people the user has messaged through Luno.
@MainActor
final class ContactDirectory {
    static let shared = ContactDirectory()
    var extraNames: () -> [String] = { [] }
    private var cached: [String]?

    /// Only the real app reads Contacts; test harnesses never touch the user's address book.
    var hasContactsAccess: Bool {
        Bundle.main.bundleIdentifier == "in.luno.app" && CNContactStore.authorizationStatus(for: .contacts) == .authorized
    }

    func requestContactsAccess() async -> Bool {
        let granted = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        cached = nil
        return granted
    }

    func names() -> [String] {
        if cached == nil {
            var found: [String] = []
            if hasContactsAccess {
                let request = CNContactFetchRequest(keysToFetch: [CNContactGivenNameKey, CNContactFamilyNameKey, CNContactNicknameKey] as [CNKeyDescriptor])
                try? CNContactStore().enumerateContacts(with: request) { contact, _ in
                    let full = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                    if !full.isEmpty { found.append(full) }
                    if !contact.nickname.isEmpty { found.append(contact.nickname) }
                }
            }
            cached = found
        }
        return (cached ?? []) + extraNames()
    }

    func forget() { cached = nil }
}
