//
//  OverlayTests.swift
//  LunoTests
//
//  Prompt 12I bug 4: nothing Luno shows may be stuck. The Helpers card's
//  rules, edge snapping and remembered spots, click-through, moving off the
//  field being typed in, Escape twice, and the audit in docs/overlays.md.
//

import AppKit
import Foundation
import Testing
@testable import Luno

@MainActor
struct OverlayTests {
    typealias Inputs = HelpersPresentation.Inputs

    @Test func helpersCardRules() {
        // A job starts: expanded; 6 s without hover: the pill; hover: expanded again.
        #expect(HelpersPresentation.mode(Inputs(running: 1, secondsWithoutHover: 2)) == .expanded)
        #expect(HelpersPresentation.mode(Inputs(running: 1, secondsWithoutHover: 6.5)) == .pill)
        #expect(HelpersPresentation.mode(Inputs(running: 1, hovered: true, secondsWithoutHover: 60)) == .expanded)
        // ✕ or Escape while jobs run: the pill (jobs keep running).
        #expect(HelpersPresentation.mode(Inputs(running: 2, secondsWithoutHover: 0, userCollapsed: true)) == .pill)
        // Something needs the user: always open.
        #expect(HelpersPresentation.mode(Inputs(running: 1, needsYou: true, secondsWithoutHover: 60, userCollapsed: true)) == .expanded)
        // All done: the result for 4 s, then gone; never open with nothing to show.
        #expect(HelpersPresentation.mode(Inputs(finished: 1, secondsSinceAllDone: 1)) == .expanded)
        #expect(HelpersPresentation.mode(Inputs(finished: 1, secondsSinceAllDone: 4.2)) == .hidden)
        #expect(HelpersPresentation.clearsFinished(Inputs(finished: 1, secondsSinceAllDone: 4.2)))
        #expect(!HelpersPresentation.clearsFinished(Inputs(finished: 1, hovered: true, secondsSinceAllDone: 30)), "a hovered result stays")
        #expect(HelpersPresentation.mode(Inputs()) == .hidden)
    }

    @Test func snapsToEdgesAndRemembersSpots() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let nearTopRight = CGRect(x: 1440 - 360 - 20, y: 875 - 200 - 18, width: 360, height: 200)
        let snapped = OverlayPositions.snapped(nearTopRight, in: screen)
        #expect(snapped.maxX == 1440 - OverlayPositions.edgeMargin && snapped.maxY == 875 - OverlayPositions.edgeMargin)
        let middle = CGRect(x: 500, y: 300, width: 360, height: 200)
        #expect(OverlayPositions.snapped(middle, in: screen) == middle)
        let defaults = try #require(UserDefaults(suiteName: "luno-overlay-tests-\(UUID().uuidString)"))
        OverlayPositions.save(.helpers, topLeft: CGPoint(x: 40, y: 800), defaults: defaults)
        OverlayPositions.save(.preview, topLeft: CGPoint(x: 900, y: 300), defaults: defaults)
        #expect(OverlayPositions.saved(.helpers, defaults: defaults) == CGPoint(x: 40, y: 800))
        OverlayPositions.resetAll(defaults: defaults)
        #expect(OverlayPositions.saved(.helpers, defaults: defaults) == nil && OverlayPositions.saved(.preview, defaults: defaults) == nil)
    }

    @Test func clicksPassThroughUnlessOnTheCardOrAsking() {
        let window = CGRect(x: 100, y: 100, width: 360, height: 420)
        let card = CGRect(x: 0, y: 320, width: 360, height: 100)        // the toast at the top of its tall window
        #expect(!OverlayClickThrough.takesClicks(at: CGPoint(x: 200, y: 150), windowFrame: window, visibleRect: card, wantsInput: false))
        #expect(OverlayClickThrough.takesClicks(at: CGPoint(x: 200, y: 480), windowFrame: window, visibleRect: card, wantsInput: false))
        #expect(OverlayClickThrough.takesClicks(at: CGPoint(x: 900, y: 900), windowFrame: window, visibleRect: card, wantsInput: true), "asking for input: always takes clicks")
    }

    @Test func movesOffTheFieldBeingTypedIn() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)
        let field = CGRect(x: 1000, y: 700, width: 400, height: 36)      // a search box near the top right
        let hud = CGRect(x: 1068, y: 500, width: 360, height: 360)       // the Helpers card's default spot
        let moved = WindowLayoutManager.placeAside(hud, avoiding: field, in: screen)
        #expect(!moved.intersects(field.insetBy(dx: -WindowLayoutManager.clearance, dy: -WindowLayoutManager.clearance)) && screen.contains(moved))
        #expect(WindowLayoutManager.placeAside(hud, avoiding: nil, in: screen) == hud)
        #expect(WindowLayoutManager.placeAside(hud, avoiding: CGRect(x: 10, y: 10, width: 100, height: 30), in: screen) == hud)
    }

    @Test func escapeTwiceClearsAllButEssential() {
        var singles = 0, doubles = 0
        let key = OverlayPanicKey()
        key.onSingle = { singles += 1 }
        key.onDouble = { doubles += 1 }
        let start = Date()
        key.escapePressed(at: start)
        key.escapePressed(at: start.addingTimeInterval(0.3))
        key.escapePressed(at: start.addingTimeInterval(2))
        #expect(singles == 2 && doubles == 1)

        let registry = OverlayRegistry.shared
        var dismissed: [String] = []
        registry.register("t-toast", kind: .toast, owner: "test", window: nil) { dismissed.append("toast") }
        registry.register("t-card", kind: .responseCard, owner: "test", window: nil) { dismissed.append("card") }
        registry.register("t-confirm", kind: .confirmCard, owner: "test", window: nil) { dismissed.append("confirm") }
        registry.register("t-ghost", kind: .ghostCursor, owner: "test", window: nil) { dismissed.append("ghost") }
        registry.clearNonEssential()
        #expect(Set(dismissed) == ["toast", "card"] && registry.isShowing(.confirmCard) && registry.isShowing(.ghostCursor))
        registry.unregister("t-confirm")
        registry.unregister("t-ghost")
    }

    @Test func everyOverlayHasALifetimeAndIsInTheAudit() throws {
        for kind in OverlayKind.allCases {
            #expect(!kind.title.isEmpty && !kind.defaultLifetime.summary.isEmpty)
            // Nothing non-essential lives forever without a way out.
            if case .untilDismissed = kind.defaultLifetime { #expect(!kind.isEssential) }
        }
        #expect(OverlayKind.toast.defaultLifetime == .seconds(4) && OverlayKind.responseBubble.defaultLifetime == .seconds(6))
        // The repo's docs: next to this test folder, or the working directory when run from a script.
        let candidates = [URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent(),
                          URL(fileURLWithPath: FileManager.default.currentDirectoryPath)].map { $0.appendingPathComponent("docs/overlays.md") }
        let docs = try #require(candidates.first { FileManager.default.fileExists(atPath: $0.path) })
        let audit = try String(contentsOf: docs, encoding: .utf8)
        for kind in OverlayKind.allCases { #expect(audit.contains("`\(kind.rawValue)`"), "docs/overlays.md is missing \(kind.rawValue)") }
    }
}
