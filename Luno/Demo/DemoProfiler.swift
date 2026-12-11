//
//  DemoProfiler.swift
//  Luno
//
//  Finds Demo Day's stutters. A display link on the stage window times every
//  frame; a frame that takes longer than 16.7 ms (and 33, 50) is a hitch,
//  noted with the beat and the cue steps running then. Main-thread work that
//  could cause one (screen text, AppleScript, window creation, audio buffers,
//  JSON) is wrapped in named intervals, also emitted as os_signposts for
//  Instruments, so each hitch names its likely cause.
//

import AppKit
import os
import QuartzCore

@MainActor
final class DemoProfiler: NSObject {
    static let shared = DemoProfiler()
    private static let signposter = OSSignposter(subsystem: "in.luno.app", category: "demo")

    struct Hitch: Sendable {
        var at: Double
        var milliseconds: Double
        var beat: String
        var steps: [String]
        var causes: [String]
    }

    struct Interval: Sendable {
        var name: String
        var start: Double
        var end: Double
    }

    private(set) var hitches: [Hitch] = []
    private(set) var frames = 0
    private(set) var intervals: [Interval] = []
    var beat = ""
    private var activeSteps: [String: Int] = [:]
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var started: Double = 0
    private var isRunning = false

    private func now() -> Double { ProcessInfo.processInfo.systemUptime }
    var elapsed: Double { now() - started }

    /// Starts timing frames on `view`'s display (asking for up to 120 Hz on ProMotion screens).
    func start(on view: NSView) {
        stop()
        hitches = []
        intervals = []
        frames = 0
        lastTimestamp = 0
        started = now()
        isRunning = true
        let link = view.displayLink(target: self, selector: #selector(frame(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    func stop() {
        link?.invalidate()
        link = nil
        isRunning = false
    }

    @objc private func frame(_ link: CADisplayLink) {
        frames += 1
        defer { lastTimestamp = link.timestamp }
        guard lastTimestamp > 0 else { return }
        let milliseconds = (link.timestamp - lastTimestamp) * 1000
        guard milliseconds > 16.7 + 1 else { return }
        let at = elapsed
        let windowStart = at - milliseconds / 1000 - 0.05
        let causes = intervals.filter { $0.end >= windowStart && $0.start <= at }.map { String(format: "%@ %.0f ms", $0.name, ($0.end - $0.start) * 1000) }
        hitches.append(Hitch(at: at, milliseconds: milliseconds, beat: beat,
                             steps: activeSteps.filter { $0.value > 0 }.map(\.key).sorted(), causes: causes))
    }

    // MARK: What's running

    func stepBegan(_ step: String) { activeSteps[step, default: 0] += 1 }
    func stepEnded(_ step: String) { activeSteps[step, default: 1] -= 1 }

    /// Times synchronous main-thread work (and marks it for Instruments).
    func measure<T>(_ name: StaticString, _ work: () throws -> T) rethrows -> T {
        let state = Self.signposter.beginInterval(name)
        let begin = now()
        defer {
            Self.signposter.endInterval(name, state)
            if isRunning { record(String(describing: name), begin, now()) }
        }
        return try work()
    }

    func record(_ name: String, _ begin: Double, _ end: Double) {
        guard isRunning else { return }
        intervals.append(Interval(name: name, start: begin - started, end: end - started))
        if intervals.count > 4_000 { intervals.removeFirst(1_000) }
    }

    // MARK: Summary

    func count(over milliseconds: Double, beat: String? = nil) -> Int {
        hitches.filter { $0.milliseconds > milliseconds && (beat == nil || $0.beat == beat) }.count
    }

    /// The top causes: a named interval, else the steps running, else "SwiftUI/AppKit (unattributed)".
    func topCauses(_ limit: Int = 5) -> [(cause: String, count: Int, worst: Double)] {
        var table: [String: (count: Int, worst: Double)] = [:]
        for hitch in hitches {
            let cause = hitch.causes.first.map { String($0.split(separator: " ").first ?? "") }
                ?? (hitch.steps.isEmpty ? "SwiftUI/AppKit (unattributed)" : "during " + hitch.steps.joined(separator: "+"))
            let entry = table[cause, default: (0, 0)]
            table[cause] = (entry.count + 1, max(entry.worst, hitch.milliseconds))
        }
        let rows: [(cause: String, count: Int, worst: Double)] = table.map { (cause: $0.key, count: $0.value.count, worst: $0.value.worst) }
        return Array(rows.sorted { $0.count > $1.count }.prefix(limit))
    }
}
