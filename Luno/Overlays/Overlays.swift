//
//  Overlays.swift
//  Luno
//
//  Prompt 12I bug 4: nothing Luno shows may be stuck. Every floating surface
//  registers here with an owner, a lifetime and a way to dismiss it; it can
//  be moved (positions remembered, snapped to screen edges), clicks pass
//  through it unless the pointer is on it or it's asking for input, it moves
//  off what Luno is showing and the user's work (WindowLayoutManager, 12G part 5),
//  and Escape twice clears everything that isn't essential (jobs keep
//  running). docs/overlays.md lists every kind.
//

import AppKit
import ApplicationServices
import Combine
import SwiftUI

/// Every kind of floating surface Luno shows.
nonisolated enum OverlayKind: String, CaseIterable, Sendable {
    case helpers, helpersPill, responseCard, pinnedCard, diagramCard, fileCard, circleCard, walkthroughCard, preview, toast, responseBubble,
         transcriptBubble, confirmCard, dictationPill, ghostCursor, takeOverBorder, drawing, explainer

    var title: String {
        switch self {
        case .helpers: "Helpers card"
        case .helpersPill: "Helpers pill"
        case .responseCard: "Answer card"
        case .pinnedCard: "Pinned card"
        case .diagramCard: "Diagram card"
        case .fileCard: "File card"
        case .circleCard: "Circle to Search card"
        case .walkthroughCard: "Walkthrough step card"
        case .preview: "Task preview (picture in picture)"
        case .toast: "Toast"
        case .responseBubble: "Response bubble"
        case .transcriptBubble: "Live transcript bubble"
        case .confirmCard: "Confirm card (notch)"
        case .dictationPill: "Dictation pill"
        case .ghostCursor: "Ghost cursors"
        case .takeOverBorder: "Take-over border"
        case .drawing: "Drawings and ink"
        case .explainer: "Explainer window"
        }
    }

    /// Essential surfaces stay through Escape-twice: they ask for a decision, or show that Luno is driving.
    var isEssential: Bool { [.confirmCard, .ghostCursor, .takeOverBorder].contains(self) }

    /// The default lifetime, for the audit (docs/overlays.md) and the registry.
    var defaultLifetime: OverlayLifetime {
        switch self {
        case .toast: .seconds(4)
        case .responseBubble: .seconds(6)
        case .transcriptBubble: .whileListening
        case .helpers: .untilJobsDone(extraSeconds: 4)
        case .helpersPill, .preview, .ghostCursor, .takeOverBorder, .walkthroughCard: .untilTaskEnds
        case .responseCard, .diagramCard, .circleCard: .untilNextQuestion
        case .fileCard: .seconds(15)
        case .pinnedCard: .untilDismissed
        case .confirmCard: .untilAnswered(timeoutSeconds: 90)
        case .dictationPill: .whileListening
        case .drawing: .untilNextQuestion
        case .explainer: .untilDismissed
        }
    }

    /// Whether the user can drag it somewhere else.
    var isMovable: Bool { ![.ghostCursor, .takeOverBorder, .drawing, .transcriptBubble, .responseBubble, .dictationPill, .confirmCard].contains(self) }
}

nonisolated enum OverlayLifetime: Equatable, Sendable {
    case seconds(Double)
    case whileListening
    case untilTaskEnds
    case untilJobsDone(extraSeconds: Double)
    case untilNextQuestion
    case untilAnswered(timeoutSeconds: Double)
    /// Pinned by the user: stays until ✕ or Escape-twice.
    case untilDismissed

    var summary: String {
        switch self {
        case .seconds(let seconds): "\(Int(seconds)) s"
        case .whileListening: "while the hotkey is held"
        case .untilTaskEnds: "until its task ends"
        case .untilJobsDone(let extra): "until jobs finish, then \(Int(extra)) s"
        case .untilNextQuestion: "until the next question"
        case .untilAnswered(let timeout): "until answered (\(Int(timeout)) s, then declined)"
        case .untilDismissed: "until closed"
        }
    }
}

/// What's on screen now, and how to get rid of it.
@MainActor
final class OverlayRegistry: ObservableObject {
    static let shared = OverlayRegistry()

    struct Entry: Identifiable {
        let id: String
        let kind: OverlayKind
        /// Which part of Luno made it ("agents", "tasks", "answers"…).
        let owner: String
        let lifetime: OverlayLifetime
        weak var window: NSWindow?
        let dismiss: @MainActor () -> Void
        let shownAt: Date
    }

