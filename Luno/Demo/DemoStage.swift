//
//  DemoStage.swift
//  Luno
//
//  Demo Day's stage: one click-through window over the whole main screen with
//  the blob (Luno's own body shape and pill eyes), its helpers, the cursor and
//  its marks, the email and quiz cards, confetti and the final card. Neo
//  brutal throughout: flat colour, thick ink borders, hard offset shadows.
//  Movement uses springs; the stage animates only what's on screen.
//

import AppKit
import AVKit
import Combine
import SwiftUI

// MARK: - Model

struct DemoAgentState: Identifiable, Equatable {
    enum Prop: Equatable { case magnifier, pencil, braces }
    let kind: SubagentKind
    var id: String { kind.rawValue }
    var position: CGPoint
    var scale = CGSize(width: 1, height: 1)
    var isVisible = false
    var isWorking = false
    var isWalking = false
    var look: CGFloat = 0
    var badgeText: String?
    var bow: Double = 0

    var prop: Prop {
        switch kind {
        case .research: .magnifier
        case .writer: .pencil
        default: .braces
        }
    }
}

struct DemoEmailCard: Identifiable, Equatable {
    let id = UUID()
    var sender: String
    var subject: String
    var summary: String
    var rotation: Double
}

struct DemoQuiz: Equatable {
    struct Question: Equatable { var prompt: String; var answer: String }
    var title: String
    var questions: [Question]
}

struct DemoTimerInfo: Equatable {
    var beat: String
    var target: Double
    var actual: Double
    var isLate: Bool { actual > target + 3 }
}

@MainActor
final class DemoStageModel: ObservableObject {
    static let spring = Animation.interpolatingSpring(stiffness: 300, damping: 15)
    static let softSpring = Animation.spring(response: 0.5, dampingFraction: 0.72)

    @Published var size: CGSize = .zero
    // The blob.
    @Published var blobVisible = false
    @Published var blobPosition: CGPoint = .zero
    @Published var blobScale = CGSize(width: 1, height: 1)
    @Published var blobRotation: Double = 0
    @Published var look: CGPoint = .zero
    @Published var blinkUntil = Date.distantPast
    /// The voice's level, read by the blob each frame. Not published: a level changing 30 times a second
    /// would re-render the whole stage (that was a source of the stutter).
    var talkLevel: () -> CGFloat = { 0 }
    @Published var waveStarted: Date?
    @Published var bow: Double = 0
    // Helpers.
    @Published var agents: [DemoAgentState] = []
    // Cursor and marks.
    @Published var cursorVisible = false
    @Published var cursorFrom: CGPoint = .zero
    @Published var cursorTo: CGPoint = .zero
    @Published var cursorProgress: CGFloat = 0
    @Published var cursorGrabbing = false
    @Published var circleRect: CGRect?
    @Published var circleProgress: CGFloat = 0
    @Published var underlineRect: CGRect?
    @Published var underlineProgress: CGFloat = 0
    // Cards.
    @Published var cards: [DemoEmailCard] = []
    @Published var quiz: DemoQuiz?
    @Published var quizRevealed = false
    @Published var fallbackVideo: URL?
    @Published var confettiStarted: Date?
    @Published var finalCard = false
    @Published var timer: DemoTimerInfo?
    /// A line Sarvam couldn't speak, shown instead (Luno stays silent; there is no other voice).
    @Published var caption: String?
    @Published var showsTimer = false

    var notch: CGPoint { CGPoint(x: size.width / 2, y: -50) }
    var blobHome: CGPoint { CGPoint(x: size.width / 2, y: 170) }
    /// Sized for a projector seen from the back of the room.
    let blobSize: CGFloat = 160

