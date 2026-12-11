//
//  DemoReports.swift
//  Luno
//
//  What a Demo Day rehearsal writes to docs/demo/rehearsal_<time>.md: each
//  beat's timeline (phrases, pauses, holds, gate waits, cues), its budget and
//  length, its hitches with their causes, any line that started before the
//  visual it talks about had settled, and any line that was cut off.
//

import Foundation

extension DemoDirector {
    /// The repo's docs/demo folder.
    static var reportFolder: URL? {
        DemoPaths.folder?.deletingLastPathComponent().appendingPathComponent("docs/demo", isDirectory: true)
    }

    @discardableResult
    func writeRehearsalReport(total: Double, name: String? = nil, title: String = "Demo Day rehearsal") -> URL? {
        guard let folder = Self.reportFolder else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let url = folder.appendingPathComponent(name ?? "rehearsal_\(formatter.string(from: Date())).md")
        try? rehearsalMarkdown(total: total, title: title).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func rehearsalMarkdown(total: Double, title: String) -> String {
        let profiler = DemoProfiler.shared
        var out = "# \(title)\n\n"
        out += "- When: \(ISO8601DateFormatter().string(from: Date()))\n"
        out += "- Mode: \(mode.rawValue)\(fixtureVoice ? " (silent stand-ins of each phrase's length instead of Sarvam audio)" : "")\n"
        out += String(format: "- Total: %@ (target %@)\n", DemoTimerBadge.clock(total), DemoTimerBadge.clock(script?.targetTotalSeconds ?? 0))
        out += "- Frames: \(profiler.frames). Hitches over 16.7 ms: \(profiler.count(over: 16.7)), over 33 ms: \(profiler.count(over: 33)), over 50 ms: \(profiler.count(over: 50))\n\n"

        out += "## Beats\n\n| Beat | Length | Budget | Hitches >16.7 / >50 ms | Errors |\n|---|---|---|---|---|\n"
        for record in records {
            let budget = timelines.first { $0.beat == record.id }?.budget ?? 0
            out += String(format: "| %@ | %.1f s | %.1f s | %d / %d | %@ |\n", record.id, record.end - record.start, budget,
                          profiler.count(over: 16.7, beat: record.id), profiler.count(over: 50, beat: record.id),
                          record.errors.isEmpty ? "" : record.errors.joined(separator: "; ").replacingOccurrences(of: "|", with: "/"))
        }

        let overlaps = timelines.flatMap { timeline in timeline.events.filter { $0.kind == .overlap }.map { (timeline.beat, $0) } }
        let cuts = timelines.flatMap { timeline in timeline.events.filter { $0.kind == .cutOff }.map { (timeline.beat, $0) } }
        out += "\n## Lines that started before their visual settled\n\n"
        out += overlaps.isEmpty ? "None.\n" : overlaps.map { "- \($0.0) at \(String(format: "%.1f", $0.1.at)) s: \($0.1.label)" }.joined(separator: "\n") + "\n"
        out += "\n## Lines cut off\n\n"
        out += cuts.isEmpty ? "None.\n" : cuts.map { "- \($0.0) at \(String(format: "%.1f", $0.1.at)) s: \($0.1.label)" }.joined(separator: "\n") + "\n"

        out += "\n## Hitches\n\n" + hitchMarkdown()

        out += "\n## Timeline\n"
        for timeline in timelines {
            out += "\n### \(timeline.beat) (budget \(String(format: "%.1f", timeline.budget)) s)\n\n| t (s) | What | Detail |\n|---|---|---|\n"
            for event in timeline.events {
                out += String(format: "| %.2f | %@ | %@ |\n", event.at, event.kind.rawValue,
                              event.label.replacingOccurrences(of: "|", with: "/").replacingOccurrences(of: "\n", with: " "))
            }
        }
        return out
    }

    /// Hitches per beat, the worst ten with what was running, and the top causes.
    func hitchMarkdown() -> String {
        let profiler = DemoProfiler.shared
        var out = "| Beat | >16.7 ms | >33 ms | >50 ms |\n|---|---|---|---|\n"
        for record in records {
            out += "| \(record.id) | \(profiler.count(over: 16.7, beat: record.id)) | \(profiler.count(over: 33, beat: record.id)) | \(profiler.count(over: 50, beat: record.id)) |\n"
        }
        out += "\n**Worst 10**\n\n| t (s) | ms | Beat | Steps running | Main-thread work |\n|---|---|---|---|---|\n"
        for hitch in profiler.hitches.sorted(by: { $0.milliseconds > $1.milliseconds }).prefix(10) {
            out += String(format: "| %.1f | %.0f | %@ | %@ | %@ |\n", hitch.at, hitch.milliseconds, hitch.beat,
                          hitch.steps.joined(separator: ", "), hitch.causes.joined(separator: ", "))
        }
        out += "\n**Top causes**\n\n| Cause | Hitches | Worst ms |\n|---|---|---|\n"
        for cause in profiler.topCauses() { out += String(format: "| %@ | %d | %.0f |\n", cause.cause, cause.count, cause.worst) }
        return out
    }
}
