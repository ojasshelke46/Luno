//
//  Explain2D.swift
//  Luno
//
//  Explain Mode (12L) slice L7: the visuals that aren't 3D. One board per
//  explanation holds what the beats have done so far (parts shown, parts
//  highlighted, arrows running, the current step); each visual draws it:
//
//  - diagram2d: parts as boxes at their positions (or on a circle or grid),
//    flows as arrows from box to box;
//  - math: the working, one step at a time, the current step highlighted;
//  - chart: bar, line or pie (Swift Charts), the category being spoken about
//    picked out;
//  - code: the lines with the running line highlighted and the variables;
//  - timeline: events down a line, revealed in order.
//
//  Beats move the board through `step` actions; when a reply has none, the
//  steps are spread over the beats so the last beat shows everything.
//

import Charts
import Combine
import SwiftUI

// MARK: Board state

@MainActor
final class Explain2DBoard: ObservableObject {
    private(set) var spec: SceneSpec
    private(set) var layout: Diagram2DLayout
    @Published private(set) var shown: Set<String>
    @Published private(set) var highlighted: Set<String> = []
    @Published private(set) var runningFlows: Set<String> = []
    /// The current step of a math, code, timeline or chart visual (-1: none yet).
    @Published private(set) var step = -1
    @Published private(set) var beatIndex = -1
    private var usesStepActions: Bool
    /// False while the reply is still streaming: the number of beats isn't known yet.
    private var beatCountKnown: Bool

    init(spec: SceneSpec, complete: Bool = true) {
        self.spec = spec
        layout = Diagram2DLayout.make(spec)
        shown = Set(spec.parts.filter { !$0.startsHidden }.map(\.id))
        usesStepActions = spec.beats.contains { $0.actions.contains { $0.kind == .step } }
        beatCountKnown = complete
    }

    /// The whole reply arrived: keep what's shown, take the final beats (and boxes, if they changed).
    func adopt(_ final: SceneSpec) {
        if final.parts.map(\.id) != spec.parts.map(\.id) || final.flows != spec.flows { layout = Diagram2DLayout.make(final) }
        spec = final
        usesStepActions = final.beats.contains { $0.actions.contains { $0.kind == .step } }
        beatCountKnown = true
    }

    /// How many steps this visual has.
    var stepCount: Int {
        switch spec.visual {
        case .math: spec.mathSteps.count
        case .code: spec.code?.steps.count ?? 0
        case .timeline: spec.timeline.count
        case .chart: spec.chart?.categories.count ?? 0
        case .model3d, .diagram2d: 0
        }
    }

    func perform(_ beat: SceneSpec.Beat, index: Int) {
        beatIndex = index
        if beat.actions.contains(where: { $0.kind == .step }) { usesStepActions = true }
        var newHighlights: Set<String> = []
        for action in beat.actions {
            switch action.kind {
            case .reveal, .label: shown.formUnion(action.targets)
            case .hide: shown.subtract(action.targets)
            case .highlight, .point, .cutaway:
                newHighlights.formUnion(action.targets)
                shown.formUnion(action.targets)
            case .flow: runningFlows.formUnion(action.targets)
            case .step: if let target = action.index { step = Self.clampedStep(target, count: stepCount) }
            case .camera: break
            }
        }
        if let focus = beat.focus { newHighlights.insert(focus) }
        highlighted = newHighlights
        if !usesStepActions, spec.visual != .chart {
            // Until the beats are all in, one step per beat; then spread so the last beat shows everything.
            step = beatCountKnown ? Self.spreadStep(beatIndex: index, beatCount: spec.beats.count, stepCount: stepCount)
                                  : Self.clampedStep(index, count: stepCount)
        }
    }

    /// The step a beat reaches when the reply gives no step actions: spread evenly, all shown by the last beat.
    nonisolated static func spreadStep(beatIndex: Int, beatCount: Int, stepCount: Int) -> Int {
        guard stepCount > 0, beatCount > 0 else { return -1 }
        let reached = Int((Double(beatIndex + 1) * Double(stepCount) / Double(beatCount)).rounded(.down)) - 1
        return min(max(reached, 0), stepCount - 1)
    }

