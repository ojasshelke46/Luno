//
//  ExplainChromeTests.swift
//  LunoTests
//
//  Prompt 12L slice L1: the drying ink trail, the notch window sized to the
//  voice wings and chips, follow-up clean-up and the translated "didn't
//  catch that".
//

import CoreGraphics
import Foundation
import Testing
import SceneKit
@testable import Luno

@MainActor
struct ExplainChromeTests {
    let notched = NotchScreenInfo(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), topInset: 32,
                                  auxiliaryTopLeft: CGRect(x: 0, y: 950, width: 663.5, height: 32),
                                  auxiliaryTopRight: CGRect(x: 848.5, y: 950, width: 663.5, height: 32), menuBarHeight: 32)

    // MARK: Ink

    @Test func aPointIsFullyRedWhenNewAndGoneAfterItsFade() {
        #expect(InkTrail.opacity(age: 0) == 1)
        #expect(InkTrail.opacity(age: -0.5) == 1)
        #expect(InkTrail.opacity(age: InkTrail.fadeSeconds) == 0)
        #expect(InkTrail.opacity(age: 5) == 0)
        // Monotonic in between: older is never darker.
        let samples = stride(from: 0.0, through: InkTrail.fadeSeconds, by: 0.05).map(InkTrail.opacity(age:))
        #expect(zip(samples, samples.dropFirst()).allSatisfy { $0 >= $1 })
        #expect(InkTrail.opacity(age: 0.2) > 0.85)
    }

    @Test func theSmoothedCurvePassesThroughEverySampledPoint() {
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 10), CGPoint(x: 80, y: 0), CGPoint(x: 120, y: 30)]
        let times: [TimeInterval] = [0, 0.1, 0.2, 0.3]
        let smooth = InkTrail.smoothed(points, times: times, samplesPerSegment: 5)
        #expect(smooth.points.count == 1 + 3 * 5)
        #expect(smooth.times.count == smooth.points.count)
        for (index, point) in points.enumerated() {
            let curvePoint = smooth.points[index * 5]
            #expect(abs(curvePoint.x - point.x) < 0.001 && abs(curvePoint.y - point.y) < 0.001)
        }
        // Times rise with the curve.
        #expect(zip(smooth.times, smooth.times.dropFirst()).allSatisfy { $0 <= $1 })
        // Two points are already a line.
        #expect(InkTrail.smoothed(Array(points.prefix(2)), times: [0, 1]).points.count == 2)
    }

    @Test func runsDropFadedPointsAndStayJoined() {
        let points = (0..<20).map { CGPoint(x: CGFloat($0) * 10, y: 0) }
        // The first half was drawn 2 s ago (gone); the rest just now.
        let times = (0..<20).map { $0 < 10 ? 0.0 : 2.0 }
        let runs = InkTrail.runs(points: points, times: times, now: 2.0)
        #expect(runs.count == 1)
        #expect(runs[0].opacity == 1)
        // The visible run starts at the last faded point so the line isn't cut short.
        #expect(runs[0].points.first == points[9] && runs[0].points.last == points[19])

        // A steady drag: opacities rise from oldest to newest, and runs share their ends.
        let steadyTimes = (0..<20).map { Double($0) * 0.05 }
        let steady = InkTrail.runs(points: points, times: steadyTimes, now: 0.95)
        #expect(steady.count > 1)
        #expect(zip(steady, steady.dropFirst()).allSatisfy { $0.opacity <= $1.opacity && $0.points.last == $1.points.first })
        #expect(InkTrail.runs(points: points, times: steadyTimes, now: 10).isEmpty)
    }

    @Test func aTrailIsVisibleUntilItsNewestPointDries() {
        #expect(InkTrail.isVisible(newestTime: 10, now: 10.5))
        #expect(!InkTrail.isVisible(newestTime: 10, now: 10 + InkTrail.fadeSeconds + 0.01))
    }

    // MARK: Notch

    @Test func voiceWingsWidenTheCollapsedWindowAndChipsHangBelow() {
        let notch = NotchGeometry.notchRect(on: notched)
        let jobs = NotchGeometry.collapsedWindowFrame(notch: notch, screen: notched)
        let voice = NotchGeometry.collapsedWindowFrame(notch: notch, screen: notched, wingWidth: NotchGeometry.voiceWingWidth)
        #expect(voice.width - jobs.width == 2 * (NotchGeometry.voiceWingWidth - NotchGeometry.statusWingWidth))
        #expect(voice.midX == notch.midX && voice.height == jobs.height)

        // A strip narrower than the pill only adds height.
        let narrowStrip = NotchGeometry.collapsedWindowFrame(notch: notch, screen: notched, chipStripWidth: 80)
        #expect(narrowStrip.width == jobs.width && narrowStrip.height == jobs.height + NotchGeometry.chipStripHeight)
        #expect(narrowStrip.maxY == notched.frame.maxY)

        // A wide strip widens the window, still centred on the notch.
        let wideStrip = NotchGeometry.collapsedWindowFrame(notch: notch, screen: notched, chipStripWidth: 700)
        #expect(wideStrip.width == 700 + 2 * NotchGeometry.windowMargin && wideStrip.midX == notch.midX)
    }

    @Test func theModelPicksWingsAndStripFromState() {
        let model = NotchHubModel()
        #expect(model.collapsedWingWidth == NotchGeometry.statusWingWidth)
        #expect(!model.showsChipStrip && !model.showsStatusWings)
        model.voiceStatus = .thinking
        #expect(model.collapsedWingWidth == NotchGeometry.voiceWingWidth && model.showsStatusWings)
        model.voiceStatus = .idle
        model.showsClearChip = true
        #expect(model.showsChipStrip)
        model.showsClearChip = false
        model.followUps = ["What does the left ventricle do?"]
        #expect(model.showsChipStrip)
    }

    @Test func eachVoiceStateHasItsWord() {
        #expect(NotchVoiceIndicator.word(for: .listening) == "Listening")
        #expect(NotchVoiceIndicator.word(for: .thinking) == "Thinking")
        #expect(NotchVoiceIndicator.word(for: .answering) == "Speaking")
    }

    @Test func theChipStripIsMeasuredFromItsLabels() {
        #expect(NotchChipStrip.width(followUps: [], showsClear: false) == 0)
        let clear = NotchChipStrip.width(followUps: [], showsClear: true)
        #expect(clear > 40 && clear < 120)
        let both = NotchChipStrip.width(followUps: ["Why two pumps?"], showsClear: true)
        #expect(both > clear + NotchChipStrip.spacing)
        // Devanagari labels measure too (the chips follow the spoken language).
        #expect(NotchChipStrip.width(followUps: ["दिल कैसे धड़कता है?"], showsClear: false) > 60)
    }

    // MARK: Follow-ups and phrases

    @Test func followUpsAreTrimmedDeduplicatedAndCappedAtThree() {
        let cleaned = CompanionManager.cleanFollowUps(["  Why two pumps? ", "why two pumps?", "", "What are valves?",
                                                        "How fast does it beat?", "One more"])
        #expect(cleaned == ["Why two pumps?", "What are valves?", "How fast does it beat?"])
        let long = CompanionManager.cleanFollowUps([String(repeating: "a", count: 80)], maximumLength: 20)
        #expect(long.first?.count == 20 && long.first?.hasSuffix("…") == true)
    }

    @Test func theNotHeardHintFollowsTheSpokenLanguage() {
        #expect(ExplainPhrases.notHeard(languageCode: nil) == "I didn't catch that. Hold the keys while you talk, then let go.")
        #expect(ExplainPhrases.notHeard(languageCode: "en-IN").hasPrefix("I didn't catch that"))
        #expect(ExplainPhrases.notHeard(languageCode: "hi-IN").contains("कीज़"))
        #expect(ExplainPhrases.notHeard(languageCode: "mr-IN").contains("कीज"))
        #expect(ExplainPhrases.notHeard(languageCode: "xx-YY").hasPrefix("I didn't catch that"))
        #expect(ExplainPhrases.baseLanguage("hi_IN") == "hi")
    }
}
