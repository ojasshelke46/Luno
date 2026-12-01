//
//  SystemCommand.swift
//  Luno
//
//  Things Luno changes on the Mac directly, with no clicking: brightness,
//  volume, dark mode, Do Not Disturb, Wi‑Fi, Bluetooth, media, the user's
//  own Shortcuts, lock, sleep, screenshots, the desktop and Settings panes.
//  `SystemCommandParser` recognises short spoken or typed requests on the
//  Mac itself, so they happen instantly without a round trip to the brain.
//

import Foundation

nonisolated enum LevelChange: Equatable, Sendable {
    /// One step (10 points).
    case up, down
    /// Relative, in percentage points (negative is down).
    case by(Int)
    /// Absolute, 0–100.
    case to(Int)

    static let stepPoints = 10

    /// The new level (0–1) from the current one.
    func apply(to current: Double) -> Double {
        let value: Double
        switch self {
        case .up: value = current + Double(Self.stepPoints) / 100
        case .down: value = current - Double(Self.stepPoints) / 100
        case .by(let points): value = current + Double(points) / 100
        case .to(let percent): value = Double(percent) / 100
        }
        return min(max(value, 0), 1)
    }
}

nonisolated enum MediaKey: String, Equatable, Sendable {
    case playPause, play, pause, next, previous
}

nonisolated enum MediaPlayer: String, Equatable, Sendable {
    case spotify = "Spotify"
    case music = "Music"
}

/// A System Settings pane: `x-apple.systempreferences:<identifier>`.
nonisolated struct SettingsPane: Equatable, Sendable {
    let name: String
    /// The pane's extension bundle id, optionally with an `?anchor`.
    let identifier: String

    var url: URL { URL(string: "x-apple.systempreferences:\(identifier)") ?? URL(fileURLWithPath: "/System/Applications/System Settings.app") }
    /// The extension's bundle id without the anchor.
    var extensionIdentifier: String { String(identifier.split(separator: "?").first ?? "") }
}

nonisolated enum SystemCommand: Equatable, Sendable {
    case brightness(LevelChange)
    case volume(LevelChange)
    /// nil toggles.
    case mute(Bool?)
    /// nil toggles.
    case darkMode(Bool?)
    case doNotDisturb(Bool)
    case wifi(Bool)
    case bluetooth(Bool)
    /// nil player: the system media keys (whatever is playing).
    case media(MediaKey, player: MediaPlayer?)
    /// One of the user's own shortcuts, by name.
    case runShortcut(String)
    case lockScreen
    case sleepDisplay
    case screenshot
    case showDesktop
    case openSettings(SettingsPane)
    /// Adds the small "Luno Helper" shortcut that Do Not Disturb and
    /// Bluetooth run through. Shortcuts asks the user to confirm.
    case installHelperShortcut

    var name: String {
        switch self {
        case .brightness: "brightness"
        case .volume: "volume"
        case .mute: "mute"
        case .darkMode: "dark_mode"
        case .doNotDisturb: "do_not_disturb"
        case .wifi: "wifi"
        case .bluetooth: "bluetooth"
        case .media: "media"
        case .runShortcut: "run_shortcut"
        case .lockScreen: "lock_screen"
        case .sleepDisplay: "sleep_display"
        case .screenshot: "screenshot"
        case .showDesktop: "show_desktop"
        case .openSettings: "open_settings"
        case .installHelperShortcut: "install_helper_shortcut"
        }
    }
}

// MARK: - Settings panes