    /// Step indexes are 0-based; a 1-based last step is accepted.
    nonisolated static func clampedStep(_ index: Int, count: Int) -> Int {
        guard count > 0 else { return -1 }
        return min(max(index, 0), count - 1)
    }

    /// Everything, as after the last beat (saved pictures).
    func showEverything() {
        shown = Set(spec.parts.map(\.id))
        step = stepCount - 1
        runningFlows = Set(spec.flows.map(\.id))
    }

    /// A copy at the end of beat `index`, for exported frames.
    func replayed(through index: Int) -> Explain2DBoard {
        let copy = Explain2DBoard(spec: spec)
        for (beatIndex, beat) in spec.beats.enumerated() where beatIndex <= index { copy.perform(beat, index: beatIndex) }
        return copy
    }
}

// MARK: Diagram layout

/// Boxes in unit space (0…1, top-left origin) and the arrows between them.
nonisolated struct Diagram2DLayout: Equatable, Sendable {
    struct Node: Equatable, Sendable {
        var id: String
        var title: String
        var colorHex: String
        var centre: CGPoint
    }

    struct Edge: Equatable, Sendable {
        var from: String
        var to: String
        var flowID: String?
        var colorHex: String?
        var label: String?
    }

    var nodes: [Node] = []
    var edges: [Edge] = []

    static let minimumGap: CGFloat = 0.14

    static func make(_ spec: SceneSpec) -> Diagram2DLayout {
        let names = Dictionary(spec.labels.map { ($0.part, $0.text) }, uniquingKeysWith: { first, _ in first })
        let parts = spec.parts
        guard !parts.isEmpty else { return Diagram2DLayout() }
        let colours = parts.map { spec.materials[$0.material]?.color ?? SceneSpec.defaultPalette[0] }
        let raw = parts.map { CGPoint(x: $0.transform.position.x, y: $0.transform.position.y) }
        let closesLoop = spec.flows.contains { flow in
            guard let first = flow.path.first, let last = flow.path.last, flow.path.count > 2 else { return false }
            return abs(first.x - last.x) + abs(first.y - last.y) < 0.05
        }
        var centres = normalised(raw)
        let positioned = centres != nil
        if centres == nil || overlaps(centres!) {
            centres = closesLoop || isCycle(spec) ? circle(parts.count) : grid(parts.count)
        }
        let nodes = parts.indices.map { index in
            Node(id: parts[index].id, title: names[parts[index].id] ?? parts[index].name, colorHex: colours[index], centre: centres![index])
        }
        var edges: [Edge] = []
        if positioned, let transform = normaliser(raw) {
            for flow in spec.flows {
                var previous: String?
                for point in flow.path {
                    let unit = transform(CGPoint(x: point.x, y: point.y))
                    guard let nearest = nodes.min(by: { distance($0.centre, unit) < distance($1.centre, unit) })?.id else { continue }
                    if let previous, previous != nearest, !edges.contains(where: { $0.from == previous && $0.to == nearest && $0.flowID == flow.id }) {
                        edges.append(Edge(from: previous, to: nearest, flowID: flow.id, colorHex: flow.color, label: flow.label))
                    }
                    previous = nearest
                }
            }
        }
        if edges.isEmpty, nodes.count > 1 {
            // A process in order; around the circle for a cycle.
            for index in 0..<(nodes.count - 1) { edges.append(Edge(from: nodes[index].id, to: nodes[index + 1].id)) }
            if closesLoop || isCycle(spec) { edges.append(Edge(from: nodes[nodes.count - 1].id, to: nodes[0].id)) }
            if let flow = spec.flows.first { for index in edges.indices { edges[index].flowID = flow.id; edges[index].colorHex = flow.color } }
        }
        return Diagram2DLayout(nodes: nodes, edges: edges)
    }

    static func isCycle(_ spec: SceneSpec) -> Bool {
        let text = ([spec.title] + spec.beats.map(\.say)).joined(separator: " ").lowercased()
        return ["cycle", "loop", "circular", "चक्र", "back to the start", "again and again"].contains { text.contains($0) }
    }

    static func distance(_ first: CGPoint, _ second: CGPoint) -> CGFloat { hypot(first.x - second.x, first.y - second.y) }

    /// Positions spread out enough to mean a layout, mapped into 0.12…0.88 (y flipped: up is up).
    static func normaliser(_ points: [CGPoint]) -> ((CGPoint) -> CGPoint)? {
        let xs = points.map(\.x), ys = points.map(\.y)
        guard let minX = xs.min(), let maxX = xs.max(), let minY = ys.min(), let maxY = ys.max() else { return nil }
        let spanX = maxX - minX, spanY = maxY - minY
        guard max(spanX, spanY) > 0.2 else { return nil }
        let inset: CGFloat = 0.12, usable = 1 - 2 * inset
        return { point in
            CGPoint(x: spanX < 0.01 ? 0.5 : inset + (point.x - minX) / spanX * usable,
                    y: spanY < 0.01 ? 0.5 : inset + (maxY - point.y) / spanY * usable)
        }
    }

    static func normalised(_ points: [CGPoint]) -> [CGPoint]? {
        guard points.count > 1, let transform = normaliser(points) else { return nil }
        return points.map(transform)
    }

    static func overlaps(_ points: [CGPoint]) -> Bool {
        for first in points.indices { for second in points.indices where second > first {
            if abs(points[first].x - points[second].x) < minimumGap * 1.3 && abs(points[first].y - points[second].y) < minimumGap * 0.6 { return true }
        } }
        return false
    }

    static func circle(_ count: Int) -> [CGPoint] {
        guard count > 1 else { return [CGPoint(x: 0.5, y: 0.5)] }
        return (0..<count).map { index in
            let angle = -Double.pi / 2 + Double(index) / Double(count) * 2 * .pi
            return CGPoint(x: 0.5 + 0.36 * cos(angle), y: 0.5 + 0.34 * sin(angle))
        }
    }

    /// Rows of up to four, read left to right and down.
    static func grid(_ count: Int) -> [CGPoint] {
        let columns = min(count, count <= 4 ? count : 3)
        let rows = Int(ceil(Double(count) / Double(max(columns, 1))))
        return (0..<count).map { index in
            let row = index / max(columns, 1), column = index % max(columns, 1)
            return CGPoint(x: (Double(column) + 0.5) / Double(columns), y: rows == 1 ? 0.5 : 0.15 + 0.7 * Double(row) / Double(rows - 1))
        }
    }
}

