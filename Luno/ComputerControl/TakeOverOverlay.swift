//
//  TakeOverOverlay.swift
//  Luno
//
//  While Luno drives the Mac: a thick border with a hard shadow around every
//  screen, and the Operator mascot riding a small cursor where Luno acts.
//  The windows ignore the mouse and screenshots leave out Luno's own
//  windows, so neither the user nor the planner is ever blocked by them.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class TakeOverModel: ObservableObject {
    @Published var cursor: CGPoint?
    @Published var isVisible = false
}

@MainActor
final class TakeOverOverlay {
    private var panels: [NSPanel] = []
    let model = TakeOverModel()
    private var cancellables: Set<AnyCancellable> = []

    /// Only while a task borrows the real cursor (after the user's yes):
    /// background tasks have ghost cursors instead and never take the screen.
    func follow(_ scheduler: TaskScheduler) {
        Publishers.CombineLatest(scheduler.$borrowing, scheduler.$tasks)
            .sink { [weak self] borrowing, tasks in
                guard let self else { return }
                if let borrowing {
                    self.show()
                    self.model.cursor = tasks.first { $0.id == borrowing }?.ghostPoint
                } else {
                    self.hide()
                }
            }
            .store(in: &cancellables)
    }

    func show() {
        model.isVisible = true
        guard panels.isEmpty else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = WindowLayoutManager.level(for: .takeOverBorder)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            // Global CG frame of this screen, to place the cursor.
            let frameCG = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
            panel.contentView = NSHostingView(rootView: TakeOverScreenView(model: model, screenFrame: frameCG).lunoThemed())
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }

    func hide() {
        model.isVisible = false
        model.cursor = nil
        let closing = panels
        panels = []
        // Let the border fade before the windows go.
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            closing.forEach { $0.orderOut(nil) }
        }
    }
}

private struct TakeOverScreenView: View {
    @ObservedObject var model: TakeOverModel
    /// This screen in global CG coordinates (origin top left of the main display).
    let screenFrame: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let lineWidth: CGFloat = 8
    private let radius: CGFloat = 14

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Hard shadow: an ink frame offset down and to the right.
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(LunoDS.Colors.ink, lineWidth: lineWidth)
                .padding(lineWidth / 2)
                .offset(x: LunoDS.Shadow.small.width, y: LunoDS.Shadow.small.height)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(SubagentKind.operator.color, lineWidth: lineWidth)
                .padding(lineWidth / 2)
            if let cursor = model.cursor, screenFrame.contains(cursor) {
                DrivingCursor()
                    .position(x: cursor.x - screenFrame.minX + 18, y: cursor.y - screenFrame.minY + 16)
                    .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.8), value: cursor)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .opacity(model.isVisible ? 1 : 0)
        .animation(LunoDS.Motion.stateChange, value: model.isVisible)
        .allowsHitTesting(false)
    }
}

/// A small arrow with the Operator mascot sitting on it.
private struct DrivingCursor: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            CursorArrow()
                .fill(LunoDS.Colors.ink)
                .overlay(CursorArrow().stroke(LunoDS.Colors.white, lineWidth: 1.5))
                .frame(width: 16, height: 22)
            SubagentMascotView(kind: .operator, size: 26)
                .offset(x: 10, y: -14)
        }
        .frame(width: 40, height: 36, alignment: .topLeading)
        .accessibilityHidden(true)
    }
}

private struct CursorArrow: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let width = rect.width, height = rect.height
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + height * 0.86))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.3, y: rect.minY + height * 0.64))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.52, y: rect.minY + height))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.68, y: rect.minY + height * 0.92))
        path.addLine(to: CGPoint(x: rect.minX + width * 0.48, y: rect.minY + height * 0.58))
        path.addLine(to: CGPoint(x: rect.minX + width, y: rect.minY + height * 0.58))
        path.closeSubpath()
        return path
    }
}
