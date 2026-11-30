//
//  KillSwitchMonitor.swift
//  Luno
//
//  While Luno drives the Mac, the user stays in charge: Escape, typing,
//  clicking, scrolling or moving the real mouse or trackpad stops it at
//  once. (The talk hotkey stops it too, through the push-to-talk monitor.)
//  Luno's own events carry `ComputerController.eventTag` and come from this
//  process, so they never trip it.
//

import AppKit
import CoreGraphics

@MainActor
final class KillSwitchMonitor {
    enum Reason: String, Equatable, Sendable {
        case escape, mouse, click, scroll, keyboard, hotkey
        /// The task's Stop button, "stop the WhatsApp task", Escape twice or "stop everything".
        case userStop

        /// "you pressed Escape", for "Stopped: you pressed Escape."
        var spoken: String {
            switch self {
            case .escape: "you pressed Escape"
            case .mouse: "you moved the mouse"
            case .click: "you clicked"
            case .scroll: "you scrolled"
            case .keyboard: "you started typing"
            case .hotkey: "you pressed the talk shortcut"
            case .userStop: "you asked me to stop"
            }
        }
    }

    enum Decision: Equatable {
        /// Luno's own input, or not an input that matters.
        case ignore
        case move(CGFloat)
        case stop(Reason)
    }

    var onTrigger: ((Reason) -> Void)?
    /// Pointer travel (points) within `movementWindow` that counts as the user taking over.
    static let movementThreshold: CGFloat = 6
    static let movementWindow: TimeInterval = 0.3

    nonisolated(unsafe) private var tap: CFMachPort?
    nonisolated(unsafe) private var runLoopSource: CFRunLoopSource?
    private var travel: CGFloat = 0
    private var travelStarted = Date.distantPast
    private(set) var isRunning = false

    /// Pure: what an event means for the kill switch.
    nonisolated static func decide(type: CGEventType, keyCode: Int64, userData: Int64, sourcePID: Int64, ownPID: Int64,
                                   deltaX: Double, deltaY: Double) -> Decision {
        if userData == ComputerController.eventTag || (sourcePID != 0 && sourcePID == ownPID) { return .ignore }
        switch type {
        case .keyDown: return .stop(keyCode == 53 ? .escape : .keyboard)
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: return .stop(.click)
        case .scrollWheel: return abs(deltaX) + abs(deltaY) > 0 ? .stop(.scroll) : .ignore
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            let distance = CGFloat(abs(deltaX) + abs(deltaY))
            return distance > 0 ? .move(distance) : .ignore
        default: return .ignore
        }
    }

    @discardableResult
    func start() -> Bool {
        guard tap == nil else { return true }
        let types: [CGEventType] = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel,
                                    .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, userInfo in
            guard let userInfo else { return Unmanaged.passUnretained(event) }
            let monitor = Unmanaged<KillSwitchMonitor>.fromOpaque(userInfo).takeUnretainedValue()
            // The tap's run loop source is on the main run loop.
            MainActor.assumeIsolated { monitor.handle(type: type, event: event) }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .listenOnly,
                                          eventsOfInterest: mask, callback: callback, userInfo: Unmanaged.passUnretained(self).toOpaque()),
              let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else { return false }
        self.tap = tap
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        travel = 0
        isRunning = true
        return true
    }

    func stop() {
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        if let tap { CFMachPortInvalidate(tap) }
        tap = nil
        runLoopSource = nil
        isRunning = false
    }

    private func handle(type: CGEventType, event: CGEvent) {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return
        }
        let decision = Self.decide(type: type, keyCode: event.getIntegerValueField(.keyboardEventKeycode),
                                   userData: event.getIntegerValueField(.eventSourceUserData),
                                   sourcePID: event.getIntegerValueField(.eventSourceUnixProcessID), ownPID: Int64(getpid()),
                                   deltaX: type == .scrollWheel ? Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis2)) : event.getDoubleValueField(.mouseEventDeltaX),
                                   deltaY: type == .scrollWheel ? Double(event.getIntegerValueField(.scrollWheelEventDeltaAxis1)) : event.getDoubleValueField(.mouseEventDeltaY))
        switch decision {
        case .ignore: return
        case .stop(let reason): onTrigger?(reason)
        case .move(let distance):
            let now = Date()
            if now.timeIntervalSince(travelStarted) > Self.movementWindow {
                travel = 0
                travelStarted = now
            }
            travel += distance
            if travel >= Self.movementThreshold { onTrigger?(.mouse) }
        }
    }
}
