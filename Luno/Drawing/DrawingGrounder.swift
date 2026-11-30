//
//  DrawingGrounder.swift
//  Luno
//
//  Makes drawings land on what they mean, on any pixel (images, PDFs,
//  videos, code, diagrams). Each mark the brain names with `for=` is:
//
//    1. snapped to an on-device OCR text box that matches its target
//       ("Nitrobenzene", "(b)", "CH2", "+") when one is near it; otherwise
//    2. refined by a precision pass: Luno crops the area around it at full
//       Retina resolution (shielded like every screenshot), asks for the
//       exact point inside the crop, and maps it back to the screen.
//
//  Marks glide to their grounded place. No UI element is ever involved.
//

import AppKit
import ScreenCaptureKit
import Vision

nonisolated struct OCRBox: Equatable, Sendable {
    let text: String
    /// Display-local points.
    let rect: CGRect
}

@MainActor
final class DrawingGrounder {
    var complete: (LunoBrainRequest) async throws -> (text: String, providerName: String)
    /// The area of a display, display-local points, at full resolution (tests inject).
    var regionImage: (CompanionScreenCapture, CGRect) async throws -> CGImage = DrawingGrounder.captureRegion
    /// Side of the precision crop, in points.
    var cropSide: CGFloat = 240
    var precisionPassEnabled = true

    init(complete: @escaping (LunoBrainRequest) async throws -> (text: String, providerName: String)) {
        self.complete = complete
    }

    // MARK: OCR anchors

    /// Text on the screenshot with its boxes, read on the Mac.
    static func textBoxes(in capture: CompanionScreenCapture) async -> [OCRBox] {
        let data = capture.imageData, size = capture.displayFrame.size
        return await Task.detached(priority: .userInitiated) { textBoxes(imageData: data, displaySize: size) }.value
    }

    nonisolated static func textBoxes(imageData: Data, displaySize size: CGSize) -> [OCRBox] {
        guard let image = NSImage(data: imageData)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = false
        try? VNImageRequestHandler(cgImage: image).perform([request])
        var boxes: [OCRBox] = []
        for observation in request.results ?? [] {
            guard let candidate = observation.topCandidates(1).first else { continue }
            let text = candidate.string
            // Word boxes too, so "Nitrobenzene" in "(a) Nitrobenzene" has its own box.
            var ranges: [Range<String.Index>] = [text.startIndex..<text.endIndex]
            text.enumerateSubstrings(in: text.startIndex..., options: .byWords) { _, range, _, _ in ranges.append(range) }
            for range in ranges {
                guard let box = try? candidate.boundingBox(for: range)?.boundingBox else { continue }
                // Vision: normalised, bottom-left origin.
                let rect = CGRect(x: box.minX * size.width, y: (1 - box.maxY) * size.height, width: box.width * size.width, height: box.height * size.height)
                boxes.append(OCRBox(text: String(text[range]), rect: rect))
            }
        }
        return boxes
    }

    nonisolated static func tokens(_ text: String) -> [String] {
        text.lowercased().split { !($0.isLetter || $0.isNumber || "+−-()".contains($0)) }.map(String.init).filter { !$0.isEmpty }
    }

    nonisolated static let stopWords: Set<String> = ["the", "a", "an", "in", "of", "on", "at", "to", "and", "or", "between", "with", "for", "its",
                                                     "this", "that", "is", "from", "near", "into", "by"]

    /// The words of a target that say what it is ("bond between N+ and the ring" → bond, n+, ring).
    nonisolated static func meaningfulTokens(_ target: String) -> Set<String> {
        Set(tokens(target).filter { ($0.count >= 2 || "+−-".contains($0)) && !stopWords.contains($0) })
    }

