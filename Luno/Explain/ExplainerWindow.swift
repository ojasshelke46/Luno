//
//  ExplainerWindow.swift
//  Luno
//
//  Explain Mode (12L): the floating explainer. A non-activating panel about
//  half the screen wide, on the side with the least going on (never over the
//  inked thing, the marks or the field being typed in). It shows a lowercase
//  title at once, a sketching state until the first parts exist, then the
//  live SceneKit view at 60 fps with handwritten labels projected over it
//  (30 Hz), captions of the beat being spoken, a pointer that moves to the
//  part being talked about, hover controls and a sources footer.
//  Drag turns the model, scroll or pinch zooms it, a click on a part asks
//  about it (L6). When the narration ends: Simpler, Deeper, Quiz me, and Save.
//

import AppKit
import Combine
import SceneKit
import SwiftUI

// MARK: Placement

nonisolated enum ExplainerPlacement {
    static let widthFraction: CGFloat = 0.5
    static let minimumSize = CGSize(width: 520, height: 420)
    static let maximumSize = CGSize(width: 1000, height: 820)
    static let screenMargin: CGFloat = 20

    static func size(for screen: CGRect) -> CGSize {
        CGSize(width: min(max(screen.width * widthFraction, minimumSize.width), min(maximumSize.width, screen.width - 2 * screenMargin)),
               height: min(max(screen.height * 0.74, minimumSize.height), min(maximumSize.height, screen.height - 2 * screenMargin)))
    }

    /// The emptiest side of `screen` (AppKit coordinates): least over what Luno shows (`busy.hard`,
    /// weighted heavily), then least over the user's focused window. Ties go right.
    static func frame(screen: CGRect, busy: BusyRegion) -> CGRect {
        let size = size(for: screen)
        let y = screen.midY - size.height / 2
        let right = CGRect(x: screen.maxX - screenMargin - size.width, y: y, width: size.width, height: size.height)
        let left = CGRect(x: screen.minX + screenMargin, y: y, width: size.width, height: size.height)
        func cost(_ rect: CGRect) -> CGFloat {
            func overlap(_ other: CGRect) -> CGFloat {
                let shared = rect.intersection(other)
                return shared.isNull ? 0 : shared.width * shared.height
            }
            return busy.hard.reduce(0) { $0 + overlap($1) * 20 } + busy.soft.reduce(0) { $0 + overlap($1) }
        }
        return cost(left) < cost(right) ? left : right
    }
}

// MARK: Model

@MainActor
final class ExplainerModel: ObservableObject {
    enum Phase: Equatable { case sketching, playing, paused, finished }

    struct Controls {
        var togglePause: () -> Void = {}
        var next: () -> Void = {}
        var previous: () -> Void = {}
        var replay: () -> Void = {}
        var setSpeed: (Double) -> Void = { _ in }
        var close: () -> Void = {}
        var simpler: () -> Void = {}
        var deeper: () -> Void = {}
        var quiz: () -> Void = {}
        var answer: (Int) -> Void = { _ in }
        var nextQuestion: () -> Void = {}
        var save: (ExplainSaveFormat) -> Void = { _ in }
    }

    /// Something after the narration is being made ("simpler", "quiz", "save"): its button shows dots.
    @Published var working: String?
    @Published var quiz: ExplainQuizProgress?
    /// A short line under the title for a moment ("Saved", "Notes isn't allowed…").
    @Published var notice: String?
    /// The explanation's language (quiz summary).
    var languageCode: String?

    @Published var title = ""
    @Published var phase: Phase = .sketching
    @Published var caption = ""
    @Published var showsCaptions = true
    @Published var beatIndex = 0
    @Published var beatCount = 0
    @Published var speed: Double = 1
    @Published var sources: [SceneSpec.Source] = []
    @Published var hasScene = false
    /// The 2D visual, when the explanation isn't 3D.
    @Published var board: Explain2DBoard?
    /// Something to look at: a scene, a 2D visual or the text.
    var hasContent: Bool { hasScene || board != nil || fallbackText != nil }
    /// Where the in-window pointer is (view points, top-left origin); nil hides it.
    @Published var pointer: CGPoint?
    /// Shown instead of a scene when nothing could be built (never an empty window).
    @Published var fallbackText: String?
    let labels = LabelLayerModel()
    var controls = Controls()
}

