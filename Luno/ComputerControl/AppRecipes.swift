//
//  AppRecipes.swift
//  Luno
//
//  Short markdown tips per app (Recipes/recipe-*.md) on the fastest reliable
//  route: shortcuts, deep links, where things are. The planner gets the
//  recipe for the app in front and for the app the goal names.
//

import Foundation

nonisolated struct AppRecipe: Equatable, Sendable {
    let name: String
    /// App names and bundle ids (lowercased).
    let apps: [String]
    let sites: [String]
    /// Words in a goal that point to this app.
    let words: [String]
    /// The markdown body (without the front matter).
    let body: String

    /// Parses "---\napps: …\nsites: …\nwords: …\n---\n# Title\n…".
    static func parse(_ text: String, name: String) -> AppRecipe? {
        let parts = text.components(separatedBy: "---\n")
        guard parts.count >= 3 else { return nil }
        var fields: [String: [String]] = [:]
        for line in parts[1].split(separator: "\n") {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            fields[key] = line[line.index(after: colon)...].split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        }
        let body = parts[2...].joined(separator: "---\n").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty else { return nil }
        return AppRecipe(name: name, apps: fields["apps"] ?? [], sites: fields["sites"] ?? [], words: fields["words"] ?? [], body: body)
    }

    func matches(screen: ScreenSummary?) -> Bool { matchesSite(screen) || matchesApp(screen) }

    func matchesApp(_ screen: ScreenSummary?) -> Bool {
        guard let screen else { return false }
        return apps.contains(screen.appName.lowercased()) || screen.bundleID.map({ apps.contains($0.lowercased()) }) == true
    }

    func matchesSite(_ screen: ScreenSummary?) -> Bool {
        guard let host = screen?.host else { return false }
        return sites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    func matches(goal: String) -> Bool {
        let words = Set(goal.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let text = " " + goal.lowercased() + " "
        return self.words.contains { $0.contains(" ") ? text.contains(" \($0) ") : words.contains($0) }
    }
}

nonisolated enum AppRecipes {
    /// Bundled recipes; harnesses built from source read the folder next to this file.
    static let all: [AppRecipe] = {
        var urls = Bundle.main.urls(forResourcesWithExtension: "md", subdirectory: nil)?.filter { $0.lastPathComponent.hasPrefix("recipe-") } ?? []
        if urls.isEmpty {
            let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Recipes")
            urls = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "md" }
        }
        return urls.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).flatMap {
                AppRecipe.parse($0, name: url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "recipe-", with: ""))
            }
        }
    }()

    /// The site in front (Gmail in Chrome → Mail), the app in front, then one
    /// the goal names: at most two.
    static func recipes(goal: String, screen: ScreenSummary?, from recipes: [AppRecipe] = all) -> [AppRecipe] {
        var chosen: [AppRecipe] = []
        for candidate in [recipes.first { $0.matchesSite(screen) }, recipes.first { $0.matchesApp(screen) }, recipes.first { $0.matches(goal: goal) }] {
            if let candidate, !chosen.contains(candidate) { chosen.append(candidate) }
        }
        return Array(chosen.prefix(2))
    }
}
