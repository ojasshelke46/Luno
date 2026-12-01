//
//  CrashRecovery.swift
//  Luno
//
//  If Luno itself dies, it comes back: each run leaves a marker named after
//  its process, removed on a clean quit. A small shell watchdog, outside
//  Luno, reopens the app when Luno's process is gone and its marker is still
//  there. The next launch finds the stale marker, says "Luno restarted after
//  a problem" and reopens the latest chat.
//
//  Never under a debugger: stopping a run in Xcode is not a crash. A second
//  crash within a minute of a crash relaunch is not relaunched again, so a
//  crash on launch can't loop.
//

import AppKit
import Darwin

nonisolated struct RunMarker: Codable, Equatable, Sendable {
    var pid: Int32
    var startedAt: Date
    var underDebugger: Bool
    /// This run was itself the relaunch after a crash.
    var afterCrash: Bool
}

nonisolated enum CrashRecovery {
    static let relaunchCooldown: TimeInterval = 60

    struct LaunchDecision: Equatable {
        /// A previous run ended without quitting cleanly: tell the user.
        var previousRunCrashed: Bool
        /// Arm the watchdog for this run.
        var armWatchdog: Bool
    }

    /// `stale`: markers left by runs whose processes are gone.
    static func decide(stale: [RunMarker], now: Date, underDebugger: Bool) -> LaunchDecision {
        let crashes = stale.filter { !$0.underDebugger }
        let crashed = !crashes.isEmpty
        // A relaunch that crashed again quickly: stay down until the user opens Luno.
        let crashLoop = crashes.contains { $0.afterCrash && now.timeIntervalSince($0.startedAt) < relaunchCooldown }
        return LaunchDecision(previousRunCrashed: crashed, armWatchdog: !underDebugger && !crashLoop)
    }

    /// Waits for `pid` to exit, then reopens the app if its marker is still there.
    static func watchdogScript(pid: Int32, markerPath: String, appPath: String, pollSeconds: Double = 2) -> String {
        watchdogScript(pid: pid, markerPath: markerPath, relaunch: "/usr/bin/open \(shellQuoted(appPath))", pollSeconds: pollSeconds)
    }

    /// Tests pass their own relaunch command.
    static func watchdogScript(pid: Int32, markerPath: String, relaunch: String, pollSeconds: Double = 2) -> String {
        let marker = shellQuoted(markerPath)
        return "while /bin/kill -0 \(pid) 2>/dev/null; do /bin/sleep \(pollSeconds); done; if [ -f \(marker) ]; then \(relaunch); fi"
    }

    static func shellQuoted(_ text: String) -> String { "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    static func isAlive(_ pid: Int32) -> Bool { kill(pid, 0) == 0 || errno == EPERM }

    /// Whether a debugger (Xcode) is attached to this process.
    static var isDebuggerAttached: Bool {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return false }
        return (info.kp_proc.p_flag & P_TRACED) != 0
    }
}

/// Owns this run's marker and watchdog.
@MainActor
final class CrashRecoveryController {
    let folder: URL
    private let pid = getpid()
    private var watchdog: Process?
    private(set) var decision = CrashRecovery.LaunchDecision(previousRunCrashed: false, armWatchdog: false)

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("Luno/Running", isDirectory: true)) {
        self.folder = folder
    }

    private var markerURL: URL { folder.appendingPathComponent("\(pid).json") }

    /// Reads what earlier runs left, writes this run's marker and arms the watchdog.
    @discardableResult
    func launch(appPath: String = Bundle.main.bundlePath, underDebugger: Bool = CrashRecovery.isDebuggerAttached,
                isAlive: (Int32) -> Bool = CrashRecovery.isAlive) -> CrashRecovery.LaunchDecision {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var stale: [RunMarker] = []
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        for file in files where file.pathExtension == "json" {
            guard let data = try? Data(contentsOf: file), let marker = try? JSONDecoder().decode(RunMarker.self, from: data) else {
                try? FileManager.default.removeItem(at: file); continue
            }
            if marker.pid == pid || isAlive(marker.pid) { continue }
            stale.append(marker)
            try? FileManager.default.removeItem(at: file)
        }
        decision = CrashRecovery.decide(stale: stale, now: Date(), underDebugger: underDebugger)
        let marker = RunMarker(pid: pid, startedAt: Date(), underDebugger: underDebugger, afterCrash: decision.previousRunCrashed)
        try? JSONEncoder().encode(marker).write(to: markerURL, options: .atomic)
        if decision.armWatchdog { armWatchdog(appPath: appPath) }
        if decision.previousRunCrashed { LunoLog.note(LunoLog.controller, "recovery", "the previous run ended unexpectedly") }
        return decision
    }

    private func armWatchdog(appPath: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", CrashRecovery.watchdogScript(pid: pid, markerPath: markerURL.path, appPath: appPath)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run(); watchdog = process } catch { watchdog = nil }
    }

    /// A clean quit: no marker, no watchdog, no relaunch.
    func terminate() {
        try? FileManager.default.removeItem(at: markerURL)
        if let watchdog, watchdog.isRunning { watchdog.terminate() }
        watchdog = nil
    }
}
