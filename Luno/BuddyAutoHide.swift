//
//  BuddyAutoHide.swift
//  Luno
//
//  The mascot by the cursor tucks itself away when it isn't needed: after a
//  few seconds with no mouse movement (Settings → Cursor, 2–30 s or never)
//  or as soon as the user types, and pops back the instant the mouse moves.
//  It never hides while Luno is listening, thinking, speaking, pointing,
//  drawing, running a task or waiting for the user.
//

import AppKit
import Combine

nonisolated enum BuddyAutoHide {
    struct Inputs: Equatable {
        var now: Date
        var lastMouseMove: Date
        var lastKeyPress: Date?
        var isBusy: Bool
        /// nil: never hide when idle.
        var hideAfter: TimeInterval?
        var hideWhileTyping: Bool
    }

    static func shouldHide(_ inputs: Inputs) -> Bool {
        if inputs.isBusy { return false }
        // Typing since the mouse last moved: out of the way at once.
        if inputs.hideWhileTyping, let key = inputs.lastKeyPress, key > inputs.lastMouseMove { return true }
        guard let hideAfter = inputs.hideAfter else { return false }
        return inputs.now.timeIntervalSince(inputs.lastMouseMove) >= hideAfter
    }

    /// Settings → Cursor choices, in seconds (0 = never).
    static let choices: [Double] = [2, 4, 6, 10, 20, 30, 0]
}

/// Watches the mouse, the keyboard and Luno's own activity; publishes whether the buddy is tucked away.
@MainActor
final class BuddyVisibilityController: ObservableObject {
    @Published private(set) var isTuckedAway = false

    var isBusy: () -> Bool = { false }
    var mouseLocation: () -> CGPoint = { NSEvent.mouseLocation }
    var now: () -> Date = Date.init
    var hideAfter: () -> TimeInterval? = {
        let seconds = LunoSettings.shared.buddyHideAfter
        return seconds > 0 ? seconds : nil
    }
    var hideWhileTyping: () -> Bool = { LunoSettings.shared.buddyHideWhileTyping }

    private var lastLocation: CGPoint?
    private(set) var lastMouseMove = Date()
    private(set) var lastKeyPress: Date?
    private var timer: Timer?
    private var keyMonitor: Any?

    func start() {
        guard timer == nil else { return }
        // 20 times a second: a moved mouse brings the buddy back without a visible lag.
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Shortcuts with ⌘ or ⌃ aren't typing.
            guard event.modifierFlags.intersection([.command, .control]).isEmpty else { return }
            MainActor.assumeIsolated { self?.keyPressed() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    func keyPressed() {
        lastKeyPress = now()
        tick()
    }

    func tick() {
        let location = mouseLocation()
        if let lastLocation {
            if hypot(location.x - lastLocation.x, location.y - lastLocation.y) > 1.5 { lastMouseMove = now() }
        } else {
            lastMouseMove = now()   // the idle clock starts at the first look
        }
        lastLocation = location
        let hide = BuddyAutoHide.shouldHide(.init(now: now(), lastMouseMove: lastMouseMove, lastKeyPress: lastKeyPress,
                                                  isBusy: isBusy(), hideAfter: hideAfter(), hideWhileTyping: hideWhileTyping()))
        if hide != isTuckedAway { isTuckedAway = hide }
    }
}
