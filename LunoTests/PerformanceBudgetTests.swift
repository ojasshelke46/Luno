//
//  PerformanceBudgetTests.swift
//  LunoTests
//
//  Prompt 12H FIX 4: the budget the debug panel checks: CPU under 10% with a
//  task running and under 2% idle, memory under 400 MB, browser actions under 800 ms.
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct PerformanceBudgetTests {
    @Test func readingsAreJudgedAgainstTheBudget() {
        let budget = PerformanceBudget()
        let fine = PerformanceBudget.Reading(cpuPercent: 4, isWorking: true, memoryMB: 180, slowestBrowserAction: 420, mainThreadWorstStallMilliseconds: 8)
        #expect(budget.overruns(fine).isEmpty)
        var idle = fine
        idle.isWorking = false
        #expect(budget.overruns(idle).first?.contains("limit 2% idle") == true, "4% is fine while working, too much idle")
        let bad = PerformanceBudget.Reading(cpuPercent: 13.3, isWorking: true, memoryMB: 512, slowestBrowserAction: 1200, mainThreadWorstStallMilliseconds: 292)
        #expect(budget.overruns(bad).count == 3)
    }

    @Test func processStatsAreReal() {
        #expect(ProcessStats.footprintMB() > 1)
        let start = ProcessStats.cpuSeconds()
        var x = 0.0
        for index in 0..<2_000_000 { x += sin(Double(index)) }
        #expect(ProcessStats.cpuSeconds() > start || x == 0)
    }

    @Test func previewsRefreshEveryFiveSeconds() {
        #expect(GhostCursorController.previewRefresh == .seconds(5))
    }
}
