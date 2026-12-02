//
//  CircleUI.swift
//  Luno
//
//  The red marker trail while circling (thick, rounded, a soft glow and a
//  fading tail), its 1.5 s fade after release, the soft highlight on the
//  circled area while the answer is open, and the answer card beside it
//  with Search on Google, Explain, Translate, Copy text, Ask follow up and
//  Save to chat. Everything except the card ignores the mouse.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class CircleInkModel: ObservableObject {
    enum Phase: Equatable { case hidden, drawing, fading, highlighting }
    @Published var path = CirclePath()
    @Published var phase: Phase = .hidden
    /// The circled area (CG), softly highlighted while the card is open.
    @Published var highlight: CGRect?
    /// When the fade began.
    @Published var fadeStart: Date?
}

@MainActor
final class CircleController {
    let model = CircleInkModel()
    private var panels: [NSPanel] = []
    private var monitors: [Any] = []
    private var fadeTask: Task<Void, Never>?
    static let fadeDuration: Double = 1.5

    var isTracking: Bool { model.phase == .drawing }
    /// Off in tests, which feed points themselves instead of the real pointer.
    var followsPointer = true

    /// The talk shortcut went down: follow the pointer.
    func begin() {
        fadeTask?.cancel()
        model.path = CirclePath()
        model.highlight = nil
        model.fadeStart = nil
        model.phase = .drawing
        showPanels()
        guard followsPointer else { return }
        record(NSEvent.mouseLocation)
        let handler: (NSEvent) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.record(NSEvent.mouseLocation) }
        }
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged], handler: handler) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.mouseMoved, .leftMouseDragged, .rightMouseDragged], handler: { event in handler(event); return event }) {
            monitors.append(local)
        }
        showPanels()
    }

    /// Adds a point given in AppKit screen coordinates.
    func record(_ appKitPoint: CGPoint) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        model.path.add(CGPoint(x: appKitPoint.x, y: primaryHeight - appKitPoint.y), at: ProcessInfo.processInfo.systemUptime)
    }

    /// The shortcut went up: the selection, if the path circled something.
    func end() -> CirclePath? {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        let path = model.path
        guard model.phase == .drawing, path.isSelection else {
            hide()
            return nil
        }
        // The ink fades over 1.5 s; the area stays softly highlighted.
        let screen = NSScreen.screens.first { Self.cgFrame($0).contains(CGPoint(x: path.bounds.midX, y: path.bounds.midY)) }.map(Self.cgFrame)
        model.highlight = path.selectionRect(within: screen)
        model.fadeStart = Date()
        model.phase = .fading
        fadeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(Self.fadeDuration * 1000)))
            guard let self, !Task.isCancelled else { return }
            self.model.phase = .highlighting
        }
        return path
    }

    /// The card closed: the highlight goes.
    func clearHighlight() {
        hide()
    }

    private func hide() {
        fadeTask?.cancel()
        model.phase = .hidden
        model.highlight = nil
        panels.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    static func cgFrame(_ screen: NSScreen) -> CGRect {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
    }

    private func showPanels() {
        guard panels.isEmpty else { return }
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = NSHostingView(rootView: CircleInkView(model: model, screenFrame: Self.cgFrame(screen)).lunoThemed())
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            panels.append(panel)
        }
    }
}

