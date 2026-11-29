import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

struct ScreenMark: Identifiable {
    let id = UUID()
    let kind: DrawingInstruction.Kind
    let start: CGPoint
    let end: CGPoint
    let label: String?

    init?(_ instruction: DrawingInstruction, capture: CompanionScreenCapture) {
        let pixels = CGSize(width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels)
        let size = capture.displayFrame.size
        func local(_ pixel: CGPoint) -> CGPoint? {
            guard pixel.x >= 0, pixel.y >= 0, pixel.x < pixels.width, pixel.y < pixels.height else { return nil }
            return CGPoint(x: pixel.x * size.width / pixels.width, y: pixel.y * size.height / pixels.height)
        }
        guard let start = local(instruction.start), let end = local(instruction.end) else { return nil }
        self.start = start
        self.end = end
        kind = instruction.kind
        label = instruction.label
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
    private let nib = LunoDS.Colors.lunoYellow
    private let outline = LunoDS.Colors.ink

    private var shape: Path {
        let start = mark.start
        let end = mark.end
        let rect = CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                          width: abs(end.x - start.x), height: abs(end.y - start.y))
        switch mark.kind {
        case .circle: return Path(ellipseIn: rect)
        case .box, .highlight: return Path(roundedRect: rect, cornerRadius: min(9, min(rect.width, rect.height) / 3))
        case .arrow:
            let angle = atan2(end.y - start.y, end.x - start.x)
            let tip = min(17, hypot(end.x - start.x, end.y - start.y) * 0.35)
            var path = Path()
            path.move(to: start)
            path.addLine(to: end)
            for offset in [-0.52, 0.52] {
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - tip * cos(angle + offset), y: end.y - tip * sin(angle + offset)))
            }
            return path
        case .label: return Path()
        }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let label = mark.label {
                GeometryReader { geometry in
                    Text(verbatim: label)
                        .font(LunoDS.bodyFont(size: 13, weight: .bold))
                        .foregroundStyle(LunoDS.Colors.onAccent).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule(style: .circular).fill(outline).offset(x: 3, y: 4))
                        .background(Capsule(style: .circular).fill(nib))
                        .overlay(Capsule(style: .circular).strokeBorder(outline, lineWidth: LunoDS.Border.small))
                        .frame(maxWidth: max(64, geometry.size.width - mark.start.x), alignment: .leading)
                        .offset(x: min(mark.start.x, max(0, geometry.size.width - 64)),
                                y: min(mark.start.y, max(0, geometry.size.height - 26)))
                        .opacity(progress)
                }
            } else {
                if mark.kind == .highlight { shape.fill(nib.opacity(0.32 * progress)) }
                let stroke = shape.trim(from: 0, to: progress)
                // Neo brutal marks: a hard shadow, a thick ink outline, a yellow core.
                stroke.stroke(outline, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round)).offset(x: 3, y: 4)
                stroke.stroke(outline, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                stroke.stroke(nib, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.34)) { progress = 1 }
        }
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
                .lunoPalette(.light)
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
    private var acceptsModelDrawings = true
    var marks: [ScreenMark] { displays.flatMap { $0.surface.marks } }

    /// Luno's arrows and boxes describe the screen at the moment it answered.
    /// Once the user moves to another app, or after this long, they point at
    /// the wrong things, so they go away. Walkthrough steps keep theirs until
    /// the next step.
    static let modelDrawingLifetime: Duration = .seconds(45)
    private var modelDrawingsExpire = true
    private var expiryTask: Task<Void, Never>?
    private var appSwitchObserver: NSObjectProtocol?

    init() {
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
    }

    /// For walkthrough steps: the marks stay until the next step.
    func keepModelDrawingsUntilNextQuestion() {
        modelDrawingsExpire = false
        expiryTask?.cancel()
    }

    func clear() {
        expiryTask?.cancel()
        acceptsModelDrawings = false
        isInking = false
        for display in displays { display.window.close() }
        displays.removeAll()
    }

    private func otherAppActivated(_ bundleIdentifier: String?) {
        // Luno's own Settings window activating Luno isn't a change of screen.
        guard bundleIdentifier != Bundle.main.bundleIdentifier, !marks.isEmpty else { return }
        removeModelDrawings()
    }

    private func scheduleExpiry() {
        guard modelDrawingsExpire else { return }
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

    @discardableResult
    func draw(_ instruction: DrawingInstruction, captures: [CompanionScreenCapture]) -> Bool {
        guard acceptsModelDrawings, captures.indices.contains(instruction.screenNumber - 1) else { return false }
        let capture = captures[instruction.screenNumber - 1]
        guard let mark = ScreenMark(instruction, capture: capture),
              let screen = NSScreen.screens.first(where: { $0.frame == capture.displayFrame }) else { return false }
        display(for: screen).surface.marks.append(mark)
        scheduleExpiry()
        return true
    }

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
        let surface = DrawingSurface(frame: screen.frame)
        window.contentView = NSHostingView(rootView: DrawingSurfaceView(surface: surface,
            toolbarInset: screen.frame.maxY - screen.visibleFrame.maxY,
            save: { [weak self] in self?.chooseInkDestination() },
            done: { [weak self] in self?.toggleInk() }))
        let display = Display(window: window, surface: surface)
        displays.append(display)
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