    /// AppKit global rect (bottom-left origin) → this view's space (top-left origin).
    func local(_ rect: CGRect, screen: CGRect) -> CGRect {
        CGRect(x: rect.minX - screen.minX, y: screen.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    func reset() {
        blobVisible = false; blobScale = CGSize(width: 1, height: 1); blobRotation = 0; look = .zero; waveStarted = nil; bow = 0
        agents = []; cursorVisible = false; circleRect = nil; underlineRect = nil; cards = []; quiz = nil; quizRevealed = false
        fallbackVideo = nil; confettiStarted = nil; finalCard = false; cursorGrabbing = false
    }

    // MARK: Blob moves

    func dropFromNotch() async {
        blobPosition = notch
        blobScale = CGSize(width: 0.8, height: 1.4)
        blobVisible = true
        withAnimation(.timingCurve(0.3, 0, 0.7, 1, duration: 0.26)) { blobPosition = blobHome }
        try? await Task.sleep(for: .milliseconds(250))
        withAnimation(.easeOut(duration: 0.08)) { blobScale = CGSize(width: 1.2, height: 0.75) }
        try? await Task.sleep(for: .milliseconds(90))
        withAnimation(Self.spring) { blobScale = CGSize(width: 1, height: 1) }
    }

    func blink() { blinkUntil = Date().addingTimeInterval(0.13) }

    /// x, y in −1…1: (0, 0) the audience, (1, 0) right, (0, 1) down.
    func lookToward(_ direction: CGPoint) { withAnimation(Self.softSpring) { look = direction } }

    func lookAt(_ point: CGPoint) {
        let dx = point.x - blobPosition.x, dy = point.y - blobPosition.y
        let length = max(hypot(dx, dy), 1)
        lookToward(CGPoint(x: dx / length, y: dy / length))
    }

    func shakeHead() async {
        for angle in [12.0, -12, 8, -8, 4, -4, 0] {
            withAnimation(.easeInOut(duration: 0.09)) { blobRotation = angle }
            try? await Task.sleep(for: .milliseconds(95))
        }
    }

    func bulge() async {
        withAnimation(.easeOut(duration: 0.16)) { blobScale = CGSize(width: 1.18, height: 1.12) }
        try? await Task.sleep(for: .milliseconds(170))
        withAnimation(Self.spring) { blobScale = CGSize(width: 1, height: 1) }
    }

    /// Three helpers pop out in an arc, overshoot, land with a squash.
    func split(_ kinds: [SubagentKind], onPop: @escaping (Int) -> Void) async {
        await bulge()
        let spread: CGFloat = 200
        agents = kinds.map { DemoAgentState(kind: $0, position: blobPosition, scale: CGSize(width: 0.4, height: 0.4)) }
        for (index, _) in kinds.enumerated() {
            onPop(index)
            let offset = CGFloat(index) - CGFloat(kinds.count - 1) / 2
            let target = CGPoint(x: blobPosition.x + offset * spread, y: blobPosition.y + 200 + abs(offset) * -22)
            agents[index].isVisible = true
            withAnimation(Self.spring) {
                agents[index].position = target
                agents[index].scale = CGSize(width: 1.15, height: 0.8)
            }
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(Self.spring) { agents[index].scale = CGSize(width: 1, height: 1) }
        }
    }

    func setWorking(_ kind: SubagentKind, _ working: Bool) {
        guard let index = agents.firstIndex(where: { $0.kind == kind }) else { return }
        agents[index].isWorking = working
    }

    /// Looks left, looks right, tiptoes off the right edge.
    func sneakOff(_ kind: SubagentKind) async {
        guard let index = agents.firstIndex(where: { $0.kind == kind }) else { return }
        for look in [-1.0, 1.0, 0.0] {
            withAnimation(.easeInOut(duration: 0.18)) { agents[index].look = look }
            try? await Task.sleep(for: .milliseconds(320))
        }
        agents[index].isWalking = true
        withAnimation(.linear(duration: 1.6)) { agents[index].position.x = size.width + 120 }
        try? await Task.sleep(for: .milliseconds(1_650))
        agents[index].isWalking = false
        agents[index].isVisible = false
    }

    /// Walks back in from the right holding a badge, then bounces once.
    func walkBack(_ kind: SubagentKind, badge: String) async {
        guard let index = agents.firstIndex(where: { $0.kind == kind }) else { return }
        agents[index].position = CGPoint(x: size.width + 120, y: blobHome.y + 40)
        agents[index].badgeText = badge
        agents[index].isVisible = true
        agents[index].isWalking = true
        withAnimation(.linear(duration: 1.4)) { agents[index].position.x = blobHome.x + 190 }
        try? await Task.sleep(for: .milliseconds(1_420))
        agents[index].isWalking = false
        withAnimation(.easeOut(duration: 0.1)) { agents[index].scale = CGSize(width: 1.15, height: 0.8) }
        try? await Task.sleep(for: .milliseconds(110))
        withAnimation(Self.spring) { agents[index].scale = CGSize(width: 1, height: 1) }
    }

    /// Bounces across the screen and drops into the notch.
    func bounceHome(_ kind: SubagentKind) async {
        guard let index = agents.firstIndex(where: { $0.kind == kind }) else { return }
        let start = agents[index].position
        let hops = [CGPoint(x: (start.x + notch.x) / 2, y: start.y - 120), CGPoint(x: notch.x, y: 60), notch]
        for (step, point) in hops.enumerated() {
            withAnimation(.timingCurve(0.3, 0, 0.6, 1, duration: step == 2 ? 0.2 : 0.32)) {
                agents[index].position = point
                agents[index].scale = step == 2 ? CGSize(width: 0.6, height: 1.4) : CGSize(width: 1, height: 1)
            }
            try? await Task.sleep(for: .milliseconds(step == 2 ? 210 : 330))
        }
        agents[index].isVisible = false
        agents[index].isWorking = false
    }

    /// Everyone runs back and lines up beside the blob.
    func lineUp() async {
        let kinds: [SubagentKind] = [.research, .writer, .coder]
        for kind in kinds where !agents.contains(where: { $0.kind == kind }) {
            agents.append(DemoAgentState(kind: kind, position: CGPoint(x: size.width + 120, y: blobHome.y)))
        }
        let slots: [SubagentKind: CGFloat] = [.research: -300, .writer: -160, .coder: 160]
        for index in agents.indices {
            // Writer dived into the notch squashed: everyone comes back at their own size.
            agents[index].scale = CGSize(width: 1, height: 1)
            agents[index].bow = 0
            agents[index].isVisible = true
            agents[index].isWorking = false
            agents[index].isWalking = true
            agents[index].badgeText = nil
            if agents[index].position.y < 0 { agents[index].position = CGPoint(x: notch.x, y: 40) }
            withAnimation(.spring(response: 0.7, dampingFraction: 0.75)) {
                agents[index].position = CGPoint(x: blobHome.x + (slots[agents[index].kind] ?? 300), y: blobHome.y + 10)
            }
        }
        try? await Task.sleep(for: .milliseconds(750))
        for index in agents.indices { agents[index].isWalking = false }
    }

    func bowTogether() async {
        withAnimation(.easeInOut(duration: 0.35)) {
            bow = 1
            for index in agents.indices { agents[index].bow = 1 }
        }
        try? await Task.sleep(for: .milliseconds(700))
        withAnimation(Self.spring) {
            bow = 0
            for index in agents.indices { agents[index].bow = 0 }
        }
    }

    func wave() { waveStarted = Date() }

    func returnToNotch() async {
        withAnimation(.easeIn(duration: 0.12)) { blobScale = CGSize(width: 0.8, height: 1.3) }
        try? await Task.sleep(for: .milliseconds(120))
        withAnimation(.easeIn(duration: 0.28)) {
            blobPosition = notch
            blobScale = CGSize(width: 0.6, height: 1.5)
            for index in agents.indices { agents[index].position = notch; agents[index].scale = CGSize(width: 0.5, height: 0.5) }
        }
        try? await Task.sleep(for: .milliseconds(300))
        blobVisible = false
        for index in agents.indices { agents[index].isVisible = false }
    }

    // MARK: Cursor

    func glide(to point: CGPoint) async {
        let start = cursorVisible ? cursorTo : CGPoint(x: blobPosition.x + 40, y: blobPosition.y + 60)
        cursorFrom = start
        cursorTo = point
        cursorProgress = 0
        cursorVisible = true
        withAnimation(.spring(response: 0.62, dampingFraction: 0.68)) { cursorProgress = 1 }
        lookAt(point)
        try? await Task.sleep(for: .milliseconds(560))
    }

    func drawCircle(around rect: CGRect) {
        circleRect = rect.insetBy(dx: -16, dy: -12)
        circleProgress = 0
        withAnimation(.easeOut(duration: 0.4)) { circleProgress = 1 }
    }

    func drawUnderline(below rect: CGRect) {
        underlineRect = rect
        underlineProgress = 0
        withAnimation(.easeInOut(duration: 0.55)) { underlineProgress = 1 }
    }

    func clearMarks() {
        withAnimation(.easeOut(duration: 0.2)) { circleRect = nil; underlineRect = nil }
    }

    // MARK: Cards

    func slapCard(_ card: DemoEmailCard) {
        withAnimation(.spring(response: 0.28, dampingFraction: 0.6)) { cards.append(card) }
    }

    func clearCards() { withAnimation(.easeOut(duration: 0.2)) { cards = [] } }

    func showQuiz(_ quiz: DemoQuiz) async {
        quizRevealed = false
        withAnimation(.spring(response: 0.45, dampingFraction: 0.78)) { self.quiz = quiz }
        try? await Task.sleep(for: .milliseconds(1_500))
        withAnimation(Self.softSpring) { quizRevealed = true }
    }

    func burstConfetti() { confettiStarted = Date() }
}

// MARK: - Window

/// The click-through stage window over the main screen, above every app.
@MainActor
final class DemoStageWindowController {
    let model = DemoStageModel()
    private var panel: NSPanel?

    var windowNumber: Int? { panel?.windowNumber }
    /// The stage's view, for the frame profiler's display link.
    var contentView: NSView? { panel?.contentView }
    var screenFrame: CGRect { panel?.frame ?? NSScreen.screens.first?.frame ?? .zero }

    func show() {
        guard let screen = NSScreen.screens.first else { return }
        if panel == nil {
            let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.ignoresMouseEvents = true
            panel.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)))
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
            panel.contentView = NSHostingView(rootView: DemoStageView(model: model))
            self.panel = panel
        }
        panel?.setFrame(screen.frame, display: true)
        model.size = screen.frame.size
        panel?.orderFrontRegardless()
    }

    func hide() {
        panel?.orderOut(nil)
        model.reset()
    }
}

