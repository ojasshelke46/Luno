//
//  ExplainScreenMarks.swift
//  Luno
//
//  Explain Mode (12L): the mark on the user's real screen that says "this
//  one". The spec names a kind (outline, target, arrow, underline, label)
//  and a box in screenshot pixels; this turns it into drawing instructions
//  the existing drawing layer animates (about 400 ms), keeps above other
//  windows and moves with the window underneath (`DrawingAnchors`).
//
//  An outline is hand drawn: a loop a little bigger than the box that
//  wobbles and overshoots its start, as a pen would. A target is a spiral
//  closing in on the point. Pure geometry, so it's tested without a screen.
//

import CoreGraphics
import Foundation

nonisolated enum ExplainScreenMarks {
    /// Pixels kept between the mark and the screenshot's edge.
    static let edgeInset: CGFloat = 4

    /// A hand-drawn loop around `rect`: a little more than one turn, its radius wobbling.
    static func outline(around rect: CGRect, seed: UInt64, samples: Int = 84) -> [CGPoint] {
        var random = SplitMix(seed: seed)
        let centre = CGPoint(x: rect.midX, y: rect.midY)
        // An ellipse through the box's corners (half-size × √2), a little bigger, so even the
        // wobble's inward swing never cuts a corner of the thing it marks.
        let radiusX = rect.width / 2 * 2.0.squareRoot() * 1.08 + 8, radiusY = rect.height / 2 * 2.0.squareRoot() * 1.08 + 8
        let wobblePhase = random.unit() * 2 * .pi, ripplePhase = random.unit() * 2 * .pi
        // Start at the upper left, as most people do, and go round clockwise on screen.
        let startAngle = -2.4 + (random.unit() - 0.5) * 0.4
        let sweep = 2 * Double.pi * (1.1 + random.unit() * 0.06)
        return (0...samples).map { index in
            let progress = Double(index) / Double(samples)
            let angle = startAngle + sweep * progress
            // Slow wobble plus a faster ripple; the end drifts outwards so the overshoot doesn't retrace the start.
            let scale = 1 + 0.04 * sin(2 * angle + wobblePhase) + 0.015 * sin(3 * angle + ripplePhase) + 0.07 * max(0, progress - 0.85) / 0.15
            return CGPoint(x: centre.x + radiusX * scale * cos(angle), y: centre.y + radiusY * scale * sin(angle))
        }
    }

    /// A spiral from outside the point into it: "right here".
    static func spiral(at centre: CGPoint, radius: CGFloat, turns: Double = 2.2, samples: Int = 96) -> [CGPoint] {
        (0...samples).map { index in
            let progress = Double(index) / Double(samples)
            let angle = -Double.pi / 2 + turns * 2 * .pi * progress
            let distance = radius * pow(1 - progress, 0.85)
            return CGPoint(x: centre.x + distance * cos(angle), y: centre.y + distance * sin(angle))
        }
    }

    /// The box the mark is about: the spec's box if valid, else the fallback (the inked or pointed region).
    static func box(for mark: SceneSpec.ScreenMark, fallback: CGRect?, imageSize: CGSize) -> CGRect? {
        let bounds = CGRect(origin: .zero, size: imageSize)
        if let values = mark.box, values.count == 4 {
            let rect = CGRect(x: values[0], y: values[1], width: values[2] - values[0], height: values[3] - values[1]).intersection(bounds)
            if !rect.isNull, rect.width >= 2, rect.height >= 2 { return rect }
        }
        guard let fallback else { return nil }
        let rect = fallback.intersection(bounds)
        return rect.isNull || rect.isEmpty ? nil : rect
    }

    /// Drawing instructions for a spec mark (pixels of the screenshot `screenNumber`).
    @MainActor static func instructions(for mark: SceneSpec.ScreenMark, fallback: CGRect?, imageSize: CGSize, seed: UInt64 = 7) -> [DrawingInstruction] {
        guard let box = box(for: mark, fallback: fallback, imageSize: imageSize) else { return [] }
        let inner = CGRect(origin: .zero, size: imageSize).insetBy(dx: edgeInset, dy: edgeInset)
        func clamp(_ point: CGPoint) -> CGPoint {
            CGPoint(x: min(max(point.x, inner.minX), inner.maxX), y: min(max(point.y, inner.minY), inner.maxY))
        }
        let screen = mark.screen
        var result: [DrawingInstruction] = []
        func path(_ points: [CGPoint]) -> DrawingInstruction {
            let clamped = points.map(clamp)
            var instruction = DrawingInstruction(kind: .path, screenNumber: screen, start: clamped.first ?? box.origin, end: clamped.last ?? box.origin)
            instruction.points = clamped
            instruction.ink = .red
            instruction.target = mark.text
            return instruction
        }
        switch mark.kind {
        case .outline:
            result.append(path(outline(around: box, seed: seed)))
        case .target:
            let radius = min(max(max(box.width, box.height) * 0.6, 22), 56)
            result.append(path(spiral(at: CGPoint(x: box.midX, y: box.midY), radius: radius)))
        case .arrow:
            // From open space towards the middle of the screen, ending just short of the box.
            let middle = CGPoint(x: imageSize.width / 2, y: imageSize.height / 2)
            var dx = middle.x - box.midX, dy = middle.y - box.midY
            let length = max(hypot(dx, dy), 1)
            (dx, dy) = length < 40 ? (-0.7, -0.7) : (dx / length, dy / length)
            let edge = edgePoint(of: box, towards: CGVector(dx: dx, dy: dy))
            let tip = CGPoint(x: edge.x + dx * 8, y: edge.y + dy * 8)
            let tail = clamp(CGPoint(x: tip.x + dx * 140, y: tip.y + dy * 140))
            var arrow = DrawingInstruction(kind: .arrow, screenNumber: screen, start: tail, end: clamp(tip))
            arrow.ink = .red
            arrow.target = mark.text
            result.append(arrow)
        case .underline:
            let y = min(box.maxY + 6, inner.maxY)
            var underline = DrawingInstruction(kind: .underline, screenNumber: screen, start: clamp(CGPoint(x: box.minX, y: y)), end: clamp(CGPoint(x: box.maxX, y: y)))
            underline.ink = .red
            underline.target = mark.text
            result.append(underline)
        case .label:
            break
        }
        let text = mark.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !text.isEmpty && (mark.kind == .label || mark.kind == .outline || mark.kind == .target) {
            // Above and to the right of the box, its pointer touching the box's top edge.
            let spot = clamp(CGPoint(x: box.maxX + 14, y: box.minY - 34))
            var label = DrawingInstruction(kind: .label, screenNumber: screen, start: spot, end: spot, label: String(text.prefix(40)))
            label.pointer = clamp(CGPoint(x: min(box.maxX, box.midX + box.width * 0.3), y: box.minY))
            label.ink = .red
            result.append(label)
        }
        return result
    }

    /// Where a ray from the box's centre in `direction` leaves the box.
    static func edgePoint(of box: CGRect, towards direction: CGVector) -> CGPoint {
        let halfWidth = box.width / 2, halfHeight = box.height / 2
        let scaleX = direction.dx == 0 ? CGFloat.greatestFiniteMagnitude : halfWidth / abs(direction.dx)
        let scaleY = direction.dy == 0 ? CGFloat.greatestFiniteMagnitude : halfHeight / abs(direction.dy)
        let scale = min(scaleX, scaleY)
        return CGPoint(x: box.midX + direction.dx * scale, y: box.midY + direction.dy * scale)
    }

    /// Where the ghost pointer goes for a mark (pixels).
    static func pointerSpot(for mark: SceneSpec.ScreenMark, fallback: CGRect?, imageSize: CGSize) -> CGPoint? {
        box(for: mark, fallback: fallback, imageSize: imageSize).map { CGPoint(x: $0.midX, y: $0.midY) }
    }
}

/// A tiny seeded generator, so a mark looks the same when it's redrawn.
nonisolated struct SplitMix {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}