nonisolated enum SettingsPaneCatalog {
    /// Spoken names (longest first wins) → pane. Identifiers are checked
    /// against the Settings extensions installed with macOS by the tests.
    static let panes: [(names: [String], pane: SettingsPane)] = [
        (["screen recording"], .init(name: "Screen Recording", identifier: "com.apple.settings.PrivacySecurity.extension?Privacy_ScreenCapture")),
        (["microphone permission", "microphone access", "microphone privacy"],
         .init(name: "Microphone privacy", identifier: "com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")),
        (["accessibility permission", "accessibility access", "accessibility privacy"],
         .init(name: "Accessibility privacy", identifier: "com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility")),
        (["automation"], .init(name: "Automation", identifier: "com.apple.settings.PrivacySecurity.extension?Privacy_Automation")),
        (["input monitoring"], .init(name: "Input Monitoring", identifier: "com.apple.settings.PrivacySecurity.extension?Privacy_ListenEvent")),
        (["privacy and security", "privacy & security", "privacy", "security"],
         .init(name: "Privacy & Security", identifier: "com.apple.settings.PrivacySecurity.extension")),
        (["wifi", "wireless"], .init(name: "Wi‑Fi", identifier: "com.apple.wifi-settings-extension")),
        (["bluetooth"], .init(name: "Bluetooth", identifier: "com.apple.BluetoothSettings")),
        (["network", "internet", "vpn"], .init(name: "Network", identifier: "com.apple.Network-Settings.extension")),
        (["displays", "display", "monitor", "brightness", "night shift"], .init(name: "Displays", identifier: "com.apple.Displays-Settings.extension")),
        (["sound", "audio", "volume"], .init(name: "Sound", identifier: "com.apple.Sound-Settings.extension")),
        (["focus", "dnd"], .init(name: "Focus", identifier: "com.apple.Focus-Settings.extension")),
        (["notifications", "notification"], .init(name: "Notifications", identifier: "com.apple.Notifications-Settings.extension")),
        (["appearance", "dark mode", "theme"], .init(name: "Appearance", identifier: "com.apple.Appearance-Settings.extension")),
        (["wallpaper", "background"], .init(name: "Wallpaper", identifier: "com.apple.Wallpaper-Settings.extension")),
        (["desktop and dock", "desktop & dock", "dock", "mission control", "hot corners"],
         .init(name: "Desktop & Dock", identifier: "com.apple.Desktop-Settings.extension")),
        (["control center", "control centre", "menu bar"], .init(name: "Control Center", identifier: "com.apple.ControlCenter-Settings.extension")),
        (["battery", "energy", "power"], .init(name: "Battery", identifier: "com.apple.Battery-Settings.extension")),
        (["keyboard"], .init(name: "Keyboard", identifier: "com.apple.Keyboard-Settings.extension")),
        (["trackpad"], .init(name: "Trackpad", identifier: "com.apple.Trackpad-Settings.extension")),
        (["mouse"], .init(name: "Mouse", identifier: "com.apple.Mouse-Settings.extension")),
        (["accessibility"], .init(name: "Accessibility", identifier: "com.apple.Accessibility-Settings.extension")),
        (["screen time"], .init(name: "Screen Time", identifier: "com.apple.Screen-Time-Settings.extension")),
        (["lock screen"], .init(name: "Lock Screen", identifier: "com.apple.Lock-Screen-Settings.extension")),
        (["touch id", "password", "passwords"], .init(name: "Touch ID & Password", identifier: "com.apple.Touch-ID-Settings.extension")),
        (["users and groups", "users & groups", "users"], .init(name: "Users & Groups", identifier: "com.apple.Users-Groups-Settings.extension")),
        (["software update", "update", "updates"], .init(name: "Software Update", identifier: "com.apple.Software-Update-Settings.extension")),
        (["storage", "disk space"], .init(name: "Storage", identifier: "com.apple.settings.Storage")),
        (["date and time", "date & time", "date", "time"], .init(name: "Date & Time", identifier: "com.apple.Date-Time-Settings.extension")),
        (["language and region", "language & region", "language", "region"],
         .init(name: "Language & Region", identifier: "com.apple.Localization-Settings.extension")),
        (["login items", "startup items"], .init(name: "Login Items", identifier: "com.apple.LoginItems-Settings.extension")),
        (["sharing", "screen sharing", "file sharing"], .init(name: "Sharing", identifier: "com.apple.Sharing-Settings.extension")),
        (["airdrop", "handoff"], .init(name: "AirDrop & Handoff", identifier: "com.apple.AirDrop-Handoff-Settings.extension")),
        (["siri", "apple intelligence"], .init(name: "Siri", identifier: "com.apple.Siri-Settings.extension")),
        (["spotlight"], .init(name: "Spotlight", identifier: "com.apple.Spotlight-Settings.extension")),
        (["printers", "printer", "printers and scanners", "scanners"], .init(name: "Printers & Scanners", identifier: "com.apple.Print-Scan-Settings.extension")),
        (["time machine", "backup", "backups"], .init(name: "Time Machine", identifier: "com.apple.Time-Machine-Settings.extension")),
        (["about", "about this mac"], .init(name: "About", identifier: "com.apple.SystemProfiler.AboutExtension")),
        (["internet accounts", "accounts"], .init(name: "Internet Accounts", identifier: "com.apple.Internet-Accounts-Settings.extension")),
        (["apple id", "apple account", "icloud"], .init(name: "Apple Account", identifier: "com.apple.systempreferences.AppleIDSettings")),
    ]

    /// The pane named in `text` (already normalised), longest name first.
    static func pane(in text: String) -> SettingsPane? {
        let padded = " \(text) "
        let candidates = panes.flatMap { entry in entry.names.map { (name: $0, pane: entry.pane) } }
            .sorted { $0.name.count > $1.name.count }
        return candidates.first { padded.contains(" \($0.name) ") }?.pane
    }
}

