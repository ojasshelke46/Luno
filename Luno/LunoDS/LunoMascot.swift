//
//  LunoMascot.swift
//  Luno
//
//  The Luno mascot, drawn in code (ref-4): a rounded blob whose top-right
//  corner curls up into a tail, a 3 pt ink outline, a hard shadow, two pill
//  eyes and no mouth. Every part is a parameter of a `MascotPose`, and each
//  state is a pose that moves over time. When the state changes, the old and
//  new poses blend over 0.35 s, so nothing ever snaps.
//

import Combine
import QuartzCore
import SwiftUI

/// What Luno is doing; each has its own motion.
enum MascotState: String, CaseIterable, Identifiable, Sendable {
    case idle, listening, thinking, speaking, flying, drawing, operating, stepDone, needsYou, error, sleeping, shy
    var id: String { rawValue }

    var title: String {
        switch self {
        case .idle: "Idle"
        case .listening: "Listening"
        case .thinking: "Thinking"
        case .speaking: "Speaking"
        case .flying: "Flying"
        case .drawing: "Drawing"
        case .operating: "Operating"
        case .stepDone: "Step done"
        case .needsYou: "Needs you"
        case .error: "Offline"
        case .sleeping: "Sleeping"
        case .shy: "Covering eyes"
        }
    }
}

// MARK: - Body shape

/// The blob with its curling tail, traced from ref-4 (unit square).
struct LunoMascotBody: Shape {
    func path(in rect: CGRect) -> Path {
        // Points in the reference image's 0…1 space; the body spans 0.15…0.85.
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + (x - 0.15) / 0.70 * rect.width, y: rect.minY + (y - 0.15) / 0.70 * rect.height)
        }
        var path = Path()
        path.move(to: point(0.168, 0.53))
        path.addCurve(to: point(0.47, 0.198), control1: point(0.168, 0.33), control2: point(0.32, 0.20))
        path.addCurve(to: point(0.66, 0.205), control1: point(0.55, 0.196), control2: point(0.60, 0.21))
        path.addCurve(to: point(0.765, 0.165), control1: point(0.71, 0.20), control2: point(0.74, 0.17))
        path.addCurve(to: point(0.825, 0.235), control1: point(0.80, 0.155), control2: point(0.835, 0.19))
        path.addCurve(to: point(0.762, 0.37), control1: point(0.815, 0.28), control2: point(0.765, 0.32))
        path.addCurve(to: point(0.778, 0.53), control1: point(0.76, 0.42), control2: point(0.778, 0.47))
        path.addCurve(to: point(0.51, 0.792), control1: point(0.778, 0.70), control2: point(0.66, 0.792))
        path.addLine(to: point(0.46, 0.792))
        path.addCurve(to: point(0.168, 0.53), control1: point(0.30, 0.792), control2: point(0.168, 0.68))
        path.closeSubpath()
        return path
    }

    /// Where the eyes sit, in the same space.
    static let leftEye = CGPoint(x: 0.395, y: 0.49)
    static let rightEye = CGPoint(x: 0.568, y: 0.49)

    static func position(_ point: CGPoint, in size: CGFloat) -> CGPoint {
        CGPoint(x: (point.x - 0.15) / 0.70 * size, y: (point.y - 0.15) / 0.70 * size)
    }
}

// MARK: - Pose

/// Everything that moves. Poses blend linearly; eye style switches halfway.
struct MascotPose {
    enum EyeStyle { case pills, happy, flat, closed }

    var scaleX: CGFloat = 1
    var scaleY: CGFloat = 1
    /// Degrees, around the bottom centre.
    var rotation: Double = 0
    /// Fractions of the size; negative is up.
    var offsetX: CGFloat = 0
    var offsetY: CGFloat = 0
    var eyeHeight: CGFloat = 1
    /// Where the eyes look, as a fraction of the size (−1…1 → about ±4% of size).
    var look = CGPoint.zero
    var eyeStyle: EyeStyle = .pills
    /// 0 = full colour, 1 = grey.
    var grey: CGFloat = 0
    /// 0…1: how much of the state's decoration is shown (fades with blending).
    var decoration: CGFloat = 1