// MARK: - Views

struct DemoStageView: View {
    @ObservedObject var model: DemoStageModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let rect = model.underlineRect { DemoUnderline(rect: rect, progress: model.underlineProgress) }
            if let rect = model.circleRect { DemoCircleMark(rect: rect, progress: model.circleProgress) }
            ForEach(model.agents) { agent in
                if agent.isVisible { DemoAgentView(agent: agent).position(agent.position) }
            }
            if model.blobVisible {
                DemoBlob(model: model)
                    .frame(width: model.blobSize, height: model.blobSize)
                    .scaleEffect(x: model.blobScale.width, y: model.blobScale.height, anchor: .bottom)
                    .rotationEffect(.degrees(model.blobRotation), anchor: .bottom)
                    .rotation3DEffect(.degrees(model.bow * 28), axis: (x: 1, y: 0, z: 0), anchor: .bottom)
                    .position(model.blobPosition)
            }
            DemoCardStack(cards: model.cards)
                .frame(width: 440)
                .position(x: model.size.width - 270, y: 300)
            if let quiz = model.quiz {
                DemoQuizCard(quiz: quiz, revealed: model.quizRevealed)
                    .frame(width: 500)
                    .position(x: model.size.width - 300, y: model.size.height / 2)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
            if let video = model.fallbackVideo {
                DemoFallbackCard(url: video)
                    .frame(width: min(model.size.width * 0.62, 980))
                    .position(x: model.size.width / 2, y: model.size.height / 2 + 30)
                    .transition(.scale(scale: 0.92).combined(with: .opacity))
            }
            if model.cursorVisible {
                DemoCursor(from: model.cursorFrom, to: model.cursorTo, progress: model.cursorProgress, grabbing: model.cursorGrabbing)
            }
            if let started = model.confettiStarted { DemoConfetti(started: started, size: model.size) }
            if model.finalCard {
                DemoFinalCard().position(x: model.size.width / 2, y: model.size.height / 2)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
            if let caption = model.caption {
                DemoCaptionCard(text: caption)
                    .frame(maxWidth: min(model.size.width * 0.7, 1000))
                    .position(x: model.size.width / 2, y: model.size.height - 140)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            if model.showsTimer, let timer = model.timer {
                DemoTimerBadge(info: timer).position(x: model.size.width - 150, y: 60)
            }
        }
        .frame(width: model.size.width, height: model.size.height)
        .animation(DemoStageModel.softSpring, value: model.quiz)
        .animation(DemoStageModel.softSpring, value: model.finalCard)
        .animation(DemoStageModel.softSpring, value: model.fallbackVideo)
        .animation(DemoStageModel.softSpring, value: model.caption)
        .allowsHitTesting(false)
    }
}

/// Luno's body and pill eyes, breathing and blinking, bouncing with the voice.
struct DemoBlob: View {
    @ObservedObject var model: DemoStageModel
    var color: Color = LunoDS.Colors.lunoYellow

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let breathe = 1 + 0.015 * (1 + sin(time * 2 * .pi / 3))
            let talking = 1 + model.talkLevel() * 0.06
            // Blinks every 2 to 5 s, plus any the director asks for.
            let blinkCycle = 2 + 3 * abs(sin(floor(time / 3.3) * 12.9898))
            let autoBlink = time.truncatingRemainder(dividingBy: blinkCycle) < 0.12
            let blinking = autoBlink || context.date < model.blinkUntil
            let waveAngle: Double = model.waveStarted.map { started in
                let elapsed = context.date.timeIntervalSince(started)
                return elapsed < 1.3 ? sin(elapsed * 2 * .pi * 2.2) * 18 * (1 - elapsed / 1.3) : 0
            } ?? 0
            DemoBody(color: color, look: model.look, blinking: blinking, size: model.blobSize, waving: model.waveStarted != nil, waveAngle: waveAngle)
                .scaleEffect(x: breathe, y: breathe * talking, anchor: .bottom)
        }
    }
}