// MARK: Views

struct Explain2DView: View {
    @ObservedObject var board: Explain2DBoard
    /// A picture (saving, snapshots): no scroll views, which render blank off screen; the latest steps instead.
    var isStill = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch board.spec.visual {
            case .diagram2d, .model3d: DiagramBoardView(board: board)
            case .math: MathBoardView(board: board, isStill: isStill)
            case .chart: ChartBoardView(board: board)
            case .code: CodeBoardView(board: board, isStill: isStill)
            case .timeline: TimelineBoardView(board: board, isStill: isStill)
            }
        }
        .padding(.top, 56).padding(.bottom, 64).padding(.horizontal, LunoDS.Spacing.lg)
        .animation(reduceMotion ? nil : LunoDS.Motion.stateChange, value: board.step)
        .animation(reduceMotion ? nil : LunoDS.Motion.stateChange, value: board.shown)
        .animation(reduceMotion ? nil : LunoDS.Motion.stateChange, value: board.highlighted)
    }
}

private func explainColor(_ hex: String?) -> Color {
    Color(nsColor: LunoDS.Explain.color(hex: hex ?? ""))
}

/// The labels' handwritten face, for SwiftUI.
private func handwriting(_ size: CGFloat) -> Font {
    Font(LunoDS.Explain.handwriting(size: size))
}

