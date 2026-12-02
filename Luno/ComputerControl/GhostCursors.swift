//
//  GhostCursors.swift
//  Luno
//
//  Every running task gets a ghost cursor: an arrow in its helper's colour
//  (a lighter shade for a second task of the same kind), the mini mascot
//  riding on it and a label ("Operator: WhatsApp"). It glides on a curve to
//  the element the task is acting on, then ripples for a click, shimmers for
//  typing or wobbles for a scroll. The overlay ignores the mouse, so ghosts
//  never block a click, and the real cursor is never moved.
//
//  When a task's window or tab is out of sight, a small picture-in-picture
//  preview shows it live with the ghost inside; clicking it brings that
//  window forward (the one time Luno raises a window: the user asked).
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class GhostModel: ObservableObject {
    struct Ghost: Identifiable, Equatable {
        let id: String
        var point: CGPoint
        var color: Color
        var label: String
        var kind: SubagentKind
        var effect: Effect
        /// Bumped for every new action, so the same effect can play again.
        var tick: Int
    }

    enum Effect: Equatable { case none, click, typing, scroll }

    struct Preview: Identifiable, Equatable {
        let id: String
        var label: String
        var activity: String
        var color: Color
        var image: NSImage?
        var ghost: CGPoint?
    }

    @Published var ghosts: [Ghost] = []
    @Published var previews: [Preview] = []

    static func effect(of action: ComputerAction?) -> Effect {
        switch action {
        case .click?, .doubleClick?, .rightClick?: .click
        case .typeText?, .setValue?, .key?: .typing
        case .scroll?, .scrollTo?: .scroll
        default: .none
        }
    }
}

@MainActor
final class GhostCursorController {
    let model = GhostModel()
    private let scheduler: TaskScheduler
    private var overlays: [NSPanel] = []
    private var previewPanels: [String: NSPanel] = [:]
    private var previewDraggers: [String: CardPanelDragger] = [:]
    /// Previews the user cleared (Escape twice): hidden until their task ends (Prompt 12I bug 4).
    private var dismissedPreviews: Set<String> = []
    private var draggingPreview: String?
    private var cancellables: Set<AnyCancellable> = []
    private var timer: Timer?
    private var lastActions: [String: (ComputerAction?, Int)] = [:]
    private var thumbnailTasks: [String: Task<Void, Never>] = [:]
    var onStop: (String) -> Void = { _ in }

    init(scheduler: TaskScheduler) {
        self.scheduler = scheduler
        scheduler.$tasks
            .sink { [weak self] tasks in self?.update(tasks) }
            .store(in: &cancellables)
    }

    private func update(_ tasks: [TaskScheduler.TaskItem]) {
        var ghosts: [GhostModel.Ghost] = []
        for item in tasks {
            guard let point = item.ghostPoint, !item.isHidden else { continue }
            var (previous, tick) = lastActions[item.id] ?? (nil, 0)
            if previous != item.lastAction { tick += 1; previous = item.lastAction }
            lastActions[item.id] = (previous, tick)
            ghosts.append(.init(id: item.id, point: point, color: item.color.color, label: item.label, kind: item.plan.kind,
                                effect: GhostModel.effect(of: item.lastAction), tick: tick))
        }
        if model.ghosts != ghosts { model.ghosts = ghosts }
        let hidden = tasks.filter { $0.isHidden || ($0.ghostPoint == nil && $0.plan.engine == .browser) }
        model.previews = hidden.map { item in
            let existing = model.previews.first { $0.id == item.id }
            let activity: String = switch item.state {
            case .queued(let reason): reason
            case .running(_, let activity): activity
            case .waiting(let question): question
            }
            return .init(id: item.id, label: item.label, activity: activity, color: item.color.color, image: existing?.image,
                         ghost: scheduler.surface(for: item.id)?.previewFraction(ghost: item.ghostPoint))
        }
        lastActions = lastActions.filter { id, _ in tasks.contains { $0.id == id } }
        tasks.isEmpty ? hideAll() : showOverlays()
        syncPreviewPanels()
    }

    // MARK: Overlays

