//
//  BuddyAutoHideTests.swift
//  LunoTests
//
//  Prompt 12G part 2: the cursor buddy tucks away after the idle time or
//  when the user types, pops back on mouse movement, and never hides while
//  Luno is busy.
//

import AppKit
import Foundation
import Testing
@testable import Luno

@MainActor
struct BuddyAutoHideTests {
    @Test func decidesWhenToHide() {
        let start = Date(timeIntervalSince1970: 1000)
        var inputs = BuddyAutoHide.Inputs(now: start.addingTimeInterval(3), lastMouseMove: start, lastKeyPress: nil, isBusy: false, hideAfter: 4, hideWhileTyping: true)
        #expect(!BuddyAutoHide.shouldHide(inputs))
        inputs.now = start.addingTimeInterval(4.1)
        #expect(BuddyAutoHide.shouldHide(inputs))
        inputs.isBusy = true
        #expect(!BuddyAutoHide.shouldHide(inputs))
        inputs.isBusy = false
        inputs.hideAfter = nil
        #expect(!BuddyAutoHide.shouldHide(inputs))
        // Typing hides at once, until the mouse moves again.
        inputs.now = start.addingTimeInterval(1)
        inputs.lastKeyPress = start.addingTimeInterval(0.5)
        #expect(BuddyAutoHide.shouldHide(inputs))
        inputs.lastMouseMove = start.addingTimeInterval(0.8)
        #expect(!BuddyAutoHide.shouldHide(inputs))
        inputs.lastKeyPress = start.addingTimeInterval(0.9)
        inputs.hideWhileTyping = false
        #expect(!BuddyAutoHide.shouldHide(inputs))
    }

    @Test func controllerHidesAndPopsBack() {
        let controller = BuddyVisibilityController()
        var clock = Date(timeIntervalSince1970: 0)
        var mouse = CGPoint(x: 100, y: 100)
        var busy = false
        controller.now = { clock }
        controller.mouseLocation = { mouse }
        controller.isBusy = { busy }
        controller.hideAfter = { 4 }
        controller.hideWhileTyping = { true }
        controller.tick()
        clock += 2
        controller.tick()
        #expect(!controller.isTuckedAway)
        clock += 2.5
        controller.tick()
        #expect(controller.isTuckedAway)
        // A move brings it straight back.
        mouse.x += 8
        controller.tick()
        #expect(!controller.isTuckedAway)
        // Busy (listening, speaking, drawing, a task…) keeps it out however long the mouse rests.
        busy = true
        clock += 60
        controller.tick()
        #expect(!controller.isTuckedAway)
        busy = false
        controller.tick()
        #expect(controller.isTuckedAway)
        // Typing hides it right away.
        mouse.x += 8
        controller.tick()
        #expect(!controller.isTuckedAway)
        clock += 0.3
        controller.keyPressed()
        #expect(controller.isTuckedAway)
        // A tiny jitter isn't movement.
        mouse.x += 0.5
        controller.tick()
        #expect(controller.isTuckedAway)
    }

    @Test func managerCountsEveryBusyState() {
        #expect(BuddyAutoHide.choices.contains(0) && BuddyAutoHide.choices.first == 2 && BuddyAutoHide.choices.contains(30))
    }
}
