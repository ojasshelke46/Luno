//
//  NotchHubTests.swift
//  LunoTests
//
//  Notch detection, display choice, hub sizing and the greeting.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct NotchHubTests {
    // A 14-inch MacBook Pro: 1512 x 982 points, 32 pt notch, 185 pt wide.
    let notched = NotchScreenInfo(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 32,
                                  auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                  auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 32)
    let external = NotchScreenInfo(frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), topInset: 0,
                                   auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 25)

    @Test func findsTheNotchBetweenTheMenuBarHalves() {
        let notch = NotchGeometry.notchRect(on: notched)
        #expect(notch == CGRect(x: 663.5, y: 950, width: 185, height: 32))
    }

    @Test func withoutANotchThePillSitsTopCentre() {
        let pill = NotchGeometry.notchRect(on: external)
        #expect(pill.midX == external.frame.midX && pill.maxY == external.frame.maxY && pill.height == 25)
    }

    @Test func prefersTheNotchedDisplayThenThePointer() {
        #expect(NotchGeometry.preferredScreenIndex([external, notched], pointer: CGPoint(x: 2000, y: 500)) == 1)
        let otherExternal = NotchScreenInfo(frame: CGRect(x: -1920, y: 0, width: 1920, height: 1080), topInset: 0,
                                            auxiliaryTopLeft: nil, auxiliaryTopRight: nil, menuBarHeight: 25)
        #expect(NotchGeometry.preferredScreenIndex([otherExternal, external], pointer: CGPoint(x: 2000, y: 500)) == 1)
        #expect(NotchGeometry.preferredScreenIndex([], pointer: .zero) == nil)
    }

    @Test func hubHangsFromTheNotchAndStaysOnScreen() {
        let notch = NotchGeometry.notchRect(on: notched)
        let frame = NotchGeometry.hangingWindowFrame(contentSize: CGSize(width: 760, height: 560), notch: notch, screen: notched)
        #expect(frame.midX == notch.midX && frame.maxY == notched.frame.maxY)
        #expect(frame.width == 760 + 2 * NotchGeometry.windowMargin && frame.height == 560 + NotchGeometry.windowMargin)
        let huge = NotchGeometry.clampedHubSize(CGSize(width: 5000, height: 5000), on: notched)
        #expect(huge.width < notched.frame.width && huge.height < notched.frame.height)
        #expect(NotchGeometry.clampedHubSize(CGSize(width: 10, height: 10), on: notched) == NotchGeometry.minimumHubSize)
        let collapsed = NotchGeometry.collapsedWindowFrame(notch: notch, screen: notched)
        #expect(collapsed.midX == notch.midX && collapsed.width == notch.width + 2 * NotchGeometry.statusWingWidth + 2 * NotchGeometry.windowMargin)
    }

    @Test func greetingFollowsTheHour() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        func at(_ hour: Int) -> Date { calendar.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: hour))! }
        #expect(NotchHubModel.greeting(at: at(8), calendar: calendar) == "Morning")
        #expect(NotchHubModel.greeting(at: at(14), calendar: calendar) == "Afternoon")
        #expect(NotchHubModel.greeting(at: at(21), calendar: calendar) == "Evening")
        #expect(NotchHubModel.greeting(at: at(2), calendar: calendar) == "Evening")
    }

    @Test func mascotSquishesOnlyWhenVisibleHelpersStart() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let manager = CompanionManager(
            sentRequests: SentRequestLog(directory: folder.appendingPathComponent("sent")),
            agents: AgentCenter(workspace: AgentWorkspace(root: folder.appendingPathComponent("jobs")))
        )
        let hub = NotchHubController(companionManager: manager)
        hub.model.isFocusOn = true

        let helpers = ["research", "writer", "coder", "browser", "workflow"].map { id in
            AgentCenter.Job(id: id, title: id, task: "Work in progress", folder: folder, startedAt: Date())
        }
        let burst = Array(helpers.prefix(3))
        var active = burst
        active[0].activity = "Reading results"
        let activity = active
        active[1].plan = [.init(text: "Outline", status: .completed)]
        let progress = active
        active[2].threadID = "thread"
        let metadata = active
        active[0].status = .needsYou
        let waiting = active
        active[0].status = .working
        let resumed = active
        var quiet = helpers[3]
        quiet.isQuiet = true
        var finished = active[0]
        finished.status = .finished

        let updates: [(String, [AgentCenter.Job], Int)] = [
            ("empty", [], 0),
            ("quiet launch", [quiet], 0),
            ("three visible launches together", burst, 1),
            ("same jobs again", burst, 1),
            ("activity", activity, 1),
            ("plan progress", progress, 1),
            ("thread metadata", metadata, 1),
            ("waiting for an answer", waiting, 1),
            ("resuming after an answer", resumed, 1),
            ("reordering", Array(resumed.reversed()), 1),
            ("quiet launch during a burst", resumed + [quiet], 1),
            ("another visible launch", resumed + [helpers[4]], 2),
            ("completion with three still running", [finished] + Array(resumed.dropFirst()) + [helpers[4]], 2),
            ("new helper at the same running count", Array(resumed.dropFirst()) + [helpers[3]], 3),
        ]
        for (event, jobs, expectedTrigger) in updates {
            hub.jobsChanged(jobs)
            #expect(hub.model.helperLaunchCount == expectedTrigger, "\(event)")
        }
    }
}
