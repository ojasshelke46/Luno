//
//  PointingTargetRefiner.swift
//  Luno
//
//  Runs pointing snap for one [POINT]: the frontmost app's Accessibility
//  elements and Vision OCR on a native-resolution crop, gathered in
//  parallel under one deadline, then `PointSnapper` picks the target.
//  The cursor starts flying to the raw point immediately; when the snapped
//  point arrives the flight bends to it (see `BlueCursorView`).
//
//  Every snap logs raw vs snapped coordinates to Console (subsystem
//  in.luno.app, category pointing) and to the turn's `point_snapped` stage.
//

import AppKit
import ApplicationServices
import ImageIO
import os

@MainActor
enum PointingTargetRefiner {
    /// Past this, the cursor keeps the raw point: the flight is landing.
    static let deadline: Duration = .milliseconds(500)
    static let searchRadius = PointSnapper.defaultSearchRadius
    private static let logger = Logger(subsystem: "in.luno.app", category: "pointing")

    struct Outcome {
        /// Display-local points, top-left origin.
        let result: PointSnapResult
        let snappedAppKitPoint: CGPoint
        let rawAppKitPoint: CGPoint
        /// nil when that source was unavailable or missed the deadline.
        let accessibilityCandidateCount: Int?
        let textCandidateCount: Int?
        let elapsedMilliseconds: Int
        let label: String

        var summary: String {
            func format(_ point: CGPoint) -> String { "(\(Int(point.x.rounded())),\(Int(point.y.rounded())))" }
            let sources = "ax \(accessibilityCandidateCount.map(String.init) ?? "–") · ocr \(textCandidateCount.map(String.init) ?? "–") · \(elapsedMilliseconds)ms"
            guard let candidate = result.matchedCandidate else {
                return "raw \(format(result.rawPoint)) kept · no match for '\(label)' · \(sources)"
            }
            let source = candidate.source == .accessibility ? (candidate.role ?? "ax") : "ocr"
            let score = String(format: "%.2f", result.matchScore)
            return "raw \(format(result.rawPoint)) → snapped \(format(result.snappedPoint)) Δ\(Int(result.snapDistance.rounded()))pt · \(source) '\(result.matchedText ?? "")' \(score) · \(sources)"
        }
    }

