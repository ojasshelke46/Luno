//
//  LessonPack.swift
//  Luno
//
//  A lesson pack is a JSON file of steps for a guided walkthrough:
//
//    {
//      "title": "Set up Git",
//      "goal": "Install Git, introduce yourself to it and make a first commit.",
//      "keywords": ["git", "version control"],          // optional, helps "teach me git" find it
//      "steps": [
//        { "instruction": "Open Terminal.",
//          "targetHint": "Spotlight (⌘ Space), type Terminal",  // optional: where to point
//          "check": "A Terminal window is open and in front." } // what "done" looks like on screen
//      ]
//    }
//
//  Packs live in ~/Library/Application Support/Luno/lessons/*.json. The
//  sample packs are written there on first use; edits are never overwritten.
//

import Combine
import Foundation

struct LessonPack: Codable, Equatable, Identifiable, Sendable {
    struct Step: Codable, Equatable, Sendable {
        var instruction: String
        var targetHint: String?
        var check: String
    }

    /// File name without ".json". Not stored in the file.
    var id: String = ""
    var title: String
    var goal: String
    var keywords: [String]?
    var steps: [Step]

    enum CodingKeys: String, CodingKey { case title, goal, keywords, steps }

    static func decode(_ data: Data, id: String) throws -> LessonPack {
        var pack = try JSONDecoder().decode(LessonPack.self, from: data)
        pack.id = id
        pack.title = pack.title.trimmingCharacters(in: .whitespacesAndNewlines)
        pack.steps = pack.steps.filter { !$0.instruction.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !pack.title.isEmpty else { throw BrainFailure("Lesson \(id) has no title") }
        guard !pack.steps.isEmpty else { throw BrainFailure("Lesson \(id) has no steps") }
        guard pack.steps.count <= 40 else { throw BrainFailure("Lesson \(id) has more than 40 steps") }
        return pack
    }
}

@MainActor
final class LessonPackLibrary: ObservableObject {
    @Published private(set) var packs: [LessonPack] = []
    /// Files that failed to load, with the reason, for the panel.
    @Published private(set) var loadProblems: [String] = []

    let directory: URL

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Luno/lessons", isDirectory: true)
    }

    init(directory: URL = LessonPackLibrary.defaultDirectory) {
        self.directory = directory
    }

    /// Writes any missing sample pack, then loads every pack in the folder.
    func reload() {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        for sample in LessonPackSamples.all {
            let url = directory.appendingPathComponent("\(sample.id).json")
            if !fileManager.fileExists(atPath: url.path) {
                try? Data(sample.json.utf8).write(to: url, options: .atomic)
            }
        }
        var loaded: [LessonPack] = []
        var problems: [String] = []
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        for file in files.filter({ $0.pathExtension.lowercased() == "json" }).sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let id = file.deletingPathExtension().lastPathComponent
            do {
                loaded.append(try LessonPack.decode(Data(contentsOf: file), id: id))
            } catch {
                problems.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        packs = loaded
        loadProblems = problems
    }

    /// The pack a request like "teach me git" or "walk me through Google
    /// Sheets" is about, if one clearly matches.
    func pack(matching request: String) -> LessonPack? {
        Self.bestPack(matching: request, in: packs)
    }

    nonisolated static func bestPack(matching request: String, in packs: [LessonPack]) -> LessonPack? {
        let requestWords = Set(PointSnapper.normalizedWords(request).filter { !ignoredRequestWords.contains($0) })
        guard !requestWords.isEmpty else { return nil }
        var best: (pack: LessonPack, score: Int)?
        for pack in packs {
            let packWords = Set(PointSnapper.normalizedWords(([pack.title, pack.id.replacingOccurrences(of: "-", with: " ")] + (pack.keywords ?? [])).joined(separator: " "))
                .filter { !ignoredRequestWords.contains($0) })
            let score = requestWords.filter { requestWord in packWords.contains { PointSnapper.wordsMatch(requestWord, $0) } }.count
            if score > 0, score > (best?.score ?? 0) { best = (pack, score) }
        }
        return best?.pack
    }

    private nonisolated static let ignoredRequestWords: Set<String> = [
        "walk", "me", "through", "teach", "show", "how", "to", "guide", "help", "with", "a", "an", "the", "my", "i", "want",
        "learn", "lesson", "tutorial", "step", "by", "steps", "please", "can", "you", "do", "set", "up", "setup", "first", "basics",
        "start", "begin", "using", "use", "new", "make", "create", "project", "mujhe", "sikhao", "batao", "kaise", "karna", "hai",
    ]
}