    @Published private(set) var entries: [Entry] = []

    func register(_ id: String, kind: OverlayKind, owner: String, lifetime: OverlayLifetime? = nil, window: NSWindow?, dismiss: @escaping @MainActor () -> Void) {
        entries.removeAll { $0.id == id }
        let entry = Entry(id: id, kind: kind, owner: owner, lifetime: lifetime ?? kind.defaultLifetime, window: window, dismiss: dismiss, shownAt: Date())
        entries.append(entry)
        // Its level, its spot off the busy region, and the two-card limit (12G part 5).
        WindowLayoutManager.shared.adopt(entry)
    }

    func unregister(_ id: String) { entries.removeAll { $0.id == id } }

    func isShowing(_ kind: OverlayKind) -> Bool { entries.contains { $0.kind == kind } }

    /// Escape twice: everything that isn't essential goes; jobs and tasks keep running.
    @discardableResult
    func clearNonEssential() -> Int {
        let clearing = entries.filter { !$0.kind.isEssential }
        LunoLog.note(LunoLog.controller, "overlays", "escape twice: clearing \(clearing.count) overlay(s): \(clearing.map(\.kind.rawValue).joined(separator: ", "))")
        for entry in clearing { entry.dismiss() }
        entries.removeAll { entry in clearing.contains { $0.id == entry.id } }
        return clearing.count
    }
}

/// Where the user dropped each movable overlay, by kind.
nonisolated enum OverlayPositions {
    static let prefix = "overlayPosition."
    /// Within this many points of a screen edge, a drop snaps to it.
    static let snapDistance: CGFloat = 24
    static let edgeMargin: CGFloat = 12

    static func saved(_ kind: OverlayKind, defaults: UserDefaults = .standard) -> CGPoint? {
        guard let values = defaults.array(forKey: prefix + kind.rawValue) as? [Double], values.count == 2 else { return nil }
        return CGPoint(x: values[0], y: values[1])
    }

    static func save(_ kind: OverlayKind, topLeft: CGPoint, defaults: UserDefaults = .standard) {
        defaults.set([Double(topLeft.x), Double(topLeft.y)], forKey: prefix + kind.rawValue)
    }

    /// Settings → "Reset overlay positions".
    static func resetAll(defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) { defaults.removeObject(forKey: key) }
        // The answer cards keep their own spot (b19a224).
        defaults.removeObject(forKey: "userPlacedCardTopLeft")
    }

    /// A dropped frame, snapped to the nearest screen edges it's close to.
    static func snapped(_ frame: CGRect, in screen: CGRect) -> CGRect {
        var snapped = frame
        if abs(frame.minX - screen.minX) <= snapDistance + edgeMargin { snapped.origin.x = screen.minX + edgeMargin }
        if abs(screen.maxX - frame.maxX) <= snapDistance + edgeMargin { snapped.origin.x = screen.maxX - frame.width - edgeMargin }
        if abs(screen.maxY - frame.maxY) <= snapDistance + edgeMargin { snapped.origin.y = screen.maxY - frame.height - edgeMargin }
        if abs(frame.minY - screen.minY) <= snapDistance + edgeMargin { snapped.origin.y = screen.minY + edgeMargin }
        return snapped
    }
}

/// Clicks go through an overlay unless the pointer is on its visible part or it's asking for input.
@MainActor
final class OverlayClickThrough {
    static let shared = OverlayClickThrough()

    private struct Tracked {
        weak var window: NSWindow?
        /// The visible part, in the window's own coordinates (the rest is shadow or empty space).
        let visibleRect: (NSWindow) -> CGRect
        let wantsInput: () -> Bool
    }

    private var tracked: [ObjectIdentifier: Tracked] = [:]
    private var monitors: [Any] = []

    func track(_ window: NSWindow, visibleRect: @escaping (NSWindow) -> CGRect = { CGRect(origin: .zero, size: $0.frame.size) },
               wantsInput: @escaping () -> Bool = { false }) {
        tracked[ObjectIdentifier(window)] = Tracked(window: window, visibleRect: visibleRect, wantsInput: wantsInput)
        startIfNeeded()
        update(at: NSEvent.mouseLocation)
    }

    func untrack(_ window: NSWindow) { tracked[ObjectIdentifier(window)] = nil }

