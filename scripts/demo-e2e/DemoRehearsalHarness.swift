//
//  DemoRehearsalHarness.swift
//  Runs the whole Demo Day script as a rehearsal outside the app: the real
//  director, conductor, stage window, diagram and audio engine (muted), live
//  steps replaced by fixtures, Terminal/Chrome/Preview left alone, and silent
//  stand-ins of each phrase's length instead of Sarvam audio (Sarvam needs
//  the signed-in app; it is never replaced by another voice). Writes the
//  rehearsal report to docs/demo/<name>.md.
//
//    scripts/test-demo-rehearsal.sh [report-name]
//

import AppKit

@main
struct DemoRehearsalHarness {
    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let name = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "rehearsal_harness"
        let onlyBeat = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : nil
        Task { @MainActor in
            await run(name: name, onlyBeat: onlyBeat)
            exit(0)
        }
        app.run()
    }

    @MainActor
    static func run(name: String, onlyBeat: String?) async {
        let director = DemoDirector()
        do { try director.reload() } catch {
            print("FAIL  couldn't load the demo: \(error.localizedDescription)")
            exit(1)
        }
        director.fixtureVoice = true
        director.appsEnabled = false
        if let folder = DemoPaths.folder { director.audio.preload(folder: folder) }
        director.audio.levels.master = 0
        _ = await director.prewarmWindows()
        let started = Date()
        director.start(mode: .rehearse, onlyBeat: onlyBeat)
        while director.isRunning { try? await Task.sleep(for: .milliseconds(250)) }
        let total = Date().timeIntervalSince(started)
        let url = director.writeRehearsalReport(total: total, name: "\(name).md", title: "Demo Day rehearsal (harness)")
        let profiler = DemoProfiler.shared
        print(String(format: "PASS  rehearsal ran in %.0f s · frames %d · hitches >16.7 ms %d, >33 ms %d, >50 ms %d",
                     total, profiler.frames, profiler.count(over: 16.7), profiler.count(over: 33), profiler.count(over: 50)))
        print("Report: \(url?.path ?? "not written")")
        try? await Task.sleep(for: .seconds(9))
    }
}
