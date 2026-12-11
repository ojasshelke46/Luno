//
//  LabelLayer.swift
//  Luno
//
//  Explain Mode (12L): handwritten labels beside the 3D object, each with a
//  leader line to the point it names. Anchors are projected from the scene
//  every frame; `LabelLayout` places the text outside the object on the
//  side its anchor is on, then pushes labels apart so none overlap and
//  keeps them inside the window.
//

import AppKit
import SwiftUI

nonisolated enum LabelLayout {
    struct Input: Equatable, Sendable {
        var id: String
        /// Where the leader line starts (view points, top-left origin).
        var anchor: CGPoint
        var size: CGSize
        var side: SceneSpec.Label.Side = .auto
    }

    struct Placed: Equatable, Sendable {
        var id: String
        var anchor: CGPoint
        /// The label's frame.
        var frame: CGRect
        /// Where the leader line meets the label.
        var attach: CGPoint
    }

    static let gap: CGFloat = 8
    static let reach: CGFloat = 56
    static let margin: CGFloat = 12

    /// Labels around an object centred at `centre`, inside `bounds`, never overlapping.
    static func solve(_ inputs: [Input], centre: CGPoint, bounds: CGRect) -> [Placed] {
        guard !inputs.isEmpty else { return [] }
        let inner = bounds.insetBy(dx: margin, dy: margin)
        var left: [Placed] = [], right: [Placed] = [], top: [Placed] = [], bottom: [Placed] = []
        for input in inputs {
            var side = input.side
            if side == .auto { side = input.anchor.x < centre.x ? .left : .right }
            let width = min(input.size.width, inner.width * 0.45), height = input.size.height
            var frame: CGRect
            switch side {
            case .left:
                frame = CGRect(x: input.anchor.x - reach - width, y: input.anchor.y - height / 2, width: width, height: height)
            case .right, .auto:
                frame = CGRect(x: input.anchor.x + reach, y: input.anchor.y - height / 2, width: width, height: height)
            case .top:
                frame = CGRect(x: input.anchor.x - width / 2, y: input.anchor.y - reach - height, width: width, height: height)
            case .bottom:
                frame = CGRect(x: input.anchor.x - width / 2, y: input.anchor.y + reach, width: width, height: height)
            }
            frame.origin.x = min(max(frame.minX, inner.minX), inner.maxX - frame.width)
            frame.origin.y = min(max(frame.minY, inner.minY), inner.maxY - frame.height)
            let placed = Placed(id: input.id, anchor: input.anchor, frame: frame, attach: .zero)
            switch side {
            case .left: left.append(placed)
            case .top: top.append(placed)
            case .bottom: bottom.append(placed)
            default: right.append(placed)
            }
        }
        var result = spreadVertically(left, within: inner) + spreadVertically(right, within: inner)
            + spreadHorizontally(top, within: inner) + spreadHorizontally(bottom, within: inner)
        // A last pass across sides: anything still overlapping moves down past the other.
        for index in result.indices {
            for other in result.indices where other < index && result[index].frame.intersects(result[other].frame.insetBy(dx: -gap / 2, dy: -gap / 2)) {
                result[index].frame.origin.y = result[other].frame.maxY + gap
                if result[index].frame.maxY > inner.maxY { result[index].frame.origin.y = max(inner.minY, result[other].frame.minY - gap - result[index].frame.height) }
            }
        }
        for index in result.indices { result[index].attach = attachPoint(result[index].frame, anchor: result[index].anchor) }
        return result
    }

    /// Stacks one side's labels in anchor order with a gap, then shifts the stack back inside.
    private static func spreadVertically(_ labels: [Placed], within inner: CGRect) -> [Placed] {
        var sorted = labels.sorted { $0.anchor.y < $1.anchor.y }
        for index in sorted.indices.dropFirst() {
            let previous = sorted[index - 1].frame
            if sorted[index].frame.minY < previous.maxY + gap { sorted[index].frame.origin.y = previous.maxY + gap }
        }
        if let last = sorted.last, last.frame.maxY > inner.maxY {
            let overflow = last.frame.maxY - inner.maxY
            for index in sorted.indices { sorted[index].frame.origin.y -= overflow }
            // Pushed past the top too: squeeze from the top down.
            for index in sorted.indices where index == 0 || sorted[index].frame.minY < sorted[index - 1].frame.maxY + gap {
                sorted[index].frame.origin.y = index == 0 ? max(sorted[index].frame.minY, inner.minY) : sorted[index - 1].frame.maxY + gap
            }
        }
        return sorted
    }

    private static func spreadHorizontally(_ labels: [Placed], within inner: CGRect) -> [Placed] {
        var sorted = labels.sorted { $0.anchor.x < $1.anchor.x }
        for index in sorted.indices.dropFirst() {
            let previous = sorted[index - 1].frame
            if sorted[index].frame.minX < previous.maxX + gap { sorted[index].frame.origin.x = previous.maxX + gap }
        }
        if let last = sorted.last, last.frame.maxX > inner.maxX {
            let overflow = last.frame.maxX - inner.maxX
            for index in sorted.indices { sorted[index].frame.origin.x = max(inner.minX, sorted[index].frame.minX - overflow) }
        }
        return sorted
    }

    /// The point on the label's edge nearest its anchor.
    static func attachPoint(_ frame: CGRect, anchor: CGPoint) -> CGPoint {
        if anchor.x < frame.minX { return CGPoint(x: frame.minX - 2, y: frame.midY) }
        if anchor.x > frame.maxX { return CGPoint(x: frame.maxX + 2, y: frame.midY) }
        return CGPoint(x: min(max(anchor.x, frame.minX), frame.maxX), y: anchor.y < frame.minY ? frame.minY - 2 : frame.maxY + 2)
    }

    static func overlaps(_ placed: [Placed]) -> Bool {
        for index in placed.indices {
            for other in placed.indices where other > index && placed[index].frame.intersects(placed[other].frame) { return true }
        }
        return false
    }
}

