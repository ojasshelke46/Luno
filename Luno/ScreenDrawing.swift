import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ScreenMark: Identifiable {
    let id = UUID()
    let kind: DrawingInstruction.Kind
    /// Display-local points (top-left origin of the mark's display).
    var start: CGPoint
    var end: CGPoint
    let label: String?
    var points: [CGPoint] = []
    var pointer: CGPoint?
    var ink: DrawingInstruction.Ink?
    var thick = false
    var dashed = false
    var bend: CGFloat = 0.35
    var target: String?
    /// Teaching mode: which sentence it belongs to, whether it's shown yet,
    /// and whether a later step has taken over (dimmed to 40%).
    var step = 0
    var isRevealed = true
    var isDimmed = false
    /// Bumped to replay the entrance ("again").
    var replay = 0

    init?(_ instruction: DrawingInstruction, capture: CompanionScreenCapture) {
        let pixels = CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels)
        let size = capture.displayFrame.size
        func local(_ pixel: CGPoint) -> CGPoint? {
            guard pixel.x >= 0, pixel.y >= 0, pixel.x < pixels.width, pixel.y < pixels.height else { return nil }
            return DrawingGeometry.displayPoint(ofPixel: pixel, pixelSize: pixels, displaySize: size)
        }
        guard let start = local(instruction.start), let end = local(instruction.end) else { return nil }
        self.start = start
        self.end = end
        kind = instruction.kind
        label = instruction.label
        points = instruction.points.compactMap(local)
        pointer = instruction.pointer.flatMap(local)
        ink = instruction.ink
        thick = instruction.thick
        dashed = instruction.dashed
        bend = instruction.bend
        target = instruction.target
        step = instruction.step
    }

    /// The centre of what it marks.
    var center: CGPoint {
        switch kind {
        case .arrow, .curve, .double: end
        case .path: points.isEmpty ? start : CGPoint(x: points.map(\.x).reduce(0, +) / CGFloat(points.count), y: points.map(\.y).reduce(0, +) / CGFloat(points.count))
        case .label, .badge, .pulse: pointer ?? start
        default: CGPoint(x: (start.x + end.x) / 2, y: (start.y + end.y) / 2)
        }
    }
}

private func inkPath(_ points: [CGPoint]) -> Path {
    var path = Path()
    guard let first = points.first else { return path }
    path.move(to: first)
    var previous = first
    for point in points.dropFirst() {
        let midpoint = CGPoint(x: (previous.x + point.x) / 2, y: (previous.y + point.y) / 2)
        path.addQuadCurve(to: midpoint, control: previous)
        previous = point
    }
    // A tap leaves a round dot with the same nib as a dragged stroke.
    path.addLine(to: points.count == 1 ? CGPoint(x: first.x + 0.1, y: first.y) : previous)
    return path
}

final class DrawingSurface: ObservableObject {
    @Published var marks: [ScreenMark] = []
    @Published var strokes: [[CGPoint]] = []
    @Published var inking = false
    let frame: CGRect
    init(frame: CGRect) { self.frame = frame }
}

private struct AnimatedScreenMark: View {
    let mark: ScreenMark
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var pulse = false
    private let outline = LunoDS.Colors.ink

    private var nib: Color {
        switch mark.ink {
        case .pink?: LunoDS.Colors.writerPink
        case .cyan?: LunoDS.Colors.coderCyan
        case .green?: LunoDS.Colors.researchGreen
        case .red?: LunoDS.Colors.errorRed
        case .yellow?, nil: LunoDS.Colors.lunoYellow
        }
    }

    private var width: CGFloat { mark.thick ? 13 : 9 }

    /// The curve's control point: off to one side by `bend` of its length.
    private var control: CGPoint {
        let middle = CGPoint(x: (mark.start.x + mark.end.x) / 2, y: (mark.start.y + mark.end.y) / 2)
        let dx = mark.end.x - mark.start.x, dy = mark.end.y - mark.start.y
        return CGPoint(x: middle.x - dy * mark.bend, y: middle.y + dx * mark.bend)
    }

    private func head(at tip: CGPoint, from tail: CGPoint, into path: inout Path) {
        let angle = atan2(tip.y - tail.y, tip.x - tail.x)
        let length = min(18, hypot(tip.x - tail.x, tip.y - tail.y) * 0.35)
        for offset in [-0.52, 0.52] {
            path.move(to: tip)
            path.addLine(to: CGPoint(x: tip.x - length * cos(angle + offset), y: tip.y - length * sin(angle + offset)))
        }
    }

