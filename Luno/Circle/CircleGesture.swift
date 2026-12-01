//
//  CircleGesture.swift
//  Luno
//
//  Circle to Search: while the talk shortcut is held, the pointer's path is
//  a red marker trail; a path that encloses something becomes a selection.
//  On release Luno crops the (already shielded) screenshot to it, reads its
//  text on the Mac, and asks the brain about "what the user circled" with a
//  small picture of the whole screen for context. Holding without circling
//  is ordinary push to talk: the same gesture, no conflict.
//

import AppKit
import CoreGraphics
import Vision

nonisolated struct CirclePath: Equatable, Sendable {
    /// Global points, top-left origin (CG), with the time they were seen.
    private(set) var points: [CGPoint] = []
    private(set) var times: [TimeInterval] = []

    mutating func add(_ point: CGPoint, at time: TimeInterval) {
        // Skip jitter under a point so the path stays light.
        if let last = points.last, hypot(point.x - last.x, point.y - last.y) < 1.5 { return }
        points.append(point)
        times.append(time)
    }

    var length: CGFloat {
        zip(points, points.dropFirst()).reduce(0) { $0 + hypot($1.1.x - $1.0.x, $1.1.y - $1.0.y) }
    }

    var bounds: CGRect {
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) { $0.union(CGRect(origin: $1, size: .zero)) }
    }

    /// A deliberate circle or scribble around something, not a held key with a twitch.
    var isSelection: Bool {
        let box = bounds
        guard points.count >= 8, !box.isNull, box.width >= 24, box.height >= 24 else { return false }
        // It should travel around the box, not just cross it.
        return length >= (box.width + box.height) * 1.2
    }

    /// The area to crop: the path's box plus padding, kept on its screen.
    func selectionRect(padding: CGFloat = 16, within screen: CGRect? = nil) -> CGRect {
        var rect = bounds.insetBy(dx: -padding, dy: -padding)
        if let screen { rect = rect.intersection(screen) }
        return rect.integral
    }
}

/// Cropping, the small whole-screen picture and on-device OCR.
@MainActor
enum CircleImages {
    /// The capture holding the selection's centre, in CG coordinates of the display.
    static func capture(containing rect: CGRect, in captures: [CompanionScreenCapture], primaryHeight: CGFloat) -> CompanionScreenCapture? {
        captures.first { displayRectCG($0, primaryHeight: primaryHeight).contains(CGPoint(x: rect.midX, y: rect.midY)) }
    }

    static func displayRectCG(_ capture: CompanionScreenCapture, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: capture.displayFrame.minX, y: primaryHeight - capture.displayFrame.maxY,
               width: capture.displayFrame.width, height: capture.displayFrame.height)
    }

    /// The selection in the capture's pixels.
    static func pixelRect(of rect: CGRect, in capture: CompanionScreenCapture, primaryHeight: CGFloat) -> CGRect {
        let display = displayRectCG(capture, primaryHeight: primaryHeight)
        let scaleX = CGFloat(capture.screenshotWidthInPixels) / max(display.width, 1)
        let scaleY = CGFloat(capture.screenshotHeightInPixels) / max(display.height, 1)
        return CGRect(x: (rect.minX - display.minX) * scaleX, y: (rect.minY - display.minY) * scaleY,
                      width: rect.width * scaleX, height: rect.height * scaleY).integral
            .intersection(CGRect(x: 0, y: 0, width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels))
    }

    /// The circled area as its own capture, mapped so a [POINT] on it lands on screen.
    static func crop(_ rect: CGRect, from capture: CompanionScreenCapture, primaryHeight: CGFloat) throws -> (capture: CompanionScreenCapture, image: CGImage) {
        guard let source = NSImage(data: capture.imageData)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw BrainFailure("The screenshot couldn't be read.") }
        let pixels = pixelRect(of: rect, in: capture, primaryHeight: primaryHeight)
        guard pixels.width >= 4, pixels.height >= 4, let cropped = source.cropping(to: pixels) else { throw BrainFailure("The circled area is too small.") }
        // Cropped from an already shielded image; protecting again keeps the type honest.
        let protected = try PrivacyShield.protect(cropped, display: rect, secureFields: [])
        let appKitFrame = CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
        return (CompanionScreenCapture(protectedImage: protected, label: "screen1 · the circled area · \(protected.width)×\(protected.height) pixels",
                                       isCursorScreen: true, displayWidthInPoints: Int(rect.width), displayHeightInPoints: Int(rect.height),
                                       displayFrame: appKitFrame, screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height), cropped)
    }

    /// The whole screen, small, for context.
    static func small(_ capture: CompanionScreenCapture, number: Int, maxWidth: CGFloat = 768) throws -> CompanionScreenCapture {
        guard let source = NSImage(data: capture.imageData)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { throw BrainFailure("The screenshot couldn't be read.") }
        let scale = min(1, maxWidth / CGFloat(source.width))
        let size = CGSize(width: max(1, Int(CGFloat(source.width) * scale)), height: max(1, Int(CGFloat(source.height) * scale)))
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw BrainFailure("No memory for the picture.") }
        context.interpolationQuality = .medium
        context.draw(source, in: CGRect(origin: .zero, size: size))
        guard let image = context.makeImage() else { throw BrainFailure("The picture couldn't be made.") }
        let protected = try PrivacyShield.protect(image, display: CGRect(origin: .zero, size: CGSize(width: capture.displayWidthInPoints, height: capture.displayHeightInPoints)), secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen\(number) · the whole screen, small · \(protected.width)×\(protected.height) pixels",
                                      isCursorScreen: false, displayWidthInPoints: capture.displayWidthInPoints, displayHeightInPoints: capture.displayHeightInPoints,
                                      displayFrame: capture.displayFrame, screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }

    /// Text in the circle, read on the Mac; credential-looking text redacted.
    nonisolated static func recognizeText(_ image: CGImage) -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try? VNImageRequestHandler(cgImage: image).perform([request])
        let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
        return SensitiveText.redacted(lines.joined(separator: "\n"))
    }

    /// `plan`: the ResponsePlanner's choice for a spoken or typed question; nil for a bare circle.
    static func prompt(question: String?, text: String, plan: ResponsePlan? = nil) -> String {
        let asked = question.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        // Explaining a circled diagram teaches with drawings on screen1 (the crop maps back onto the screen).
        let howToAnswer = plan?.promptLine.map { $0 + " Draw on screen1, the circled area." } ?? "Keep the spoken part to one or two sentences; put details in the card."
        return """
        The user circled part of their screen. screen1 is the circled area (cropped); screen2 is the whole screen, small, for context. Answer about what's inside the circle.
        Text Luno read inside the circle (on-device OCR, may be imperfect):
        \(text.isEmpty ? "(no text)" : String(text.prefix(2000)))
        The user asks: \(asked ?? "Identify and explain what I circled.")
        \(howToAnswer)
        """
    }
}
