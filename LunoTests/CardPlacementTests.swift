//
//  CardPlacementTests.swift
//  LunoTests
//
//  Answer cards move where the user drags them, stay grabbable when dropped
//  half off a display, and reopen at the spot the user chose.
//

import AppKit
import Testing
@testable import Luno

@MainActor
struct CardPlacementTests {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 944)
    let external = CGRect(x: 1512, y: 0, width: 1920, height: 1055)

    @Test func dragFollowsTheMouse() {
        let moved = CardPlacement.dragged(origin: CGPoint(x: 1100, y: 100), from: CGPoint(x: 1200, y: 400), to: CGPoint(x: 300, y: 650))
        #expect(moved == CGPoint(x: 200, y: 350))
    }

    @Test func aDropAnywhereOnADisplayStays() {
        let corner = CGRect(x: 8, y: 600, width: 392, height: 330)
        #expect(CardPlacement.keepReachable(corner, screens: [laptop, external]) == corner)
        // Across the seam between two displays is fine too.
        let straddling = CGRect(x: 1400, y: 300, width: 392, height: 330)
        #expect(CardPlacement.keepReachable(straddling, screens: [laptop, external]) == straddling)
        // Mostly off the bottom is fine while the title is reachable.
        let low = CGRect(x: 400, y: -250, width: 392, height: 330)
        #expect(CardPlacement.keepReachable(low, screens: [laptop]) == low)
    }

    @Test func aCardWhoseTitleLeftEveryDisplayComesBack() {
        let aboveTheTop = CGRect(x: 500, y: 900, width: 392, height: 330)
        let back = CardPlacement.keepReachable(aboveTheTop, screens: [laptop])
        #expect(back.maxY == laptop.maxY && back.minX == 500 && back.size == aboveTheTop.size)
        let offTheLeft = CGRect(x: -380, y: 200, width: 392, height: 330)
        #expect(CardPlacement.keepReachable(offTheLeft, screens: [laptop]).minX == 0)
    }

    @Test func nextAnswerOpensWhereTheUserPutTheLastOne() {
        let topLeft = CGPoint(x: 40, y: 900)
        let frame = CardPlacement.frame(topLeft: topLeft, size: CGSize(width: 392, height: 300), screens: [laptop, external])
        #expect(frame == CGRect(x: 40, y: 600, width: 392, height: 300))
        // A taller answer at the same spot is kept on that display.
        let tall = CardPlacement.frame(topLeft: CGPoint(x: 40, y: 200), size: CGSize(width: 392, height: 350), screens: [laptop])
        #expect(tall.minY == 0 && tall.minX == 40)
        // The spot on the external display stays on the external display.
        let right = CardPlacement.frame(topLeft: CGPoint(x: 3300, y: 1000), size: CGSize(width: 392, height: 300), screens: [laptop, external])
        #expect(right.maxX == external.maxX && external.contains(right))
    }

    @Test func draggerMovesThePanelAndReportsTheDrop() {
        let panel = NSPanel(contentRect: CGRect(x: 1100, y: 100, width: 392, height: 300), styleMask: [.borderless], backing: .buffered, defer: true)
        let dragger = CardPanelDragger()
        dragger.panel = panel
        dragger.visibleScreenFrames = { [laptop] }
        var mouse = CGPoint(x: 1200, y: 380)
        dragger.mouseLocation = { mouse }
        var dropped: CGRect?
        dragger.onDrop = { dropped = $0 }
        dragger.changed()
        mouse = CGPoint(x: 300, y: 600)
        dragger.changed()
        #expect(panel.frame.origin == CGPoint(x: 200, y: 320))
        dragger.ended()
        #expect(dropped == panel.frame)
        // The gesture reports after a few points of slack; the card still lines up with where the press began.
        mouse = CGPoint(x: 220, y: 600)
        dragger.changed(translationSoFar: CGSize(width: 4, height: -3))
        mouse = CGPoint(x: 236, y: 610)
        dragger.changed()
        #expect(panel.frame.origin == CGPoint(x: dropped!.minX + 20, y: dropped!.minY + 13))
        dragger.ended()
        // A second drag starts from where the first one ended.
        mouse = CGPoint(x: 310, y: 610)
        dragger.changed()
        mouse = CGPoint(x: 330, y: 610)
        dragger.changed()
        #expect(panel.frame.origin == CGPoint(x: 240, y: 333))
        // Flung above the top: brought back so the title can be grabbed.
        mouse = CGPoint(x: 330, y: 2000)
        dragger.changed()
        dragger.ended()
        #expect(panel.frame.maxY == laptop.maxY)
    }
}