    private var shape: Path {
        let start = mark.start
        let end = mark.end
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y), width: abs(end.x - start.x), height: abs(end.y - start.y))
        var path = Path()
        switch mark.kind {
        case .circle: return Path(ellipseIn: rect)
        case .box, .highlight: return Path(roundedRect: rect, cornerRadius: min(9, min(rect.width, rect.height) / 3))
        case .arrow, .double:
            path.move(to: start)
            path.addLine(to: end)
            head(at: end, from: start, into: &path)
            if mark.kind == .double { head(at: start, from: end, into: &path) }
        case .curve:
            path.move(to: start)
            path.addQuadCurve(to: end, control: control)
            // The head follows the curve's last direction.
            head(at: end, from: control, into: &path)
        case .underline:
            path.move(to: start)
            path.addLine(to: CGPoint(x: end.x, y: start.y))
        case .bracket:
            // A bracket along start→end, its ticks pointing away from the content.
            let dx = end.x - start.x, dy = end.y - start.y
            let length = max(hypot(dx, dy), 1)
            let tick = CGPoint(x: -dy / length * 10, y: dx / length * 10)
            path.move(to: CGPoint(x: start.x + tick.x, y: start.y + tick.y))
            path.addLine(to: start)
            path.addLine(to: end)
            path.addLine(to: CGPoint(x: end.x + tick.x, y: end.y + tick.y))
        case .path:
            return inkPath(mark.points)
        case .label:
            if let pointer = mark.pointer {
                path.move(to: start)
                path.addLine(to: pointer)
            }
        case .badge, .pulse:
            break
        }
        return path
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if mark.kind == .highlight {
                // A translucent marker, not an outline.
                shape.fill(nib.opacity(0.38 * progress))
            } else if mark.kind == .pulse {
                Circle().strokeBorder(nib, lineWidth: 5)
                    .background(Circle().fill(nib.opacity(0.25)))
                    .overlay(Circle().strokeBorder(outline, lineWidth: 2))
                    .frame(width: 34, height: 34)
                    .scaleEffect(pulse ? 1.35 : 0.85)
                    .opacity(pulse ? 0.35 : 1)
                    .position(mark.start)
            } else {
                let stroke = shape.trim(from: 0, to: progress)
                let style = StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round, dash: mark.dashed ? [width * 1.6, width * 1.4] : [])
                // Neo brutal marks: a hard shadow, a thick ink outline, a coloured core.
                stroke.stroke(outline, style: style).offset(x: 3, y: 4)
                stroke.stroke(outline, style: style)
                stroke.stroke(nib, style: StrokeStyle(lineWidth: width / 2, lineCap: .round, lineJoin: .round, dash: style.dash))
            }
            if mark.kind == .badge, let number = mark.label {
                Text(verbatim: number)
                    .font(LunoDS.headingFont(size: 16)).foregroundStyle(LunoDS.Colors.onAccent)
                    .frame(width: 30, height: 30)
                    // The first background sits nearest the text: the colour, then the hard shadow behind it.
                    .background(Circle().fill(nib))
                    .background(Circle().fill(outline).offset(x: 3, y: 3))
                    .overlay(Circle().strokeBorder(outline, lineWidth: LunoDS.Border.small))
                    .position(mark.start)
                    .scaleEffect(progress, anchor: .center)
            } else if mark.kind == .label, let label = mark.label {
                GeometryReader { geometry in
                    Text(verbatim: label)
                        .font(LunoDS.bodyFont(size: 13, weight: .bold))
                        .foregroundStyle(LunoDS.Colors.onAccent).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        // The colour first (nearest the text), the hard shadow behind it; the other way
                        // round the shadow covers the pill and the label reads as a black blob.
                        .background(Capsule(style: .circular).fill(nib))
                        .background(Capsule(style: .circular).fill(outline).offset(x: 3, y: 4))
                        .overlay(Capsule(style: .circular).strokeBorder(outline, lineWidth: LunoDS.Border.small))
                        .frame(maxWidth: max(64, geometry.size.width - mark.start.x), alignment: .leading)
                        .offset(x: min(mark.start.x, max(0, geometry.size.width - 64)),
                                y: min(mark.start.y, max(0, geometry.size.height - 26)))
                        .opacity(progress)
                }
            }
        }
        .opacity(mark.isRevealed ? (mark.isDimmed ? 0.4 : 1) : 0)
        .animation(LunoDS.Motion.stateChange, value: mark.isDimmed)
        .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.35), value: mark.start)
        .animation(reduceMotion ? nil : .timingCurve(0.23, 1, 0.32, 1, duration: 0.35), value: mark.end)
        .onAppear { if mark.isRevealed { enter() } }
        .onChange(of: mark.isRevealed) { _, revealed in if revealed { enter() } }
        .onChange(of: mark.replay) { _, _ in
            progress = 0
            enter()
        }
    }

    private func enter() {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.38)) { progress = 1 }
        guard mark.kind == .pulse, !reduceMotion else { return }
        // Blink twice, then rest.
        withAnimation(.easeInOut(duration: 0.32).repeatCount(4, autoreverses: true)) { pulse = true }
    }
}