// MARK: - Recognising requests

/// Recognises short requests like "brightness down 30%", "volume to 20",
/// "turn on dark mode", "wifi off", "next song on spotify", "run my Morning
/// shortcut". Anything longer or less certain returns nil and goes to the
/// brain, so a question about a setting is answered, not acted on.
nonisolated enum SystemCommandParser {
    static let maximumWords = 12

    static func parse(_ utterance: String) -> SystemCommand? {
        let text = normalise(utterance)
        var words = text.split(separator: " ").map(String.init)
        words = stripFillers(words)
        guard !words.isEmpty, words.count <= maximumWords else { return nil }
        if let first = words.first, questionWords.contains(first) { return nil }
        let sentence = words.joined(separator: " ")
        let wordSet = Set(words)

        if let command = helperInstall(sentence) { return command }
        if let command = shortcut(sentence) { return command }
        if let command = settingsPane(sentence, words: words) { return command }
        if let command = simplePhrases(sentence) { return command }

        // Requests that name something else are not for us ("send the wifi password").
        if !wordSet.isDisjoint(with: ["password", "passwords", "send", "share", "email", "message", "why", "how", "explain"]) { return nil }

        if sentence.contains("dark mode") || sentence.contains("dark theme") || sentence.contains("night mode") {
            if sentence.contains("toggle") || sentence.contains("switch dark") { return .darkMode(nil) }
            return .darkMode(onOff(wordSet) ?? (wordSet.contains("switch") || wordSet.contains("use") || words.first == "dark" ? true : nil))
        }
        if sentence.contains("light mode") || sentence.contains("light theme") {
            guard let state = onOff(wordSet) else { return (wordSet.contains("switch") || wordSet.contains("use") || words.first == "light") ? .darkMode(false) : nil }
            return .darkMode(!state)
        }
        if wordSet.contains("dnd") || sentence.contains("focus mode") || focusPhrase(sentence) {
            if wordSet.contains("toggle") { return nil }
            return onOff(wordSet).map { .doNotDisturb($0) }
        }
        if wordSet.contains("wifi") {
            return onOff(wordSet).map { .wifi($0) }
        }
        if wordSet.contains("bluetooth") {
            return onOff(wordSet).map { .bluetooth($0) }
        }
        if !wordSet.isDisjoint(with: ["mic", "microphone"]) { return nil }
        if wordSet.contains("unmute") { return .mute(false) }
        if wordSet.contains("mute") || wordSet.contains("silence") {
            if wordSet.contains("toggle") { return .mute(nil) }
            if sentence.contains("turn off mute") || sentence.contains("mute off") { return .mute(false) }
            return .mute(true)
        }
        let mentionsVolume = !wordSet.isDisjoint(with: ["volume", "louder", "quieter", "softer", "awaaz", "aawaz", "awaz"])
            || ((wordSet.contains("sound") || wordSet.contains("audio")) && words.count <= 6)
        if mentionsVolume {
            if (wordSet.contains("sound") || wordSet.contains("audio") || wordSet.contains("volume")) && onOff(wordSet) == false
                && !wordSet.contains("down") { return .mute(true) }
            if (wordSet.contains("sound") || wordSet.contains("audio")) && onOff(wordSet) == true { return .mute(false) }
            return level(words, wordSet, impliedUp: ["louder"], impliedDown: ["quieter", "softer"]).map { .volume($0) }
        }
        let mentionsBrightness = !wordSet.isDisjoint(with: ["brightness", "brighter", "dimmer", "brighten"])
            || (!wordSet.isDisjoint(with: ["screen", "display"]) && !wordSet.isDisjoint(with: ["dim", "bright", "darker"]))
            || words.first == "dim"
        if mentionsBrightness {
            return level(words, wordSet, impliedUp: ["brighter", "brighten", "bright"], impliedDown: ["dimmer", "dim", "darker"]).map { .brightness($0) }
        }
        return media(sentence, words: words, wordSet: wordSet)
    }

    // MARK: Pieces

    static let questionWords: Set<String> = ["how", "why", "what", "whats", "when", "where", "which", "who", "is", "are", "does", "should", "explain"]

    private static let leadingFillers: Set<String> = ["hey", "hi", "ok", "okay", "luno", "please", "can", "could", "would", "will", "you", "just", "kindly", "quickly", "also", "and", "now", "yaar"]
    private static let trailingFillers: Set<String> = ["please", "now", "thanks", "karo", "kar", "do", "de", "dena", "do na", "na", "for me", "yaar", "luno"]

    private static func stripFillers(_ words: [String]) -> [String] {
        var words = words
        while let first = words.first, leadingFillers.contains(first) { words.removeFirst() }
        // "for me" is two words.
        while true {
            if words.count >= 2, words.suffix(2).joined(separator: " ") == "for me" { words.removeLast(2); continue }
            if let last = words.last, trailingFillers.contains(last), words.count > 1 { words.removeLast(); continue }
            break
        }
        return words
    }

    /// Lowercases, folds Devanagari and spelling variants, keeps digits and %.
    static func normalise(_ utterance: String) -> String {
        var text = utterance.lowercased()
        let replacements: [(String, String)] = [
            ("wi-fi", "wifi"), ("wi fi", "wifi"), ("do not disturb", "dnd"), ("don't disturb", "dnd"), ("dont disturb", "dnd"),
            ("blue tooth", "bluetooth"), ("screen shot", "screenshot"), ("per cent", "%"), ("percent", "%"),
            ("ब्राइटनेस", "brightness"), ("वॉल्यूम", "volume"), ("वॉल्यूम", "volume"), ("आवाज़", "awaaz"), ("आवाज", "awaaz"),
            ("कम", "kam"), ("बढ़ाओ", "badhao"), ("बढ़ा", "badha"), ("ज़्यादा", "zyada"), ("ज्यादा", "zyada"),
            ("बंद", "band"), ("चालू", "chalu"), ("करो", "karo"), ("कर", "kar"), ("डार्क मोड", "dark mode"), ("वाईफाई", "wifi"),
            ("ब्लूटूथ", "bluetooth"), ("म्यूट", "mute"),
        ]
        for (from, to) in replacements { text = text.replacingOccurrences(of: from, with: to) }
        text = text.replacingOccurrences(of: "’", with: "'")
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: " %'"))
        text = String(text.unicodeScalars.map { allowed.contains($0) ? Character($0) : " " })
        text = text.replacingOccurrences(of: "'", with: "")
        text = text.replacingOccurrences(of: "%", with: " % ")
        return text.split(separator: " ").joined(separator: " ")
    }

    private static let onWords: Set<String> = ["on", "enable", "activate", "chalu", "chaalu", "start"]
    private static let offWords: Set<String> = ["off", "disable", "deactivate", "band", "bandh", "stop"]

    /// true for on, false for off, nil if neither or both.
    static func onOff(_ words: Set<String>) -> Bool? {
        let on = !words.isDisjoint(with: onWords), off = !words.isDisjoint(with: offWords)
        if on == off { return nil }
        return on
    }

    private static func focusPhrase(_ sentence: String) -> Bool {
        ["turn on focus", "turn off focus", "turn on my focus", "turn off my focus", "turn on the focus", "turn off the focus",
         "focus on", "focus off", "enable focus", "disable focus", "switch on focus", "switch off focus"]
            .contains { sentence == $0 || sentence.hasPrefix($0 + " ") && sentence.split(separator: " ").count <= 5 }
            && !sentence.contains("focus on the") && !sentence.contains("focus on this")
    }

    private static let upWords: Set<String> = ["up", "increase", "raise", "higher", "more", "badhao", "badha", "badhaao", "zyada", "jyada", "tez", "max", "maximum", "full"]
    private static let downWords: Set<String> = ["down", "decrease", "lower", "reduce", "less", "kam", "dheere", "dheema", "min", "minimum", "lowest"]

    /// "to 40" / "at 40" / "40%" → to(40); "down 30%" / "by 30" → by(±30); "up" → up.
    private static func level(_ words: [String], _ wordSet: Set<String>, impliedUp: Set<String>, impliedDown: Set<String>) -> LevelChange? {
        let goesUp = !wordSet.isDisjoint(with: upWords) || !wordSet.isDisjoint(with: impliedUp)
        let goesDown = !wordSet.isDisjoint(with: downWords) || !wordSet.isDisjoint(with: impliedDown)
        if wordSet.contains("max") || wordSet.contains("maximum") || wordSet.contains("full") { return .to(100) }
        if wordSet.contains("min") || wordSet.contains("minimum") || wordSet.contains("lowest") { return .to(0) }
        if wordSet.contains("half") { return .to(50) }
        if let index = words.firstIndex(where: { Int($0) != nil }), let number = Int(words[index]) {
            let amount = min(max(number, 0), 100)
            let before = index > 0 ? words[index - 1] : ""
            if before == "by" || (goesUp != goesDown && !["to", "at", "set"].contains(before) && !wordSet.contains("to")) {
                guard goesUp != goesDown else { return nil }
                return .by(goesUp ? amount : -amount)
            }
            return .to(amount)
        }
        if goesUp == goesDown { return nil }
        return goesUp ? .up : .down
    }

    private static func helperInstall(_ sentence: String) -> SystemCommand? {
        let phrases = ["set up the luno helper", "set up luno helper", "setup the luno helper", "setup luno helper", "install the luno helper",
                       "install luno helper", "add the luno helper", "add luno helper", "set up the helper shortcut", "add the helper shortcut",
                       "install the helper shortcut", "set up the helper", "add the helper"]
        return phrases.contains(where: { sentence.hasPrefix($0) }) ? .installHelperShortcut : nil
    }

    /// "run my Morning shortcut", "run the shortcut Morning", "run shortcut Morning".
    private static func shortcut(_ sentence: String) -> SystemCommand? {
        let verbs = ["run", "start", "launch", "trigger", "chalao", "chala"]
        let words = sentence.split(separator: " ").map(String.init)
        guard let first = words.first, verbs.contains(first), words.contains("shortcut") else { return nil }
        var rest = Array(words.dropFirst())
        if rest.first == "my" || rest.first == "the" { rest.removeFirst() }
        if rest.first == "shortcut" {
            rest.removeFirst()
            if rest.first == "called" || rest.first == "named" { rest.removeFirst() }
        } else if rest.last == "shortcut" {
            rest.removeLast()
        } else {
            return nil
        }
        let name = rest.joined(separator: " ")
        guard !name.isEmpty, name != "luno helper" else { return nil }
        return .runShortcut(name)
    }

    private static func settingsPane(_ sentence: String, words: [String]) -> SystemCommand? {
        guard let first = words.first, ["open", "show", "go"].contains(first) else { return nil }
        guard sentence.contains("settings") || sentence.contains("setting") || sentence.contains("preferences") || sentence.contains("pane") else { return nil }
        let stripped = sentence.replacingOccurrences(of: "system settings", with: " ").replacingOccurrences(of: "system preferences", with: " ")
        return SettingsPaneCatalog.pane(in: stripped.split(separator: " ").joined(separator: " ")).map { .openSettings($0) }
    }

    private static func simplePhrases(_ sentence: String) -> SystemCommand? {
        let lock = ["lock the screen", "lock screen", "lock my screen", "lock my mac", "lock the mac", "lock my computer", "lock my laptop", "lock the computer", "lock the laptop", "lock it"]
        if lock.contains(sentence) { return .lockScreen }
        let sleep = ["sleep the display", "sleep display", "put the display to sleep", "put the screen to sleep", "turn off the display", "turn off the screen",
                     "turn off the monitor", "turn the display off", "turn the screen off", "display off", "screen off", "sleep the screen"]
        if sleep.contains(sentence) { return .sleepDisplay }
        let screenshot = ["take a screenshot", "take screenshot", "screenshot", "grab a screenshot", "capture the screen", "capture my screen",
                          "take a screenshot of the screen", "take a screenshot of my screen", "screenshot the screen", "screenshot lo", "screenshot le lo"]
        if screenshot.contains(sentence) { return .screenshot }
        let desktop = ["show desktop", "show the desktop", "show me the desktop", "show my desktop", "hide all windows", "hide everything", "clear the screen"]
        if desktop.contains(sentence) { return .showDesktop }
        return nil
    }

    private static func media(_ sentence: String, words: [String], wordSet: Set<String>) -> SystemCommand? {
        guard words.count <= 6 else { return nil }
        var player: MediaPlayer?
        var core = words
        if wordSet.contains("spotify") { player = .spotify; core.removeAll { ["on", "in", "spotify"].contains($0) } }
        if sentence.contains("apple music") || sentence.contains("in music") || sentence.contains("on music") || sentence.contains("music app") {
            player = .music
            core.removeAll { ["on", "in", "apple", "app"].contains($0) }
            if core.last == "music" { core.removeLast() }
        }
        let rest = core.joined(separator: " ")
        let objects = ["", "music", "the music", "song", "the song", "this song", "track", "the track", "this track", "playback", "it", "the video", "video", "gaana", "gana"]
        func matches(_ verbs: [String], bareVerb: Bool = true) -> Bool {
            verbs.contains { verb in objects.contains { object in
                object.isEmpty ? (bareVerb && rest == verb) : rest == "\(verb) \(object)"
            } }
        }
        if matches(["pause", "stop"]) || rest == "pause karo" || rest == "gaana band" { return .media(.pause, player: player) }
        if matches(["play", "resume", "continue", "unpause"]) { return .media(.play, player: player) }
        // A bare "next" or "skip" is too ambiguous (a walkthrough, a form): it needs "song" or "track".
        if matches(["next", "skip", "play next", "play the next"], bareVerb: false) || ["next song", "next track", "skip song", "skip this", "agla gaana", "agla song"].contains(rest) {
            return .media(.next, player: player)
        }
        if matches(["previous", "play previous", "play the previous", "go back to the previous"], bareVerb: false)
            || ["previous song", "previous track", "last song", "go back a song", "play the last song", "pichla gaana", "pichla song"].contains(rest) {
            return .media(.previous, player: player)
        }
        if rest == "play pause" || rest == "toggle playback" { return .media(.playPause, player: player) }
        return nil
    }
}
