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
}
