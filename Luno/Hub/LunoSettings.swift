//
//  LunoSettings.swift
//  Luno
//
//  Every user preference in one place, saved in UserDefaults and published
//  so the hub's Settings and the parts of Luno that use them stay in step.
//

import AppKit
import Carbon.HIToolbox
import Combine
import Foundation
import SwiftUI

/// A key combination, stored as a key code plus modifiers.
nonisolated struct ShortcutBinding: Codable, Equatable, Hashable, Sendable {
    var keyCode: UInt16
    var command = false
    var option = false
    var control = false
    var shift = false

    var hasModifier: Bool { command || option || control || shift }

    var display: String {
        var text = ""
        if control { text += "⌃" }
        if option { text += "⌥" }
        if shift { text += "⇧" }
        if command { text += "⌘" }
        return text + Self.keyName(keyCode)
    }

    var carbonModifiers: UInt32 {
        UInt32((command ? cmdKey : 0) | (option ? optionKey : 0) | (control ? controlKey : 0) | (shift ? shiftKey : 0))
    }

    func matches(keyCode: UInt16, flags: CGEventFlags) -> Bool {
        keyCode == self.keyCode && flags.contains(.maskCommand) == command && flags.contains(.maskAlternate) == option
            && flags.contains(.maskControl) == control && flags.contains(.maskShift) == shift
    }

    init(keyCode: UInt16, command: Bool = false, option: Bool = false, control: Bool = false, shift: Bool = false) {
        self.keyCode = keyCode; self.command = command; self.option = option; self.control = control; self.shift = shift
    }

    init(event: NSEvent) {
        keyCode = event.keyCode
        let flags = event.modifierFlags
        command = flags.contains(.command); option = flags.contains(.option); control = flags.contains(.control); shift = flags.contains(.shift)
    }

    static func keyName(_ code: UInt16) -> String {
        let names: [UInt16: String] = [49: "Space", 36: "↩", 53: "Esc", 48: "⇥", 51: "⌫", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        if let name = names[code] { return name }
        if let character = KeyCombo.currentLayoutMap().first(where: { $0.value == CGKeyCode(code) })?.key {
            return String(character).uppercased()
        }
        return "Key \(code)"
    }

    /// Shortcuts macOS or common apps already use.
    static let systemShortcuts: [ShortcutBinding: String] = [
        ShortcutBinding(keyCode: 49, command: true): "Spotlight",
        ShortcutBinding(keyCode: 49, control: true): "switching input sources",
        ShortcutBinding(keyCode: 48, command: true): "switching apps",
        ShortcutBinding(keyCode: 12, command: true): "Quit",
        ShortcutBinding(keyCode: 13, command: true): "Close window",
        ShortcutBinding(keyCode: 20, command: true, shift: true): "Screenshot",
        ShortcutBinding(keyCode: 21, command: true, shift: true): "Screenshot",
        ShortcutBinding(keyCode: 23, command: true, shift: true): "Screenshot",
        ShortcutBinding(keyCode: 8, command: true): "Copy",
        ShortcutBinding(keyCode: 9, command: true): "Paste",
        ShortcutBinding(keyCode: 6, command: true): "Undo",
    ]
}

enum LunoTheme: String, CaseIterable, Identifiable, Codable {
    case light, dark, system
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

enum CursorSide: String, CaseIterable, Identifiable, Codable {
    case bottomRight, bottomLeft, topRight
    var id: String { rawValue }
    var title: String {
        switch self {
        case .bottomRight: "Bottom right"
        case .bottomLeft: "Bottom left"
        case .topRight: "Top right"
        }
    }
    /// Offset from the pointer to the mascot's centre, in points.
    var offset: CGSize {
        switch self {
        case .bottomRight: CGSize(width: 35, height: 25)
        case .bottomLeft: CGSize(width: -35, height: 25)
        case .topRight: CGSize(width: 35, height: -28)
        }
    }
}

@MainActor
final class LunoSettings: ObservableObject {
    static let shared = LunoSettings()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        theme = LunoTheme(rawValue: defaults.string(forKey: "theme") ?? "") ?? .light
        soundsOn = defaults.object(forKey: "soundsOn") as? Bool ?? true
        showInMenuBar = defaults.object(forKey: "showInMenuBar") as? Bool ?? true
        hoverToExpandNotch = defaults.object(forKey: "hoverToExpandNotch") as? Bool ?? true
        notchAutoCollapseSeconds = defaults.object(forKey: "notchAutoCollapseSeconds") as? Double ?? 8
        computerMaxSteps = min(max(defaults.object(forKey: "computerMaxSteps") as? Int ?? 40, 5), 100)
        computerTimeLimitMinutes = min(max(defaults.object(forKey: "computerTimeLimitMinutes") as? Double ?? 3, 1), 15)
        maxParallelTasks = min(max(defaults.object(forKey: "maxParallelTasks") as? Int ?? 3, 1), 5)
        agentTabsInWorkspaceWindow = defaults.bool(forKey: "agentTabsInWorkspaceWindow")
        toldAboutDebuggingBar = defaults.bool(forKey: "toldAboutDebuggingBar")
        circleToSearch = defaults.object(forKey: "circleToSearch") as? Bool ?? true
        trustedContacts = (defaults.data(forKey: "trustedContacts")).flatMap { try? JSONDecoder().decode([TrustedContact].self, from: $0) } ?? []
        skipConfirmForTrustedTexts = defaults.bool(forKey: "skipConfirmForTrustedTexts")
        extraBlockedApps = defaults.stringArray(forKey: "extraBlockedApps") ?? []
        extraBlockedDomains = defaults.stringArray(forKey: "extraBlockedDomains") ?? []
        spokenLanguage = defaults.string(forKey: "spokenLanguage") ?? "auto"
        voicePace = defaults.object(forKey: "voicePace") as? Double ?? 1.0
        speakTypedAnswers = defaults.object(forKey: "hubSpeakAnswers") as? Bool ?? false
        microphoneDeviceUID = defaults.string(forKey: "microphoneDeviceUID")
        // Apple's voice processing (noise suppression, echo cancellation, gain): on unless turned off.
        noiseSuppression = defaults.object(forKey: "noiseSuppression") as? Bool ?? true
        lowerSoundsWhileTalking = defaults.object(forKey: "lowerSoundsWhileTalking") as? Bool ?? true
        pauseMediaWhileTalking = defaults.object(forKey: "pauseMediaWhileTalking") as? Bool ?? false
        onlyMyVoice = defaults.object(forKey: "onlyMyVoice") as? Bool ?? true
        speakerSensitivity = defaults.object(forKey: "speakerSensitivity") as? Double ?? 0.5
        dictationBlockedApps = defaults.stringArray(forKey: "dictationBlockedApps") ?? []
        mascotSize = defaults.object(forKey: "mascotSize") as? Double ?? 28
        buddyHideAfter = defaults.object(forKey: "buddyHideAfter") as? Double ?? 4
        buddyHideWhileTyping = defaults.object(forKey: "buddyHideWhileTyping") as? Bool ?? true
        flightSpeed = defaults.object(forKey: "flightSpeed") as? Double ?? 1
        cursorSide = CursorSide(rawValue: defaults.string(forKey: "cursorSide") ?? "") ?? .bottomRight
        blurCodesAndNumbers = defaults.object(forKey: "blurCodesAndNumbers") as? Bool ?? true
        func binding(_ key: String, _ fallback: ShortcutBinding) -> ShortcutBinding {
            defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(ShortcutBinding.self, from: $0) } ?? fallback
        }
        dictateShortcut = binding("dictateShortcut", Self.defaultDictate)
        drawShortcut = binding("drawShortcut", Self.defaultDraw)
        openHubShortcut = binding("openHubShortcut", Self.defaultOpenHub)
        newChatShortcut = binding("newChatShortcut", Self.defaultNewChat)
        talkShortcut = defaults.string(forKey: "talkShortcut").flatMap(TalkShortcut.init(rawValue:)) ?? .controlOption
    }

    // MARK: General
    @Published var theme: LunoTheme { didSet { defaults.set(theme.rawValue, forKey: "theme") } }
    @Published var soundsOn: Bool { didSet { defaults.set(soundsOn, forKey: "soundsOn") } }
    @Published var showInMenuBar: Bool { didSet { defaults.set(showInMenuBar, forKey: "showInMenuBar") } }
    @Published var hoverToExpandNotch: Bool { didSet { defaults.set(hoverToExpandNotch, forKey: "hoverToExpandNotch") } }
    @Published var notchAutoCollapseSeconds: Double { didSet { defaults.set(notchAutoCollapseSeconds, forKey: "notchAutoCollapseSeconds") } }

    // MARK: Computer control
    /// Most actions one task may take (5–100).
    @Published var computerMaxSteps: Int { didSet { defaults.set(computerMaxSteps, forKey: "computerMaxSteps") } }
    /// Longest one task may run, in minutes (1–15).
    @Published var computerTimeLimitMinutes: Double { didSet { defaults.set(computerTimeLimitMinutes, forKey: "computerTimeLimitMinutes") } }
    /// Tasks that run at the same time (1–5); more wait in line.
    @Published var maxParallelTasks: Int { didSet { defaults.set(maxParallelTasks, forKey: "maxParallelTasks") } }
    /// Agent tabs go in a separate "Luno workspace" window behind the user's.
    @Published var agentTabsInWorkspaceWindow: Bool { didSet { defaults.set(agentTabsInWorkspaceWindow, forKey: "agentTabsInWorkspaceWindow") } }
    /// Circling something while holding the talk shortcut asks about it.
    @Published var circleToSearch: Bool { didSet { defaults.set(circleToSearch, forKey: "circleToSearch") } }
    /// Chrome's "Luno started debugging this browser" bar was explained once.
    @Published var toldAboutDebuggingBar: Bool { didSet { defaults.set(toldAboutDebuggingBar, forKey: "toldAboutDebuggingBar") } }
    @Published var trustedContacts: [TrustedContact] { didSet { defaults.set(try? JSONEncoder().encode(trustedContacts), forKey: "trustedContacts") } }
    /// Off by default: every message gets a card.
    @Published var skipConfirmForTrustedTexts: Bool { didSet { defaults.set(skipConfirmForTrustedTexts, forKey: "skipConfirmForTrustedTexts") } }
    /// Added by the user on top of the built-in blocklist, which can't be edited.
    @Published private(set) var extraBlockedApps: [String] { didSet { defaults.set(extraBlockedApps, forKey: "extraBlockedApps") } }
    @Published private(set) var extraBlockedDomains: [String] { didSet { defaults.set(extraBlockedDomains, forKey: "extraBlockedDomains") } }

    /// The blocklist only ever grows from Settings (stricter, never looser).
    func blockApp(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, !extraBlockedApps.contains(where: { $0.lowercased() == trimmed.lowercased() }) else { return }
        extraBlockedApps.append(trimmed)
    }

    func blockDomain(_ domain: String) {
        let host = SafetyBlocklist.host(of: domain.trimmingCharacters(in: .whitespaces)) ?? domain.lowercased()
        guard !host.isEmpty, !extraBlockedDomains.contains(host) else { return }
        extraBlockedDomains.append(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
    }

    var safetyPolicy: SafetyPolicy {
        SafetyPolicy(extraBlockedApps: extraBlockedApps, extraBlockedDomains: extraBlockedDomains,
                     trustedContacts: trustedContacts, skipConfirmForTrustedTexts: skipConfirmForTrustedTexts)
    }

    /// The palette for the current theme (System follows macOS).
    var palette: LunoPalette {
        switch theme {
        case .light: .light
        case .dark: .dark
        case .system: NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? .dark : .light
        }
    }

    // MARK: Language and voice
    /// "auto" or a Sarvam language code such as "hi-IN".
    @Published var spokenLanguage: String { didSet { defaults.set(spokenLanguage, forKey: "spokenLanguage") } }
    @Published var voicePace: Double { didSet { defaults.set(voicePace, forKey: "voicePace") } }
    @Published var speakTypedAnswers: Bool { didSet { defaults.set(speakTypedAnswers, forKey: "hubSpeakAnswers") } }

    static let spokenLanguages: [(code: String, name: String)] = [
        ("auto", "Detect automatically"), ("en-IN", "English"), ("hi-IN", "Hindi"), ("mr-IN", "Marathi"), ("bn-IN", "Bengali"),
        ("gu-IN", "Gujarati"), ("kn-IN", "Kannada"), ("ml-IN", "Malayalam"), ("od-IN", "Odia"), ("pa-IN", "Punjabi"),
        ("ta-IN", "Tamil"), ("te-IN", "Telugu"),
    ]

    // MARK: Microphone and dictation
    /// nil: the system default input.
    @Published var microphoneDeviceUID: String? { didSet { defaults.set(microphoneDeviceUID, forKey: "microphoneDeviceUID") } }
    @Published var noiseSuppression: Bool { didSet { defaults.set(noiseSuppression, forKey: "noiseSuppression") } }
    /// Other sounds drop to 20% while the talk keys are held, back to normal on release.
    @Published var lowerSoundsWhileTalking: Bool { didSet { defaults.set(lowerSoundsWhileTalking, forKey: "lowerSoundsWhileTalking") } }
    /// Also pause Spotify, Music and Chrome videos while talking.
    @Published var pauseMediaWhileTalking: Bool { didSet { defaults.set(pauseMediaWhileTalking, forKey: "pauseMediaWhileTalking") } }
    /// Speaker check against the enrolled voiceprint (only once enrolled).
    @Published var onlyMyVoice: Bool { didSet { defaults.set(onlyMyVoice, forKey: "onlyMyVoice") } }
    /// 0 lenient … 1 strict.
    @Published var speakerSensitivity: Double { didSet { defaults.set(speakerSensitivity, forKey: "speakerSensitivity") } }
    /// Bundle ids where the dictation shortcut does nothing.
    @Published var dictationBlockedApps: [String] { didSet { defaults.set(dictationBlockedApps, forKey: "dictationBlockedApps") } }

    // MARK: Shortcuts
    enum TalkShortcut: String, CaseIterable, Identifiable {
        case controlOption, shiftControl, shiftFunction, controlOptionSpace, shiftControlSpace
        var id: String { rawValue }
        var display: String {
            switch self {
            case .controlOption: "⌃⌥ (hold)"
            case .shiftControl: "⇧⌃ (hold)"
            case .shiftFunction: "⇧ fn (hold)"
            case .controlOptionSpace: "⌃⌥ Space (hold)"
            case .shiftControlSpace: "⇧⌃ Space (hold)"
            }
        }
    }

    static let defaultDictate = ShortcutBinding(keyCode: UInt16(kVK_Space), control: true, shift: true)
    static let defaultDraw = ShortcutBinding(keyCode: UInt16(kVK_ANSI_D), control: true, shift: true)
    static let defaultOpenHub = ShortcutBinding(keyCode: UInt16(kVK_ANSI_H), control: true, shift: true)
    static let defaultNewChat = ShortcutBinding(keyCode: UInt16(kVK_ANSI_N), command: true)

    @Published var talkShortcut: TalkShortcut { didSet { defaults.set(talkShortcut.rawValue, forKey: "talkShortcut") } }
    @Published var dictateShortcut: ShortcutBinding { didSet { save(dictateShortcut, "dictateShortcut") } }
    @Published var drawShortcut: ShortcutBinding { didSet { save(drawShortcut, "drawShortcut") } }
    @Published var openHubShortcut: ShortcutBinding { didSet { save(openHubShortcut, "openHubShortcut") } }
    @Published var newChatShortcut: ShortcutBinding { didSet { save(newChatShortcut, "newChatShortcut") } }

    private func save(_ binding: ShortcutBinding, _ key: String) {
        defaults.set(try? JSONEncoder().encode(binding), forKey: key)
    }

    /// Why `binding` would clash, if it would: another Luno shortcut or a
    /// well-known system one.
    func conflict(for binding: ShortcutBinding, replacing name: String) -> String? {
        if !binding.hasModifier { return "Add ⌘, ⌥, ⌃ or ⇧ so normal typing still works." }
        let ours: [(String, ShortcutBinding)] = [("Dictate", dictateShortcut), ("Draw", drawShortcut), ("Open hub", openHubShortcut), ("New chat", newChatShortcut)]
        if let clash = ours.first(where: { $0.0 != name && $0.1 == binding }) { return "Already used for \(clash.0)." }
        if let system = ShortcutBinding.systemShortcuts[binding] { return "macOS uses this for \(system)." }
        return nil
    }

    // MARK: Cursor
    @Published var mascotSize: Double { didSet { defaults.set(mascotSize, forKey: "mascotSize") } }
    /// Seconds without mouse movement before the buddy tucks away (0 = never).
    @Published var buddyHideAfter: Double { didSet { defaults.set(buddyHideAfter, forKey: "buddyHideAfter") } }
    @Published var buddyHideWhileTyping: Bool { didSet { defaults.set(buddyHideWhileTyping, forKey: "buddyHideWhileTyping") } }
    /// 0.6 (slow) to 1.6 (fast).
    @Published var flightSpeed: Double { didSet { defaults.set(flightSpeed, forKey: "flightSpeed") } }
    @Published var cursorSide: CursorSide { didSet { defaults.set(cursorSide.rawValue, forKey: "cursorSide") } }

    // MARK: Privacy
    /// OCR blurring of codes, card and account numbers (secure fields are always blurred).
    @Published var blurCodesAndNumbers: Bool { didSet { defaults.set(blurCodesAndNumbers, forKey: "blurCodesAndNumbers") } }
}

extension Notification.Name {
    /// Opens the notch hub (Settings → Shortcuts → Open hub).
    static let lunoOpenHub = Notification.Name("lunoOpenHub")
    /// Opens the hub's Settings (object: the section's raw value).
    static let lunoOpenSettings = Notification.Name("lunoOpenSettings")
    /// Folds the hub away (Luno is about to drive the Mac).
    static let lunoCollapseHub = Notification.Name("lunoCollapseHub")
}

/// Applies the chosen theme (Settings → General) and follows changes.
struct LunoThemedModifier: ViewModifier {
    @ObservedObject private var settings = LunoSettings.shared
    func body(content: Content) -> some View { content.lunoPalette(settings.palette) }
}

extension View {
    func lunoThemed() -> some View { modifier(LunoThemedModifier()) }
}
