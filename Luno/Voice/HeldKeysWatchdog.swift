//
//  HeldKeysWatchdog.swift
//  Luno
//
//  The microphone must close when the talk keys are let go, even if macOS
//  never delivers the key-up: the event tap is switched off for a moment
//  when it times out or another app takes secure input, and a release in
//  that moment is lost, leaving the mic open. While recording, this checks
//  the real key state five times a second and ends the press when the keys
//  are no longer held (or after two minutes).
//

import AppKit
import CoreGraphics

@MainActor
final class HeldKeysWatchdog {
    /// What has to be held: modifier flags, plus a key code for space-style shortcuts.
    struct Keys: Equatable {
        var modifiers: CGEventFlags
        var keyCode: CGKeyCode?
    }

    var readModifiers: () -> CGEventFlags = { CGEventSource.flagsState(.combinedSessionState) }
    var isKeyDown: (CGKeyCode) -> Bool = { CGEventSource.keyState(.combinedSessionState, key: $0) }
    var interval: Duration = .milliseconds(200)
    var maximumHold: Duration = .seconds(120)
    private var task: Task<Void, Never>?

    static func keys(for shortcut: LunoSettings.TalkShortcut) -> Keys {
        switch shortcut {
        case .controlOption: Keys(modifiers: [.maskControl, .maskAlternate])
        case .shiftControl: Keys(modifiers: [.maskShift, .maskControl])
        case .shiftFunction: Keys(modifiers: [.maskShift, .maskSecondaryFn])
        case .controlOptionSpace: Keys(modifiers: [.maskControl, .maskAlternate], keyCode: 49)
        case .shiftControlSpace: Keys(modifiers: [.maskShift, .maskControl], keyCode: 49)
        }
    }

    static func keys(for binding: ShortcutBinding) -> Keys {
        var flags: CGEventFlags = []
        if binding.control { flags.insert(.maskControl) }
        if binding.option { flags.insert(.maskAlternate) }
        if binding.shift { flags.insert(.maskShift) }
        if binding.command { flags.insert(.maskCommand) }
        return Keys(modifiers: flags, keyCode: CGKeyCode(binding.keyCode))
    }

    func isHeld(_ keys: Keys) -> Bool {
        guard readModifiers().contains(keys.modifiers) else { return false }
        return keys.keyCode.map(isKeyDown) ?? true
    }

    /// Calls `onMissedRelease` once if the keys are found up (or held too long).
    func watch(_ keys: Keys, onMissedRelease: @escaping (_ reason: String) -> Void) {
        stop()
        let started = ContinuousClock.now
        task = Task { [weak self] in
            // Let the press settle: the first poll comes after one interval.
            while let self, !Task.isCancelled {
                try? await Task.sleep(for: self.interval)
                guard !Task.isCancelled else { return }
                if !self.isHeld(keys) { onMissedRelease("keys were released but no key-up arrived"); return }
                if started.duration(to: .now) > self.maximumHold { onMissedRelease("held longer than \(self.maximumHold)"); return }
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
    }
}