// MARK: Scene view

/// The SceneKit view: 60 fps, multisampled, renders even when nothing moves (flows, orbit).
final class ExplainSceneView: SCNView {
    override init(frame: NSRect, options: [String: Any]? = nil) {
        super.init(frame: frame, options: options)
        preferredFramesPerSecond = 60
        antialiasingMode = .multisampling4X
        rendersContinuously = true
        backgroundColor = LunoDS.Explain.canvas
        allowsCameraControl = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// Drag (points moved), zoom (factor), and a click that wasn't a drag (view point, bottom-left origin).
    var onDrag: (CGSize) -> Void = { _ in }
    var onZoom: (Double) -> Void = { _ in }
    var onClick: (CGPoint) -> Void = { _ in }
    private var dragDistance: CGFloat = 0

    /// The panel never becomes key: the first click already turns or picks.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) { dragDistance = 0 }

    override func mouseDragged(with event: NSEvent) {
        dragDistance += abs(event.deltaX) + abs(event.deltaY)
        onDrag(CGSize(width: event.deltaX, height: event.deltaY))
    }

    override func mouseUp(with event: NSEvent) {
        // A few points of wobble still count as a click.
        guard dragDistance < 4 else { return }
        onClick(convert(event.locationInWindow, from: nil))
    }

    override func scrollWheel(with event: NSEvent) {
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 8
        guard delta != 0 else { return }
        onZoom(exp(-Double(delta) * 0.006))
    }

    override func magnify(with event: NSEvent) {
        onZoom(1 / max(0.2, 1 + Double(event.magnification)))
    }
}

private struct SceneHost: NSViewRepresentable {
    let view: ExplainSceneView
    func makeNSView(context: Context) -> ExplainSceneView { view }
    func updateNSView(_ nsView: ExplainSceneView, context: Context) {}
}

// MARK: View

struct ExplainerView: View {
    @ObservedObject var model: ExplainerModel
    let sceneView: ExplainSceneView
    /// A still frame instead of the live view (snapshots and saved images).
    var still: NSImage?
    /// Show the controls without hovering (snapshots).
    var showsControls = false
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: LunoDS.Explain.canvas)
            if model.hasScene {
                if let still {
                    Image(nsImage: still).resizable().aspectRatio(contentMode: .fill)
                } else {
                    SceneHost(view: sceneView)
                }
                LabelLayerView(model: model.labels)
                if let pointer = model.pointer {
                    ExplainPointerMark()
                        .position(x: pointer.x + 9, y: pointer.y + 12)
                        .animation(reduceMotion ? nil : .timingCurve(0.65, 0, 0.35, 1, duration: 0.6), value: pointer)
                        .allowsHitTesting(false)
                }
            } else if let board = model.board {
                Explain2DView(board: board)
            } else if let fallbackText = model.fallbackText {
                ScrollView {
                    Text(fallbackText).lunoText(.body).foregroundStyle(LunoDS.Colors.ink)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(LunoDS.Spacing.lg)
                }
                .padding(.top, 52)
            } else {
                SketchingPlaceholder()
            }
            VStack(spacing: 0) {
                header
                Spacer(minLength: 0)
                if let quiz = model.quiz { quizCard(quiz) } else if model.showsCaptions && !model.caption.isEmpty { captionView }
                if model.phase == .finished && model.quiz == nil && model.hasContent { afterRow }
                if (hovering || showsControls) && (model.hasScene || model.board != nil) { controlBar.transition(.opacity) }
                if !model.sources.isEmpty { sourcesFooter }
            }
        }
        .onHover { inside in withAnimation(LunoDS.Motion.hover) { hovering = inside } }
    }

    private var header: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            Text(model.title.isEmpty ? "…" : model.title)
                .font(LunoDS.headingFont(size: 20)).foregroundStyle(LunoDS.Colors.ink).lineLimit(1)
            if model.beatCount > 0 {
                LunoChip(title: "\(min(model.beatIndex + 1, model.beatCount)) / \(model.beatCount)")
            }
            if let notice = model.notice {
                Text(notice).lunoText(.caption).foregroundStyle(LunoDS.Colors.mutedGray).lineLimit(1).transition(.opacity)
            }
            Spacer()
            if model.hasContent { saveMenu }
            LunoIconButton(systemImage: "xmark", help: "Close", size: .small) { model.controls.close() }
        }
        .padding(.horizontal, LunoDS.Spacing.md).padding(.top, LunoDS.Spacing.sm)
    }

    private var saveMenu: some View {
        Menu {
            ForEach(ExplainSaveFormat.allCases, id: \.self) { format in
                Button(format.menuTitle) { model.controls.save(format) }
            }
        } label: {
            if model.working == "save" {
                LunoWorkingDots()
            } else {
                Image(systemName: "square.and.arrow.down").font(LunoDS.bodyFont(size: 12, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .lunoPointerCursor()
        .help("Save as a picture, animation, video or note")
        .accessibilityLabel("Save explanation")
    }

    /// When the narration ends: the same subject simpler or deeper, or a quiz.
    private var afterRow: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            LunoButton(title: "Simpler", systemImage: "tortoise", size: .small, isWorking: model.working == "simpler") { model.controls.simpler() }
            LunoButton(title: "Deeper", systemImage: "scope", size: .small, isWorking: model.working == "deeper") { model.controls.deeper() }
            LunoButton(title: "Quiz me", systemImage: "questionmark.bubble", kind: .primary, size: .small, isWorking: model.working == "quiz") {
                model.controls.quiz()
            }
        }
        .padding(.bottom, LunoDS.Spacing.sm)
        .transition(.opacity)
    }

    private func quizCard(_ progress: ExplainQuizProgress) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            if let question = progress.current {
                HStack {
                    LunoChip(title: "\(progress.index + 1) / \(progress.quiz.questions.count)")
                    Spacer()
                }
                Text(question.prompt).lunoText(.callout).foregroundStyle(LunoDS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                    ForEach(Array(question.choices.enumerated()), id: \.offset) { index, choice in
                        LunoButton(title: choice, systemImage: choiceSymbol(index, progress: progress), kind: choiceKind(index, progress: progress), size: .small) {
                            model.controls.answer(index)
                        }
                    }
                }
                if progress.chosen != nil {
                    HStack(alignment: .top) {
                        if !question.why.isEmpty {
                            Text(question.why).lunoText(.caption).foregroundStyle(LunoDS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: LunoDS.Spacing.sm)
                        LunoButton(title: "Next", systemImage: "arrow.right", size: .small) { model.controls.nextQuestion() }
                    }
                }
            } else {
                HStack {
                    Text(ExplainQuizProgress.summary(score: progress.score, of: progress.quiz.questions.count, languageCode: model.languageCode))
                        .lunoText(.callout).foregroundStyle(LunoDS.Colors.ink)
                    Spacer()
                    LunoButton(title: "Done", size: .small) { model.controls.nextQuestion() }
                }
            }
        }
        .padding(LunoDS.Spacing.md)
        .frame(maxWidth: 460)
        .lunoSurface(radius: LunoDS.Radius.card, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
        .padding(.bottom, LunoDS.Spacing.sm)
        .transition(.opacity)
    }

    private func choiceKind(_ index: Int, progress: ExplainQuizProgress) -> LunoButtonKind {
        guard let chosen = progress.chosen, let question = progress.current else { return .secondary }
        if index == question.answer { return .primary }
        return index == chosen ? .danger : .secondary
    }

    private func choiceSymbol(_ index: Int, progress: ExplainQuizProgress) -> String? {
        guard let chosen = progress.chosen, let question = progress.current else { return nil }
        if index == question.answer { return "checkmark" }
        return index == chosen ? "xmark" : nil
    }

    private var captionView: some View {
        Text(model.caption)
            .lunoText(.body).foregroundStyle(LunoDS.Colors.white)
            .multilineTextAlignment(.center).lineLimit(3)
            .padding(.horizontal, LunoDS.Spacing.md).padding(.vertical, LunoDS.Spacing.xs)
            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).fill(LunoDS.Colors.ink.opacity(0.82)))
            .padding(.horizontal, LunoDS.Spacing.xl).padding(.bottom, LunoDS.Spacing.sm)
            .id(model.caption)
            .transition(.opacity)
            .animation(LunoDS.Motion.stateChange, value: model.caption)
    }

    private var controlBar: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            LunoIconButton(systemImage: "backward.fill", help: "Previous", size: .small) { model.controls.previous() }
            LunoIconButton(systemImage: model.phase == .playing ? "pause.fill" : "play.fill",
                           help: model.phase == .playing ? "Pause" : "Play", size: .small) { model.controls.togglePause() }
            LunoIconButton(systemImage: "forward.fill", help: "Next", size: .small) { model.controls.next() }
            LunoIconButton(systemImage: "arrow.counterclockwise", help: "Replay", size: .small) { model.controls.replay() }
            LunoButton(title: speedTitle, size: .small) {
                let speeds = BeatPlayer.speeds
                let next = speeds[((speeds.firstIndex(of: model.speed) ?? 1) + 1) % speeds.count]
                model.controls.setSpeed(next)
            }
            LunoIconButton(systemImage: model.showsCaptions ? "captions.bubble.fill" : "captions.bubble",
                           help: model.showsCaptions ? "Hide captions" : "Show captions", size: .small) { model.showsCaptions.toggle() }
        }
        .padding(LunoDS.Spacing.xs)
        .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
        .padding(.bottom, LunoDS.Spacing.sm)
    }

    private var speedTitle: String {
        model.speed == 1 ? "1×" : "\(model.speed.formatted(.number.precision(.fractionLength(0...2))))×"
    }

    private var sourcesFooter: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            Text("Sources").lunoText(.caption).foregroundStyle(LunoDS.Colors.mutedGray)
            ForEach(Array(model.sources.prefix(4).enumerated()), id: \.offset) { _, source in
                if let link = source.url.flatMap(URL.init(string:)) {
                    Link(source.title, destination: link).lunoText(.caption).lineLimit(1).lunoPointerCursor()
                } else {
                    Text(source.title).lunoText(.caption).lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(LunoDS.Colors.ink)
        .padding(.horizontal, LunoDS.Spacing.md).padding(.bottom, LunoDS.Spacing.sm)
    }
}