    static func blend(_ from: MascotPose, _ to: MascotPose, _ progress: CGFloat) -> MascotPose {
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * progress }
        var pose = MascotPose()
        pose.scaleX = mix(from.scaleX, to.scaleX)
        pose.scaleY = mix(from.scaleY, to.scaleY)
        pose.rotation = Double(mix(CGFloat(from.rotation), CGFloat(to.rotation)))
        pose.offsetX = mix(from.offsetX, to.offsetX)
        pose.offsetY = mix(from.offsetY, to.offsetY)
        pose.eyeHeight = mix(from.eyeHeight, to.eyeHeight)
        pose.look = CGPoint(x: mix(from.look.x, to.look.x), y: mix(from.look.y, to.look.y))
        pose.eyeStyle = progress < 0.5 ? from.eyeStyle : to.eyeStyle
        pose.grey = mix(from.grey, to.grey)
        return pose
    }

    /// Where the Operator "clicks" in turn: its badge corner, then around the screen.
    static let operatingSpots: [CGPoint] = [CGPoint(x: 0.8, y: 0.7), CGPoint(x: -0.6, y: 0.3), CGPoint(x: 0.5, y: -0.6), CGPoint(x: -0.3, y: -0.4)]

    /// The pose for `state` at `time` seconds into it.
    static func pose(for state: MascotState, time: Double, audioLevel: CGFloat, direction: CGFloat, reduceMotion: Bool) -> MascotPose {
        var pose = MascotPose()
        let audio = min(max(audioLevel, 0), 1)
        if reduceMotion {
            // Still poses: no loops, only the state's face.
            switch state {
            case .listening: pose.eyeHeight = 1.3
            case .thinking: pose.look = CGPoint(x: -0.6, y: -0.8)
            case .stepDone: pose.eyeStyle = .happy
            case .error: pose.eyeStyle = .flat; pose.grey = 0.85
            case .sleeping, .shy: pose.eyeStyle = .closed
            case .flying: pose.look = CGPoint(x: cos(direction), y: sin(direction))
            default: break
            }
            return pose
        }
        let breath = sin(time * 2 * .pi / 3.2)
        switch state {
        case .idle:
            pose.scaleY = 1 + 0.025 * breath
            pose.scaleX = 1 - 0.012 * breath
            pose.rotation = 1.2 * sin(time * 2 * .pi / 4.1)
            pose.eyeHeight = blinkOpenness(at: time)
        case .listening:
            pose.eyeHeight = 1.35 * blinkOpenness(at: time * 0.7)
            pose.offsetY = -0.06 * audio - 0.01 * abs(sin(time * 7))
            pose.scaleY = 1 + 0.06 * audio
            pose.scaleX = 1 - 0.03 * audio
            pose.rotation = 2.5 * sin(time * 2 * .pi / 1.1)
        case .thinking:
            let phase = (time / 1.3).truncatingRemainder(dividingBy: 2)
            pose.look = phase < 1 ? CGPoint(x: -0.7, y: -0.8) : CGPoint(x: 0.7, y: -0.8)
            pose.scaleY = 1 + 0.015 * breath
            pose.rotation = -1.5
        case .speaking:
            let wobble = CGFloat(abs(sin(time * 9)))
            let drive = max(audio, 0.25 * wobble)
            pose.scaleY = 1 + 0.08 * drive
            pose.scaleX = 1 - 0.05 * drive
            pose.offsetY = -0.015 * CGFloat(sin(time * 5))
            pose.rotation = 2 * sin(time * 3.3)
            pose.eyeHeight = blinkOpenness(at: time)
        case .flying:
            // Stretches into a comet along its heading.
            pose.scaleX = 1.22
            pose.scaleY = 0.84
            pose.rotation = Double(direction) * 180 / .pi
            pose.look = CGPoint(x: 1, y: 0)
        case .drawing:
            pose.look = CGPoint(x: CGFloat(cos(time * 1.6)) * 0.8, y: CGFloat(sin(time * 2.1)) * 0.5)
            pose.rotation = 3 * sin(time * 1.6)
            pose.eyeHeight = blinkOpenness(at: time)
        case .operating:
            // The Operator: on each tap of its cursor badge (1.4 a second) the
            // eyes jump to the next spot it clicks, and the body leans that way.
            let taps = time * 1.4
            let spots = operatingSpots
            let spot = spots[Int(taps) % spots.count]
            let settle = CGFloat(min(1, taps.truncatingRemainder(dividingBy: 1) / 0.2))
            let previous = spots[(Int(taps) + spots.count - 1) % spots.count]
            pose.look = CGPoint(x: previous.x + (spot.x - previous.x) * settle, y: previous.y + (spot.y - previous.y) * settle)
            pose.rotation = Double(pose.look.x) * 3
            pose.scaleY = taps.truncatingRemainder(dividingBy: 1) < 0.15 ? 0.97 : 1
            pose.eyeHeight = blinkOpenness(at: time)
        case .stepDone:
            // A happy hop in the first 0.6 s, then a gentle bob.
            let hop = time < 0.6 ? sin(time / 0.6 * .pi) : 0
            pose.offsetY = -0.18 * hop
            pose.scaleY = time < 0.6 ? 1 + 0.06 * hop : 1 + 0.02 * breath
            pose.scaleX = time < 0.6 ? 1 - 0.04 * hop : 1
            pose.eyeStyle = time < 0.6 ? .happy : .pills
        case .needsYou:
            pose.rotation = 5 * sin(time * 24) * max(0, 1 - (time.truncatingRemainder(dividingBy: 1.6)) / 0.5)
            pose.offsetX = 0.02 * CGFloat(sin(time * 24))
            pose.eyeHeight = 1.15
        case .error:
            pose.eyeStyle = .flat
            pose.grey = 0.85
            pose.scaleY = 0.93
            pose.offsetY = 0.03
            pose.rotation = -3
        case .sleeping:
            pose.eyeStyle = .closed
            pose.scaleY = 1 + 0.03 * sin(time * 2 * .pi / 4.5)
            pose.offsetY = 0.01
        case .shy:
            // Covers its eyes (screen recording: "I won't peek").
            pose.eyeStyle = .closed
            pose.scaleY = 0.97 + 0.015 * breath
            pose.rotation = 2 * sin(time * 1.7)
        }
        return pose
    }

    /// Open most of the time; a quick blink every 3–6 s at varying moments.
    static func blinkOpenness(at time: Double) -> CGFloat {
        let period = 4.5
        let cycle = floor(time / period)
        // A stable pseudo-random moment in each cycle.
        let jitter = (sin(cycle * 12.9898) * 43758.5453).truncatingRemainder(dividingBy: 1)
        let blinkAt = cycle * period + 1.5 * abs(jitter) + 0.4
        let since = time - blinkAt
        guard since > 0, since < 0.16 else { return 1 }
        return 0.12 + 0.88 * CGFloat(abs(since - 0.08) / 0.08)
    }
}

