//
//  LunoDSTests.swift
//  LunoTests
//
//  Token checks: text contrast on every ground and fill, the type scale and
//  the motion values the brief fixes.
//

import SwiftUI
import Testing
@testable import Luno

@MainActor
struct LunoDSTests {
    @Test func textPassesContrastOnBothGrounds() {
        for palette in [LunoPalette.light, .dark] {
            #expect(LunoContrast.ratio(palette.text, palette.background) >= 4.5)
            #expect(LunoContrast.ratio(palette.text, palette.surface) >= 4.5)
            #expect(LunoContrast.ratio(palette.secondaryText, palette.background) >= 4.5)
            #expect(LunoContrast.ratio(palette.secondaryText, palette.surface) >= 4.5)
        }
    }

    @Test func inkOnAccentFillsIsReadable() {
        let colors = LunoDS.Colors.self
        for fill in [colors.lunoYellow, colors.researchGreen, colors.writerPink, colors.coderCyan,
                     colors.workflowOrange, colors.lime, colors.errorRed] {
            #expect(LunoContrast.ratio(colors.onAccent, fill) >= 4.5)
        }
        // Purple carries semibold labels only (large-text threshold).
        #expect(LunoContrast.ratio(colors.onAccent, colors.browserPurple) >= 3)
    }

    @Test func tokensMatchTheBrief() {
        #expect(LunoDS.Border.small == 2.5 && LunoDS.Border.large == 3)
        #expect(LunoDS.Shadow.small == CGSize(width: 4, height: 5) && LunoDS.Shadow.large == CGSize(width: 6, height: 7))
        #expect(LunoDS.Radius.button == 12 && LunoDS.Radius.card == 18 && LunoDS.Radius.panel == 24)
        #expect([LunoDS.Spacing.xxs, .init(LunoDS.Spacing.xs), LunoDS.Spacing.sm, LunoDS.Spacing.md, LunoDS.Spacing.lg, LunoDS.Spacing.xl] == [4, 8, 12, 16, 24, 32])
        #expect(LunoDS.Motion.popInStartScale == 0.92 && LunoDS.Motion.popInStartRotation == 2 && LunoDS.Motion.popOutScale == 0.95)
        #expect(LunoDS.Motion.staggerStep == 0.04)
        #expect(Set(LunoDS.TextStyle.allCases.map(\.size)).count == LunoDS.TextStyle.allCases.count)
    }

    @Test func mascotBlinksBrieflyAndBlendsSmoothly() {
        // Open almost all the time; any blink is short.
        let samples = stride(from: 0.0, to: 30.0, by: 0.01).map { MascotPose.blinkOpenness(at: $0) }
        let closedFraction = Double(samples.filter { $0 < 0.9 }.count) / Double(samples.count)
        #expect(closedFraction > 0.005 && closedFraction < 0.05)
        var from = MascotPose(); from.scaleY = 1; from.eyeStyle = .pills
        var to = MascotPose(); to.scaleY = 1.2; to.eyeStyle = .happy
        let middle = MascotPose.blend(from, to, 0.25)
        #expect(abs(middle.scaleY - 1.05) < 0.0001 && middle.eyeStyle == .pills)
        #expect(MascotPose.blend(from, to, 0.75).eyeStyle == .happy)
    }

    @Test func statesHaveTheirFaces() {
        let error = MascotPose.pose(for: .error, time: 1, audioLevel: 0, direction: 0, reduceMotion: false)
        #expect(error.eyeStyle == .flat && error.grey > 0.5)
        #expect(MascotPose.pose(for: .sleeping, time: 1, audioLevel: 0, direction: 0, reduceMotion: false).eyeStyle == .closed)
        #expect(MascotPose.pose(for: .stepDone, time: 0.3, audioLevel: 0, direction: 0, reduceMotion: false).eyeStyle == .happy)
        let loud = MascotPose.pose(for: .speaking, time: 1, audioLevel: 1, direction: 0, reduceMotion: false)
        #expect(loud.scaleY > 1.05)
        // Reduce Motion: no loops (the same pose at any time).
        let first = MascotPose.pose(for: .idle, time: 0.5, audioLevel: 0, direction: 0, reduceMotion: true)
        let later = MascotPose.pose(for: .idle, time: 2.7, audioLevel: 0, direction: 0, reduceMotion: true)
        #expect(first.scaleY == later.scaleY && first.rotation == later.rotation)
    }

    @Test func jobsGetTheRightHelper() {
        #expect(SubagentKind.classify(task: "fix the bug in my python script") == .coder)
        #expect(SubagentKind.classify(task: "draft an email to my professor") == .writer)
        #expect(SubagentKind.classify(task: "compare 3 laptops under 80k") == .research)
        #expect(SubagentKind.classify(task: "anything", usedBrowser: true) == .browser)
        #expect(SubagentKind.classify(task: "summarise my unread gmail", isRoutine: true) == .workflow)
        #expect(SubagentKind.classify(task: "send Rahul a message", controlsMac: true) == .operator)
    }
}