    static func refine(rawAppKitPoint: CGPoint, label: String, capture: CompanionScreenCapture) async -> Outcome {
        let startedAt = ContinuousClock.now
        let displayFrame = capture.displayFrame
        let rawPoint = CGPoint(x: rawAppKitPoint.x - displayFrame.minX, y: displayFrame.maxY - rawAppKitPoint.y)
        // Accessibility frames are global Core Graphics coordinates: top-left
        // origin at the main display (the AppKit screen at 0,0).
        let mainDisplayHeight = NSScreen.screens.first?.frame.height ?? displayFrame.height
        let displayOriginInGlobalCG = CGPoint(x: displayFrame.minX, y: mainDisplayHeight - displayFrame.maxY)

        let accessibilityTask = makeAccessibilityTask(rawPoint: rawPoint, displayOriginInGlobalCG: displayOriginInGlobalCG)
        let textTask = makeTextRecognitionTask(rawPoint: rawPoint, capture: capture)

        let deadlineInstant = startedAt + deadline
        async let accessibilityCandidates = value(of: accessibilityTask, before: deadlineInstant)
        async let textCandidates = value(of: textTask, before: deadlineInstant)
        let (foundAccessibilityCandidates, foundTextCandidates) = await (accessibilityCandidates, textCandidates)

        let result = PointSnapper.snap(
            rawPoint: rawPoint,
            label: label,
            candidates: (foundAccessibilityCandidates ?? []) + (foundTextCandidates ?? []),
            radius: searchRadius
        )
        let snappedAppKitPoint = CGPoint(x: result.snappedPoint.x + displayFrame.minX, y: displayFrame.maxY - result.snappedPoint.y)
        let elapsed = startedAt.duration(to: .now).components
        let outcome = Outcome(
            result: result,
            snappedAppKitPoint: snappedAppKitPoint,
            rawAppKitPoint: rawAppKitPoint,
            accessibilityCandidateCount: foundAccessibilityCandidates?.count,
            textCandidateCount: foundTextCandidates?.count,
            elapsedMilliseconds: Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000),
            label: label
        )
        logger.info("🎯 \(outcome.summary, privacy: .public)")
        return outcome
    }

    private static func makeAccessibilityTask(rawPoint: CGPoint, displayOriginInGlobalCG: CGPoint) -> Task<[PointingCandidate], Never>? {
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        guard AXIsProcessTrusted(),
              let frontmostProcessID = NSWorkspace.shared.frontmostApplication?.processIdentifier,
              frontmostProcessID != ownProcessID else { return nil }
        let rawPointInGlobalCG = CGPoint(x: rawPoint.x + displayOriginInGlobalCG.x, y: rawPoint.y + displayOriginInGlobalCG.y)
        let searchRect = PointSnapper.accessibilitySearchRect(around: rawPointInGlobalCG, radius: searchRadius)
        return Task.detached(priority: .userInitiated) {
            AccessibilityElementLocator.candidates(in: searchRect, processID: frontmostProcessID, hitTestPoint: rawPointInGlobalCG)
                .map { candidate in
                    var displayLocal = candidate
                    displayLocal.frame = candidate.frame.offsetBy(dx: -displayOriginInGlobalCG.x, dy: -displayOriginInGlobalCG.y)
                    return displayLocal
                }
        }
    }

    private static func makeTextRecognitionTask(rawPoint: CGPoint, capture: CompanionScreenCapture) -> Task<[PointingCandidate], Never> {
        let displayBounds = CGRect(x: 0, y: 0, width: capture.displayWidthInPoints, height: capture.displayHeightInPoints)
        let region = PointSnapper.textRecognitionRect(around: rawPoint, radius: searchRadius).intersection(displayBounds).integral
        return Task {
            guard !region.isNull, !region.isEmpty else { return [] }
            // A fresh native-resolution crop reads small UI text far better
            // than the downscaled key-down JPEG, which is the fallback.
            let nativeImage = try? await CompanionScreenCaptureUtility.captureNativeRegion(region, onDisplayWithFrame: capture.displayFrame)
            guard let image = nativeImage ?? cropFromKeyDownScreenshot(capture, region: region) else { return [] }
            let sendableImage = SendableImage(image: image)
            return await Task.detached(priority: .userInitiated) {
                (try? ScreenTextLocator.candidates(in: sendableImage.image, imageFrame: region)) ?? []
            }.value
        }
    }

    private static func cropFromKeyDownScreenshot(_ capture: CompanionScreenCapture, region: CGRect) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(capture.imageData as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let horizontalScale = CGFloat(capture.screenshotWidthInPixels) / CGFloat(capture.displayWidthInPoints)
        let verticalScale = CGFloat(capture.screenshotHeightInPixels) / CGFloat(capture.displayHeightInPoints)
        let pixelRect = CGRect(x: region.minX * horizontalScale, y: region.minY * verticalScale,
                               width: region.width * horizontalScale, height: region.height * verticalScale).integral
        return image.cropping(to: pixelRect)
    }

    /// The task's value, or nil if it isn't ready by `deadline`. The task
    /// itself is left to finish (each source bounds its own work).
    nonisolated private static func value(of task: Task<[PointingCandidate], Never>?, before deadline: ContinuousClock.Instant) async -> [PointingCandidate]? {
        guard let task else { return nil }
        return await withTaskGroup(of: [PointingCandidate]?.self) { group in
            group.addTask { await task.value }
            group.addTask {
                try? await Task.sleep(until: deadline, clock: .continuous)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
    }
}

/// CGImage is immutable; this lets a crop cross into the OCR task.
private struct SendableImage: @unchecked Sendable {
    let image: CGImage
}