    private func showOverlays() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.tick() }
            }
        }
        guard overlays.isEmpty else { return }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        for screen in NSScreen.screens {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = WindowLayoutManager.level(for: .ghostCursor)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            let frameCG = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY, width: screen.frame.width, height: screen.frame.height)
            panel.contentView = NSHostingView(rootView: GhostLayer(model: model, screenFrame: frameCG).lunoThemed())
            panel.setFrame(screen.frame, display: true)
            panel.orderFrontRegardless()
            overlays.append(panel)
        }
    }

    private func hideAll() {
        timer?.invalidate()
        timer = nil
        overlays.forEach { $0.orderOut(nil) }
        overlays.removeAll()
        thumbnailTasks.values.forEach { $0.cancel() }
        thumbnailTasks.removeAll()
    }

    /// How often a visible preview gets a new picture. Every 1.5 s, each with a full
    /// page read and Vision text recognition, made Luno sluggish (12H FIX 4).
    static let previewRefresh: Duration = .seconds(5)
    /// Pictures taken, for the performance harness and the debug panel.
    private(set) var thumbnailsTaken = 0

    /// Once a second: which windows are out of sight, and (every 5 s) fresh pictures for the previews on screen.
    private func tick() {
        scheduler.refreshVisibility()
        for preview in model.previews where thumbnailTasks[preview.id] == nil {
            guard let surface = scheduler.surface(for: preview.id), previewPanels[preview.id]?.isVisible ?? true else { continue }
            thumbnailsTaken += 1
            thumbnailTasks[preview.id] = Task { [weak self] in
                let image = await surface.thumbnail()
                guard let self else { return }
                if let index = self.model.previews.firstIndex(where: { $0.id == preview.id }), let image { self.model.previews[index].image = image }
                try? await Task.sleep(for: Self.previewRefresh)
                self.thumbnailTasks[preview.id] = nil
            }
        }
    }

    // MARK: Picture in picture

    static let previewSize = CGSize(width: 260, height: 196)

    private func syncPreviewPanels() {
        let ids = Set(model.previews.map(\.id))
        dismissedPreviews.formIntersection(ids)
        for (id, panel) in previewPanels where !ids.contains(id) || dismissedPreviews.contains(id) {
            // The task ended (or the user cleared it): the preview goes with it.
            panel.orderOut(nil)
            previewPanels[id] = nil
            previewDraggers[id] = nil
            OverlayRegistry.shared.unregister("preview-\(id)")
        }
        guard let screen = NSScreen.main else { return }
        let size = Self.previewSize
        let shown = model.previews.filter { !dismissedPreviews.contains($0.id) }
        for (index, preview) in shown.enumerated() {
            let panel = previewPanels[preview.id] ?? makePreviewPanel(preview.id)
            // Where the user dragged the stack (remembered), else the bottom right; never mid-drag.
            if draggingPreview != preview.id {
                var frame: CGRect
                if let saved = OverlayPositions.saved(.preview) {
                    frame = CardPlacement.frame(topLeft: CGPoint(x: saved.x, y: saved.y - CGFloat(index) * (size.height + 14)), size: size,
                                                screens: NSScreen.screens.map(\.visibleFrame))
                } else {
                    frame = CGRect(origin: CGPoint(x: screen.visibleFrame.maxX - size.width - 20, y: screen.visibleFrame.minY + 20 + CGFloat(index) * (size.height + 14)), size: size)
                }
                frame = WindowLayoutManager.shared.placeClear(frame, in: screen.visibleFrame)
                if panel.frame != frame { panel.setFrame(frame, display: true) }
            }
            if !panel.isVisible { panel.orderFrontRegardless() }
            OverlayRegistry.shared.register("preview-\(preview.id)", kind: .preview, owner: "tasks", window: panel) { [weak self] in
                self?.dismissedPreviews.insert(preview.id)
                self?.syncPreviewPanels()
            }
        }
    }

    private func makePreviewPanel(_ id: String) -> NSPanel {
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: Self.previewSize), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = WindowLayoutManager.level(for: .preview)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let dragger = CardPanelDragger()
        dragger.panel = panel
        dragger.onDrop = { [weak self] frame in
            self?.draggingPreview = nil
            let snapped = OverlayPositions.snapped(frame, in: (panel.screen ?? NSScreen.main)?.visibleFrame ?? frame)
            if snapped != frame { panel.setFrame(snapped, display: true) }
            OverlayPositions.save(.preview, topLeft: CGPoint(x: snapped.minX, y: snapped.maxY))
        }
        previewDraggers[id] = dragger
        panel.contentView = NSHostingView(rootView: GhostPreviewCard(model: model, id: id, open: { [weak self] in
            self?.scheduler.surface(for: id)?.bringToFront()
        }, stop: { [weak self] in self?.onStop(id) })
            .simultaneousGesture(DragGesture(minimumDistance: 4, coordinateSpace: .global)
                .onChanged { [weak self] value in
                    self?.draggingPreview = id
                    dragger.changed(translationSoFar: value.translation)
                }
                .onEnded { _ in dragger.ended() })
            .lunoThemed())
        previewPanels[id] = panel
        return panel
    }
}