/// One blob body: the mascot shape, ink border, hard shadow, two pill eyes that look around.
struct DemoBody: View {
    var color: Color
    var look: CGPoint
    var blinking: Bool
    var size: CGFloat
    var waving = false
    var waveAngle: Double = 0

    var body: some View {
        ZStack {
            LunoMascotBody().fill(LunoDS.Colors.ink).offset(x: size * 0.05, y: size * 0.06)
            LunoMascotBody().fill(color)
            LunoMascotBody().stroke(LunoDS.Colors.ink, lineWidth: max(2.5, size * 0.03))
            ForEach([LunoMascotBody.leftEye, LunoMascotBody.rightEye], id: \.x) { eye in
                let centre = LunoMascotBody.position(eye, in: size)
                Capsule(style: .circular).fill(LunoDS.Colors.ink)
                    .frame(width: size * 0.07, height: size * (blinking ? 0.02 : 0.16))
                    .position(x: centre.x + look.x * size * 0.05, y: centre.y + look.y * size * 0.04)
            }
            if waving {
                Capsule(style: .circular).fill(color)
                    .overlay(Capsule(style: .circular).stroke(LunoDS.Colors.ink, lineWidth: 3))
                    .frame(width: size * 0.14, height: size * 0.34)
                    .rotationEffect(.degrees(-25 + waveAngle), anchor: .bottom)
                    .position(x: size * 0.92, y: size * 0.38)
            }
        }
        .frame(width: size, height: size)
    }
}

