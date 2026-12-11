//
//  WindowLayoutManager.swift
//  Luno
//
//  Prompt 12G part 5: Luno never covers what it's showing the user, or their
//  work. One manager owns every surface's window level and placement:
//
//  - Z order: drawings are always above Luno's own cards and panels.
//  - Placement: before a card shows, the "busy region" is worked out (the
//    drawings, the circled area, the pointed target, the field being typed
//    in, and the focused window). The card goes where it was going if that's
//    clear, else to the corner or side dock with the most room around it,
//    else it docks as a slim side panel.
//  - At most 2 floating cards: an older one shrinks into the notch (its
//    answer is in the chat).
//  - Apps don't come to the front while drawings or teaching are on screen:
//    switching apps would wipe the drawings. Luno waits until they're cleared.
//

import AppKit
import ApplicationServices

/// What Luno mustn't cover (AppKit global coordinates).
nonisolated struct BusyRegion: Equatable, Sendable {
    /// Never covered: drawings, the circled area, the pointed target, the field being typed in.
    var hard: [CGRect] = []
    /// Avoided when there's somewhere better: the focused window.
    var soft: [CGRect] = []
}

nonisolated struct OverlayPlacement: Equatable, Sendable {
    var frame: CGRect
    /// Nothing fitted: a slim panel along a screen side.
    var docked = false
}

@MainActor
final class WindowLayoutManager {
    static let shared = WindowLayoutManager()

    static let clearance: CGFloat = 16
    static let maxFloatingCards = 2
    /// The cards that float near the cursor and count towards the limit.
    static let floatingCardKinds: Set<OverlayKind> = [.responseCard, .diagramCard, .fileCard, .circleCard]
    /// Placed by the manager when they show (the others place themselves and ask `placeClear`).
    static let managedKinds: Set<OverlayKind> = floatingCardKinds.union([.walkthroughCard])
    static let dockWidth: CGFloat = 300

    // MARK: Z order