    /// The OCR box that a mark's target names, near the mark. At least half of
    /// the target's words must be in it: "bond between N+ and the ring" is not the text "N+".
    nonisolated static func match(target: String, near center: CGPoint, in boxes: [OCRBox], radius: CGFloat = 170) -> OCRBox? {
        let wanted = meaningfulTokens(target)
        guard !wanted.isEmpty else { return nil }
        let needed = max(1, (wanted.count + 1) / 2)
        // Most named words, then the tightest box (fewest extra words), then the nearest.
        var best: (box: OCRBox, score: Int, extra: Int, distance: CGFloat)?
        for box in boxes {
            let have = meaningfulTokens(box.text)
            guard !have.isEmpty else { continue }
            // A long target may arrive cut short ("deactiva"): a long word counts if the box has a word starting with it.
            let score = wanted.filter { word in have.contains(word) || (word.count >= 5 && have.contains { $0.hasPrefix(word) }) }.count
            // The box must be mostly what the target names, not a long line that merely contains it.
            guard score >= needed, have.count <= wanted.count + 2 else { continue }
            let distance = DrawingGeometry.distance(center, CGPoint(x: box.rect.midX, y: box.rect.midY))
            guard distance <= radius else { continue }
            let extra = have.count - score
            if let current = best, (current.score, -current.extra, -current.distance) >= (score, -extra, -distance) { continue }
            best = (box, score, extra, distance)
        }
        return best?.box ?? phrase(wanted, needed: needed, near: center, in: boxes, radius: radius)
    }

    /// Part of a line ("The nitro group withdraws electrons" in a longer caption):
    /// the word boxes of one line that the target names, joined.
    nonisolated static func phrase(_ wanted: Set<String>, needed: Int, near center: CGPoint, in boxes: [OCRBox], radius: CGFloat) -> OCRBox? {
        guard needed >= 2 else { return nil }
        let words = boxes.filter { box in
            let have = meaningfulTokens(box.text)
            return have.count == 1 && have.contains { token in wanted.contains { $0 == token || ($0.count >= 5 && token.hasPrefix($0)) } }
                && DrawingGeometry.distance(center, CGPoint(x: box.rect.midX, y: box.rect.midY)) <= radius * 2
        }
        var best: OCRBox?
        var bestCount = 0
        for anchor in words {
            let line = words.filter { abs($0.rect.midY - anchor.rect.midY) < anchor.rect.height * 0.6 }
            let distinct = Set(line.flatMap { meaningfulTokens($0.text) })
            guard distinct.count >= needed, distinct.count > bestCount else { continue }
            bestCount = distinct.count
            let rect = line.dropFirst().reduce(line[0].rect) { $0.union($1.rect) }
            best = OCRBox(text: line.sorted { $0.rect.minX < $1.rect.minX }.map(\.text).joined(separator: " "), rect: rect)
        }
        return best
    }

    /// The mark redrawn around (or pointing at) an OCR box.
    static func snap(_ mark: ScreenMark, to box: OCRBox) -> ScreenMark {
        var snapped = mark
        let rect = box.rect
        let center = CGPoint(x: rect.midX, y: rect.midY)
        switch mark.kind {
        case .circle, .box, .highlight:
            let padded = rect.insetBy(dx: mark.kind == .circle ? -12 : -5, dy: mark.kind == .circle ? -9 : -4)
            snapped.start = padded.origin
            snapped.end = CGPoint(x: padded.maxX, y: padded.maxY)
        case .underline:
            snapped.start = CGPoint(x: rect.minX, y: rect.maxY + 3)
            snapped.end = CGPoint(x: rect.maxX, y: rect.maxY + 3)
        case .bracket:
            snapped.start = CGPoint(x: rect.minX - 6, y: rect.minY)
            snapped.end = CGPoint(x: rect.minX - 6, y: rect.maxY)
        case .arrow, .curve, .double:
            // Stop at the box's edge, coming from where the arrow starts.
            let dx = mark.start.x - center.x, dy = mark.start.y - center.y
            let length = max(hypot(dx, dy), 1)
            let reach = min(rect.width, rect.height) / 2 + 6
            snapped.end = CGPoint(x: center.x + dx / length * reach, y: center.y + dy / length * reach)
        case .label:
            snapped.pointer = center
        case .badge, .pulse:
            snapped.start = center
            snapped.end = center
        case .path:
            return moved(mark, to: center)
        }
        return snapped
    }

    /// The mark moved so its centre lands on `point` (arrows: their tip).
    static func moved(_ mark: ScreenMark, to point: CGPoint) -> ScreenMark {
        var moved = mark
        switch mark.kind {
        case .arrow, .curve, .double:
            moved.end = point
        case .label:
            moved.pointer = point
        default:
            let center = mark.center
            let dx = point.x - center.x, dy = point.y - center.y
            moved.start = CGPoint(x: mark.start.x + dx, y: mark.start.y + dy)
            moved.end = CGPoint(x: mark.end.x + dx, y: mark.end.y + dy)
            moved.points = mark.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        }
        return moved
    }