/// The pointer that moves to the part being talked about.
struct ExplainPointerMark: View {
    var body: some View {
        ZStack {
            GhostArrow().fill(LunoDS.Colors.ink).offset(x: 2, y: 2.5)
            GhostArrow().fill(LunoDS.Colors.lunoYellow)
            GhostArrow().stroke(LunoDS.Colors.ink, lineWidth: 1.6)
        }
        .frame(width: 18, height: 24)
    }
}

/// Before the first part arrives: a soft clay disc breathing, so the window is never blank.
private struct SketchingPlaceholder: View {
    @State private var breathe = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: LunoDS.Spacing.md) {
            Circle()
                .fill(RadialGradient(colors: [LunoDS.Colors.white, LunoDS.Colors.mutedGray.opacity(0.45)],
                                     center: .init(x: 0.35, y: 0.3), startRadius: 4, endRadius: 90))
                .frame(width: 120, height: 120)
                .scaleEffect(breathe ? 1.04 : 0.96)
                .opacity(breathe ? 1 : 0.75)
            LunoWorkingDots()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { breathe = true }
        }
    }
}

// MARK: Controller

@MainActor
final class ExplainerWindowController {
    let model = ExplainerModel()
    let sceneView = ExplainSceneView(frame: CGRect(x: 0, y: 0, width: 640, height: 480))
    /// The camera as last drawn, for label projection off the scene lock.
    private let cameraSampler = ExplainCameraSampler()
    private(set) var panel: LunoPanel?
    private(set) var explainScene: ExplainScene?
    private var labelTimer: Timer?
    /// The part the pointer follows (re-projected as the camera moves).
    private var pointedPart: String?

