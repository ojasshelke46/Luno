//
//  ExplainRequest.swift
//  Luno
//
//  Explain Mode (12L): working out what "this" is, and what the brain gets.
//
//  "This" is, in order: what the user inked while asking (any stroke, not
//  only a circle), else the element under the cursor (when it's a thing,
//  not a whole window or page), else the front window, else the screen.
//
//  The brain gets three shielded images (the screen as captured, the same
//  with the user's ink in red, and the target enlarged with 20% around it),
//  the ink's shape and box in pixels, and the question with a marker where
//  the ink started, so "how does [ink] this part work" keeps its meaning.
//

import AppKit
import ApplicationServices

nonisolated struct ExplainTarget: Equatable, Sendable {
    enum Source: String, Sendable { case ink, element, window, screen }
    var source: Source
    /// Global Core Graphics rectangle (points, top-left origin of the main display).
    var rect: CGRect
    var description: String
    /// The ink, global CG points.
    var strokes: [[CGPoint]] = []
    var inkStartedAt: TimeInterval?
}

nonisolated enum ExplainTargetResolver {
    /// A trail shorter than this is a held key with a twitch, not ink.
    static let minimumInkLength: CGFloat = 14
    /// An element bigger than this share of the screen is a page or pane, not "this".
    static let largestElementShare: CGFloat = 0.6
    /// The smallest box a tap or a short line marks.
    static let minimumInkBox = CGSize(width: 90, height: 64)

    static func isInk(_ path: CirclePath) -> Bool {
        path.points.count >= 3 && path.length >= minimumInkLength
    }

    /// What the stroke looks like, in words the brain understands.
    static func shape(of path: CirclePath) -> String {
        let box = path.bounds
        guard let first = path.points.first, let last = path.points.last else { return "a mark" }
        if path.isSelection { return "circled" }
        if box.width < 20 && box.height < 20 { return "tapped" }
        if box.height < max(box.width * 0.25, 14) { return "underlined" }
        if box.width < max(box.height * 0.25, 14) { return "drew a vertical line beside" }
        let closes = hypot(last.x - first.x, last.y - first.y) < max(box.width, box.height) * 0.3
        return closes ? "circled" : "drew a line across"
    }

    /// The box the ink is about: its bounds, at least `minimumInkBox`, kept on screen.
    static func inkRect(_ path: CirclePath, screen: CGRect) -> CGRect {
        var rect = path.bounds
        if path.isSelection == false, shape(of: path) == "underlined" {
            // An underline marks what's above it.
            rect = CGRect(x: rect.minX, y: rect.minY - 40, width: rect.width, height: rect.height + 46)
        }
        let grow = CGSize(width: max(0, minimumInkBox.width - rect.width) / 2, height: max(0, minimumInkBox.height - rect.height) / 2)
        rect = rect.insetBy(dx: -grow.width, dy: -grow.height)
        let kept = rect.intersection(screen)
        return kept.isNull ? rect : kept
    }

    /// Ink, then the element under the cursor, then the front window, then the screen.
    static func resolve(stroke: CirclePath?, element: (rect: CGRect, name: String)?, window: (rect: CGRect, title: String)?, screen: CGRect) -> ExplainTarget {
        if let stroke, isInk(stroke) {
            return ExplainTarget(source: .ink, rect: inkRect(stroke, screen: screen), description: "what the user \(shape(of: stroke))",
                                 strokes: [stroke.points], inkStartedAt: stroke.times.first)
        }
        if let element, element.rect.width >= 8, element.rect.height >= 8,
           element.rect.width * element.rect.height <= screen.width * screen.height * largestElementShare {
            return ExplainTarget(source: .element, rect: element.rect.intersection(screen), description: "the thing under the pointer: \(element.name)")
        }
        if let window, !window.rect.isEmpty {
            return ExplainTarget(source: .window, rect: window.rect.intersection(screen), description: "the front window: \(window.title)")
        }
        return ExplainTarget(source: .screen, rect: screen, description: "the whole screen")
    }

    /// `rect` grown by `fraction` of its size on every side, kept inside `bounds`.
    static func expanded(_ rect: CGRect, by fraction: CGFloat = 0.2, within bounds: CGRect) -> CGRect {
        let grown = rect.insetBy(dx: -rect.width * fraction, dy: -rect.height * fraction)
        let kept = grown.intersection(bounds)
        return kept.isNull ? rect : kept.integral
    }

    /// The question with "[ink]" where the user started drawing, from the live partials heard so far.
    static func aligned(transcript: String, partials: [(time: TimeInterval, text: String)], inkStartedAt: TimeInterval?) -> String {
        guard let inkStartedAt else { return transcript }
        let heard = partials.last { $0.time <= inkStartedAt }?.text ?? ""
        let wordsBefore = heard.split(whereSeparator: \.isWhitespace).count
        var words = transcript.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return transcript }
        words.insert("[ink]", at: min(wordsBefore, words.count))
        return words.joined(separator: " ")
    }

    /// The pixel box of a global CG rect in a capture.
    static func pixelBox(of rect: CGRect, in capture: CompanionScreenCapture, primaryHeight: CGFloat) -> CGRect {
        let display = CGRect(x: capture.displayFrame.minX, y: primaryHeight - capture.displayFrame.maxY,
                             width: capture.displayFrame.width, height: capture.displayFrame.height)
        let scaleX = CGFloat(capture.screenshotWidthInPixels) / max(display.width, 1)
        let scaleY = CGFloat(capture.screenshotHeightInPixels) / max(display.height, 1)
        return CGRect(x: (rect.minX - display.minX) * scaleX, y: (rect.minY - display.minY) * scaleY,
                      width: rect.width * scaleX, height: rect.height * scaleY).integral
            .intersection(CGRect(x: 0, y: 0, width: capture.screenshotWidthInPixels, height: capture.screenshotHeightInPixels))
    }

    static func pixelPoint(_ point: CGPoint, in capture: CompanionScreenCapture, primaryHeight: CGFloat) -> CGPoint {
        let box = pixelBox(of: CGRect(origin: point, size: CGSize(width: 0.01, height: 0.01)), in: capture, primaryHeight: primaryHeight)
        let display = CGRect(x: capture.displayFrame.minX, y: primaryHeight - capture.displayFrame.maxY,
                             width: capture.displayFrame.width, height: capture.displayFrame.height)
        let scaleX = CGFloat(capture.screenshotWidthInPixels) / max(display.width, 1)
        let scaleY = CGFloat(capture.screenshotHeightInPixels) / max(display.height, 1)
        return box.isNull ? CGPoint(x: (point.x - display.minX) * scaleX, y: (point.y - display.minY) * scaleY) : box.origin
    }
}

