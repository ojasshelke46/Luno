//
//  DrawingAnchors.swift
//  Luno
//
//  Drawings belong to the content under them. Each mark remembers the
//  window it was drawn on; when that window moves, the marks move with it,
//  and when its content scrolls or changes (or it closes) the marks fade and
//  Luno offers to redraw. Nothing here takes clicks.
//

import AppKit
import SwiftUI

@MainActor
final class DrawingAnchors {
    struct Anchor: Equatable {
        let windowID: CGWindowID
        var origin: CGPoint
        var title: String
    }

    private(set) var anchors: [UUID: Anchor] = [:]
    /// Marks to move by a delta (display points), because their window moved.
    var onMove: ([UUID], CGVector) -> Void = { _, _ in }
    /// Marks whose content changed under them.
    var onContentChanged: ([UUID]) -> Void = { _ in }
    private var timer: Timer?
    private var scrollMonitor: Any?

    /// The window under a display-local point on `screen` (nil: keep the mark's current anchor).
    func anchor(_ id: UUID, at local: CGPoint, on screen: NSScreen?) {
        guard let screen else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let global = DrawingGeometry.globalPoint(local, displayFrame: screen.frame, primaryHeight: primaryHeight)
        guard let window = Self.window(at: global) else { return }
        anchors[id] = Anchor(windowID: window.id, origin: window.bounds.origin, title: window.title)
        start()
    }

    func forget(_ ids: [UUID]) {
        ids.forEach { anchors[$0] = nil }
        if anchors.isEmpty { stop() }
    }

    func forgetAll() {
        anchors.removeAll()
        stop()
    }

    /// The topmost ordinary window (not Luno's) under a global point.
    nonisolated static func window(at point: CGPoint) -> (id: CGWindowID, bounds: CGRect, title: String)? {
        let own = getpid()
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        for info in list {
            guard (info[kCGWindowLayer as String] as? Int) == 0, (info[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) != own,
                  let number = info[kCGWindowNumber as String] as? Int, let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.contains(point) else { continue }
            return (CGWindowID(number), bounds, info[kCGWindowName as String] as? String ?? "")
        }
        return nil
    }

    private func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // Scrolling over an anchored window changes what's under the marks.
        scrollMonitor = NSEvent.addGlobalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard abs(event.scrollingDeltaY) + abs(event.scrollingDeltaX) > 2 else { return }
            let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
            let location = NSEvent.mouseLocation
            let point = CGPoint(x: location.x, y: primaryHeight - location.y)
            MainActor.assumeIsolated { self?.scrolled(at: point) }
        }
    }

    private func stop() {
        timer?.invalidate()
        timer = nil
        if let scrollMonitor { NSEvent.removeMonitor(scrollMonitor) }
        scrollMonitor = nil
    }

    private func scrolled(at point: CGPoint) {
        guard let window = Self.window(at: point) else { return }
        let ids = anchors.filter { $0.value.windowID == window.id }.map(\.key)
        guard !ids.isEmpty else { return }
        forget(ids)
        onContentChanged(ids)
    }

    /// Window moves carry the marks; a closed window or a new title (another
    /// page, file or chat) means the content changed.
    func check() {
        let windows = Dictionary(((CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? [])
            .compactMap { info -> (CGWindowID, (CGRect, String))? in
                guard let number = info[kCGWindowNumber as String] as? Int, let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                      let bounds = CGRect(dictionaryRepresentation: dictionary) else { return nil }
                return (CGWindowID(number), (bounds, info[kCGWindowName as String] as? String ?? ""))
            }, uniquingKeysWith: { first, _ in first })
        var changed: [UUID] = []
        var moves: [CGWindowID: (CGVector, [UUID])] = [:]
        for (id, anchor) in anchors {
            guard let (bounds, title) = windows[anchor.windowID] else { changed.append(id); continue }
            if !anchor.title.isEmpty, !title.isEmpty, title != anchor.title { changed.append(id); continue }
            let delta = CGVector(dx: bounds.minX - anchor.origin.x, dy: bounds.minY - anchor.origin.y)
            if abs(delta.dx) > 0.5 || abs(delta.dy) > 0.5 {
                moves[anchor.windowID, default: (delta, [])].1.append(id)
                anchors[id]?.origin = bounds.origin
            }
        }
        for (_, (delta, ids)) in moves { onMove(ids, delta) }
        if !changed.isEmpty {
            forget(changed)
            onContentChanged(changed)
        }
    }
}

/// "Redraw?" after the content under Luno's drawings changed.
@MainActor
final class RedrawOffer {
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?

    func show(near global: CGPoint, redraw: @escaping () -> Void) {
        hide()
        let view = HStack(spacing: LunoDS.Spacing.xs) {
            LunoButton(title: "Redraw?", systemImage: "arrow.clockwise", kind: .primary, size: .small) { [weak self] in
                self?.hide()
                redraw()
            }
            LunoIconButton(systemImage: "xmark", help: "No thanks", size: .small) { [weak self] in self?.hide() }
        }
        .padding(LunoDS.Spacing.xs)
        .lunoSurface(fill: LunoDS.Colors.cream, radius: LunoDS.Radius.card, border: LunoDS.Border.large, shadow: LunoDS.Shadow.small)
        .padding(.trailing, 6).padding(.bottom, 6)
        let host = NSHostingView(rootView: view.lunoThemed())
        let size = host.fittingSize
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let panel = NSPanel(contentRect: CGRect(x: global.x - size.width / 2, y: primaryHeight - global.y - size.height / 2, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        panel.orderFrontRegardless()
        self.panel = panel
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        panel?.orderOut(nil)
        panel = nil
    }

    var isVisible: Bool { panel?.isVisible == true }
}