// MARK: - The view

/// The mascot. `size` runs from 16 (menu bar) to 160 (onboarding).
struct LunoMascotView: View {
    var state: MascotState = .idle
    var color: Color = LunoDS.Colors.lunoYellow
    var size: CGFloat = 64
    /// Mic or speech level, 0…1 (listening and speaking).
    var audioLevel: CGFloat = 0
    /// Heading in radians when flying (0 = right).
    var direction: CGFloat = 0
    var badge: SubagentKind? = nil
    var showsShadow = true
    /// Change it to make Luno do a quick "split" squish (a helper launched).
    var squishTrigger = 0
    /// Fixed time for snapshots; nil animates live.
    var frozenTime: Double? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.lunoPalette) private var palette
    @State private var previousState: MascotState = .idle
    @State private var currentState: MascotState = .idle
    @State private var changedAt = Date.distantPast
    /// False while two states blend; calm states switch to Core Animation after.
    @State private var isSettled = true

    var body: some View {
        Group {
            if let frozenTime {
                frame(time: frozenTime, now: Date.distantFuture)
            } else {
                if (state == .idle || state == .sleeping) && badge == nil && !reduceMotion && isSettled {
                    // Always-on states: drawn once, then only transforms animate
                    // (breathing, sway) and the eyes blink every few seconds, so
                    // the cursor mascot stays under 2% CPU. Rebuilding the whole
                    // drawing every frame cost 3–5%.
                    CalmMascot(state: state, color: color, size: size, badge: badge, showsShadow: showsShadow, palette: palette)
                } else {
                    TimelineView(.animation(minimumInterval: Self.frameInterval(for: state), paused: reduceMotion && changedAt.timeIntervalSinceNow < -0.4)) { context in
                        frame(time: context.date.timeIntervalSince(changedAt == .distantPast ? context.date : changedAt), now: context.date)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .keyframeAnimator(initialValue: CGSize(width: 1, height: 1), trigger: squishTrigger) { content, scale in
            content.scaleEffect(x: scale.width, y: scale.height, anchor: .bottom)
        } keyframes: { _ in
            KeyframeTrack(\.width) {
                SpringKeyframe(1.18, duration: 0.12)
                SpringKeyframe(0.94, duration: 0.14)
                SpringKeyframe(1, duration: 0.3, spring: .bouncy)
            }
            KeyframeTrack(\.height) {
                SpringKeyframe(0.82, duration: 0.12)
                SpringKeyframe(1.06, duration: 0.14)
                SpringKeyframe(1, duration: 0.3, spring: .bouncy)
            }
        }
        .onAppear { currentState = state; previousState = state }
        .onChange(of: state) { _, new in
            previousState = currentState
            currentState = new
            changedAt = Date()
            isSettled = false
        }
        .task(id: changedAt) {
            guard !isSettled else { return }
            try? await Task.sleep(for: .milliseconds(400))
            if !Task.isCancelled { isSettled = true }
        }
        .accessibilityElement()
        .accessibilityLabel("Luno, \(state.title.lowercased())")
    }

    /// Calm states breathe slowly, so they redraw less often (CPU budget:
    /// the cursor mascot is on screen all day).
    static func frameInterval(for state: MascotState) -> Double {
        switch state {
        case .sleeping, .error, .shy: 1.0 / 8
        case .idle: 1.0 / 10
        default: 1.0 / 60
        }
    }

    static func isCalm(_ state: MascotState) -> Bool {
        [.idle, .sleeping, .error, .shy].contains(state)
    }

    private func frame(time: Double, now: Date) -> some View {
        let blendProgress: CGFloat = frozenTime != nil ? 1 : CGFloat(min(1, max(0, now.timeIntervalSince(changedAt) / 0.35)))
        let eased = blendProgress < 0.5 ? 2 * blendProgress * blendProgress : 1 - pow(-2 * blendProgress + 2, 2) / 2
        let shownState = frozenTime != nil ? state : currentState
        let target = MascotPose.pose(for: shownState, time: time, audioLevel: audioLevel, direction: direction, reduceMotion: reduceMotion)
        let start = MascotPose.pose(for: previousState, time: time + 10, audioLevel: audioLevel, direction: direction, reduceMotion: reduceMotion)
        var pose = MascotPose.blend(start, target, eased)
        pose.decoration = eased
        return LunoMascotFrame(pose: pose, state: shownState, time: time, color: color, size: size, badge: badge,
                               showsShadow: showsShadow, palette: palette, direction: direction)
    }
}

/// One drawn frame of the mascot.
private struct LunoMascotFrame: View {
    let pose: MascotPose
    let state: MascotState
    let time: Double
    let color: Color
    let size: CGFloat
    let badge: SubagentKind?
    let showsShadow: Bool
    let palette: LunoPalette
    let direction: CGFloat

    private var lineWidth: CGFloat { min(3, max(1.2, size * 0.022)) }
    private var fill: Color {
        pose.grey > 0.01 ? Color(nsColor: NSColor(color).blended(withFraction: pose.grey * 0.8, of: NSColor(LunoDS.Colors.mutedGray)) ?? NSColor(color)) : color
    }

    var body: some View {
        ZStack {
            if state == .flying, pose.decoration > 0 {
                cometTrail.opacity(Double(pose.decoration))
            }
            ZStack {
                if showsShadow {
                    LunoMascotBody().fill(palette.shadow).offset(x: size * 0.035, y: size * 0.06)
                }
                LunoMascotBody().fill(fill)
                LunoMascotBody().stroke(palette.line, style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round))
                eyes
                if let badge { SubagentBadge(kind: badge, size: size, time: time, isWorking: state != .sleeping && state != .error) }
            }
            .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
            .rotationEffect(.degrees(pose.rotation), anchor: UnitPoint(x: 0.5, y: 0.85))
            .offset(x: pose.offsetX * size, y: pose.offsetY * size)
            decorations.opacity(Double(pose.decoration))
        }
        .frame(width: size, height: size)
    }

    // MARK: Eyes

    private var eyes: some View {
        let eyeWidth = size * 0.052
        let eyeHeight = size * 0.105
        let lookShift = CGPoint(x: pose.look.x * size * 0.035, y: pose.look.y * size * 0.03)
        return ZStack {
            ForEach([LunoMascotBody.leftEye, LunoMascotBody.rightEye], id: \.x) { eye in
                let center = LunoMascotBody.position(eye, in: size)
                eyeShape(width: eyeWidth, height: eyeHeight)
                    .position(x: center.x + lookShift.x, y: center.y + lookShift.y)
            }
        }
        .frame(width: size, height: size)
    }

    @ViewBuilder
    private func eyeShape(width: CGFloat, height: CGFloat) -> some View {
        switch pose.eyeStyle {
        case .pills:
            Capsule(style: .circular).fill(LunoDS.Colors.ink)
                .frame(width: width, height: max(width * 0.6, height * pose.eyeHeight))
        case .happy:
            // ^ ^
            Path { path in
                path.move(to: CGPoint(x: 0, y: height * 0.55))
                path.addLine(to: CGPoint(x: width * 1.1, y: 0))
                path.addLine(to: CGPoint(x: width * 2.2, y: height * 0.55))
            }
            .stroke(LunoDS.Colors.ink, style: StrokeStyle(lineWidth: width * 0.75, lineCap: .round, lineJoin: .round))
            .frame(width: width * 2.2, height: height * 0.55)
        case .flat:
            Capsule(style: .circular).fill(LunoDS.Colors.ink).frame(width: width * 2, height: width * 0.6)
        case .closed:
            Path { path in
                path.move(to: CGPoint(x: 0, y: 0))
                path.addQuadCurve(to: CGPoint(x: width * 2, y: 0), control: CGPoint(x: width, y: height * 0.35))
            }
            .stroke(LunoDS.Colors.ink, style: StrokeStyle(lineWidth: width * 0.6, lineCap: .round))
            .frame(width: width * 2, height: height * 0.35)
        }
    }

    // MARK: Decorations

    @ViewBuilder private var decorations: some View {
        switch state {
        case .thinking:
            // Three small dots orbiting above the head.
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let angle = time * 2.4 + Double(index) * 2 * .pi / 3
                    Circle().fill(LunoDS.Colors.ink)
                        .frame(width: size * 0.07, height: size * 0.07)
                        .offset(x: CGFloat(cos(angle)) * size * 0.16, y: -size * 0.46 + CGFloat(sin(angle)) * size * 0.05)
                }
            }
        case .needsYou:
            Text("!")
                .font(LunoDS.headingFont(size: max(8, size * 0.2)))
                .foregroundStyle(LunoDS.Colors.ink)
                .frame(width: size * 0.26, height: size * 0.26)
                .background(Circle().fill(LunoDS.Colors.errorRed))
                .overlay(Circle().strokeBorder(LunoDS.Colors.ink, lineWidth: max(1, lineWidth * 0.8)))
                .scaleEffect(1 + 0.12 * CGFloat(max(0, sin(time * 6))))
                .offset(x: size * 0.2, y: -size * 0.42)
        case .sleeping:
            ZStack {
                ForEach(0..<3, id: \.self) { index in
                    let phase = (time / 2.4 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                    Text("z")
                        .font(LunoDS.headingFont(size: max(6, size * (0.1 + 0.06 * phase))))
                        .foregroundStyle(palette.text)
                        .opacity(1 - phase)
                        .offset(x: size * (0.22 + 0.12 * phase), y: -size * (0.25 + 0.3 * phase))
                }
            }
        case .stepDone where time < 1.0:
            // A small star burst.
            ZStack {
                ForEach(0..<6, id: \.self) { index in
                    let angle = Double(index) / 6 * 2 * .pi - .pi / 2
                    let travel = CGFloat(min(1, time / 0.6))
                    LunoSparkle().fill(LunoDS.Colors.lunoYellow)
                        .overlay(LunoSparkle().stroke(LunoDS.Colors.ink, lineWidth: max(0.8, lineWidth * 0.5)))
                        .frame(width: size * 0.13, height: size * 0.13)
                        .offset(x: CGFloat(cos(angle)) * size * (0.3 + 0.25 * travel), y: CGFloat(sin(angle)) * size * (0.3 + 0.25 * travel) - size * 0.05)
                        .opacity(Double(1 - max(0, (time - 0.6) / 0.4)))
                }
            }
        case .drawing:
            // Holds a small outlined pen at its side, tip following the stroke.
            LunoPen(lineWidth: max(1, lineWidth * 0.8))
                .frame(width: size * 0.12, height: size * 0.42)
                .rotationEffect(.degrees(35 + 10 * sin(time * 3.2)))
                .offset(x: size * 0.4, y: size * 0.14)
        case .shy:
            // Two little hands over the eyes.
            ZStack {
                ForEach([LunoMascotBody.leftEye, LunoMascotBody.rightEye], id: \.x) { eye in
                    let center = LunoMascotBody.position(eye, in: size)
                    Ellipse().fill(color)
                        .overlay(Ellipse().stroke(palette.line, lineWidth: lineWidth))
                        .frame(width: size * 0.17, height: size * 0.14)
                        .position(x: center.x, y: center.y + size * 0.01 + CGFloat(sin(time * 3)) * size * 0.005)
                }
            }
            .frame(width: size, height: size)
            .scaleEffect(x: pose.scaleX, y: pose.scaleY, anchor: .bottom)
            .rotationEffect(.degrees(pose.rotation), anchor: UnitPoint(x: 0.5, y: 0.85))
        default:
            EmptyView()
        }
    }

    /// The tail becomes a tapering trail behind the comet, with speed lines.
    private var cometTrail: some View {
        let center = CGPoint(x: size / 2, y: size / 2)
        return ZStack {
            Path { path in
                path.move(to: CGPoint(x: center.x - size * 0.1, y: center.y - size * 0.2))
                path.addQuadCurve(to: CGPoint(x: center.x - size * 0.95, y: center.y), control: CGPoint(x: center.x - size * 0.5, y: center.y - size * 0.14))
                path.addQuadCurve(to: CGPoint(x: center.x - size * 0.1, y: center.y + size * 0.2), control: CGPoint(x: center.x - size * 0.5, y: center.y + size * 0.14))
                path.closeSubpath()
            }
            .fill(color)
            .overlay(Path { path in
                path.move(to: CGPoint(x: center.x - size * 0.1, y: center.y - size * 0.2))
                path.addQuadCurve(to: CGPoint(x: center.x - size * 0.95, y: center.y), control: CGPoint(x: center.x - size * 0.5, y: center.y - size * 0.14))
                path.addQuadCurve(to: CGPoint(x: center.x - size * 0.1, y: center.y + size * 0.2), control: CGPoint(x: center.x - size * 0.5, y: center.y + size * 0.14))
            }.stroke(palette.line, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round)))
            ForEach(0..<3, id: \.self) { index in
                let y = center.y + size * (CGFloat(index) - 1) * 0.3
                Path { path in
                    path.move(to: CGPoint(x: center.x - size * 0.62, y: y))
                    path.addLine(to: CGPoint(x: center.x - size * (0.9 + 0.08 * CGFloat(index % 2)), y: y))
                }
                .stroke(palette.line, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .opacity(index == 1 ? 0 : 1)
            }
        }
        .rotationEffect(.radians(Double(direction)))
    }
}

/// A small pencil: yellow body, cream cut, ink tip, all outlined.
struct LunoPen: View {
    var lineWidth: CGFloat = 2
    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width, height = geometry.size.height
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: width * 0.25, style: .continuous)
                    .fill(LunoDS.Colors.coderCyan)
                    .frame(width: width, height: height * 0.72)
                    .overlay(RoundedRectangle(cornerRadius: width * 0.25, style: .continuous).stroke(LunoDS.Colors.ink, lineWidth: lineWidth))
                Path { path in
                    path.move(to: CGPoint(x: 0, y: height * 0.7))
                    path.addLine(to: CGPoint(x: width, y: height * 0.7))
                    path.addLine(to: CGPoint(x: width / 2, y: height))
                    path.closeSubpath()
                }
                .fill(LunoDS.Colors.cream)
                .overlay(Path { path in
                    path.move(to: CGPoint(x: 0, y: height * 0.7))
                    path.addLine(to: CGPoint(x: width / 2, y: height))
                    path.addLine(to: CGPoint(x: width, y: height * 0.7))
                }.stroke(LunoDS.Colors.ink, style: StrokeStyle(lineWidth: lineWidth, lineJoin: .round)))
                Circle().fill(LunoDS.Colors.ink).frame(width: width * 0.32).position(x: width / 2, y: height * 0.92)
            }
        }
    }
}