/// Reading what's under the pointer and in front (Accessibility, bounded and on device).
@MainActor
enum ExplainTargetReader {
    static let ignoredRoles: Set<String> = ["AXWindow", "AXScrollArea", "AXWebArea", "AXSplitGroup", "AXApplication", "AXLayoutArea"]

    /// The element at a global CG point in another app, with a name for it.
    static func element(at point: CGPoint) -> (rect: CGRect, name: String)? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()
        AXUIElementSetMessagingTimeout(system, 0.15)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(system, Float(point.x), Float(point.y), &hit) == .success, let hit else { return nil }
        var pid: pid_t = 0
        AXUIElementGetPid(hit, &pid)
        guard pid != ProcessInfo.processInfo.processIdentifier else { return nil }
        let role = string(hit, kAXRoleAttribute) ?? ""
        guard !ignoredRoles.contains(role), let frame = frame(hit) else { return nil }
        let name = [string(hit, kAXTitleAttribute), string(hit, kAXDescriptionAttribute), string(hit, kAXValueAttribute).map { String($0.prefix(80)) }]
            .compactMap { $0 }.first { !$0.isEmpty } ?? role.replacingOccurrences(of: "AX", with: "").lowercased()
        return (frame, name)
    }

    /// The front app's focused window (global CG), with its title.
    static func frontWindow() -> (rect: CGRect, title: String)? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.15)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(application, kAXFocusedWindowAttribute as CFString, &window) == .success, let window,
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        let element = unsafeDowncast(window as AnyObject, to: AXUIElement.self)
        guard let frame = frame(element) else { return nil }
        return (frame, [app.localizedName, string(element, kAXTitleAttribute)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
    }

    private static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        AXUIElementCopyAttributeValue(element, attribute as CFString, &value)
        return value as? String
    }

    /// AX frames are global CG already (top-left origin).
    private static func frame(_ element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var position = CGPoint.zero, size = CGSize.zero
        // Both are AXValues when the copy succeeds.
        AXValueGetValue(unsafeDowncast(positionValue as AnyObject, to: AXValue.self), .cgPoint, &position)
        AXValueGetValue(unsafeDowncast(sizeValue as AnyObject, to: AXValue.self), .cgSize, &size)
        return size.width > 0 && size.height > 0 ? CGRect(origin: position, size: size) : nil
    }
}

