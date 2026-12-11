//
//  ExplainScreenPointer.swift
//  Luno
//
//  Explain Mode (12L): a ghost pointer on the real screen that glides to the
//  mark Luno is talking about. It is drawn in a click-through window, so the
//  user's own cursor never moves and nothing under it stops working. It
//  fades after a few seconds without a new target.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class ExplainScreenPointerModel: ObservableObject {
    /// Display-local point (top-left origin); nil hides the pointer.
    @Published var point: CGPoint?
}

private struct ExplainScreenPointerView: View {
    @ObservedObject var model: ExplainScreenPointerModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let point = model.point {
                ExplainPointerMark()
                    .scaleEffect(1.25)
                    .position(x: point.x + 11, y: point.y + 15)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .timingCurve(0.65, 0, 0.35, 1, duration: 0.7), value: model.point)
        .allowsHitTesting(false)
    }
}

@MainActor
final class ExplainScreenPointer {
    /// Keyed by the screen's frame, written out (CGRect isn't Hashable).
    private var panels: [String: (panel: NSPanel, model: ExplainScreenPointerModel)] = [:]
    private var hideTask: Task<Void, Never>?
    static let idleSeconds = 4.0

    /// Glides to `globalPoint` (AppKit coordinates).
    func move(to globalPoint: CGPoint) {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(globalPoint) }) else { return }
        let entry = panel(for: screen)
        for (key, other) in panels where key != Self.key(screen) { other.model.point = nil }
        // Start from where the pointer would enter: the screen's middle, the first time.
        if entry.model.point == nil { entry.model.point = CGPoint(x: screen.frame.width / 2, y: screen.frame.height / 2) }
        let local = CGPoint(x: globalPoint.x - screen.frame.minX, y: screen.frame.maxY - globalPoint.y)
        Task { @MainActor in entry.model.point = local }
        hideTask?.cancel()
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.idleSeconds))
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        for entry in panels.values {
            entry.model.point = nil
            entry.panel.orderOut(nil)
        }
        panels.removeAll()
    }

    private static func key(_ screen: NSScreen) -> String { NSStringFromRect(screen.frame) }

    private func panel(for screen: NSScreen) -> (panel: NSPanel, model: ExplainScreenPointerModel) {
        if let existing = panels[Self.key(screen)] { return existing }
        let model = ExplainScreenPointerModel()
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = WindowLayoutManager.level(for: .ghostCursor)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = NSHostingView(rootView: ExplainScreenPointerView(model: model).frame(width: screen.frame.width, height: screen.frame.height))
        panel.setFrame(screen.frame, display: false)
        panel.orderFrontRegardless()
        panels[Self.key(screen)] = (panel, model)
        return (panel, model)
    }
}