    // MARK: The precision pass

    static let precisionInstructions = """
    You locate one thing in a cropped, zoomed-in part of a screen. Reply with only JSON: {"x": integer, "y": integer} for the pixel at the centre of the thing named, measured from the top left of this image; or {"x": null, "y": null} if it isn't in the image.
    """

    /// Exact point of `target` near `center` (display-local), or nil. The crop
    /// grows with the mark (up to 640 points) so a big thing is all in view.
    func precisePoint(of target: String, near center: CGPoint, extent: CGSize = .zero, on capture: CompanionScreenCapture) async -> CGPoint? {
        guard precisionPassEnabled else { return nil }
        let side = min(max(cropSide, max(extent.width, extent.height) * 1.3), 640)
        let crop = DrawingGeometry.cropRect(around: center, side: side, displaySize: capture.displayFrame.size)
        guard let image = try? await regionImage(capture, crop) else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? capture.displayFrame.maxY
        let global = CGRect(origin: DrawingGeometry.globalPoint(crop.origin, displayFrame: capture.displayFrame, primaryHeight: primaryHeight), size: crop.size)
        guard let protected = try? PrivacyShield.protect(image, display: global, secureFields: []) else { return nil }
        let where_ = "zoomed crop of the screen at \(Int(crop.minX)),\(Int(crop.minY)) points, \(Int(crop.width))×\(Int(crop.height)) points"
        let cropCapture = CompanionScreenCapture(protectedImage: protected, label: "screen1 · \(where_) · \(protected.width)×\(protected.height) pixels",
                                                 isCursorScreen: false, displayWidthInPoints: Int(crop.width), displayHeightInPoints: Int(crop.height),
                                                 displayFrame: CGRect(origin: .zero, size: crop.size),
                                                 screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
        var request = LunoBrainRequest(userTranscript: "Find: \(target)\nThe image is \(protected.width)×\(protected.height) pixels.",
                                       screenCaptures: [cropCapture], conversationHistory: [])
        request.plannerInstructions = Self.precisionInstructions
        request.effort = "low"
        guard let reply = try? await complete(request), let point = Self.parsePoint(reply.text) else { return nil }
        return DrawingGeometry.displayPoint(ofCropPixel: point, cropRect: crop,
                                            cropPixelSize: CGSize(width: protected.width, height: protected.height))
    }

    nonisolated static func parsePoint(_ text: String) -> CGPoint? {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let object = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)) as? [String: Any],
              let x = (object["x"] as? NSNumber)?.doubleValue, let y = (object["y"] as? NSNumber)?.doubleValue, x >= 0, y >= 0 else { return nil }
        return CGPoint(x: x, y: y)
    }

    /// Grounds one mark: OCR first, then the precision pass. Nil: leave it where it is.
    func ground(_ mark: ScreenMark, on capture: CompanionScreenCapture, boxes: [OCRBox], precision: Bool = true) async -> ScreenMark? {
        guard let target = mark.target else { return nil }
        if let box = Self.match(target: target, near: mark.center, in: boxes) { return Self.snap(mark, to: box) }
        let extent = [.circle, .box, .highlight, .underline, .bracket].contains(mark.kind)
            ? CGSize(width: abs(mark.end.x - mark.start.x), height: abs(mark.end.y - mark.start.y)) : .zero
        guard precision, let point = await precisePoint(of: target, near: mark.center, extent: extent, on: capture) else { return nil }
        // A "refinement" far from the first guess is more likely a mistake.
        guard DrawingGeometry.distance(point, mark.center) <= max(cropSide, max(extent.width, extent.height)) * 0.75 else { return nil }
        return Self.moved(mark, to: point)
    }

    /// A display area at its native resolution, without Luno's own windows (its drawings).
    static func captureRegion(_ capture: CompanionScreenCapture, _ rect: CGRect) async throws -> CGImage {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let wanted = DrawingGeometry.displayRectCG(capture.displayFrame, primaryHeight: primaryHeight)
        guard let display = content.displays.first(where: { abs($0.frame.minX - wanted.minX) < 2 && abs($0.frame.minY - wanted.minY) < 2 })
                ?? content.displays.first else { throw BrainFailure("No display to capture.") }
        let own = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: display, excludingWindows: own)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = rect
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(1, Int(rect.width * scale))
        configuration.height = max(1, Int(rect.height * scale))
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