/// The marker trail and the highlight on one screen.
struct CircleInkView: View {
    @ObservedObject var model: CircleInkModel
    let screenFrame: CGRect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let ink = LunoDS.Colors.errorRed
    static let lineWidth: CGFloat = 9
    /// The tail fades over this long while drawing.
    static let tail: Double = 1.1

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: model.phase != .drawing && model.phase != .fading)) { context in
            Canvas { canvas, _ in
                if let highlight = model.highlight, model.phase != .drawing {
                    let rect = highlight.offsetBy(dx: -screenFrame.minX, dy: -screenFrame.minY)
                    let shape = Path(roundedRect: rect, cornerRadius: 14, style: .continuous)
                    canvas.fill(shape, with: .color(Self.ink.opacity(0.08)))
                    canvas.stroke(shape, with: .color(Self.ink.opacity(0.45)), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                }
                drawTrail(in: &canvas, now: context.date)
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .allowsHitTesting(false)
    }

    private func drawTrail(in canvas: inout GraphicsContext, now: Date) {
        let points = model.path.points
        let times = model.path.times
        guard points.count > 1, model.phase == .drawing || model.phase == .fading else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        var fade: Double = 1
        if model.phase == .fading, let start = model.fadeStart {
            fade = reduceMotion ? 0 : max(0, 1 - now.timeIntervalSince(start) / CircleController.fadeDuration)
        }
        // A soft glow under the whole stroke.
        var glow = Path()
        glow.addLines(points.map { CGPoint(x: $0.x - screenFrame.minX, y: $0.y - screenFrame.minY) })
        canvas.drawLayer { layer in
            layer.addFilter(.blur(radius: 6))
            layer.stroke(glow, with: .color(Self.ink.opacity(0.35 * fade)), style: StrokeStyle(lineWidth: Self.lineWidth * 2.2, lineCap: .round, lineJoin: .round))
        }
        // The tail fades with age while drawing, never below a trace. Points go
        // into a few age bands; each band is one continuous stroke in its own
        // layer, so overlapping round joins don't show as darker dots.
        // After release every point has the same opacity: one stroke, no joins.
        let bands = model.phase == .drawing ? 6 : 1
        var start = 0
        for band in 0..<bands {
            let end = band == bands - 1 ? points.count : min(points.count, (band + 1) * points.count / bands + 1)
            guard end - start >= 2 else { continue }
            let age = model.phase == .drawing ? uptime - times[min(end - 1, times.count - 1)] : 0
            let opacity = max(0.35, 1 - age / Self.tail) * fade
            var stroke = Path()
            stroke.addLines(points[start..<end].map { CGPoint(x: $0.x - screenFrame.minX, y: $0.y - screenFrame.minY) })
            canvas.drawLayer { layer in
                layer.opacity = opacity
                layer.stroke(stroke, with: .color(Self.ink), style: StrokeStyle(lineWidth: Self.lineWidth, lineCap: .round, lineJoin: .round))
            }
            start = end - 1
        }
    }
}

// MARK: - The answer card

@MainActor
final class CircleCardModel: ObservableObject {
    @Published var question = ""
    @Published var answer = ""
    @Published var isWorking = true
    @Published var circledText = ""
    @Published var thumbnail: NSImage?
    @Published var savedToChat = false
    @Published var copied = false
    @Published var status = ""
}

@MainActor
final class CircleCardController {
    let model = CircleCardModel()
    private var panel: NSPanel?
    var onSearch: () -> Void = {}
    var onExplain: () -> Void = {}
    var onTranslate: () -> Void = {}
    var onFollowUp: (String) -> Void = { _ in }
    var onSave: () -> Void = {}
    var onClose: () -> Void = {}
    static let width: CGFloat = 380

    var isVisible: Bool { panel?.isVisible == true }

    /// Beside the circled area (CG rect): right if it fits, else left, else below.
    func show(beside rect: CGRect) {
        let view = CircleCardView(model: model, search: { [weak self] in self?.onSearch() }, explain: { [weak self] in self?.onExplain() },
                                  translate: { [weak self] in self?.onTranslate() }, copy: { [weak self] in self?.copyText() },
                                  followUp: { [weak self] text in self?.onFollowUp(text) }, save: { [weak self] in self?.onSave() },
                                  close: { [weak self] in self?.close() })
        let dragger = CardPanelDragger()
        let host = NSHostingView(rootView: view.overlayDraggable(dragger).lunoThemed())
        host.sizingOptions = []
        let panel = self.panel ?? CircleCardPanel(contentRect: CGRect(x: 0, y: 0, width: Self.width, height: 420),
                                                  styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = WindowLayoutManager.level(for: .circleCard)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        let size = CGSize(width: Self.width, height: 440)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let appKit = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        let visible = (NSScreen.screens.first { $0.frame.intersects(appKit) } ?? NSScreen.main)?.visibleFrame ?? .zero
        var origin = CGPoint(x: appKit.maxX + 16, y: appKit.maxY - size.height)
        if origin.x + size.width > visible.maxX { origin.x = appKit.minX - size.width - 16 }
        if origin.x < visible.minX { origin = CGPoint(x: appKit.minX, y: appKit.minY - size.height - 16) }
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrame(CGRect(origin: origin, size: size), display: true)
        dragger.panel = panel
        panel.orderFrontRegardless()
        self.panel = panel
        OverlayRegistry.shared.register("circle-card", kind: .circleCard, owner: "circle", window: panel) { [weak self] in self?.close() }
    }

    func copyText() {
        let text = model.circledText.isEmpty ? model.answer : model.circledText
        guard !text.isEmpty else { return }
        // The user pressed Copy: this is the one place Luno writes the clipboard.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        model.copied = true
    }

    func close() {
        OverlayRegistry.shared.unregister("circle-card")
        panel?.orderOut(nil)
        panel = nil
        onClose()
    }
}

final class CircleCardPanel: NSPanel {
    // The follow-up field needs the keyboard.
    override var canBecomeKey: Bool { true }
}

struct CircleCardView: View {
    @ObservedObject var model: CircleCardModel
    let search: () -> Void
    let explain: () -> Void
    let translate: () -> Void
    let copy: () -> Void
    let followUp: (String) -> Void
    let save: () -> Void
    let close: () -> Void
    @State private var askingFollowUp = false
    @State private var followUpText = ""
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
                if let thumbnail = model.thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                        .frame(width: 54, height: 54).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(CircleInkView.ink, lineWidth: 2.5))
                        .accessibilityLabel("The circled area")
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Circled").lunoText(.caption).foregroundStyle(palette.secondaryText)
                    Text(model.question).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                }
                Spacer(minLength: 4)
                LunoIconButton(systemImage: "xmark", help: "Close", size: .small, action: close)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                    if model.isWorking && model.answer.isEmpty {
                        HStack(spacing: LunoDS.Spacing.xs) {
                            LunoWorkingDots().foregroundStyle(palette.text)
                            Text(model.status.isEmpty ? "Looking at what you circled…" : model.status).lunoText(.callout).foregroundStyle(palette.secondaryText)
                        }
                    } else {
                        CardBlocksView(blocks: CardBlock.parse(model.answer))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: .infinity)
            if askingFollowUp {
                HStack(spacing: LunoDS.Spacing.xs) {
                    TextField("Ask about it…", text: $followUpText)
                        .textFieldStyle(.plain).lunoText(.body)
                        .padding(8).lunoSurface(fill: palette.surface, radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: .zero)
                        .onSubmit(sendFollowUp)
                    LunoIconButton(systemImage: "arrow.up", help: "Ask", size: .small, action: sendFollowUp)
                }
            }
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoButton(title: "Search on Google", systemImage: "magnifyingglass", kind: .primary, size: .small, action: search)
                    LunoButton(title: "Explain", systemImage: "lightbulb", size: .small, action: explain)
                }
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoButton(title: "Translate", systemImage: "character.bubble", size: .small, action: translate)
                    LunoButton(title: model.copied ? "Copied" : "Copy text", systemImage: model.copied ? "checkmark" : "doc.on.doc", size: .small, action: copy)
                }
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoButton(title: "Ask follow up", systemImage: "bubble.left", size: .small) { askingFollowUp.toggle() }
                    LunoButton(title: model.savedToChat ? "Saved" : "Save to chat", systemImage: model.savedToChat ? "checkmark" : "tray.and.arrow.down", size: .small, action: save)
                }
            }
        }
        .padding(LunoDS.Spacing.md)
        .frame(width: CircleCardController.width - LunoDS.Shadow.large.width - 2, height: 440 - LunoDS.Shadow.large.height - 2, alignment: .topLeading)
        .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
        .padding(.trailing, LunoDS.Shadow.large.width + 2)
        .padding(.bottom, LunoDS.Shadow.large.height + 2)
    }

    private func sendFollowUp() {
        let text = followUpText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        followUpText = ""
        askingFollowUp = false
        followUp(text)
    }
}