    /// Every surface's window level. Drawings are the top of Luno's stack (12G part 5).
    static func level(for kind: OverlayKind) -> NSWindow.Level {
        switch kind {
        case .drawing: NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + 1)
        case .responseCard, .pinnedCard, .diagramCard, .transcriptBubble: .screenSaver
        case .confirmCard: NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        case .toast, .responseBubble, .dictationPill, .ghostCursor, .takeOverBorder, .walkthroughCard: .statusBar
        case .helpers, .helpersPill, .preview, .fileCard, .circleCard, .explainer: .floating
        }
    }

    // MARK: The busy region

    /// Test hook and cache: the focused text input's frame.
    var focusedInputFrame: () -> CGRect? = { WindowLayoutManager.readFocusedInputFrame() }
    /// The focused window of the app in front.
    var focusedWindowFrame: () -> CGRect? = { WindowLayoutManager.readFocusedWindowFrame() }
    /// Other parts of Luno report what they're showing: "drawings", "pointing", "circle".
    private(set) var busySources: [String: () -> [CGRect]] = [:]

    func setBusySource(_ name: String, _ rects: @escaping () -> [CGRect]) { busySources[name] = rects }

    /// The soft part (the focused window) costs an Accessibility read: surfaces that re-check often skip it.
    func busyRegion(includingFocusedWindow: Bool = true) -> BusyRegion {
        var hard = busySources.keys.sorted().flatMap { busySources[$0]?() ?? [] }
        if let input = focusedInputFrame() { hard.append(input) }
        let soft = includingFocusedWindow ? focusedWindowFrame().map { [$0] } ?? [] : []
        return BusyRegion(hard: hard.filter { !$0.isEmpty && !$0.isNull }, soft: soft)
    }

    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField", "AXWebArea"]

    /// The focused element's frame when it's a text input in another app.
    static func readFocusedInputFrame() -> CGRect? {
        guard let element = focusedElement(), let role = string(element, kAXRoleAttribute), textRoles.contains(role),
              let frame = frame(of: element) else { return nil }
        // A whole web page or editor "focused" is too big to steer around: only real fields.
        return frame.width * frame.height > 0 && frame.height < 600 ? frame : nil
    }

    /// The front app's focused window, unless it fills the screen (then it's no help in choosing a spot).
    static func readFocusedWindowFrame() -> CGRect? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &window) == .success, let window,
              CFGetTypeID(window) == AXUIElementGetTypeID(), let frame = frame(of: unsafeDowncast(window as AnyObject, to: AXUIElement.self)) else { return nil }
        let screen = NSScreen.screens.first { $0.frame.intersects(frame) }?.visibleFrame ?? .zero
        return frame.width * frame.height < screen.width * screen.height * 0.9 ? frame : nil
    }

    private static func focusedElement() -> AXUIElement? {
        guard AXIsProcessTrusted(), NSWorkspace.shared.frontmostApplication?.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var focused: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
              let element = focused, CFGetTypeID(element) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(element as AnyObject, to: AXUIElement.self)
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return value as? String
    }

    /// An element's frame in AppKit global coordinates.
    private static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionRef = positionValue, let sizeRef = sizeValue,
              CFGetTypeID(positionRef) == AXValueGetTypeID(), CFGetTypeID(sizeRef) == AXValueGetTypeID() else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(unsafeDowncast(positionRef as AnyObject, to: AXValue.self), .cgPoint, &position)
        AXValueGetValue(unsafeDowncast(sizeRef as AnyObject, to: AXValue.self), .cgSize, &size)
        // AX is top-left of the main display; AppKit is bottom-left.
        return flipped(CGRect(origin: position, size: size))
    }

    /// Top-left-origin global rect (CG, AX) ⇄ bottom-left-origin (AppKit).
    static func flipped(_ rect: CGRect, primaryHeight: CGFloat = NSScreen.screens.first?.frame.height ?? 0) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    // MARK: Placement

    /// The frame moved off the input the user is typing in: above or below it, else to the other side of the screen.
    static func placeAside(_ frame: CGRect, avoiding input: CGRect?, in screen: CGRect) -> CGRect {
        guard let input else { return frame }
        return placeAside(frame, avoiding: [input], in: screen)
    }

    /// The frame moved off every busy rect it touches: above, below or beside them, else to the other side of the screen.
    static func placeAside(_ frame: CGRect, avoiding busy: [CGRect], in screen: CGRect) -> CGRect {
        let padded = busy.map { $0.insetBy(dx: -clearance, dy: -clearance) }
        func clear(_ rect: CGRect) -> Bool { !padded.contains { $0.intersects(rect) } }
        guard !clear(frame) else { return frame }
        var candidates: [CGRect] = []
        for obstacle in padded where obstacle.intersects(frame) {
            candidates.append(CGRect(x: frame.minX, y: obstacle.maxY, width: frame.width, height: frame.height))                 // above
            candidates.append(CGRect(x: frame.minX, y: obstacle.minY - frame.height, width: frame.width, height: frame.height))  // below
            candidates.append(CGRect(x: obstacle.maxX, y: frame.minY, width: frame.width, height: frame.height))                 // right
            candidates.append(CGRect(x: obstacle.minX - frame.width, y: frame.minY, width: frame.width, height: frame.height))   // left
            let otherSide = obstacle.midX > screen.midX ? screen.minX + OverlayPositions.edgeMargin : screen.maxX - frame.width - OverlayPositions.edgeMargin
            candidates.append(CGRect(x: otherSide, y: frame.minY, width: frame.width, height: frame.height))
        }
        let fitting = candidates.filter { screen.contains($0) && clear($0) }
        return fitting.min { distance($0, frame) < distance($1, frame) } ?? frame
    }

    /// Where a card goes (12G part 5): where it was headed if that covers nothing, else the corner or
    /// side dock with the most room around it, else a slim panel docked along a side.
    static func place(_ preferred: CGRect, busy: BusyRegion, in screen: CGRect) -> OverlayPlacement {
        let size = CGSize(width: min(preferred.width, screen.width), height: min(preferred.height, screen.height))
        let hard = busy.hard.map { $0.insetBy(dx: -clearance, dy: -clearance) }
        func coversHard(_ rect: CGRect) -> Bool { hard.contains { $0.intersects(rect) } }
        func softOverlap(_ rect: CGRect) -> CGFloat { busy.soft.reduce(0) { $0 + area($1.intersection(rect)) } }
        /// How far the nearest hard obstacle is: more room around it, more of the screen left free.
        func room(_ rect: CGRect) -> CGFloat { hard.map { gap(rect, $0) }.min() ?? .greatestFiniteMagnitude }

        let margin = OverlayPositions.edgeMargin
        let left = screen.minX + margin, right = screen.maxX - size.width - margin
        let bottom = screen.minY + margin, top = screen.maxY - size.height - margin
        let middleY = screen.midY - size.height / 2, middleX = screen.midX - size.width / 2
        let spots = [CGPoint(x: right, y: top), CGPoint(x: left, y: top), CGPoint(x: right, y: bottom), CGPoint(x: left, y: bottom),
                     CGPoint(x: right, y: middleY), CGPoint(x: left, y: middleY), CGPoint(x: middleX, y: bottom), CGPoint(x: middleX, y: top)]
            .map { CGRect(origin: $0, size: size) }
            .filter { screen.contains($0) && !coversHard($0) }

        let start = CGRect(origin: preferred.origin, size: size)
        if screen.contains(start), !coversHard(start) {
            // Moving only helps if somewhere covers less of the focused window.
            let leastSoft = spots.map(softOverlap).min() ?? .greatestFiniteMagnitude
            if softOverlap(start) <= leastSoft { return OverlayPlacement(frame: start) }
        }
        if let best = spots.min(by: { first, second in
            let (softFirst, softSecond) = (softOverlap(first), softOverlap(second))
            if softFirst != softSecond { return softFirst < softSecond }
            let (roomFirst, roomSecond) = (room(first), room(second))
            if roomFirst != roomSecond { return roomFirst > roomSecond }
            return distance(first, start) < distance(second, start)
        }) {
            return OverlayPlacement(frame: best)
        }
        // Nothing fits: a slim panel down the side the busy things cover least.
        let width = min(dockWidth, size.width)
        let height = screen.height - margin * 2
        let docks = [CGRect(x: screen.maxX - width - margin, y: bottom, width: width, height: height),
                     CGRect(x: screen.minX + margin, y: bottom, width: width, height: height)]
        let coverage = docks.map { dock in hard.reduce(0) { $0 + area($1.intersection(dock)) } }
        return OverlayPlacement(frame: coverage[1] < coverage[0] ? docks[1] : docks[0], docked: true)
    }

    private static func area(_ rect: CGRect) -> CGFloat { rect.isNull || rect.isEmpty ? 0 : rect.width * rect.height }
    private static func distance(_ first: CGRect, _ second: CGRect) -> CGFloat { hypot(first.midX - second.midX, first.midY - second.midY) }
    private static func gap(_ first: CGRect, _ second: CGRect) -> CGFloat {
        let horizontal = max(0, max(second.minX - first.maxX, first.minX - second.maxX))
        let vertical = max(0, max(second.minY - first.maxY, first.minY - second.maxY))
        return hypot(horizontal, vertical)
    }

    /// For surfaces that place themselves (Helpers card, toasts, previews): off everything busy.
    func placeClear(_ frame: CGRect, in screen: CGRect) -> CGRect {
        Self.placeAside(frame, avoiding: busyRegion(includingFocusedWindow: false).hard, in: screen)
    }

    /// For a window about to show or already showing: keeps it off the busy region.
    func keepClear(_ window: NSWindow) {
        guard let screen = (window.screen ?? NSScreen.main)?.visibleFrame else { return }
        let moved = placeClear(window.frame, in: screen)
        if moved != window.frame { window.setFrame(moved, display: true) }
    }

    // MARK: Surfaces showing and hiding (called by OverlayRegistry)

    /// Cards collapsed into the notch, newest last (for tests and the log).
    private(set) var collapsedIntoNotch: [OverlayKind] = []

    func adopt(_ entry: OverlayRegistry.Entry) {
        if Self.floatingCardKinds.contains(entry.kind) { enforceCardLimit() }
        guard let window = entry.window else { return }
        window.level = Self.level(for: entry.kind)
        if Self.managedKinds.contains(entry.kind), let screen = (window.screen ?? NSScreen.main)?.visibleFrame {
            let placement = Self.place(window.frame, busy: busyRegion(), in: screen)
            if placement.frame != window.frame {
                LunoLog.note(LunoLog.controller, "layout", "\(entry.kind.rawValue) moved off the busy region\(placement.docked ? " (docked)" : "")")
                window.setFrame(placement.frame, display: true)
            }
        }
    }

    /// At most 2 floating cards: the oldest shrinks into the notch.
    private func enforceCardLimit() {
        let cards = OverlayRegistry.shared.entries.filter { Self.floatingCardKinds.contains($0.kind) }.sorted { $0.shownAt < $1.shownAt }
        guard cards.count > Self.maxFloatingCards else { return }
        for entry in cards.prefix(cards.count - Self.maxFloatingCards) {
            collapsedIntoNotch.append(entry.kind)
            LunoLog.note(LunoLog.controller, "layout", "\(entry.kind.rawValue) collapsed into the notch (more than \(Self.maxFloatingCards) cards)")
            OverlayRegistry.shared.unregister(entry.id)
            Self.shrinkIntoNotch(entry.window) { entry.dismiss() }
        }
    }

    private static func shrinkIntoNotch(_ window: NSWindow?, then done: @escaping @MainActor () -> Void) {
        guard let window, window.isVisible, let screen = NSScreen.screens.first else { done(); return }
        let notch = CGRect(x: screen.frame.midX - 60, y: screen.frame.maxY - 30, width: 120, height: 24)
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.25
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.23, 1, 0.32, 1)
            window.animator().setFrame(notch, display: true)
            window.animator().alphaValue = 0
        }, completionHandler: { MainActor.assumeIsolated { done() } })
    }

    /// Something new became busy (a drawing appeared): cards move off it.
    func busyRegionChanged() {
        let busy = busyRegion()
        for entry in OverlayRegistry.shared.entries where Self.managedKinds.contains(entry.kind) {
            guard let window = entry.window, window.isVisible, let screen = (window.screen ?? NSScreen.main)?.visibleFrame,
                  !window.frame.contains(NSEvent.mouseLocation) else { continue }
            let placement = Self.place(window.frame, busy: busy, in: screen)
            if placement.frame != window.frame { window.setFrame(placement.frame, display: true, animate: true) }
        }
    }

    // MARK: Bringing apps to the front

    /// Drawings or a teaching explanation are on screen (switching apps would wipe them).
    var frontIsBusy: () -> Bool = { false }
    private var pendingFront: NSRunningApplication?
    private var pendingFrontTask: Task<Void, Never>?

    func mayBringToFront() -> Bool { !frontIsBusy() }

    /// Waits for the drawings to be cleared; false if they're still up after `timeout`.
    func waitUntilFrontIsFree(timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while frontIsBusy() {
            guard ContinuousClock.now < deadline, !Task.isCancelled else { return false }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return true
    }

    /// Brings an app forward now, or as soon as the drawings are cleared.
    func bringForward(_ app: NSRunningApplication) {
        guard frontIsBusy() else { app.activate(); return }
        LunoLog.note(LunoLog.controller, "layout", "\(app.localizedName ?? "an app") waits behind the drawings")
        pendingFront = app
        pendingFrontTask?.cancel()
        pendingFrontTask = Task { [weak self] in
            guard let self, await self.waitUntilFrontIsFree(timeout: .seconds(600)), let app = self.pendingFront else { return }
            self.pendingFront = nil
            app.activate()
        }
    }
}
