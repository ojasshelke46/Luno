//
//  PerformanceMonitor.swift
//  Luno
//
//  Prompt 12H FIX 4: Luno's cost, against its budget, in the debug panel:
//  CPU under 10% while a browser task runs and under 2% idle, memory under
//  400 MB, each browser action under 800 ms. Samples every 2 s, and only
//  while the debug panel is open.
//

import AppKit
import Combine
import Darwin

nonisolated enum ProcessStats {
    /// User + system CPU seconds this process has used.
    static func cpuSeconds() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        return Double(usage.ru_utime.tv_sec + usage.ru_stime.tv_sec) + Double(usage.ru_utime.tv_usec + usage.ru_stime.tv_usec) / 1e6
    }

    /// The footprint Activity Monitor shows as "Memory", in MB.
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }
}

nonisolated struct PerformanceBudget: Equatable, Sendable {
    var workingCPU = 10.0
    var idleCPU = 2.0
    var memoryMB = 400.0
    var browserActionMilliseconds = 800

    struct Reading: Equatable, Sendable {
        var cpuPercent: Double
        var isWorking: Bool
        var memoryMB: Double
        var slowestBrowserAction: Int?
        var mainThreadWorstStallMilliseconds: Int
    }

    /// Which limits a reading breaks, in words for the panel.
    func overruns(_ reading: Reading) -> [String] {
        var problems: [String] = []
        let cpuLimit = reading.isWorking ? workingCPU : idleCPU
        if reading.cpuPercent > cpuLimit { problems.append(String(format: "CPU %.1f%% (limit %.0f%% %@)", reading.cpuPercent, cpuLimit, reading.isWorking ? "working" : "idle")) }
        if reading.memoryMB > memoryMB { problems.append(String(format: "memory %.0f MB (limit %.0f)", reading.memoryMB, memoryMB)) }
        if let slowest = reading.slowestBrowserAction, slowest > browserActionMilliseconds {
            problems.append("a browser action took \(slowest) ms (limit \(browserActionMilliseconds))")
        }
        return problems
    }
}

@MainActor
final class PerformanceMonitor: ObservableObject {
    @Published private(set) var reading: PerformanceBudget.Reading?
    let budget = PerformanceBudget()
    /// A computer task is running (CPU limit 10% instead of 2%).
    var isWorking: () -> Bool = { false }
    /// Recent browser command times (BrowserBridge).
    var browserActionTimes: () -> [Int] = { [] }
    private var timer: Timer?
    private var lastCPU = ProcessStats.cpuSeconds()
    private var lastWall = Date()
    private var stallProbe: Timer?
    private var lastBeat = Date()
    private var worstStall = 0.0

    var overruns: [String] { reading.map(budget.overruns) ?? [] }

    func start() {
        guard timer == nil else { return }
        lastCPU = ProcessStats.cpuSeconds()
        lastWall = Date()
        lastBeat = Date()
        worstStall = 0
        // How late a 100 ms beat fires is how long the main thread was busy.
        stallProbe = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.worstStall = max(self.worstStall, Date().timeIntervalSince(self.lastBeat) - 0.1)
                self.lastBeat = Date()
            }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.sample() }
        }
    }

    func stop() {
        timer?.invalidate(); timer = nil
        stallProbe?.invalidate(); stallProbe = nil
    }

    func sample() {
        let cpu = ProcessStats.cpuSeconds(), now = Date()
        let percent = (cpu - lastCPU) / max(now.timeIntervalSince(lastWall), 0.001) * 100
        lastCPU = cpu
        lastWall = now
        reading = PerformanceBudget.Reading(cpuPercent: percent, isWorking: isWorking(), memoryMB: ProcessStats.footprintMB(),
                                            slowestBrowserAction: browserActionTimes().max(),
                                            mainThreadWorstStallMilliseconds: Int(worstStall * 1000))
        worstStall = 0
    }
}