// MARK: - Views

/// The ghost arrow: an ink-outlined pointer in the task's colour.
struct GhostArrow: Shape {
    func path(in rect: CGRect) -> Path {
        let scaleX = rect.width / 20, scaleY = rect.height / 26
        var path = Path()
        let points: [(CGFloat, CGFloat)] = [(1, 1), (1, 20), (6, 15), (9.5, 24), (13, 22.5), (9.5, 14), (17, 14)]
        path.move(to: CGPoint(x: points[0].0 * scaleX, y: points[0].1 * scaleY))
        for point in points.dropFirst() { path.addLine(to: CGPoint(x: point.0 * scaleX, y: point.1 * scaleY)) }
        path.closeSubpath()
        return path
    }
}

/// Moves along a gentle arc from where the ghost was to where it's going.
private struct ArcPosition: ViewModifier, Animatable {
    var from: CGPoint
    var to: CGPoint
    var progress: CGFloat

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let middle = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let distance = hypot(to.x - from.x, to.y - from.y)
        // The control point sits off to one side: a curve, not a straight line.
        let control = CGPoint(x: middle.x - (to.y - from.y) * 0.18, y: middle.y + (to.x - from.x) * 0.18 - min(distance * 0.12, 60))
        let t = progress, inverse = 1 - progress
        let x = inverse * inverse * from.x + 2 * inverse * t * control.x + t * t * to.x
        let y = inverse * inverse * from.y + 2 * inverse * t * control.y + t * t * to.y
        return content.position(x: x, y: y)
    }
}

private struct GhostLayer: View {
    @ObservedObject var model: GhostModel
    let screenFrame: CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(model.ghosts.filter { screenFrame.insetBy(dx: -40, dy: -40).contains($0.point) }) { ghost in
                GhostCursorView(ghost: ghost, local: CGPoint(x: ghost.point.x - screenFrame.minX, y: ghost.point.y - screenFrame.minY))
            }
        }
        .frame(width: screenFrame.width, height: screenFrame.height)
        .allowsHitTesting(false)
    }
}