/// The handwritten face: a system font macOS ships (no bundled third-party asset).
enum ExplainLabelFont {
    static let size: CGFloat = 16
    static var nsFont: NSFont {
        NSFont(name: "Noteworthy-Bold", size: size) ?? NSFont(name: "ChalkboardSE-Bold", size: size) ?? .systemFont(ofSize: size, weight: .semibold)
    }
    static var font: Font { Font(nsFont) }

    static func size(of text: String) -> CGSize {
        let measured = (text as NSString).size(withAttributes: [.font: nsFont])
        return CGSize(width: ceil(measured.width) + 4, height: ceil(measured.height))
    }
}

@MainActor
final class LabelLayerModel: ObservableObject {
    struct Shown: Identifiable, Equatable {
        let id: String
        let text: String
        var placed: LabelLayout.Placed
    }
    @Published var labels: [Shown] = []
}

/// Leader lines and labels over the scene. Ignores the mouse.
struct LabelLayerView: View {
    @ObservedObject var model: LabelLayerModel

    var body: some View {
        ZStack(alignment: .topLeading) {
            Canvas { context, _ in
                for label in model.labels {
                    var line = Path()
                    line.move(to: label.placed.anchor)
                    line.addLine(to: label.placed.attach)
                    context.stroke(line, with: .color(LunoDS.Colors.ink.opacity(0.8)), style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                    let dot = CGRect(x: label.placed.anchor.x - 2.5, y: label.placed.anchor.y - 2.5, width: 5, height: 5)
                    context.fill(Path(ellipseIn: dot), with: .color(LunoDS.Colors.ink))
                }
            }
            ForEach(model.labels) { label in
                Text(label.text)
                    .font(ExplainLabelFont.font)
                    .foregroundStyle(LunoDS.Colors.ink)
                    .lineLimit(1)
                    .fixedSize()
                    .position(x: label.placed.frame.midX, y: label.placed.frame.midY)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .animation(.easeOut(duration: 0.25), value: model.labels.map(\.id))
        .allowsHitTesting(false)
    }
}