// MARK: - Calm, cheap animation

/// Idle and sleeping, the states the cursor mascot spends all day in, run on
/// Core Animation: shape layers with repeating animations that the render
/// server plays, so the app itself does no per-frame work. Any SwiftUI loop
/// (a timeline or a repeating animation) cost 3–6% CPU here.
private struct CalmMascot: NSViewRepresentable {
    let state: MascotState
    let color: Color
    let size: CGFloat
    let badge: SubagentKind?
    let showsShadow: Bool
    let palette: LunoPalette

    func makeNSView(context: Context) -> CalmMascotLayerView {
        let view = CalmMascotLayerView()
        view.configure(state: state, color: color, size: size, showsShadow: showsShadow, palette: palette)
        return view
    }

    func updateNSView(_ view: CalmMascotLayerView, context: Context) {
        view.configure(state: state, color: color, size: size, showsShadow: showsShadow, palette: palette)
    }
}

final class CalmMascotLayerView: NSView {
    private var configured: (MascotState, CGFloat, String)?
    override var isFlipped: Bool { true }

    func configure(state: MascotState, color: Color, size: CGFloat, showsShadow: Bool, palette: LunoPalette) {
        let colorKey = "\(color)\(palette.isDark)\(showsShadow)"
        if let configured, configured.0 == state, configured.1 == size, configured.2 == colorKey { return }
        configured = (state, size, colorKey)
        wantsLayer = true
        layer?.sublayers?.forEach { $0.removeFromSuperlayer() }
        frame = CGRect(x: 0, y: 0, width: size, height: size)
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        let bodyPath = LunoMascotBody().path(in: rect).cgPath
        let lineWidth = min(3, max(1.2, size * 0.022))

        // Everything that breathes lives in one layer anchored at the bottom.
        let body = CALayer()
        body.anchorPoint = CGPoint(x: 0.5, y: 0.85)
        body.frame = rect
        if showsShadow {
            let shadow = CAShapeLayer()
            shadow.path = bodyPath
            shadow.fillColor = NSColor(palette.shadow).cgColor
            shadow.frame = rect.offsetBy(dx: size * 0.035, dy: size * 0.06)
            body.addSublayer(shadow)
        }
        let fill = CAShapeLayer()
        fill.path = bodyPath
        fill.fillColor = NSColor(color).cgColor
        fill.strokeColor = NSColor(palette.line).cgColor
        fill.lineWidth = lineWidth
        fill.lineJoin = .round
        fill.frame = rect
        body.addSublayer(fill)

        let eyeWidth = size * 0.052, eyeHeight = size * 0.105
        for eye in [LunoMascotBody.leftEye, LunoMascotBody.rightEye] {
            let center = LunoMascotBody.position(eye, in: size)
            let eyeLayer = CAShapeLayer()
            eyeLayer.fillColor = NSColor(LunoDS.Colors.ink).cgColor
            if state == .sleeping {
                // Closed: a small downward curve.
                let path = CGMutablePath()
                path.move(to: CGPoint(x: center.x - eyeWidth, y: center.y))
                path.addQuadCurve(to: CGPoint(x: center.x + eyeWidth, y: center.y), control: CGPoint(x: center.x, y: center.y + eyeHeight * 0.35))
                eyeLayer.path = path
                eyeLayer.fillColor = nil
                eyeLayer.strokeColor = NSColor(LunoDS.Colors.ink).cgColor
                eyeLayer.lineWidth = eyeWidth * 0.6
                eyeLayer.lineCap = .round
                eyeLayer.frame = rect
            } else {
                eyeLayer.frame = CGRect(x: center.x - eyeWidth / 2, y: center.y - eyeHeight / 2, width: eyeWidth, height: eyeHeight)
                eyeLayer.path = CGPath(roundedRect: eyeLayer.bounds, cornerWidth: eyeWidth / 2, cornerHeight: eyeWidth / 2, transform: nil)
                // Blink: mostly open, a quick squeeze once per cycle.
                let blink = CAKeyframeAnimation(keyPath: "transform.scale.y")
                blink.values = [1, 1, 0.12, 1, 1]
                blink.keyTimes = [0, 0.62, 0.64, 0.665, 1]
                blink.duration = 4.6
                blink.repeatCount = .infinity
                eyeLayer.add(blink, forKey: "blink")
            }
            body.addSublayer(eyeLayer)
        }

        let breathe = CABasicAnimation(keyPath: "transform.scale.y")
        breathe.fromValue = 0.995
        breathe.toValue = 1.025
        breathe.duration = state == .sleeping ? 2.25 : 1.6
        breathe.autoreverses = true
        breathe.repeatCount = .infinity
        breathe.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        body.add(breathe, forKey: "breathe")
        if state == .idle {
            let sway = CABasicAnimation(keyPath: "transform.rotation.z")
            sway.fromValue = -1.2 * Double.pi / 180
            sway.toValue = 1.2 * Double.pi / 180
            sway.duration = 2.05
            sway.autoreverses = true
            sway.repeatCount = .infinity
            sway.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            body.add(sway, forKey: "sway")
        }
        layer?.addSublayer(body)

        if state == .sleeping {
            for index in 0..<2 {
                let z = CATextLayer()
                z.string = "z"
                z.font = LunoDS.nsHeadingFont(size: max(6, size * 0.14))
                z.fontSize = max(6, size * 0.14)
                z.foregroundColor = NSColor(palette.text).cgColor
                z.contentsScale = NSScreen.main?.backingScaleFactor ?? 2
                z.frame = CGRect(x: size * 0.72, y: size * 0.22, width: size * 0.2, height: size * 0.2)
                let drift = CAAnimationGroup()
                let move = CABasicAnimation(keyPath: "position")
                move.fromValue = NSValue(point: CGPoint(x: z.position.x, y: z.position.y))
                move.toValue = NSValue(point: CGPoint(x: z.position.x + size * 0.1, y: z.position.y - size * 0.3))
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 1
                fade.toValue = 0
                drift.animations = [move, fade]
                drift.duration = 2.4
                drift.beginTime = CACurrentMediaTime() + Double(index) * 1.2
                drift.repeatCount = .infinity
                z.opacity = 0
                z.add(drift, forKey: "drift")
                layer?.addSublayer(z)
            }
        }
    }
}