private struct DiagramBoardView: View {
    @ObservedObject var board: Explain2DBoard
    static let nodeSize = CGSize(width: 150, height: 52)

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size
            let nodeSize = CGSize(width: min(Self.nodeSize.width, size.width / CGFloat(max(columns, 1)) - 16), height: Self.nodeSize.height)
            ZStack {
                ForEach(Array(board.layout.edges.enumerated()), id: \.offset) { _, edge in
                    if let from = node(edge.from), let to = node(edge.to), board.shown.contains(edge.from), board.shown.contains(edge.to) {
                        DiagramArrow(from: point(from.centre, size), to: point(to.centre, size), box: nodeSize,
                                     color: edge.colorHex.map { explainColor($0) } ?? LunoDS.Colors.ink,
                                     running: edge.flowID.map { board.runningFlows.contains($0) } ?? false)
                    }
                }
                ForEach(board.layout.nodes, id: \.id) { node in
                    if board.shown.contains(node.id) {
                        DiagramNodeView(title: node.title, color: explainColor(node.colorHex), highlighted: board.highlighted.contains(node.id))
                            .frame(width: nodeSize.width, height: nodeSize.height)
                            .position(point(node.centre, size))
                            .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
            }
        }
    }

    private var columns: Int {
        Set(board.layout.nodes.map { ($0.centre.x * 20).rounded() }).count
    }

    private func node(_ id: String) -> Diagram2DLayout.Node? { board.layout.nodes.first { $0.id == id } }
    private func point(_ unit: CGPoint, _ size: CGSize) -> CGPoint { CGPoint(x: unit.x * size.width, y: unit.y * size.height) }
}

private struct DiagramNodeView: View {
    let title: String
    let color: Color
    let highlighted: Bool

    var body: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            RoundedRectangle(cornerRadius: 3).fill(color).frame(width: 8)
            Text(title).font(handwriting(17)).foregroundStyle(LunoDS.Colors.ink)
                .lineLimit(2).minimumScaleFactor(0.7).multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, LunoDS.Spacing.xs).padding(.vertical, LunoDS.Spacing.xxs)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .lunoSurface(fill: highlighted ? LunoDS.Colors.lunoYellow : LunoDS.Colors.white, radius: LunoDS.Radius.small,
                     border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
        .scaleEffect(highlighted ? 1.05 : 1)
    }
}

/// A scroll view live; the given content as is in a still (scroll views render blank off screen).
private struct BoardScroller<Content: View>: View {
    let isStill: Bool
    let target: Int
    @ViewBuilder let content: () -> Content

    var body: some View {
        if isStill {
            content().frame(maxHeight: .infinity, alignment: .top).clipped()
        } else {
            ScrollViewReader { proxy in
                ScrollView { content() }
                    .onChange(of: target) { _, target in proxy.scrollTo(target, anchor: .center) }
            }
        }
    }
}

/// The items a still shows: the last `limit` reached so far.
private func stillRange(count: Int, reached: Int, limit: Int, isStill: Bool) -> ClosedRange<Int>? {
    guard count > 0 else { return nil }
    let last = min(max(reached, 0), count - 1)
    return (isStill ? max(0, last - limit + 1) : 0)...last
}

/// An arrow from box edge to box edge; dashes move along it while its flow runs.
private struct DiagramArrow: View {
    let from: CGPoint
    let to: CGPoint
    let box: CGSize
    let color: Color
    let running: Bool
    @State private var phase: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let start = Self.edgePoint(from: from, toward: to, box: box)
        let end = Self.edgePoint(from: to, toward: from, box: box)
        ZStack {
            Path { path in path.move(to: start); path.addLine(to: end) }
                .stroke(color, style: StrokeStyle(lineWidth: running ? 3 : 2, lineCap: .round, dash: running ? [10, 7] : [], dashPhase: phase))
            Path { path in
                let angle = atan2(end.y - start.y, end.x - start.x)
                let length: CGFloat = 12, spread: CGFloat = 0.45
                path.move(to: end)
                path.addLine(to: CGPoint(x: end.x - length * cos(angle - spread), y: end.y - length * sin(angle - spread)))
                path.addLine(to: CGPoint(x: end.x - length * cos(angle + spread), y: end.y - length * sin(angle + spread)))
                path.closeSubpath()
            }
            .fill(color)
        }
        .onAppear(perform: animate)
        .onChange(of: running) { _, _ in animate() }
    }

    private func animate() {
        guard running, !reduceMotion else { return }
        withAnimation(.linear(duration: 0.8).repeatForever(autoreverses: false)) { phase = -17 }
    }

    /// Where the line from `centre` toward `other` leaves a box of `box` size, plus a small gap.
    static func edgePoint(from centre: CGPoint, toward other: CGPoint, box: CGSize) -> CGPoint {
        let dx = other.x - centre.x, dy = other.y - centre.y
        guard dx != 0 || dy != 0 else { return centre }
        let halfWidth = box.width / 2 + 6, halfHeight = box.height / 2 + 6
        let scale = min(dx == 0 ? .infinity : halfWidth / abs(dx), dy == 0 ? .infinity : halfHeight / abs(dy))
        let clamped = min(scale, 0.49)
        return CGPoint(x: centre.x + dx * clamped, y: centre.y + dy * clamped)
    }
}

