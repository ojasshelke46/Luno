//
//  KeyCombo.swift
//  Luno
//
//  "cmd+shift+4", "enter", "escape", "ctrl+a" → a virtual key code and
//  modifier flags. Letters and symbols are looked up in the user's current
//  keyboard layout, so cmd+z still means "the Z key" on AZERTY or Dvorak.
//

import Carbon.HIToolbox
import CoreGraphics
import Foundation

nonisolated struct KeyCombo: Equatable, Sendable, CustomStringConvertible {
    let keyCode: CGKeyCode
    let flags: CGEventFlags
    /// The combo as written, normalised ("cmd+shift+s").
    let text: String

    var description: String { text }

    enum ParseError: Error, Equatable, LocalizedError {
        case empty
        case unknownKey(String)
        case onlyModifiers

        var errorDescription: String? {
            switch self {
            case .empty: "No key given."
            case .unknownKey(let key): "Unknown key \u{201C}\(key)\u{201D}."
            case .onlyModifiers: "A shortcut needs a key, not only modifiers."
            }
        }
    }

    private static let modifierNames: [String: (flag: CGEventFlags, name: String)] = [
        "cmd": (.maskCommand, "cmd"), "command": (.maskCommand, "cmd"), "⌘": (.maskCommand, "cmd"), "meta": (.maskCommand, "cmd"),
        "shift": (.maskShift, "shift"), "⇧": (.maskShift, "shift"),
        "option": (.maskAlternate, "option"), "opt": (.maskAlternate, "option"), "alt": (.maskAlternate, "option"), "⌥": (.maskAlternate, "option"),
        "control": (.maskControl, "ctrl"), "ctrl": (.maskControl, "ctrl"), "⌃": (.maskControl, "ctrl"),
        "fn": (.maskSecondaryFn, "fn"),
    ]

    /// Keys that don't type a character, by name.
    static let namedKeys: [String: CGKeyCode] = [
        "enter": CGKeyCode(kVK_Return), "return": CGKeyCode(kVK_Return), "tab": CGKeyCode(kVK_Tab), "space": CGKeyCode(kVK_Space),
        "escape": CGKeyCode(kVK_Escape), "esc": CGKeyCode(kVK_Escape), "delete": CGKeyCode(kVK_Delete), "backspace": CGKeyCode(kVK_Delete),
        "forwarddelete": CGKeyCode(kVK_ForwardDelete), "del": CGKeyCode(kVK_ForwardDelete),
        "up": CGKeyCode(kVK_UpArrow), "down": CGKeyCode(kVK_DownArrow), "left": CGKeyCode(kVK_LeftArrow), "right": CGKeyCode(kVK_RightArrow),
        "home": CGKeyCode(kVK_Home), "end": CGKeyCode(kVK_End), "pageup": CGKeyCode(kVK_PageUp), "pagedown": CGKeyCode(kVK_PageDown),
        "f1": CGKeyCode(kVK_F1), "f2": CGKeyCode(kVK_F2), "f3": CGKeyCode(kVK_F3), "f4": CGKeyCode(kVK_F4), "f5": CGKeyCode(kVK_F5),
        "f6": CGKeyCode(kVK_F6), "f7": CGKeyCode(kVK_F7), "f8": CGKeyCode(kVK_F8), "f9": CGKeyCode(kVK_F9), "f10": CGKeyCode(kVK_F10),
        "f11": CGKeyCode(kVK_F11), "f12": CGKeyCode(kVK_F12),
    ]

    /// US ANSI positions, used when the current layout can't be read.
    private static let usLayout: [Character: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15,
        "y": 16, "t": 17, "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28, "0": 29,
        "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "`": 50,
    ]

    /// Parses "cmd+shift+s". `layout` maps characters to key codes (the current
    /// layout by default); tests pass their own.
    static func parse(_ text: String, layout: [Character: CGKeyCode]? = nil) throws -> KeyCombo {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { throw ParseError.empty }
        // "cmd++" means cmd and the plus key.
        var parts = trimmed.replacingOccurrences(of: "++", with: "+plus").split(separator: "+").map { String($0).trimmingCharacters(in: .whitespaces) }
        parts = parts.map { $0 == "plus" ? "=" : $0 }
        var flags: CGEventFlags = []
        var modifierText: [String] = []
        var keyPart: String?
        for part in parts where !part.isEmpty {
            if let modifier = modifierNames[part] {
                flags.insert(modifier.flag)
                if !modifierText.contains(modifier.name) { modifierText.append(modifier.name) }
            } else {
                keyPart = part
            }
        }
        guard let keyPart else { throw ParseError.onlyModifiers }
        let keyCode: CGKeyCode
        if let named = namedKeys[keyPart] {
            keyCode = named
        } else if keyPart.count == 1, let character = keyPart.first,
                  let code = (layout ?? KeyboardLayoutCache.current)[character] ?? usLayout[character] {
            keyCode = code
        } else {
            throw ParseError.unknownKey(keyPart)
        }
        let order = ["ctrl", "option", "shift", "cmd", "fn"]
        let normalized = (order.filter(modifierText.contains) + [keyPart]).joined(separator: "+")
        return KeyCombo(keyCode: keyCode, flags: flags, text: normalized)
    }

    /// The US layout, for callers that need a fallback.
    static var fallbackLayout: [Character: CGKeyCode] { usLayout }

    /// Characters → key codes for the active keyboard layout (unshifted).
    /// Main actor only: Text Input Sources asserts the main queue, and reading
    /// it from the computer controller's actor crashed Luno on 1 Dec
    /// (docs/bugs/session-roblox.md). Other threads use `KeyboardLayoutCache`.
    @MainActor static func currentLayoutMap() -> [Character: CGKeyCode] {
        // Fails every time in a debug build, not only when macOS happens to check.
        dispatchPrecondition(condition: .onQueue(.main))
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return usLayout }
        let data = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
        var map: [Character: CGKeyCode] = [:]
        data.withUnsafeBytes { buffer in
            guard let layout = buffer.baseAddress?.assumingMemoryBound(to: UCKeyboardLayout.self) else { return }
            for keyCode in 0..<128 {
                var deadKeyState: UInt32 = 0
                var length = 0
                var characters = [UniChar](repeating: 0, count: 4)
                let status = UCKeyTranslate(layout, UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0, UInt32(LMGetKbdType()),
                                            OptionBits(kUCKeyTranslateNoDeadKeysBit), &deadKeyState, 4, &length, &characters)
                guard status == noErr, length == 1, let scalar = Unicode.Scalar(characters[0]) else { continue }
                let character = Character(scalar).lowercased().first ?? Character(scalar)
                // Keep the first (main keyboard) code, not the keypad's.
                if map[character] == nil { map[character] = CGKeyCode(keyCode) }
            }
        }
        return map.isEmpty ? usLayout : map
    }
}

/// The active layout's map, read on the main actor and readable from any
/// thread. Refreshed at launch and whenever the user switches input source.
nonisolated enum KeyboardLayoutCache {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cached: [Character: CGKeyCode]?
    nonisolated(unsafe) private static var observer: NSObjectProtocol?

    /// The cached map; on the main thread a missing cache is filled first.
    /// Off the main thread, before the first refresh, the US layout.
    static var current: [Character: CGKeyCode] {
        if let map = lock.withLock({ cached }) { return map }
        if Thread.isMainThread {
            return MainActor.assumeIsolated { refresh() }
        }
        return KeyCombo.fallbackLayout
    }

    @discardableResult @MainActor
    static func refresh() -> [Character: CGKeyCode] {
        let map = KeyCombo.currentLayoutMap()
        lock.withLock { cached = map }
        return map
    }

    /// Fills the cache now and again on every input-source switch.
    @MainActor static func startObserving() {
        refresh()
        guard observer == nil else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil, queue: .main
        ) { _ in
            MainActor.assumeIsolated { _ = refresh() }
        }
    }

    /// Tests: forget the cache.
    static func reset() { lock.withLock { cached = nil } }
}