private struct GhostCursorView: View {
    let ghost: GhostModel.Ghost
    let local: CGPoint
    @State private var from: CGPoint?
    @State private var to: CGPoint = .zero
    @State private var progress: CGFloat = 1
    @State private var ripple = false
    @State private var shimmer = false
    @State private var wobble = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        cursor
            .modifier(ArcPosition(from: from ?? local, to: to, progress: progress))
            .onAppear { to = local; from = local }
            .onChange(of: local) { _, newValue in
                guard !reduceMotion else { from = newValue; to = newValue; return }
                from = to
                to = newValue
                progress = 0
                withAnimation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.45)) { progress = 1 }
            }
            .onChange(of: ghost.tick) { _, _ in play(ghost.effect) }
    }

    private var cursor: some View {
        ZStack(alignment: .topLeading) {
            // Click ripple.
            Circle()
                .strokeBorder(ghost.color, lineWidth: 3)
                .frame(width: 34, height: 34)
                .scaleEffect(ripple ? 1.9 : 0.6)
                .opacity(ripple ? 0 : (ghost.effect == .click ? 0.9 : 0))
                .offset(x: -17, y: -17)
            ZStack {
                GhostArrow().fill(LunoDS.Colors.ink).offset(x: 2, y: 2)
                GhostArrow().fill(ghost.color)
                GhostArrow().stroke(LunoDS.Colors.ink, lineWidth: 1.6)
            }
            .frame(width: 22, height: 28)
            .rotationEffect(.degrees(wobble ? 7 : 0), anchor: .topLeading)
            // The mini mascot rides on the arrow.
            LunoMascotView(state: .operating, size: 22, badge: ghost.kind, showsShadow: false)
                .offset(x: 12, y: -14)
            HStack(spacing: 4) {
                if ghost.effect == .typing {
                    // Typing shimmer.
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { index in
                            Capsule().fill(LunoDS.Colors.ink).frame(width: 3, height: 8)
                                .opacity(shimmer ? (index == 1 ? 1 : 0.35) : (index == 1 ? 0.35 : 1))
                        }
                    }
                }
                Text(ghost.label).lunoText(.caption).foregroundStyle(LunoDS.Colors.ink).lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(Capsule().fill(ghost.color))
            .overlay(Capsule().strokeBorder(LunoDS.Colors.ink, lineWidth: 1.6))
            .fixedSize()
            .offset(x: 20, y: 24)
        }
        .frame(width: 1, height: 1, alignment: .topLeading)
    }

    private func play(_ effect: GhostModel.Effect) {
        guard !reduceMotion else { return }
        switch effect {
        case .click:
            ripple = false
            withAnimation(.easeOut(duration: 0.45)) { ripple = true }
        case .typing:
            withAnimation(.easeInOut(duration: 0.35).repeatCount(4, autoreverses: true)) { shimmer.toggle() }
        case .scroll:
            withAnimation(.spring(response: 0.18, dampingFraction: 0.3)) { wobble = true }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(220))
                withAnimation(.spring(response: 0.25, dampingFraction: 0.5)) { wobble = false }
            }
        case .none:
            break
        }
    }
}

/// The picture-in-picture preview of a task whose window or tab is out of sight.
private struct GhostPreviewCard: View {
    @ObservedObject var model: GhostModel
    let id: String
    let open: () -> Void
    let stop: () -> Void
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        if let preview = model.previews.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Circle().fill(preview.color).frame(width: 9, height: 9).overlay(Circle().strokeBorder(LunoDS.Colors.ink, lineWidth: 1))
                    Text(preview.label).lunoText(.caption).foregroundStyle(palette.text).lineLimit(1)
                    Spacer(minLength: 4)
                    LunoIconButton(systemImage: "stop.fill", help: "Stop this task", size: .small, action: stop)
                }
                Button(action: open) {
                    ZStack(alignment: .topLeading) {
                        Group {
                            if let image = preview.image {
                                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                            } else {
                                // Static on purpose: animated dots in this floating card cost a full core
                                // whenever the first picture was slow (12H FIX 4).
                                palette.surface.overlay(Text("Loading preview…").lunoText(.caption).foregroundStyle(palette.secondaryText))
                            }
                        }
                        .frame(width: GhostCursorController.previewSize.width - 20, height: 120)
                        .clipped()
                        if let fraction = preview.ghost {
                            GhostArrow().fill(preview.color).overlay(GhostArrow().stroke(LunoDS.Colors.ink, lineWidth: 1.2))
                                .frame(width: 12, height: 15)
                                .offset(x: fraction.x * (GhostCursorController.previewSize.width - 20), y: fraction.y * 120)
                                .animation(.timingCurve(0.23, 1, 0.32, 1, duration: 0.4), value: fraction)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(LunoDS.Colors.ink, lineWidth: 1.6))
                }
                .buttonStyle(.plain)
                .lunoTooltip("Bring this window forward")
                .accessibilityLabel("Show \(preview.label)")
                Text(preview.activity).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
            }
            .padding(10)
            .frame(width: GhostCursorController.previewSize.width - 8, height: GhostCursorController.previewSize.height - 8, alignment: .topLeading)
            .lunoSurface(fill: palette.background, radius: LunoDS.Radius.card, border: LunoDS.Border.large, shadow: LunoDS.Shadow.small)
        }
    }
}
