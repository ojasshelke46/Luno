//
//  LunoSubagents.swift
//  Luno
//
//  Luno's helpers (ref-5): the same body in their own colour with a badge in
//  the bottom-right corner, each with its own "working" animation, plus the
//  shared launch / needs-you / done / failed moments.
//

import SwiftUI

nonisolated enum SubagentKind: String, CaseIterable, Identifiable, Sendable {
    case research, browser, writer, coder, workflow, `operator`
    var id: String { rawValue }

    var title: String {
        switch self {
        case .research: "Research"
        case .browser: "Browser"
        case .writer: "Writer"
        case .coder: "Coder"
        case .workflow: "Workflow"
        case .operator: "Operator"
        }
    }

    @MainActor var color: Color {
        switch self {
        case .research: LunoDS.Colors.researchGreen
        case .browser: LunoDS.Colors.browserPurple
        case .writer: LunoDS.Colors.writerPink
        case .coder: LunoDS.Colors.coderCyan
        case .workflow: LunoDS.Colors.workflowOrange
        case .operator: LunoDS.Colors.errorRed
        }
    }

    /// The colour as 0xRRGGBB, for ghost cursors drawn inside web pages.
    var hex: UInt32 {
        switch self {
        case .research: 0x5BF29B
        case .browser: 0x9B5CF6
        case .writer: 0xFF4FA3
        case .coder: 0x19DAF5
        case .workflow: 0xFF7A1A
        case .operator: 0xFF5A5F
        }
    }

    /// The nth running task of this kind gets a lighter shade (0 = the base colour).
    func shade(_ index: Int) -> (color: Color, css: String) {
        // 0, 37%, 56%, 66%, 70%…: each extra task lighter, never white.
        let lighten = 0.75 * (1 - pow(0.5, Double(max(index, 0))))
        func channel(_ shift: UInt32) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value + (1 - value) * lighten
        }
        let (red, green, blue) = (channel(16), channel(8), channel(0))
        let css = String(format: "#%02X%02X%02X", Int(red * 255), Int(green * 255), Int(blue * 255))
        return (Color(.sRGB, red: red, green: green, blue: blue, opacity: 1), css)
    }

    /// Which helper a background job looks like, from its task and how it ran.
    static func classify(task: String, usedBrowser: Bool = false, isRoutine: Bool = false, controlsMac: Bool = false) -> SubagentKind {
        if controlsMac { return .operator }
        if isRoutine { return .workflow }
        if usedBrowser { return .browser }
        let text = " " + task.lowercased() + " "
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has([" code", "script", "repo", "bug", " function", "swift", "python", "javascript", " api ", "github", "pull request"]) { return .coder }
        // Housekeeping on the Mac's files needs the (sandboxed, approval-gated) shell: the Coder's tools (12I bug 3).
        if has(["delete ", "move ", "rename ", "organise", "organize", "clean up", "tidy"]) && has([" file", "folder", "downloads", "desktop", "documents"]) {
            return .coder
        }
        if has(["website", " site", "browser", "chrome", "open the page", "web page", "fill the form", "log in to"]) { return .browser }
        if has(["write", "draft", "email", "essay", "letter", "blog", "post ", "caption", "rewrite", "summary of my notes"]) { return .writer }
        if has(["every ", "routine", "workflow", "automate", "each morning", "schedule"]) { return .workflow }
        return .research
    }
}

/// The badge in the mascot's bottom-right corner, with its working motion.
struct SubagentBadge: View {
    let kind: SubagentKind
    let size: CGFloat
    let time: Double
    var isWorking = true
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var line: CGFloat { min(2.5, max(1, size * 0.02)) }
    private var t: Double { reduceMotion || !isWorking ? 0 : time }

    var body: some View {
        badge
            .frame(width: size * 0.36, height: size * 0.36)
            .position(x: size * 0.8, y: size * 0.8)
            .frame(width: size, height: size)
    }