struct DemoAgentView: View {
    var agent: DemoAgentState
    private let size: CGFloat = 104

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !agent.isWorking && !agent.isWalking)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let hop = agent.isWalking ? abs(sin(time * 2 * .pi * 3.4)) * -8 : 0
            VStack(spacing: 6) {
                if let badge = agent.badgeText {
                    Text(badge).font(LunoDS.headingFont(size: 24)).foregroundStyle(LunoDS.Colors.ink)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(RoundedRectangle(cornerRadius: 8).fill(LunoDS.Colors.white))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(LunoDS.Colors.ink, lineWidth: 3))
                        .background(RoundedRectangle(cornerRadius: 8).fill(LunoDS.Colors.ink).offset(x: 4, y: 5))
                }
                ZStack(alignment: .topTrailing) {
                    DemoBody(color: agent.kind.color, look: CGPoint(x: agent.look, y: 0), blinking: false, size: size)
                    if agent.isWorking { prop(time: time).offset(x: 14, y: -8) }
                }
                Text(agent.kind.title.uppercased())
                    .font(LunoDS.bodyFont(size: 15, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule(style: .circular).fill(agent.kind.color))
                    .overlay(Capsule(style: .circular).stroke(LunoDS.Colors.ink, lineWidth: 2.5))
                    .background(Capsule(style: .circular).fill(LunoDS.Colors.ink).offset(x: 2, y: 3))
            }
            .scaleEffect(x: agent.scale.width, y: agent.scale.height, anchor: .bottom)
            .rotation3DEffect(.degrees(agent.bow * 30), axis: (x: 1, y: 0, z: 0), anchor: .bottom)
            .offset(y: hop)
        }
    }

    @ViewBuilder
    private func prop(time: Double) -> some View {
        switch agent.prop {
        case .magnifier:
            Image(systemName: "magnifyingglass").font(LunoDS.bodyFont(size: 30, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
                .rotationEffect(.degrees(sin(time * 3) * 25))
                .offset(x: sin(time * 3) * 10)
        case .pencil:
            Image(systemName: "pencil").font(LunoDS.bodyFont(size: 30, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
                .offset(x: sin(time * 18) * 4, y: cos(time * 13) * 3)
        case .braces:
            Text("{ }").font(LunoDS.headingFont(size: 26)).foregroundStyle(LunoDS.Colors.ink)
                .offset(y: -12 + sin(time * 2.4) * 6)
        }
    }
}

/// Luno's pointer gliding along a curve with a fading trail; overshoot comes from the spring.
struct DemoCursor: View, Animatable {
    var from: CGPoint
    var to: CGPoint
    var progress: CGFloat
    var grabbing: Bool
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    private var control: CGPoint {
        let mid = CGPoint(x: (from.x + to.x) / 2, y: (from.y + to.y) / 2)
        let dx = to.x - from.x, dy = to.y - from.y
        return CGPoint(x: mid.x - dy * 0.25, y: mid.y + dx * 0.25)
    }

    private func point(_ t: CGFloat) -> CGPoint {
        let u = 1 - t
        return CGPoint(x: u * u * from.x + 2 * u * t * control.x + t * t * to.x, y: u * u * from.y + 2 * u * t * control.y + t * t * to.y)
    }

    var body: some View {
        let here = point(progress)
        ZStack(alignment: .topLeading) {
            Path { path in
                let start = max(0, progress - 0.3)
                path.move(to: point(start))
                for step in 1...12 { path.addLine(to: point(start + (progress - start) * CGFloat(step) / 12)) }
            }
            .stroke(LinearGradient(colors: [LunoDS.Colors.lunoYellow.opacity(0), LunoDS.Colors.lunoYellow.opacity(0.85)],
                                   startPoint: .leading, endPoint: .trailing), style: StrokeStyle(lineWidth: 6, lineCap: .round))
            Group {
                if grabbing {
                    Image(systemName: "hand.raised.fill").font(LunoDS.bodyFont(size: 34, weight: .bold))
                        .foregroundStyle(LunoDS.Colors.lunoYellow)
                        .shadow(color: LunoDS.Colors.ink, radius: 0, x: 3, y: 3)
                } else {
                    DemoPointerShape().fill(LunoDS.Colors.lunoYellow)
                        .overlay(DemoPointerShape().stroke(LunoDS.Colors.ink, lineWidth: 3))
                        .background(DemoPointerShape().fill(LunoDS.Colors.ink).offset(x: 3, y: 4))
                        .frame(width: 30, height: 38)
                }
            }
            .position(x: here.x + 12, y: here.y + 16)
        }
    }
}

struct DemoPointerShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY * 0.86))
        path.addLine(to: CGPoint(x: rect.width * 0.34, y: rect.height * 0.66))
        path.addLine(to: CGPoint(x: rect.width * 0.58, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.width * 0.74, y: rect.height * 0.92))
        path.addLine(to: CGPoint(x: rect.width * 0.5, y: rect.height * 0.6))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.height * 0.6))
        path.closeSubpath()
        return path
    }
}