    static let overlayID = "explainer"
    static let labelRate: TimeInterval = 1.0 / 30

    var isShowing: Bool { panel?.isVisible ?? false }
    /// A part was clicked (after it's highlighted).
    var onPartClicked: (String) -> Void = { _ in }

    /// Opens (or reuses) the window on `screen`, clear of `busy`.
    /// A panel made ahead of time (Demo Day prewarm), so opening the window mid-beat doesn't build one.
    private var sparePanel: LunoPanel?

    /// Builds the window's panel now, hidden, for a later `show` on `screen` with `busy`.
    func prewarmPanel(on screen: NSScreen, busy: BusyRegion) {
        guard panel == nil, sparePanel == nil else { return }
        let frame = ExplainerPlacement.frame(screen: screen.visibleFrame, busy: busy)
        sparePanel = LunoPanel(size: frame.size) { ExplainerView(model: model, sceneView: sceneView) }
    }

    func show(title: String, on screen: NSScreen, busy: BusyRegion) {
        model.title = title
        if let panel, panel.isVisible { return }
        let frame = ExplainerPlacement.frame(screen: screen.visibleFrame, busy: busy)
        let spare = sparePanel.flatMap { $0.frame.size == frame.size ? $0 : nil }
        sparePanel = nil
        let newPanel = spare ?? LunoPanel(size: frame.size) { ExplainerView(model: model, sceneView: sceneView) }
        newPanel.level = WindowLayoutManager.level(for: .explainer)
        newPanel.isMovableByWindowBackground = false
        newPanel.setFrameOrigin(CGPoint(x: frame.minX, y: frame.maxY - newPanel.frame.height))
        newPanel.orderFrontRegardless()
        panel = newPanel
        OverlayRegistry.shared.register(Self.overlayID, kind: .explainer, owner: "explain", window: newPanel) { [weak self] in
            self?.model.controls.close()
        }
        startLabelTimer()
    }