    /// True when a click at this point (global AppKit coordinates) should reach the window.
    static func takesClicks(at point: CGPoint, windowFrame: CGRect, visibleRect: CGRect, wantsInput: Bool) -> Bool {
        if wantsInput { return true }
        let visible = CGRect(x: windowFrame.minX + visibleRect.minX, y: windowFrame.minY + visibleRect.minY, width: visibleRect.width, height: visibleRect.height)
        return visible.contains(point)
    }

    private func startIfNeeded() {
        guard monitors.isEmpty else { return }
        let events: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged]
        if let global = NSEvent.addGlobalMonitorForEvents(matching: events, handler: { _ in
            MainActor.assumeIsolated { OverlayClickThrough.shared.update(at: NSEvent.mouseLocation) }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: events, handler: { event in
            OverlayClickThrough.shared.update(at: NSEvent.mouseLocation)
            return event
        }) { monitors.append(local) }
    }

    func update(at point: CGPoint) {
        for (key, entry) in tracked {
            guard let window = entry.window else { tracked[key] = nil; continue }
            let takes = Self.takesClicks(at: point, windowFrame: window.frame, visibleRect: entry.visibleRect(window), wantsInput: entry.wantsInput())
            if window.ignoresMouseEvents == takes { window.ignoresMouseEvents = !takes }
        }
    }
}

/// Escape twice within 0.6 s: clear every non-essential overlay. One Escape: `onSingle` (the Helpers card collapses).
@MainActor
final class OverlayPanicKey {
    static let window: TimeInterval = 0.6
    var onSingle: () -> Void = {}
    var onDouble: () -> Void = { OverlayRegistry.shared.clearNonEssential() }
    private var lastEscape: Date?
    private var monitors: [Any] = []

    func start() {
        guard monitors.isEmpty else { return }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: { event in
            let isEscape = event.keyCode == 53 && event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.capsLock, .numericPad, .function]).isEmpty
            MainActor.assumeIsolated { if isEscape { self.escapePressed() } }
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            if event.keyCode == 53 { self?.escapePressed() }
            return event
        }) { monitors.append(local) }
    }

    func escapePressed(at now: Date = Date()) {
        if let lastEscape, now.timeIntervalSince(lastEscape) <= Self.window {
            self.lastEscape = nil
            onDouble()
        } else {
            lastEscape = now
            onSingle()
        }
    }
}

/// The Helpers card's rules (Prompt 12I bug 4), kept pure so they can be tested.
nonisolated enum HelpersPresentation {
    enum Mode: Equatable, Sendable { case hidden, expanded, pill }

    struct Inputs: Equatable, Sendable {
        var running = 0
        var needsYou = false
        /// Finished jobs still showing their result.
        var finished = 0
        var hovered = false
        /// Since the pointer last left the card (or since it appeared).
        var secondsWithoutHover: Double = 0
        /// Since the last job finished, when nothing runs.
        var secondsSinceAllDone: Double?
        /// The user collapsed it (✕ or Escape) while jobs run.
        var userCollapsed = false
    }

    static let collapseAfter: Double = 6
    static let resultSeconds: Double = 4

    static func mode(_ inputs: Inputs) -> Mode {
        if inputs.needsYou { return .expanded }
        if inputs.running > 0 {
            if inputs.hovered { return .expanded }
            if inputs.userCollapsed || inputs.secondsWithoutHover >= collapseAfter { return .pill }
            return .expanded
        }
        guard inputs.finished > 0 else { return .hidden }
        if inputs.hovered { return .expanded }
        return (inputs.secondsSinceAllDone ?? 0) < resultSeconds && !inputs.userCollapsed ? .expanded : .hidden
    }

    /// The finished results have been shown long enough: clear them (the files stay in the job folders).
    static func clearsFinished(_ inputs: Inputs) -> Bool {
        inputs.running == 0 && !inputs.needsYou && inputs.finished > 0 && mode(inputs) == .hidden
    }
}

/// Drag a whole card by any non-button part of it (buttons still take clicks: a click isn't a drag).
struct OverlayDragModifier: ViewModifier {
    let dragger: CardPanelDragger

    func body(content: Content) -> some View {
        content.gesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
            .onChanged { dragger.changed(translationSoFar: $0.translation) }
            .onEnded { _ in dragger.ended() })
    }
}

extension View {
    func overlayDraggable(_ dragger: CardPanelDragger) -> some View { modifier(OverlayDragModifier(dragger: dragger)) }
}