    @ViewBuilder private var badge: some View {
        switch kind {
        case .research:
            // The magnifier sweeps in a small arc.
            ZStack {
                Circle().fill(kind.color).overlay(Circle().strokeBorder(palette.line, lineWidth: line))
                    .frame(width: size * 0.22, height: size * 0.22)
                Capsule(style: .circular).fill(kind.color).overlay(Capsule(style: .circular).strokeBorder(palette.line, lineWidth: line))
                    .frame(width: size * 0.07, height: size * 0.15)
                    .rotationEffect(.degrees(-45))
                    .offset(x: size * 0.1, y: size * 0.1)
            }
            .rotationEffect(.degrees(18 * sin(t * 2.2)), anchor: .topLeading)
        case .browser:
            // A window whose three dots load in sequence.
            VStack(spacing: 0) {
                HStack(spacing: size * 0.02) {
                    ForEach(0..<3, id: \.self) { index in
                        let active = isWorking && !reduceMotion && Int(t * 3) % 3 == index
                        Circle().fill(palette.line).frame(width: size * 0.03, height: size * 0.03).opacity(active ? 1 : 0.35)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, size * 0.04)
                .frame(height: size * 0.09)
                Rectangle().fill(palette.line).frame(height: line)
                Spacer(minLength: 0)
            }
            .frame(width: size * 0.32, height: size * 0.26)
            .background(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).fill(kind.color))
            .overlay(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).strokeBorder(palette.line, lineWidth: line))
            .scaleEffect(1 - 0.06 * CGFloat(max(0, sin(t * 2 * .pi / 2.6) - 0.9) * 10))
        case .writer:
            // The pencil scribbles.
            Image(systemName: "pencil")
                .font(LunoDS.bodyFont(size: size * 0.26, weight: .heavy))
                .foregroundStyle(palette.line)
                .padding(size * 0.03)
                .background(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).fill(kind.color))
                .overlay(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).strokeBorder(palette.line, lineWidth: line))
                .offset(x: size * 0.02 * CGFloat(sin(t * 14)), y: size * 0.015 * CGFloat(cos(t * 11)))
        case .coder:
            // The </> tile blinks as if typing.
            Text("</>")
                .font(LunoDS.headingFont(size: size * 0.14))
                .foregroundStyle(palette.line)
                .frame(width: size * 0.32, height: size * 0.22)
                .background(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).fill(kind.color))
                .overlay(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).strokeBorder(palette.line, lineWidth: line))
                .opacity(isWorking && !reduceMotion && (t * 4).truncatingRemainder(dividingBy: 1) < 0.2 ? 0.55 : 1)
        case .workflow:
            // Three nodes pulse one after another along their lines.
            let nodes = [CGPoint(x: 0.5, y: 0.15), CGPoint(x: 0.15, y: 0.8), CGPoint(x: 0.85, y: 0.8)]
            ZStack {
                Path { path in
                    path.move(to: CGPoint(x: nodes[0].x * size * 0.32, y: nodes[0].y * size * 0.32))
                    path.addLine(to: CGPoint(x: nodes[1].x * size * 0.32, y: nodes[1].y * size * 0.32))
                    path.move(to: CGPoint(x: nodes[0].x * size * 0.32, y: nodes[0].y * size * 0.32))
                    path.addLine(to: CGPoint(x: nodes[2].x * size * 0.32, y: nodes[2].y * size * 0.32))
                }
                .stroke(palette.line, lineWidth: line)
                ForEach(0..<3, id: \.self) { index in
                    let pulse = isWorking && !reduceMotion && Int(t * 2.5) % 3 == index
                    Circle().fill(kind.color).overlay(Circle().strokeBorder(palette.line, lineWidth: line))
                        .frame(width: size * (pulse ? 0.15 : 0.12), height: size * (pulse ? 0.15 : 0.12))
                        .position(x: nodes[index].x * size * 0.32, y: nodes[index].y * size * 0.32)
                }
            }
            .frame(width: size * 0.32, height: size * 0.32)
        case .operator:
            // A cursor arrow that taps.
            Image(systemName: "cursorarrow")
                .font(LunoDS.bodyFont(size: size * 0.24, weight: .heavy))
                .foregroundStyle(palette.line)
                .padding(size * 0.03)
                .background(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).fill(LunoDS.Colors.white))
                .overlay(RoundedRectangle(cornerRadius: size * 0.05, style: .continuous).strokeBorder(palette.line, lineWidth: line))
                .scaleEffect(isWorking && !reduceMotion && (t * 1.4).truncatingRemainder(dividingBy: 1) < 0.15 ? 0.85 : 1)
        }
    }
}

/// A subagent's moments on its job card and in the HUD.
enum SubagentPhase: String, CaseIterable, Sendable {
    case launching, working, needsYou, done, failed
}

/// A helper mascot with its badge, playing its phase.
struct SubagentMascotView: View {
    let kind: SubagentKind
    var phase: SubagentPhase = .working
    var size: CGFloat = 44
    var reason: String? = nil
    var frozenTime: Double? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    var body: some View {
        ZStack(alignment: .topTrailing) {
            LunoMascotView(state: mascotState, color: kind.color, size: size, badge: kind, frozenTime: frozenTime)
                // Launching: pops out with a bounce, like a little clone splitting off.
                .scaleEffect(appeared || reduceMotion ? (phase == .failed ? 0.94 : 1) : 0.4, anchor: .bottomLeading)
                .offset(y: phase == .failed ? size * 0.04 : 0)
                .saturation(phase == .failed ? 0.25 : 1)
            if phase == .done {
                LunoChip(title: "Done", systemImage: "checkmark", fill: LunoDS.Colors.researchGreen)
                    .scaleEffect(size < 40 ? 0.7 : 1)
                    .offset(x: size * 0.25, y: -size * 0.15)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else if phase == .failed {
                LunoChip(title: reason ?? "Failed", systemImage: "xmark", fill: LunoDS.Colors.errorRed)
                    .scaleEffect(size < 40 ? 0.7 : 1)
                    .offset(x: size * 0.25, y: -size * 0.15)
            }
        }
        .onAppear {
            withAnimation(reduceMotion ? LunoDS.Motion.reducedMotionFade : .spring(response: 0.42, dampingFraction: 0.5)) { appeared = true }
        }
        .animation(LunoDS.Motion.stateChange, value: phase)
        .accessibilityElement()
        .accessibilityLabel("\(kind.title) helper, \(phase.rawValue)")
    }

    private var mascotState: MascotState {
        switch phase {
        case .launching, .working: kind == .operator ? .operating : .idle
        case .needsYou: .needsYou
        case .done: .stepDone
        case .failed: .error
        }
    }
}