    func setBoard(_ newBoard: Explain2DBoard) {
        explainScene = nil
        sceneView.scene = nil
        model.hasScene = false
        model.fallbackText = nil
        model.labels.labels = []
        model.pointer = nil
        model.board = newBoard
    }

    func setScene(_ newScene: ExplainScene) {
        explainScene = newScene
        model.board = nil
        sceneView.onDrag = { [weak newScene] delta in newScene?.nudge(yaw: -Double(delta.width) * 0.45, pitch: Double(delta.height) * 0.3) }
        sceneView.onZoom = { [weak newScene] factor in newScene?.zoom(by: factor) }
        sceneView.onClick = { [weak self, weak newScene] point in
            guard let self, let newScene, let part = newScene.part(at: point, in: self.sceneView) else { return }
            newScene.highlight([part])
            self.point(at: part)
            self.onPartClicked(part)
        }
        cameraSampler.reset()
        sceneView.delegate = cameraSampler
        sceneView.scene = newScene.scene
        sceneView.pointOfView = newScene.cameraNode
        model.hasScene = true
        model.fallbackText = nil
        refreshOverlay()
    }

    /// A beat became audible: move the scene, the caption and the pointer.
    func perform(beat: SceneSpec.Beat, index: Int, animated: Bool = true) {
        explainScene?.perform(beat, animated: animated)
        model.board?.perform(beat, index: index)
        model.beatIndex = index
        model.caption = beat.say
        let focus = beat.focus ?? beat.actions.first { [.point, .highlight, .reveal, .label].contains($0.kind) }?.targets.first
        pointedPart = focus.flatMap { explainScene?.contentNodes[$0] == nil ? nil : $0 }
        refreshOverlay()
    }

