//
//  DrawAnywhereTests.swift
//  LunoTests
//
//  Prompt 12F: the drawing format and its options, every coordinate map
//  (downscaled screenshot → display → global, Retina crops, several displays
//  with negative origins), OCR grounding, teaching commands, drawing
//  requests, the drawing refusal guard and the capability line.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct DrawAnywhereTests {
    // MARK: Format

    @Test func parsesEveryShape() throws {
        for shape in ["arrow", "curve", "double", "circle", "box", "underline", "highlight", "bracket"] {
            let drawing = try #require(DrawingInstruction(Substring("\(shape):screen1:10,20:300,140")))
            #expect(drawing.kind.rawValue == shape && drawing.start == CGPoint(x: 10, y: 20) && drawing.end == CGPoint(x: 300, y: 140))
        }
        let label = try #require(DrawingInstruction("label:screen2:40,50:meta directing!|to=90,120|color=pink"))
        #expect(label.kind == .label && label.label == "meta directing!" && label.pointer == CGPoint(x: 90, y: 120) && label.ink == .pink && label.screenNumber == 2)
        let badge = try #require(DrawingInstruction("badge:screen1:12,14:3"))
        #expect(badge.kind == .badge && badge.label == "3" && badge.start == CGPoint(x: 12, y: 14))
        let pulse = try #require(DrawingInstruction("pulse:screen1:600,400"))
        #expect(pulse.kind == .pulse && pulse.start == pulse.end)
        let path = try #require(DrawingInstruction("path:screen1:0,0;10,5;20,0;30,5"))
        #expect(path.kind == .path && path.points.count == 4 && path.start == .zero && path.end == CGPoint(x: 30, y: 5))
    }

    @Test func parsesOptions() throws {
        let curve = try #require(DrawingInstruction("curve:screen1:100,200:300,120|bend=-0.6|color=cyan|thick|dashed|for=N+ in nitrobenzene"))
        #expect(curve.bend == -0.6 && curve.ink == .cyan && curve.thick && curve.dashed && curve.target == "N+ in nitrobenzene")
        let clamped = try #require(DrawingInstruction("curve:screen1:1,1:9,9|bend=4"))
        #expect(clamped.bend == 1)
        let plain = try #require(DrawingInstruction("arrow:screen1:1,1:9,9|color=purple|wobbly"))
        #expect(plain.ink == nil && !plain.thick && plain.bend == 0.35 && plain.target == nil)
        let uppercase = try #require(DrawingInstruction("CIRCLE:screen1:1,1:9,9"))
        #expect(uppercase.kind == .circle)
    }

    @Test func rejectsMalformedRecords() {
        #expect(DrawingInstruction("arrow:screen0:1,1:9,9") == nil)
        #expect(DrawingInstruction("arrow:display1:1,1:9,9") == nil)
        #expect(DrawingInstruction("arrow:screen1:1,1:1,1") == nil)
        #expect(DrawingInstruction("circle:screen1:1,1:1,90") == nil)
        #expect(DrawingInstruction("arrow:screen1:-4,1:9,9") == nil)
        #expect(DrawingInstruction("star:screen1:1,1:9,9") == nil)
        #expect(DrawingInstruction("path:screen1:1,1") == nil)
        #expect(DrawingInstruction(Substring("path:screen1:" + (0..<81).map { "\($0),\($0)" }.joined(separator: ";"))) == nil)
        #expect(DrawingInstruction("badge:screen1:1,1:1234") == nil)
        #expect(DrawingInstruction(Substring("label:screen1:1,1:" + String(repeating: "x", count: 49))) == nil)
        #expect(DrawingInstruction("pulse:screen1:1,1:2,2") == nil)
    }

    @Test func streamedRecordsSurviveFragmentsAndStayOutOfSpeech() {
        var parser = VisualReplyParser()
        var speech = ""
        var drawings: [DrawingInstruction] = []
        let stream = "Look here. [DRAW:circle:screen1:10,10:80,60|for=N+|color=yellow] Nitrogen is positive. [DRAW:path:screen1:1,1;5,9;9,1] Done."
        for piece in stride(from: 0, to: stream.count, by: 3).map({ stream.dropFirst($0).prefix(3) }) {
            let update = parser.append(String(piece))
            speech += update.speech
            drawings += update.drawings
        }
        speech += parser.finish()
        #expect(drawings.map(\.kind) == [.circle, .path] && drawings[0].target == "N+")
        #expect(speech == "Look here.  Nitrogen is positive.  Done.")
    }

    // MARK: Coordinates

    @Test func mapsDownscaledPixelsOnRetinaAndOffsetDisplays() throws {
        // A 1440×900-point Retina display captured at 1280×800 for the brain.
        let point = DrawingGeometry.displayPoint(ofPixel: CGPoint(x: 640, y: 400), pixelSize: CGSize(width: 1280, height: 800),
                                                 displaySize: CGSize(width: 1440, height: 900))
        #expect(point == CGPoint(x: 720, y: 450))
        let back = DrawingGeometry.pixel(ofDisplayPoint: point, pixelSize: CGSize(width: 1280, height: 800), displaySize: CGSize(width: 1440, height: 900))
        #expect(back == CGPoint(x: 640, y: 400))
        // A second display to the left of and above the primary (AppKit frame, bottom-left origin).
        let primaryHeight: CGFloat = 900
        let leftDisplay = CGRect(x: -1920, y: 300, width: 1920, height: 1080)
        #expect(DrawingGeometry.displayRectCG(leftDisplay, primaryHeight: primaryHeight) == CGRect(x: -1920, y: -480, width: 1920, height: 1080))
        #expect(DrawingGeometry.globalPoint(CGPoint(x: 100, y: 50), displayFrame: leftDisplay, primaryHeight: primaryHeight) == CGPoint(x: -1820, y: -430))
        let below = CGRect(x: 200, y: -768, width: 1024, height: 768)
        #expect(DrawingGeometry.globalPoint(.zero, displayFrame: below, primaryHeight: primaryHeight) == CGPoint(x: 200, y: 900))
    }

    @Test func precisionCropsMapBackAtFullRetinaResolution() {
        let display = CGSize(width: 1440, height: 900)
        let crop = DrawingGeometry.cropRect(around: CGPoint(x: 700, y: 300), side: 240, displaySize: display)
        #expect(crop == CGRect(x: 580, y: 180, width: 240, height: 240))
        // The crop arrives at 2× (480×480 pixels): pixel 100,60 is 50,30 points into it.
        #expect(DrawingGeometry.displayPoint(ofCropPixel: CGPoint(x: 100, y: 60), cropRect: crop, cropPixelSize: CGSize(width: 480, height: 480))
                == CGPoint(x: 630, y: 210))
        // Near the corner the crop stays on the display.
        #expect(DrawingGeometry.cropRect(around: CGPoint(x: 5, y: 890), side: 240, displaySize: display) == CGRect(x: 0, y: 660, width: 240, height: 240))
        // A display smaller than the crop.
        #expect(DrawingGeometry.cropRect(around: CGPoint(x: 50, y: 50), side: 240, displaySize: CGSize(width: 200, height: 100))
                == CGRect(x: 0, y: 0, width: 200, height: 100))
    }

    // MARK: Grounding

    @Test func matchesTheOCRBoxThatNamesTheTarget() {
        let boxes = [OCRBox(text: "(a) Nitrobenzene", rect: CGRect(x: 100, y: 400, width: 160, height: 20)),
                     OCRBox(text: "Nitrobenzene", rect: CGRect(x: 130, y: 400, width: 120, height: 20)),
                     OCRBox(text: "N+", rect: CGRect(x: 180, y: 200, width: 24, height: 18)),
                     OCRBox(text: "N+", rect: CGRect(x: 900, y: 200, width: 24, height: 18)),
                     OCRBox(text: "Electrophilic substitution of nitrobenzene happens at the meta position", rect: CGRect(x: 0, y: 600, width: 700, height: 20))]
        #expect(DrawingGrounder.match(target: "Nitrobenzene", near: CGPoint(x: 170, y: 420), in: boxes)?.text == "Nitrobenzene")
        #expect(DrawingGrounder.match(target: "N+", near: CGPoint(x: 200, y: 230), in: boxes)?.rect.minX == 180)
        #expect(DrawingGrounder.match(target: "N+", near: CGPoint(x: 880, y: 210), in: boxes)?.rect.minX == 900)
        #expect(DrawingGrounder.match(target: "N+", near: CGPoint(x: 540, y: 210), in: boxes) == nil)
        #expect(DrawingGrounder.match(target: "the highest bar", near: CGPoint(x: 200, y: 230), in: boxes) == nil)
        // One shared word out of three is not the thing: "bond between N+ and the ring" isn't the text "N+".
        #expect(DrawingGrounder.match(target: "bond between N+ and the ring", near: CGPoint(x: 200, y: 230), in: boxes) == nil)
        #expect(DrawingGrounder.match(target: "N+ in nitrobenzene", near: CGPoint(x: 200, y: 230), in: boxes)?.text == "N+")
        // A target cut at 60 characters still finds its whole line.
        let caption = [OCRBox(text: "Fig. 13.3 The nitro group withdraws electrons, so the ring is deactivated.", rect: CGRect(x: 0, y: 700, width: 700, height: 20))]
        #expect(DrawingGrounder.match(target: "The nitro group withdraws electrons, so the ring is deactiva", near: CGPoint(x: 350, y: 640), in: caption) != nil)
        // Part of a line: its word boxes, joined.
        let words = ["Fig.", "The", "nitro", "group", "withdraws", "electrons,", "so", "the", "ring"].enumerated().map {
            OCRBox(text: $0.element, rect: CGRect(x: CGFloat($0.offset) * 70, y: 700, width: 60, height: 20))
        }
        let phrase = DrawingGrounder.match(target: "The nitro group withdraws electrons", near: CGPoint(x: 280, y: 690), in: caption + words)
        #expect(phrase?.rect == CGRect(x: 140, y: 700, width: 270, height: 20))
    }

    @Test func snapsEachShapeToItsBox() throws {
        let capture = try Self.makeCapture()
        let box = OCRBox(text: "N+", rect: CGRect(x: 200, y: 100, width: 40, height: 20))
        let circleRecord = try #require(DrawingInstruction("circle:screen1:10,10:60,40|for=N+"))
        let circle = try #require(ScreenMark(circleRecord, capture: capture))
        let snapped = DrawingGrounder.snap(circle, to: box)
        #expect(snapped.center == CGPoint(x: 220, y: 110) && snapped.start.x < 200 && snapped.end.x > 240)
        let underlineRecord = try #require(DrawingInstruction("underline:screen1:10,10:60,10|for=N+"))
        let underline = try #require(ScreenMark(underlineRecord, capture: capture))
        let line = DrawingGrounder.snap(underline, to: box)
        #expect(line.start == CGPoint(x: 200, y: 123) && line.end == CGPoint(x: 240, y: 123))
        let arrowRecord = try #require(DrawingInstruction("arrow:screen1:20,220:60,40|for=N+"))
        let arrow = try #require(ScreenMark(arrowRecord, capture: capture))
        let tip = DrawingGrounder.snap(arrow, to: box).end
        #expect(DrawingGeometry.distance(tip, CGPoint(x: 220, y: 110)) <= 17 && arrow.start == DrawingGrounder.snap(arrow, to: box).start)
        let moved = DrawingGrounder.moved(circle, to: CGPoint(x: 500, y: 300))
        #expect(moved.center == CGPoint(x: 500, y: 300) && moved.end.x - moved.start.x == circle.end.x - circle.start.x)
    }

    @Test func readsThePrecisionReply() {
        #expect(DrawingGrounder.parsePoint("{\"x\": 120, \"y\": 48}") == CGPoint(x: 120, y: 48))
        #expect(DrawingGrounder.parsePoint("Here: {\"x\":3.5,\"y\":7}") == CGPoint(x: 3.5, y: 7))
        #expect(DrawingGrounder.parsePoint("{\"x\": null, \"y\": null}") == nil)
        #expect(DrawingGrounder.parsePoint("not found") == nil)
    }

    // MARK: Requests, commands, refusals

    @Test func recognisesDrawingRequests() {
        for request in ["can you explain this photo with drawing feature?", "Draw on the screen to explain me", "circle the highest bar",
                        "underline the sentence about chlorophyll", "mark the nitro group", "show me where the N+ is", "isko samjhao",
                        "draw a big smiley on my desktop", "highlight the total"] {
            #expect(DrawingRequest.wantsDrawing(request))
        }
        for request in ["what is the capital of France", "mark all emails as read", "explain the difference between TCP and UDP", "open Spotify"] {
            #expect(!DrawingRequest.wantsDrawing(request))
        }
        #expect(IntentRouter.classify("mark the nitro group") == .point)
        #expect(IntentRouter.classify("circle the highest bar on this chart") == .point)
        #expect(IntentRouter.classify("make a bar chart of my marks") == .makeFile(.png))
        #expect(DrawingRequest.forcedPrompt("explain this").contains("any pixel"))
    }

    @Test func parsesTeachingCommands() {
        #expect(TeachingCommand.parse("next") == .next)
        #expect(TeachingCommand.parse("Okay, next step please") == .next)
        #expect(TeachingCommand.parse("again") == .again)
        #expect(TeachingCommand.parse("say that again") == .again)
        #expect(TeachingCommand.parse("phir se") == .again)
        #expect(TeachingCommand.parse("a bit slower") == .slower)
        #expect(TeachingCommand.parse("slow down") == .slower)
        #expect(TeachingCommand.parse("clear the screen") == .clear)
        #expect(TeachingCommand.parse("explain this part") == .explainThisPart)
        #expect(TeachingCommand.parse("explain this resonance structure again with arrows please") == nil)
        #expect(TeachingCommand.parse("what is the next planet after Mars") == nil)
    }

    @Test func catchesDrawingRefusals() {
        #expect(RefusalGuard.isDrawingRefusal("The board is a flat image in WhatsApp, so there aren't any controls inside it for me to mark with arrows."))
        #expect(RefusalGuard.isDrawingRefusal("I can only draw on buttons and other controls."))
        #expect(RefusalGuard.isDrawingRefusal("There's nothing for me to mark here."))
        #expect(RefusalGuard.isDrawingRefusal("I can't draw on images."))
        #expect(RefusalGuard.isDrawingRefusal("You could use WhatsApp's own drawing tool for that."))
        #expect(!RefusalGuard.isDrawingRefusal("Nitrogen is positive, so it pulls electrons toward itself."))
        #expect(!RefusalGuard.isDrawingRefusal("The highest bar is 2024."))
    }

    @Test func capabilityBlockSaysDrawingWorksEverywhere() {
        let block = CapabilityRegistry(sources: .init(accessibility: { false }, screenRecording: { false })).promptBlock()
        #expect(block.contains("Drawing: available everywhere on screen, including images, PDFs, videos and empty space. No element needed"))
        #expect(LunoBrainRequest.voiceInstructions.contains("ANY pixel") && !LunoBrainRequest.voiceInstructions.contains("Only annotate controls"))
    }

    // MARK: Teaching session prompts

    @Test func teachingSessionPrompts() throws {
        let session = TeachingSession(transcript: "explain nitrobenzene", captures: [], sentences: ["One.", "Two."], drawings: [], source: .voice, chatID: nil)
        #expect(session.continuationPrompt().contains("1. One.\n2. Two.") && session.continuationPrompt().contains("next step only"))
        #expect(session.zoomPrompt(screenNumber: 2, pixel: CGPoint(x: 40, y: 60), near: "N+").contains("screen2 pixel 40,60 (the part you marked as \"N+\")"))
        #expect(session.isRecent)
    }

    static func makeCapture() throws -> CompanionScreenCapture {
        let context = try #require(CGContext(data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 1280, height: 800))
        let image = try #require(context.makeImage())
        let protected = try PrivacyShield.protect(image, display: CGRect(x: 0, y: 0, width: 1280, height: 800), secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen1", isCursorScreen: true, displayWidthInPoints: 1280,
                                      displayHeightInPoints: 800, displayFrame: CGRect(x: 0, y: 0, width: 1280, height: 800),
                                      screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }
}