/// A hand-drawn-looking ellipse: a little wobble and an overlap where the pen started.
struct DemoCircleMark: View {
    var rect: CGRect
    var progress: CGFloat

    var body: some View {
        let shape = DemoWobblyEllipse()
        ZStack {
            shape.trim(from: 0, to: progress).stroke(LunoDS.Colors.ink, style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
            shape.trim(from: 0, to: progress).stroke(LunoDS.Colors.lunoYellow, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
        }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
    }
}

struct DemoWobblyEllipse: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        let steps = 90
        for step in 0...steps {
            // 1.08 turns so the end runs past the start, like a pen.
            let angle = -Double.pi / 2 - 0.3 + Double(step) / Double(steps) * 2 * .pi * 1.08
            let wobble = 1 + 0.035 * sin(Double(step) * 0.31) + 0.02 * cos(Double(step) * 0.17)
            let point = CGPoint(x: rect.midX + rect.width / 2 * CGFloat(cos(angle) * wobble), y: rect.midY + rect.height / 2 * CGFloat(sin(angle) * wobble))
            if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        return path
    }
}

struct DemoUnderline: View {
    var rect: CGRect
    var progress: CGFloat

    var body: some View {
        Path { path in
            path.move(to: CGPoint(x: rect.minX - 6, y: rect.maxY + 6))
            path.addQuadCurve(to: CGPoint(x: rect.maxX + 6, y: rect.maxY + 4), control: CGPoint(x: rect.midX, y: rect.maxY + 10))
        }
        .trim(from: 0, to: progress)
        .stroke(LunoDS.Colors.lunoYellow.opacity(0.75), style: StrokeStyle(lineWidth: 14, lineCap: .round))
    }
}

struct DemoCardStack: View {
    var cards: [DemoEmailCard]

