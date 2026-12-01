//
//  TabRegistry.swift
//  Luno
//
//  Every tab Luno opened, and what "the video tab", "that YouTube tab", "the
//  tab you opened" and "close all your tabs" mean (Prompt 12H FIX 3). The
//  extension is the source of truth (it keeps Luno's tabs in session
//  storage); this resolves references against its list and closes tabs
//  through it, in the background, without ever switching to them.
//

import Foundation

nonisolated struct LunoTab: Equatable, Sendable {
    var tabID: Int
    var title: String
    var url: String
    /// What the task was for (the start of its goal).
    var purpose: String
    var taskID: String?
    var isPlayingMedia: Bool
    var openedAt: Date

    init(tabID: Int, title: String, url: String, purpose: String, taskID: String?, isPlayingMedia: Bool, openedAt: Date) {
        self.tabID = tabID; self.title = title; self.url = url; self.purpose = purpose
        self.taskID = taskID; self.isPlayingMedia = isPlayingMedia; self.openedAt = openedAt
    }

    init?(_ object: [String: Any]) {
        guard let id = (object["tabId"] as? NSNumber)?.intValue else { return nil }
        self.init(tabID: id, title: object["title"] as? String ?? "", url: object["url"] as? String ?? "",
                  purpose: object["purpose"] as? String ?? "", taskID: object["taskId"] as? String,
                  isPlayingMedia: object["audible"] as? Bool ?? false,
                  openedAt: Date(timeIntervalSince1970: ((object["openedAt"] as? NSNumber)?.doubleValue ?? 0) / 1000))
    }

    var host: String { URL(string: url)?.host?.replacingOccurrences(of: "www.", with: "") ?? "" }
    /// "YouTube · Roblox Just Made Luau So Much Cleaner"
    var pickerLabel: String { [host, title].filter { !$0.isEmpty }.joined(separator: " · ") }

    var looksLikeVideo: Bool {
        isPlayingMedia || ["youtube.com", "youtu.be", "vimeo.com", "twitch.tv", "netflix.com", "hotstar.com", "primevideo.com"].contains { host.hasSuffix($0) }
            || title.lowercased().contains("video")
    }
}

nonisolated enum TabReference: Equatable, Sendable {
    /// "close all your tabs": every tab Luno opened, never the user's.
    case allOfLunos
    /// "the video tab", "that YouTube tab", "the tab you opened": the words that describe it.
    case described([String])
}

nonisolated enum TabCloseCommand {
    private static let closeWords: Set<String> = ["close", "shut", "kill", "remove", "band", "hatao", "hata"]
    private static let tabWords: Set<String> = ["tab", "tabs", "video", "videos", "youtube"]
    private static let filler: Set<String> = ["close", "shut", "kill", "remove", "the", "a", "that", "this", "those", "these", "tab", "tabs", "you",
                                              "opened", "open", "your", "please", "one", "ones", "luno", "for", "me", "it", "now", "just", "band",
                                              "karo", "kar", "do", "wala", "wali", "hatao", "hata", "jo", "tumne", "kholi", "khola", "and", "say",
                                              "closed", "quietly", "happy", "ok", "okay", "all", "every", "sab", "saare", "in", "of", "background"]

    /// nil unless the words ask to close a tab or a video.
    static func parse(_ transcript: String) -> TabReference? {
        let words = TabTargetPolicy.normalized(transcript).split(separator: " ").map { String($0).trimmingCharacters(in: CharacterSet(charactersIn: "'")) }
        guard words.contains(where: closeWords.contains), words.contains(where: tabWords.contains) else { return nil }
        // "close my tab" / "this tab" is the user's own: not Luno's to resolve.
        let text = " " + words.joined(separator: " ") + " "
        if [" my tab", " my tabs", " this tab "].contains(where: text.contains) && !text.contains(" you ") { return nil }
        if words.contains(where: { ["all", "every", "sab", "saare"].contains($0) }) { return .allOfLunos }
        return .described(words.filter { !filler.contains($0) && !$0.isEmpty })
    }

    /// The tabs a reference means: all of Luno's, or the best matches (several = ask).
    static func resolve(_ reference: TabReference, in tabs: [LunoTab]) -> [LunoTab] {
        switch reference {
        case .allOfLunos:
            return tabs
        case .described(let words):
            guard !tabs.isEmpty else { return [] }
            let wantsVideo = words.contains { ["video", "videos", "youtube", "music", "song", "playing", "gaana"].contains($0) }
            var pool = wantsVideo ? tabs.filter(\.looksLikeVideo) : tabs
            // Something playing beats a quiet video page.
            if wantsVideo, pool.contains(where: \.isPlayingMedia) { pool = pool.filter(\.isPlayingMedia) }
            let descriptive = words.filter { !["video", "videos", "playing"].contains($0) }
            if !descriptive.isEmpty {
                let scored = pool.map { tab -> (LunoTab, Int) in
                    let haystack = (tab.host + " " + tab.title + " " + tab.purpose).lowercased()
                    return (tab, descriptive.filter { haystack.contains($0) }.count)
                }
                let best = scored.map(\.1).max() ?? 0
                if best > 0 { pool = scored.filter { $0.1 == best }.map(\.0) }
            }
            return pool.sorted { $0.openedAt > $1.openedAt }
        }
    }
}

/// Lists and closes Luno's tabs through the extension; keeps a cached list so
/// routing can decide at once whether "close the video" means one of them.
@MainActor
final class TabRegistryController {
    let bridge: BrowserBridge
    private(set) var cachedTabs: [LunoTab] = []

    init(bridge: BrowserBridge) { self.bridge = bridge }

    @discardableResult
    func refresh() async -> [LunoTab] {
        guard bridge.isConnected, let reply = try? await bridge.send("agent.listTabs", timeout: .seconds(4), waitsForReconnect: false) else { return cachedTabs }
        cachedTabs = (reply["tabs"] as? [[String: Any]] ?? []).compactMap(LunoTab.init)
        return cachedTabs
    }

    /// Closes in the background; returns how many closed.
    func close(_ tabs: [LunoTab]) async throws -> Int {
        guard !tabs.isEmpty else { return 0 }
        let reply = try await bridge.send("agent.closeTabs", ["tabIds": tabs.map(\.tabID)], timeout: .seconds(8))
        let closed = Set((reply["closed"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue })
        cachedTabs.removeAll { closed.contains($0.tabID) }
        return closed.count
    }
}