// A non-key, transparent window must accept the first mouse-down or the first
// ink stroke activates the window and disappears. Use native drag coordinates.
final class InkInputView: NSView {
    var surface: DrawingSurface?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }

    override func mouseDown(with event: NSEvent) {
        surface?.strokes.append([convert(event.locationInWindow, from: nil)])
    }

    override func mouseDragged(with event: NSEvent) {
        guard let surface, let index = surface.strokes.indices.last else { return }
        surface.strokes[index].append(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) { mouseDragged(with: event) }
}

private struct InkInput: NSViewRepresentable {
    let surface: DrawingSurface
    func makeNSView(context: Context) -> InkInputView {
        let view = InkInputView()
        view.surface = surface
        return view
    }
    func updateNSView(_ view: InkInputView, context: Context) { view.surface = surface }
}

private struct DrawingSurfaceView: View {
    @ObservedObject var surface: DrawingSurface
    let toolbarInset: CGFloat
    let save: () -> Void
    let done: () -> Void

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(surface.marks) { AnimatedScreenMark(mark: $0) }
            Canvas { context, _ in
                for stroke in surface.strokes {
                    let path = inkPath(stroke)
                    context.stroke(path, with: .color(LunoDS.Colors.ink), style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                    context.stroke(path, with: .color(LunoDS.Colors.lunoYellow), style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
            }
            if surface.inking {
                InkInput(surface: surface)
                HStack(spacing: LunoDS.Spacing.sm) {
                    LunoChip(title: "Ink", systemImage: "pencil.tip", fill: LunoDS.Colors.lunoYellow)
                    LunoButton(title: "Save ink note…", systemImage: "square.and.arrow.down", size: .small, action: save)
                    LunoButton(title: "Done", kind: .primary, size: .small, action: done)
                }
                .padding(LunoDS.Spacing.xs)
                .lunoSurface(fill: LunoDS.Colors.cream, radius: LunoDS.Radius.card, border: LunoDS.Border.large, shadow: LunoDS.Shadow.small)
                .lunoThemed()
                .padding(.top, toolbarInset + 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

final class ScreenDrawingController {
    private struct Display {
        let window: OverlayWindow
        let surface: DrawingSurface
    }

    private var displays: [Display] = []
    private(set) var isInking = false
    /// Marks follow their window and fade when its content changes.
    let anchors = DrawingAnchors()
    let redrawOffer = RedrawOffer()
    /// Asked when the user accepts "Redraw?".
    var onRedraw: (() -> Void)?
    private var acceptsModelDrawings = true
    var marks: [ScreenMark] { displays.flatMap { $0.surface.marks } }
    /// True while any mark or hand stroke is on a screen: the notch shows "× Clear" (12L).
    let hasMarksOnScreen = CurrentValueSubject<Bool, Never>(false)
    private var surfaceObservers: [AnyCancellable] = []

    /// Luno's arrows and boxes describe the screen at the moment it answered.
    /// Once the user moves to another app, or after this long, they point at
    /// the wrong things, so they go away. Walkthrough steps keep theirs until
    /// the next step.
    static let modelDrawingLifetime: Duration = .seconds(45)
    private var modelDrawingsExpire = true
    private var expiryTask: Task<Void, Never>?
    private var appSwitchObserver: NSObjectProtocol?

    init() {
        anchors.onMove = { [weak self] ids, delta in self?.move(ids, by: delta) }
        anchors.onContentChanged = { [weak self] ids in self?.contentChanged(ids) }
        appSwitchObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let bundleIdentifier = (notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
            MainActor.assumeIsolated { self?.otherAppActivated(bundleIdentifier) }
        }
    }

    func beginQuestion() {
        clear()
        acceptsModelDrawings = true
        modelDrawingsExpire = true
        revealedStep = Int.max
        isTeaching = false
        stepBase = 0
    }

    /// Keeps the current marks and accepts new ones (walkthrough steps, "next").
    func continueQuestion() {
        acceptsModelDrawings = true
    }

    /// For walkthrough steps: the marks stay until the next step.
    func keepModelDrawingsUntilNextQuestion() {
        modelDrawingsExpire = false
        expiryTask?.cancel()
    }

    private func move(_ ids: [UUID], by delta: CGVector) {
        for display in displays {
            for index in display.surface.marks.indices where ids.contains(display.surface.marks[index].id) {
                var mark = display.surface.marks[index]
                mark.start = CGPoint(x: mark.start.x + delta.dx, y: mark.start.y + delta.dy)
                mark.end = CGPoint(x: mark.end.x + delta.dx, y: mark.end.y + delta.dy)
                mark.points = mark.points.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) }
                mark.pointer = mark.pointer.map { CGPoint(x: $0.x + delta.dx, y: $0.y + delta.dy) }
                display.surface.marks[index] = mark
            }
        }
    }

    /// The content under these marks changed: fade them and offer to redraw.
    private func contentChanged(_ ids: [UUID]) {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        var where_: CGPoint?
        for display in displays {
            let gone = display.surface.marks.filter { ids.contains($0.id) }
            if let first = gone.first, where_ == nil {
                where_ = DrawingGeometry.globalPoint(first.center, displayFrame: display.surface.frame, primaryHeight: primaryHeight)
            }
            for index in display.surface.marks.indices where ids.contains(display.surface.marks[index].id) {
                display.surface.marks[index].isDimmed = true
                display.surface.marks[index].isRevealed = false
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            for display in self?.displays ?? [] { display.surface.marks.removeAll { ids.contains($0.id) } }
        }
        if let where_, let onRedraw { redrawOffer.show(near: where_, redraw: onRedraw) }
    }

    func clear() {
        anchors.forgetAll()
        expiryTask?.cancel()
        acceptsModelDrawings = false
        isInking = false
        for display in displays { display.window.close() }
        displays.removeAll()
        surfaceObservers.removeAll()
        if hasMarksOnScreen.value { hasMarksOnScreen.send(false) }
    }

    private func updateMarksPresence() {
        let present = displays.contains { !$0.surface.marks.isEmpty || !$0.surface.strokes.isEmpty }
        if present != hasMarksOnScreen.value { hasMarksOnScreen.send(present) }
    }

    private func otherAppActivated(_ bundleIdentifier: String?) {
        // Luno's own Settings window activating Luno isn't a change of screen.
        guard bundleIdentifier != Bundle.main.bundleIdentifier, !marks.isEmpty else { return }
        removeModelDrawings()
    }

    private func scheduleExpiry() {
        // A spoken explanation keeps its drawings; the clock starts when it ends.
        guard modelDrawingsExpire, !isTeaching else { return }
        expiryTask?.cancel()
        expiryTask = Task { [weak self] in
            try? await Task.sleep(for: Self.modelDrawingLifetime)
            guard !Task.isCancelled else { return }
            self?.removeModelDrawings()
        }
    }

    /// Hand ink stays (the user drew it); Luno's own marks go.
    private func removeModelDrawings() {
        expiryTask?.cancel()
        if isInking || displays.contains(where: { !$0.surface.strokes.isEmpty }) {
            discardModelDrawings()
        } else {
            clear()
        }
    }

    func discardModelDrawings() {
        for display in displays { display.surface.marks.removeAll() }
    }

    /// Draws a mark; `revealed: false` waits for its sentence (teaching mode).
    /// Returns the mark's id (nil if it couldn't be placed).
    @discardableResult
    func draw(_ instruction: DrawingInstruction, captures: [CompanionScreenCapture], revealed: Bool = true) -> UUID? {
        guard acceptsModelDrawings, captures.indices.contains(instruction.screenNumber - 1) else { return nil }
        let capture = captures[instruction.screenNumber - 1]
        guard var mark = ScreenMark(instruction, capture: capture),
              let screen = NSScreen.screens.first(where: { $0.frame == capture.displayFrame }) else { return nil }
        mark.step += stepBase
        mark.isRevealed = revealed || mark.step <= revealedStep
        // A late mark for a step that's already over arrives dimmed.
        mark.isDimmed = isTeaching && revealedStep >= 0 && mark.step < revealedStep
        let surface = display(for: screen).surface
        surface.marks.append(mark)
        anchors.anchor(mark.id, at: mark.center, on: screen)
        scheduleExpiry()
        if mark.isRevealed { WindowLayoutManager.shared.busyRegionChanged() }
        return mark.id
    }

    /// Where the drawings are (AppKit global coordinates, with room for labels), for the layout manager.
    func markFrames() -> [CGRect] {
        displays.flatMap { display -> [CGRect] in
            let frame = display.surface.frame
            func global(_ local: CGRect) -> CGRect {
                CGRect(x: frame.minX + local.minX, y: frame.maxY - local.maxY, width: local.width, height: local.height)
            }
            let marks = display.surface.marks.map { mark -> CGRect in
                var points = [mark.start, mark.end] + mark.points
                if let pointer = mark.pointer { points.append(pointer) }
                let xs = points.map(\.x), ys = points.map(\.y)
                var local = CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!).insetBy(dx: -18, dy: -18)
                // A label runs to the right of its point.
                if let label = mark.label, !label.isEmpty { local.size.width += CGFloat(min(label.count, 40)) * 8 + 16; local.size.height = max(local.height, 44) }
                return global(local)
            }
            let strokes = display.surface.strokes.compactMap { stroke -> CGRect? in
                guard let first = stroke.first else { return nil }
                let bounds = stroke.reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
                return global(bounds.insetBy(dx: -12, dy: -12))
            }
            return marks + strokes
        }
    }

    /// Teaching mode: the step whose sentence is playing. Its marks appear;
    /// earlier steps dim to 40% so the current one stands out.
    private(set) var revealedStep = -1
    /// "Next" adds steps after the earlier ones: this turn's step 0 is `stepBase`.
    private var stepBase = 0
    /// This explanation's step being spoken; nil once it has finished.
    var currentStep: Int? { revealedStep == Int.max ? nil : revealedStep - stepBase }

    func reveal(step relativeStep: Int) {
        let step = relativeStep + stepBase
        revealedStep = max(revealedStep, step)
        for display in displays {
            for index in display.surface.marks.indices {
                let markStep = display.surface.marks[index].step
                display.surface.marks[index].isRevealed = markStep <= revealedStep
                display.surface.marks[index].isDimmed = markStep < step
            }
        }
        WindowLayoutManager.shared.busyRegionChanged()
    }

    /// "Again": replay one step's marks.
    func replay(step relativeStep: Int) {
        let step = relativeStep + stepBase
        for display in displays {
            for index in display.surface.marks.indices where display.surface.marks[index].step == step {
                display.surface.marks[index].replay += 1
                display.surface.marks[index].isRevealed = true
                display.surface.marks[index].isDimmed = false
            }
        }
    }

    /// True while a spoken explanation reveals its steps.
    private(set) var isTeaching = false

    /// Marks wait for their sentence until `finishTeaching`. `continuing`: the
    /// earlier steps stay (dimmed) and this turn's steps come after them.
    func beginTeaching(continuing: Bool = false) {
        stepBase = continuing ? (marks.map(\.step).max().map { $0 + 1 } ?? 0) : 0
        revealedStep = stepBase - 1
        isTeaching = true
        expiryTask?.cancel()
    }

    /// "Again" and "slower": hide this explanation's marks and reveal its steps once more.
    func restartTeaching() {
        revealedStep = stepBase - 1
        isTeaching = true
        expiryTask?.cancel()
        for display in displays {
            for index in display.surface.marks.indices where display.surface.marks[index].step >= stepBase {
                display.surface.marks[index].isRevealed = false
                display.surface.marks[index].isDimmed = false
            }
        }
    }

    /// The explanation ended (or speech failed): anything still hidden appears, and the expiry clock starts.
    func finishTeaching() {
        guard isTeaching else { return }
        isTeaching = false
        for display in displays {
            for index in display.surface.marks.indices where !display.surface.marks[index].isRevealed {
                display.surface.marks[index].isRevealed = true
            }
        }
        revealedStep = Int.max
        if !marks.isEmpty { scheduleExpiry() }
    }

    /// The mark nearest a global AppKit point, with the screen it's on (for "explain this part").
    func markNearest(globalAppKitPoint point: CGPoint, within radius: CGFloat = 220) -> ScreenMark? {
        var best: (mark: ScreenMark, distance: CGFloat)?
        for display in displays where display.surface.frame.contains(point) {
            let local = CGPoint(x: point.x - display.surface.frame.minX, y: display.surface.frame.maxY - point.y)
            for mark in display.surface.marks where mark.isRevealed {
                let distance = DrawingGeometry.distance(local, mark.center)
                if distance <= radius, distance < (best?.distance ?? .infinity) { best = (mark, distance) }
            }
        }
        return best?.mark
    }

    /// Moves a mark to its grounded position (it glides there).
    func update(_ id: UUID, _ change: (inout ScreenMark) -> Void) {
        for display in displays {
            guard let index = display.surface.marks.firstIndex(where: { $0.id == id }) else { continue }
            change(&display.surface.marks[index])
            anchors.anchor(id, at: display.surface.marks[index].center, on: nil)
        }
    }

    func mark(_ id: UUID) -> ScreenMark? { marks.first { $0.id == id } }

    func toggleInk() {
        isInking.toggle()
        if isInking {
            for screen in NSScreen.screens { _ = display(for: screen) }
        }
        for display in displays {
            display.surface.inking = isInking
            display.window.ignoresMouseEvents = !isInking
            if isInking { display.window.orderFrontRegardless() }
        }
    }

    private func display(for screen: NSScreen) -> Display {
        if let existing = displays.first(where: { $0.surface.frame == screen.frame }) { return existing }
        let window = OverlayWindow(screen: screen)
        // Above every Luno card and panel: nothing Luno shows covers its drawings (12G part 5).
        window.level = WindowLayoutManager.level(for: .drawing)
        let surface = DrawingSurface(frame: screen.frame)
        window.contentView = NSHostingView(rootView: DrawingSurfaceView(surface: surface,
            toolbarInset: screen.frame.maxY - screen.visibleFrame.maxY,
            save: { [weak self] in self?.chooseInkDestination() },
            done: { [weak self] in self?.toggleInk() }))
        let display = Display(window: window, surface: surface)
        displays.append(display)
        // @Published fires before the value is stored: read the surfaces on the next turn.
        surfaceObservers.append(surface.$marks.map { _ in () }.merge(with: surface.$strokes.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.updateMarksPresence() })
        window.orderFrontRegardless()
        return display
    }

    private func chooseInkDestination() {
        let surfaces = displays.map(\.surface).filter { !$0.strokes.isEmpty }
        guard !surfaces.isEmpty else { NSSound.beep(); return }
        // Release the full-screen input surfaces so the save dialog is clickable.
        toggleInk()
        let pages = surfaces.map { (size: $0.frame.size, strokes: $0.strokes) }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.pdf]
        panel.nameFieldStringValue = "Luno ink note.pdf"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { result in
            guard result == .OK, let url = panel.url else { return }
            do { try Self.inkPDF(pages).write(to: url, options: .atomic) }
            catch { NSAlert(error: error).runModal() }
        }
    }

    static func inkPDF(_ pages: [(size: CGSize, strokes: [[CGPoint]])]) throws -> Data {
        let data = NSMutableData()
        guard let consumer = CGDataConsumer(data: data),
              let context = CGContext(consumer: consumer, mediaBox: nil, nil) else { throw CocoaError(.fileWriteUnknown) }
        for page in pages {
            var bounds = CGRect(origin: .zero, size: page.size)
            let mediaBox = Data(bytes: &bounds, count: MemoryLayout<CGRect>.size)
            context.beginPDFPage([kCGPDFContextMediaBox as String: mediaBox] as CFDictionary)
            context.translateBy(x: 0, y: page.size.height)
            context.scaleBy(x: 1, y: -1)
            context.setStrokeColor(NSColor(LunoDS.Colors.ink).cgColor)
            context.setLineWidth(3)
            context.setLineCap(.round)
            for stroke in page.strokes {
                context.addPath(inkPath(stroke).cgPath)
                context.strokePath()
            }
            context.endPDFPage()
        }
        context.closePDF()
        return data as Data
    }
}