    var body: some View {
        ZStack(alignment: .top) {
            ForEach(Array(cards.enumerated()), id: \.element.id) { index, card in
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.sender).font(LunoDS.headingFont(size: 22)).foregroundStyle(LunoDS.Colors.ink)
                    Text(card.subject).font(LunoDS.bodyFont(size: 18, weight: .bold)).foregroundStyle(LunoDS.Colors.ink).lineLimit(1)
                    Text(card.summary).font(LunoDS.bodyFont(size: 16)).foregroundStyle(LunoDS.Colors.ink).lineLimit(2)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(index.isMultiple(of: 2) ? LunoDS.Colors.white : LunoDS.Colors.cream))
                .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.card).stroke(LunoDS.Colors.ink, lineWidth: LunoDS.Border.large))
                .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(LunoDS.Colors.ink).offset(x: 6, y: 7))
                .rotationEffect(.degrees(card.rotation))
                .offset(y: CGFloat(index) * 122)
                .transition(.asymmetric(insertion: .scale(scale: 1.3).combined(with: .opacity), removal: .opacity))
            }
        }
    }
}

struct DemoQuizCard: View {
    var quiz: DemoQuiz
    var revealed: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(quiz.title).font(LunoDS.headingFont(size: 26)).foregroundStyle(LunoDS.Colors.ink)
            ForEach(Array(quiz.questions.prefix(3).enumerated()), id: \.offset) { index, question in
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(index + 1). \(question.prompt)").font(LunoDS.bodyFont(size: 18, weight: .semibold)).foregroundStyle(LunoDS.Colors.ink)
                    if index == 0 && revealed {
                        Text(question.answer).font(LunoDS.bodyFont(size: 16)).foregroundStyle(LunoDS.Colors.ink)
                            .padding(8).background(RoundedRectangle(cornerRadius: 8).fill(LunoDS.Colors.researchGreen))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(LunoDS.Colors.ink, lineWidth: 2))
                            .transition(.scale(scale: 0.9, anchor: .topLeading).combined(with: .opacity))
                    }
                }
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(LunoDS.Colors.lunoYellow))
        .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.card).stroke(LunoDS.Colors.ink, lineWidth: LunoDS.Border.large))
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(LunoDS.Colors.ink).offset(x: 6, y: 7))
    }
}