// MARK: - Menu bar icon

/// The mascot as a monochrome template image for the menu bar: the body
/// filled, the eyes cut out, so macOS tints it for light and dark menu bars.
enum LunoMenuBarIcon {
    /// `bounce` lifts the body (0…1); `eyeOpenness` 0…1 blinks.
    static func image(bounce: CGFloat = 0, eyeOpenness: CGFloat = 1, squash: CGFloat = 0) -> NSImage {
        let canvas: CGFloat = 18
        let image = NSImage(size: NSSize(width: canvas, height: canvas), flipped: true) { _ in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let bodySize = canvas * 1.0
            let rect = CGRect(x: 0, y: -bounce * 2.2 + squash * 1.2, width: bodySize, height: bodySize * (1 - squash * 0.12))
            let body = LunoMascotBody().path(in: rect).cgPath
            context.addPath(body)
            // Eyes as holes (even-odd).
            for eye in [LunoMascotBody.leftEye, LunoMascotBody.rightEye] {
                let center = CGPoint(x: (eye.x - 0.15) / 0.70 * rect.width + rect.minX, y: (eye.y - 0.15) / 0.70 * rect.height + rect.minY)
                let height = max(0.6, 2.6 * eyeOpenness)
                context.addPath(CGPath(roundedRect: CGRect(x: center.x - 0.8, y: center.y - height / 2, width: 1.6, height: height),
                                       cornerWidth: 0.8, cornerHeight: min(0.8, height / 2), transform: nil))
            }
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Luno"
        return image
    }
}