/// The brain request for one explanation, and what the session needs to mark the screen.
@MainActor
struct ExplainRequest {
    var brainRequest: LunoBrainRequest
    /// The capture the spec's mark coordinates refer to (screen 1).
    var markCaptures: [CompanionScreenCapture]
    /// The target in screen 1's pixels (where an outline goes when the spec gives no box).
    var targetPixels: CGRect?
    var target: ExplainTarget

    static let maxOutputTokens = 7000

    static func build(question: String, languageCode: String?, target: ExplainTarget, captures: [CompanionScreenCapture],
                      partials: [(time: TimeInterval, text: String)], history: [(userTranscript: String, assistantResponse: String)],
                      memory: String?) -> ExplainRequest {
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let centre = CGPoint(x: target.rect.midX, y: target.rect.midY)
        let screenCapture = CircleImages.capture(containing: CGRect(origin: centre, size: .zero), in: captures, primaryHeight: primaryHeight) ?? captures.first
        var images: [CompanionScreenCapture] = []
        var targetPixels: CGRect?
        var inkNote = ""
        if let screenCapture {
            images.append(relabelled(screenCapture, "screen1 · the user's screen as captured"))
            let box = ExplainTargetResolver.pixelBox(of: target.rect, in: screenCapture, primaryHeight: primaryHeight)
            targetPixels = box.isNull || box.isEmpty ? nil : box
            if !target.strokes.isEmpty {
                let strokes = target.strokes.map { $0.map { ExplainTargetResolver.pixelPoint($0, in: screenCapture, primaryHeight: primaryHeight) } }
                if let inked = screenCapture.protectedImage.inked(strokes, color: LunoDS.cgColor(LunoDS.Colors.errorRed)) {
                    images.append(CompanionScreenCapture(protectedImage: inked, label: "image 2 · the same screen with the user's red ink",
                                                         isCursorScreen: true, displayWidthInPoints: screenCapture.displayWidthInPoints,
                                                         displayHeightInPoints: screenCapture.displayHeightInPoints, displayFrame: screenCapture.displayFrame,
                                                         screenshotWidthInPixels: inked.width, screenshotHeightInPixels: inked.height))
                }
                if let box = targetPixels {
                    inkNote = "The user's ink (\(target.description)) covers pixels \(Int(box.minX)),\(Int(box.minY)) to \(Int(box.maxX)),\(Int(box.maxY)) of screen1.\n"
                }
            } else if let box = targetPixels {
                inkNote = "No ink. \"This\" is \(target.description), at pixels \(Int(box.minX)),\(Int(box.minY)) to \(Int(box.maxX)),\(Int(box.maxY)) of screen1.\n"
            }
            let display = CircleImages.displayRectCG(screenCapture, primaryHeight: primaryHeight)
            let cropRect = ExplainTargetResolver.expanded(target.rect, within: display)
            if target.source != .screen, let (crop, _) = try? CircleImages.crop(cropRect, from: screenCapture, primaryHeight: primaryHeight) {
                images.append(relabelled(crop, "image 3 · \(target.description), enlarged"))
            }
        }
        let aligned = ExplainTargetResolver.aligned(transcript: question, partials: partials, inkStartedAt: target.inkStartedAt)
        let languageName = ExplainInstructions.languageName(for: languageCode, transcript: question)
        let text = """
        \(inkNote)Question\(aligned.contains("[ink]") ? " ([ink] marks when they started drawing)" : ""): \(aligned)
        """
        var request = LunoBrainRequest(userTranscript: text, screenCaptures: images, conversationHistory: Array(history.suffix(4)),
                                       replyLanguageCode: languageCode)
        request.plannerInstructions = ExplainInstructions.system(languageName: languageName, visualHint: ExplainRouter.visualHint(question))
        request.memoryContext = memory
        request.effort = "low"
        request.maxOutputTokens = maxOutputTokens
        return ExplainRequest(brainRequest: request, markCaptures: screenCapture.map { [$0] } ?? [], targetPixels: targetPixels, target: target)
    }

    private static func relabelled(_ capture: CompanionScreenCapture, _ label: String) -> CompanionScreenCapture {
        CompanionScreenCapture(protectedImage: capture.protectedImage, label: "\(label) · \(capture.screenshotWidthInPixels)×\(capture.screenshotHeightInPixels) pixels",
                               isCursorScreen: capture.isCursorScreen, displayWidthInPoints: capture.displayWidthInPoints,
                               displayHeightInPoints: capture.displayHeightInPoints, displayFrame: capture.displayFrame,
                               screenshotWidthInPixels: capture.screenshotWidthInPixels, screenshotHeightInPixels: capture.screenshotHeightInPixels)
    }
}
