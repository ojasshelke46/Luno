//
//  CircleGestureTests.swift
//  LunoTests
//
//  Prompt 12E Part E: what counts as a circle, the selection rectangle and
//  mapping it into a capture's pixels (Retina and a second display).
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct CircleGestureTests {
    func ellipse(center: CGPoint, rx: CGFloat, ry: CGFloat, turns: Double = 1.05) -> CirclePath {
        var path = CirclePath()
        for step in 0...48 {
            let angle = Double(step) / 48 * 2 * .pi * turns
            path.add(CGPoint(x: center.x + cos(angle) * rx, y: center.y + sin(angle) * ry), at: Double(step) / 60)
        }
        return path
    }

    @Test func circlesAndTwitches() {
        let circle = ellipse(center: CGPoint(x: 400, y: 300), rx: 80, ry: 40)
        #expect(circle.isSelection)
        #expect(abs(circle.bounds.width - 160) < 2 && abs(circle.bounds.height - 80) < 2)
        var twitch = CirclePath()
        twitch.add(CGPoint(x: 10, y: 10), at: 0)
        twitch.add(CGPoint(x: 14, y: 12), at: 0.1)
        #expect(!twitch.isSelection)
        var line = CirclePath()
        for x in stride(from: 0, through: 300, by: 10) { line.add(CGPoint(x: CGFloat(x), y: 100 + CGFloat(x % 20)), at: 0) }
        #expect(!line.isSelection, "a straight swipe isn't a circle")
        let tiny = ellipse(center: CGPoint(x: 50, y: 50), rx: 8, ry: 8)
        #expect(!tiny.isSelection)
    }

    @Test func selectionRect() {
        let circle = ellipse(center: CGPoint(x: 30, y: 30), rx: 25, ry: 25)
        let rect = circle.selectionRect(padding: 16, within: CGRect(x: 0, y: 0, width: 1512, height: 982))
        #expect(rect.minX == 0 && rect.minY == 0, "clamped to the screen")
        #expect(abs(rect.maxX - 71) <= 1)
    }

    func capture(frame: CGRect, scale: CGFloat) throws -> CompanionScreenCapture {
        let width = Int(frame.width * scale), height = Int(frame.height * scale)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        let protected = try PrivacyShield.protect(context.makeImage()!, display: frame, secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen", isCursorScreen: true, displayWidthInPoints: Int(frame.width),
                                      displayHeightInPoints: Int(frame.height), displayFrame: frame,
                                      screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }

    @Test func pixelMapping() throws {
        // Main display 1512×982 at 2x; a second display to its right, 1920×1080 at 1x, top-aligned.
        let main = try capture(frame: CGRect(x: 0, y: 0, width: 1512, height: 982), scale: 2)
        let second = try capture(frame: CGRect(x: 1512, y: -98, width: 1920, height: 1080), scale: 1)
        let primaryHeight: CGFloat = 982
        let onMain = CGRect(x: 100, y: 200, width: 50, height: 40)
        #expect(CircleImages.capture(containing: onMain, in: [main, second], primaryHeight: primaryHeight)?.displayFrame == main.displayFrame)
        // Captures are at most 1280 px wide, so the scale comes from the capture itself.
        let mainScale = CGFloat(main.screenshotWidthInPixels) / 1512
        #expect(CircleImages.pixelRect(of: onMain, in: main, primaryHeight: primaryHeight)
                == CGRect(x: 100 * mainScale, y: 200 * mainScale, width: 50 * mainScale, height: 40 * mainScale).integral)
        let onSecond = CGRect(x: 1612, y: 10, width: 30, height: 30)
        let found = CircleImages.capture(containing: onSecond, in: [main, second], primaryHeight: primaryHeight)
        #expect(found?.displayFrame == second.displayFrame)
        let secondScale = CGFloat(second.screenshotWidthInPixels) / 1920
        #expect(CircleImages.pixelRect(of: onSecond, in: second, primaryHeight: primaryHeight)
                == CGRect(x: 100 * secondScale, y: 10 * secondScale, width: 30 * secondScale, height: 30 * secondScale).integral)
        #expect(CircleImages.prompt(question: nil, text: "").contains("Identify and explain what I circled."))
        #expect(CircleImages.prompt(question: "  what is this ", text: "CH2").contains("The user asks: what is this"))
    }
}