struct DemoFallbackCard: View {
    var url: URL
    @State private var player: AVPlayer?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("recorded earlier").font(LunoDS.bodyFont(size: 13, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .background(Capsule(style: .circular).fill(LunoDS.Colors.lunoYellow))
                .overlay(Capsule(style: .circular).stroke(LunoDS.Colors.ink, lineWidth: 2.5))
            VideoPlayer(player: player).aspectRatio(16 / 10, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(LunoDS.Colors.ink, lineWidth: 3))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).fill(LunoDS.Colors.white))
        .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).stroke(LunoDS.Colors.ink, lineWidth: LunoDS.Border.large))
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).fill(LunoDS.Colors.ink).offset(x: 7, y: 8))
        .onAppear {
            let player = AVPlayer(url: url)
            self.player = player
            player.play()
        }
        .onDisappear { player?.pause() }
    }
}

/// Paper confetti in Luno's colours, falling from the top with a little drift and spin.
struct DemoConfetti: View {
    var started: Date
    var size: CGSize
    private static let colors: [Color] = [LunoDS.Colors.lunoYellow, LunoDS.Colors.researchGreen, LunoDS.Colors.writerPink,
                                          LunoDS.Colors.coderCyan, LunoDS.Colors.workflowOrange, LunoDS.Colors.browserPurple]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60)) { context in
            let elapsed = context.date.timeIntervalSince(started)
            Canvas { canvas, _ in
                guard elapsed < 4.5 else { return }
                for piece in 0..<120 {
                    let seed = Double(piece) * 12.9898
                    let x = (sin(seed) * 0.5 + 0.5) * size.width + sin(elapsed * 2 + seed) * 30
                    let speed = 260 + (sin(seed * 3.1) * 0.5 + 0.5) * 320
                    let y = -30 + elapsed * speed - (sin(seed * 1.7) * 0.5 + 0.5) * 200
                    let angle = elapsed * (3 + sin(seed) * 4)
                    var transform = CGAffineTransform(translationX: x, y: y).rotated(by: angle)
                    transform = transform.scaledBy(x: 1, y: abs(cos(elapsed * 5 + seed)))
                    let rect = CGRect(x: -6, y: -4, width: 12, height: 8).applying(transform)
                    canvas.fill(Path(rect), with: .color(Self.colors[piece % Self.colors.count].opacity(elapsed > 3.5 ? 4.5 - elapsed : 1)))
                }
            }
        }
        .frame(width: size.width, height: size.height)
    }
}

struct DemoFinalCard: View {
    var body: some View {
        VStack(spacing: 8) {
            Text("Luno").font(LunoDS.headingFont(size: 120)).foregroundStyle(LunoDS.Colors.ink)
            Text("luno.rocks").font(LunoDS.bodyFont(size: 30, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
        }
        .padding(.horizontal, 70).padding(.vertical, 40)
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).fill(LunoDS.Colors.lunoYellow))
        .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).stroke(LunoDS.Colors.ink, lineWidth: 5))
        .background(RoundedRectangle(cornerRadius: LunoDS.Radius.panel).fill(LunoDS.Colors.ink).offset(x: 10, y: 12))
    }
}

struct DemoCaptionCard: View {
    var text: String

    var body: some View {
        Text(text)
            .font(LunoDS.bodyFont(size: 26, weight: .semibold)).foregroundStyle(LunoDS.Colors.ink)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 28).padding(.vertical, 18)
            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(LunoDS.Colors.white))
            .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.card).stroke(LunoDS.Colors.ink, lineWidth: LunoDS.Border.large))
            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card).fill(LunoDS.Colors.ink).offset(x: 6, y: 7))
    }
}

struct DemoTimerBadge: View {
    var info: DemoTimerInfo

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(info.beat).font(LunoDS.bodyFont(size: 13, weight: .bold))
            Text(String(format: "%@ / %@", Self.clock(info.actual), Self.clock(info.target))).font(LunoDS.headingFont(size: 20).monospacedDigit())
        }
        .foregroundStyle(LunoDS.Colors.ink)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10).fill(info.isLate ? LunoDS.Colors.errorRed : LunoDS.Colors.researchGreen))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(LunoDS.Colors.ink, lineWidth: 3))
    }

    static func clock(_ seconds: Double) -> String { String(format: "%d:%02d", Int(seconds) / 60, Int(seconds) % 60) }
}