private struct MathBoardView: View {
    @ObservedObject var board: Explain2DBoard
    var isStill = false

    var body: some View {
        let range = stillRange(count: board.spec.mathSteps.count, reached: board.step, limit: 7, isStill: isStill)
        BoardScroller(isStill: isStill, target: board.step) {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    ForEach(Array(board.spec.mathSteps.enumerated()), id: \.offset) { index, step in
                        if range?.contains(index) == true {
                            HStack(alignment: .firstTextBaseline, spacing: LunoDS.Spacing.md) {
                                Text(step.expression).font(LunoDS.codeFont(size: 22)).foregroundStyle(LunoDS.Colors.ink)
                                    .fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: LunoDS.Spacing.sm)
                                Text(step.note).font(handwriting(16)).foregroundStyle(LunoDS.Colors.ink.opacity(0.7))
                                    .multilineTextAlignment(.trailing)
                            }
                            .padding(LunoDS.Spacing.sm)
                            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous)
                                .fill(index == board.step ? LunoDS.Colors.lunoYellow.opacity(0.55) : LunoDS.Colors.white.opacity(0.6)))
                            .id(index)
                            .transition(.opacity.combined(with: .move(edge: .bottom)))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct ChartBoardView: View {
    @ObservedObject var board: Explain2DBoard

    private struct Point: Identifiable {
        let id: String
        let category: String
        let series: String
        let value: Double
        let index: Int
    }

    private var points: [Point] {
        guard let chart = board.spec.chart else { return [] }
        return chart.series.flatMap { series in
            series.values.enumerated().map { index, value in
                let category = chart.categories.indices.contains(index) ? chart.categories[index] : "\(index + 1)"
                return Point(id: "\(series.name)|\(index)", category: category, series: series.name, value: value, index: index)
            }
        }
    }

    var body: some View {
        let chart = board.spec.chart ?? SceneSpec.Chart()
        let names = chart.series.map(\.name)
        let palette = names.indices.map { explainColor(SceneSpec.defaultPalette[$0 % SceneSpec.defaultPalette.count]) }
        Chart(points) { point in
            switch chart.kind {
            case .bar:
                BarMark(x: .value(chart.xLabel ?? "", point.category), y: .value(chart.yLabel ?? "", point.value))
                    .foregroundStyle(by: .value("Series", point.series))
                    .position(by: .value("Series", point.series))
                    .opacity(opacity(point.index))
            case .line:
                LineMark(x: .value(chart.xLabel ?? "", point.category), y: .value(chart.yLabel ?? "", point.value))
                    .foregroundStyle(by: .value("Series", point.series))
                PointMark(x: .value(chart.xLabel ?? "", point.category), y: .value(chart.yLabel ?? "", point.value))
                    .foregroundStyle(by: .value("Series", point.series))
                    .symbolSize(point.index == board.step ? 160 : 50)
            case .pie:
                SectorMark(angle: .value("Value", point.value), innerRadius: .ratio(0.45), angularInset: 1.5)
                    .foregroundStyle(by: .value("Category", point.category))
                    .opacity(opacity(point.index))
            }
        }
        .chartForegroundStyleScale(domain: chart.kind == .pie ? chart.categories : names,
                                   range: chart.kind == .pie ? chart.categories.indices.map { explainColor(SceneSpec.defaultPalette[$0 % SceneSpec.defaultPalette.count]) } : palette)
        .chartLegend(names.count > 1 || chart.kind == .pie ? .visible : .hidden)
        .font(LunoDS.bodyFont(size: 12))
    }

    private func opacity(_ index: Int) -> Double {
        board.step < 0 || index == board.step ? 1 : 0.35
    }
}

private struct CodeBoardView: View {
    @ObservedObject var board: Explain2DBoard
    var isStill = false

    private var currentStep: SceneSpec.CodeTrace.Step? {
        guard let steps = board.spec.code?.steps, steps.indices.contains(board.step) else { return nil }
        return steps[board.step]
    }

    var body: some View {
        let code = board.spec.code ?? SceneSpec.CodeTrace()
        HStack(alignment: .top, spacing: LunoDS.Spacing.md) {
            let current = (currentStep?.line ?? 1) - 1
            let range = isStill ? max(0, current - 9)...max(0, min(code.lines.count - 1, max(current - 9, 0) + 17)) : 0...max(code.lines.count - 1, 0)
            BoardScroller(isStill: isStill, target: currentStep?.line ?? 0) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(code.lines.enumerated()), id: \.offset) { index, line in
                            if range.contains(index) {
                            HStack(spacing: LunoDS.Spacing.sm) {
                                Text("\(index + 1)").font(LunoDS.codeFont(size: 12)).foregroundStyle(LunoDS.Colors.mutedGray).frame(width: 26, alignment: .trailing)
                                Text(line.isEmpty ? " " : line).font(LunoDS.codeFont(size: 14)).foregroundStyle(LunoDS.Colors.ink)
                                Spacer(minLength: 0)
                            }
                            .padding(.vertical, 2)
                            .background(currentStep?.line == index + 1 ? LunoDS.Colors.lunoYellow.opacity(0.6) : Color.clear)
                            .id(index + 1)
                            }
                        }
                    }
                    .padding(LunoDS.Spacing.sm)
            }
            .lunoSurface(fill: LunoDS.Colors.white, radius: LunoDS.Radius.small, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                if let step = currentStep {
                    Text(step.note).font(handwriting(17)).foregroundStyle(LunoDS.Colors.ink).fixedSize(horizontal: false, vertical: true)
                    if !step.variables.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(step.variables.keys.sorted(), id: \.self) { name in
                                HStack {
                                    Text(name).font(LunoDS.codeFont(size: 13)).foregroundStyle(LunoDS.Colors.mutedGray)
                                    Spacer()
                                    Text(step.variables[name] ?? "").font(LunoDS.codeFont(size: 13)).foregroundStyle(LunoDS.Colors.ink)
                                }
                            }
                        }
                        .padding(LunoDS.Spacing.sm)
                        .lunoSurface(fill: LunoDS.Colors.cream, radius: LunoDS.Radius.small, border: LunoDS.Border.small, shadow: .zero)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(width: 190)
        }
    }
}

