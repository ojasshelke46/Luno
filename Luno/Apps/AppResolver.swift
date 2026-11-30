//
//  AppResolver.swift
//  Luno
//
//  Which installed app the user means. Indexed at launch and whenever an app
//  is installed, removed, launched or quit: /Applications, ~/Applications,
//  /System/Applications (and Utilities), CoreServices, and every running app,
//  with bundle ids, localized names and everyday aliases ("wa", "vs code",
//  "insta"). When the user names an installed app, Luno opens or drives that
//  app; it never searches the web for an app's name.
//

import AppKit
import Foundation

nonisolated struct InstalledApp: Equatable, Hashable, Sendable {
    let name: String
    let bundleID: String
    let url: URL
}

@MainActor
final class AppResolver {
    static let shared = AppResolver()

    /// Everyday names for apps, lowercased, to the app's usual name.
    nonisolated static let aliases: [String: String] = [
        "wa": "WhatsApp", "whats app": "WhatsApp", "whatsapp": "WhatsApp", "व्हाट्सएप": "WhatsApp", "वॉट्सऐप": "WhatsApp", "व्हाट्सऐप": "WhatsApp",
        "insta": "Instagram", "ig": "Instagram", "tg": "Telegram", "telegram": "Telegram", "टेलीग्राम": "Telegram",
        "vs code": "Visual Studio Code", "vscode": "Visual Studio Code", "visual studio": "Visual Studio Code",
        "chrome": "Google Chrome", "google chrome": "Google Chrome", "settings": "System Settings", "system preferences": "System Settings",
        "preferences": "System Settings", "imessage": "Messages", "i message": "Messages", "messages": "Messages", "sms": "Messages",
        "mail": "Mail", "apple mail": "Mail", "email": "Mail", "teams": "Microsoft Teams", "word": "Microsoft Word", "excel": "Microsoft Excel",
        "powerpoint": "Microsoft PowerPoint", "outlook": "Microsoft Outlook", "notes": "Notes", "calendar": "Calendar", "music": "Music",
        "apple music": "Music", "photos": "Photos", "finder": "Finder", "terminal": "Terminal", "spotify": "Spotify", "slack": "Slack",
        "zoom": "zoom.us", "discord": "Discord", "notion": "Notion", "figma": "Figma", "safari": "Safari", "facetime": "FaceTime",
        "app store": "App Store", "calculator": "Calculator", "reminders": "Reminders", "preview": "Preview", "textedit": "TextEdit",
    ]

    static let folders: [URL] = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities", "/System/Library/CoreServices",
    ].map { URL(fileURLWithPath: $0) } + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]

    private(set) var apps: [InstalledApp] = []
    private var byKey: [String: InstalledApp] = [:]
    private var observers: [NSObjectProtocol] = []
    private var folderWatchers: [DispatchSourceFileSystemObject] = []

    /// Tests pass their own list.
    init(apps: [InstalledApp]? = nil) {
        if let apps { index(apps) }
    }

    func start() {
        reindex()
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reindex() }
            })
        }
        // An app installed or removed: the folder changes.
        for folder in Self.folders.prefix(1) + [FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")] {
            let descriptor = open(folder.path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.reindex() } }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            folderWatchers.append(source)
        }
    }

    func reindex() {
        var found: [InstalledApp] = []
        for folder in Self.folders {
            let entries = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            for url in entries where url.pathExtension == "app" {
                if let app = Self.app(at: url) { found.append(app) }
            }
        }
        for running in NSWorkspace.shared.runningApplications where running.activationPolicy == .regular {
            if let url = running.bundleURL, let app = Self.app(at: url) { found.append(app) }
        }
        index(found)
    }

    nonisolated static func app(at url: URL) -> InstalledApp? {
        guard let bundle = Bundle(url: url), let bundleID = bundle.bundleIdentifier else { return nil }
        let name = (bundle.localizedInfoDictionary?["CFBundleDisplayName"] as? String)
            ?? (bundle.infoDictionary?["CFBundleDisplayName"] as? String)
            ?? FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        return InstalledApp(name: name, bundleID: bundleID, url: url)
    }

    private func index(_ found: [InstalledApp]) {
        var unique: [String: InstalledApp] = [:]
        for app in found where unique[app.bundleID] == nil { unique[app.bundleID] = app }
        apps = unique.values.sorted { $0.name < $1.name }
        byKey = [:]
        for app in apps {
            byKey[Self.key(app.name)] = byKey[Self.key(app.name)] ?? app
            byKey[Self.key(app.url.deletingPathExtension().lastPathComponent)] = byKey[Self.key(app.url.deletingPathExtension().lastPathComponent)] ?? app
        }
    }

    nonisolated static func key(_ name: String) -> String {
        name.lowercased().folding(options: [.diacriticInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber }
    }

    /// The installed app with this name or alias ("whatsapp", "wa", "VS Code"), or nil.
    func resolve(_ spoken: String) -> InstalledApp? {
        let lowered = spoken.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard !lowered.isEmpty else { return nil }
        let canonical = Self.aliases[lowered] ?? spoken
        if let exact = byKey[Self.key(canonical)] { return exact }
        let wanted = Self.key(canonical)
        guard wanted.count >= 4 else { return nil }
        // "whatsap", "telegrm": one slip in a longer name.
        return apps.first { app in
            let name = Self.key(app.name)
            return abs(name.count - wanted.count) <= 1 && ContactMatcher.editDistance(name, wanted) <= 1
        }
    }

    /// The longest installed app named anywhere in a sentence.
    func mentionedApp(in transcript: String) -> InstalledApp? {
        let words = IntentRouter.words(transcript)
        for length in stride(from: min(4, words.count), through: 1, by: -1) {
            for start in 0...(words.count - length) {
                let phrase = words[start..<(start + length)].joined(separator: " ")
                if Self.aliases[phrase] != nil || length > 1 || phrase.count >= 4, let app = resolve(phrase) { return app }
            }
        }
        return nil
    }

    nonisolated static let openVerbs: Set<String> = ["open", "launch", "start", "run", "switch", "go", "kholo", "khol", "chalao", "chala",
                                         "खोलो", "खोल", "चलाओ"]
    nonisolated static let openFillers: Set<String> = ["up", "to", "the", "app", "application", "do", "de", "dena", "please", "karo", "kar", "on", "my",
                                           "mera", "meri", "ko", "zara", "को", "दो", "ऐप"]

    /// "open WhatsApp", "WhatsApp kholo", "launch VS Code": the app, when the sentence is only that.
    func openRequest(_ transcript: String) -> InstalledApp? {
        let words = IntentRouter.content(transcript)
        guard words.contains(where: Self.openVerbs.contains) else { return nil }
        let rest = words.filter { !Self.openVerbs.contains($0) && !Self.openFillers.contains($0) }
        guard !rest.isEmpty, rest.count <= 4 else { return nil }
        return resolve(rest.joined(separator: " "))
    }
}
