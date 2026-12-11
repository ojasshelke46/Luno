//
//  InkTrail.swift
//  Luno
//
//  Explain Mode (12L): the red trail the pointer leaves while the talk keys
//  are held. A thin round stroke, smoothed through the sampled points, where
//  each point fades out 1.2 s after it was drawn. Only the newest part of a
//  gesture is ever fully red, like a marker that dries as it goes. The math
//  lives here so it can be tested; CircleInkView draws it.
//

import CoreGraphics
import Foundation

nonisolated enum InkTrail {
    /// A point is fully faded this long after it was drawn.
    static let fadeSeconds: TimeInterval = 1.2
    static let lineWidth: CGFloat = 4
    /// Curve points added between each pair of sampled points.
    static let samplesPerSegment = 6

    /// The opacity of a point drawn `age` seconds ago: 1 when new, 0 at `fadeSeconds`.
    /// Eased so the stroke stays strong for a moment, then dries quickly.
    static func opacity(age: TimeInterval) -> Double {
        guard age > 0 else { return 1 }
        let remaining = max(0, 1 - age / fadeSeconds)
        return remaining * remaining * (3 - 2 * remaining)
    }

    /// True while any part of a trail whose newest point was drawn at `newestTime` is visible.
    static func isVisible(newestTime: TimeInterval, now: TimeInterval) -> Bool {
        now - newestTime < fadeSeconds
    }

    /// A Catmull-Rom curve through `points` (uniform, endpoints repeated), so
    /// pointer samples taken every few milliseconds read as one smooth line.
    /// Returns the curve's points with the time of each, interpolated.
    static func smoothed(_ points: [CGPoint], times: [TimeInterval], samplesPerSegment: Int = samplesPerSegment)
        -> (points: [CGPoint], times: [TimeInterval]) {
        guard points.count > 2, times.count == points.count, samplesPerSegment > 1 else { return (points, times) }
        var curve: [CGPoint] = [points[0]]
        var curveTimes: [TimeInterval] = [times[0]]
        curve.reserveCapacity((points.count - 1) * samplesPerSegment + 1)
        for index in 0..<(points.count - 1) {
            let before = points[max(index - 1, 0)]
            let start = points[index]
            let end = points[index + 1]
            let after = points[min(index + 2, points.count - 1)]
            for step in 1...samplesPerSegment {
                let fraction = CGFloat(step) / CGFloat(samplesPerSegment)
                curve.append(catmullRom(before, start, end, after, fraction))
                curveTimes.append(times[index] + (times[index + 1] - times[index]) * Double(fraction))
            }
        }
        return (curve, curveTimes)
    }

    static func catmullRom(_ before: CGPoint, _ start: CGPoint, _ end: CGPoint, _ after: CGPoint, _ fraction: CGFloat) -> CGPoint {
        let squared = fraction * fraction
        let cubed = squared * fraction
        func axis(_ beforeValue: CGFloat, _ startValue: CGFloat, _ endValue: CGFloat, _ afterValue: CGFloat) -> CGFloat {
            0.5 * ((2 * startValue)
                   + (endValue - beforeValue) * fraction
                   + (2 * beforeValue - 5 * startValue + 4 * endValue - afterValue) * squared
                   + (3 * startValue - beforeValue - 3 * endValue + afterValue) * cubed)
        }
        return CGPoint(x: axis(before.x, start.x, end.x, after.x), y: axis(before.y, start.y, end.y, after.y))
    }

    /// The trail as runs of similar opacity, oldest first. Each run is drawn
    /// as one stroke in its own layer, so round joins inside a run never
    /// stack into darker dots. Faded points are left out. Neighbouring runs
    /// share their boundary point so the line has no gaps.
    struct Run: Equatable {
        var points: [CGPoint]
        var opacity: Double
    }

    static func runs(points: [CGPoint], times: [TimeInterval], now: TimeInterval, levels: Int = 10) -> [Run] {
        guard points.count > 1, times.count == points.count, levels > 0 else { return [] }
        func level(_ index: Int) -> Int {
            Int((opacity(age: now - times[index]) * Double(levels)).rounded(.up))
        }
        var runs: [Run] = []
        var current: [CGPoint] = []
        var currentLevel = -1
        for index in points.indices {
            let pointLevel = level(index)
            if pointLevel != currentLevel {
                if current.count > 1, currentLevel > 0 {
                    runs.append(Run(points: current, opacity: Double(currentLevel) / Double(levels)))
                }
                // The new run starts at the previous point, so the line stays joined.
                current = current.last.map { [$0] } ?? []
                currentLevel = pointLevel
            }
            current.append(points[index])
        }
        if current.count > 1, currentLevel > 0 {
            runs.append(Run(points: current, opacity: Double(currentLevel) / Double(levels)))
        }
        return runs
    }
}