private struct TimelineBoardView: View {
    @ObservedObject var board: Explain2DBoard
    var isStill = false

    var body: some View {
        let range = stillRange(count: board.spec.timeline.count, reached: board.step, limit: 6, isStill: isStill)
        BoardScroller(isStill: isStill, target: board.step) {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(board.spec.timeline.enumerated()), id: \.offset) { index, event in
                        if range?.contains(index) == true {
                            HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
                                Text(event.when).font(LunoDS.headingFont(size: 15)).foregroundStyle(LunoDS.Colors.ink).frame(width: 90, alignment: .trailing)
                                VStack(spacing: 0) {
                                    Circle().fill(index == board.step ? LunoDS.Colors.lunoYellow : LunoDS.Colors.white)
                                        .overlay(Circle().strokeBorder(LunoDS.Colors.ink, lineWidth: LunoDS.Border.small))
                                        .frame(width: 16, height: 16)
                                    Rectangle().fill(LunoDS.Colors.ink).frame(width: LunoDS.Border.small).frame(minHeight: 26)
                                }
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(event.title).font(handwriting(18)).foregroundStyle(LunoDS.Colors.ink)
                                    if !event.detail.isEmpty {
                                        Text(event.detail).lunoText(.caption).foregroundStyle(LunoDS.Colors.ink.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
                                    }
                                }
                                .padding(.bottom, LunoDS.Spacing.sm)
                                Spacer(minLength: 0)
                            }
                            .id(index)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
        }
    }
}