    /// The pointer follows `partID` (nil: hidden).
    func point(at partID: String?) {
        pointedPart = partID.flatMap { explainScene?.contentNodes[$0] == nil ? nil : $0 }
        if pointedPart == nil { model.pointer = nil }
        refreshOverlay()
    }

    /// What the window shows now, for Save: the scene with its labels, or the window's content.
    func currentImage() -> NSImage? {
        if let explainScene {
            let size = sceneView.bounds.width > 0 ? sceneView.bounds.size : CGSize(width: 640, height: 480)
            let scale = ExplainSave.exportWidth / size.width
            return ExplainRender.image(of: explainScene, size: size, scale: scale)?.image
        }
        if let board = model.board {
            let size = panel?.contentView?.bounds.size ?? CGSize(width: 720, height: 540)
            return ExplainSave.boardImage(board, size: size)
        }
        guard let view = panel?.contentView, view.bounds.width > 0, let representation = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: representation)
        let image = NSImage(size: view.bounds.size)
        image.addRepresentation(representation)
        return image
    }

    /// A line under the title for a few seconds.
    func flashNotice(_ text: String) {
        model.notice = text
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            if self?.model.notice == text { self?.model.notice = nil }
        }
    }

    /// A new explanation in the same window: clear what belonged to the last one.
    func resetForNext(title: String) {
        model.title = title
        model.caption = ""
        model.beatIndex = 0
        model.beatCount = 0
        model.sources = []
        model.quiz = nil
        model.working = nil
        pointedPart = nil
        model.pointer = nil
    }

    func showFallback(_ text: String) {
        model.fallbackText = text
        model.hasScene = false
        model.board = nil
    }

    func close() {
        labelTimer?.invalidate()
        labelTimer = nil
        OverlayRegistry.shared.unregister(Self.overlayID)
        panel?.closeAnimated()
        panel = nil
        sceneView.scene = nil
        explainScene = nil
        pointedPart = nil
        model.hasScene = false
        model.board = nil
        model.fallbackText = nil
        model.pointer = nil
        model.quiz = nil
        model.working = nil
        model.notice = nil
        model.labels.labels = []
    }

    private func startLabelTimer() {
        labelTimer?.invalidate()
        labelTimer = Timer.scheduledTimer(withTimeInterval: Self.labelRate, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshOverlay() }
        }
    }

    /// Projects labels and the pointer from the scene as it moves.
    func refreshOverlay() {
        guard let explainScene, sceneView.bounds.width > 0 else { return }
        let size = sceneView.bounds.size
        // The presentation tree is what's on screen mid-animation. One projection per refresh, without the
        // scene lock (see `ExplainRender.projector`).
        let cameraNode = sceneView.pointOfView ?? explainScene.cameraNode
        guard let project = ExplainRender.projector(camera: cameraNode, cameraWorldTransform: cameraSampler.cameraWorldTransform, size: size) else { return }
        let placed = ExplainRender.projectedLabels(of: explainScene, size: size, project: project)
        let shown = placed.map { placed in
            LabelLayerModel.Shown(id: placed.id, text: placed.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? "", placed: placed)
        }
        if shown != model.labels.labels { model.labels.labels = shown }
        if let pointedPart, explainScene.isVisible(pointedPart), let world = explainScene.worldCentre(of: pointedPart) {
            let projected = project(world)
            let point = CGPoint(x: CGFloat(projected.x).rounded(), y: (size.height - CGFloat(projected.y)).rounded())
            if model.pointer != point { model.pointer = point }
        } else if model.pointer != nil && pointedPart == nil {
            model.pointer = nil
        }
    }
}
