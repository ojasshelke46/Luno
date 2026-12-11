//
//  CompanionScreenCaptureUtility.swift
//  Luno
//
//  Standalone screenshot capture for the companion voice flow.
//  Decoupled from the legacy ScreenshotManager so the companion mode
//  can capture screenshots independently without session state.
//

import AppKit
import ApplicationServices
import ScreenCaptureKit

struct CompanionScreenCapture {
    let protectedImage: ShieldedJPEG
    var imageData: Data { protectedImage.data }
    let label: String
    let isCursorScreen: Bool
    let displayWidthInPoints: Int
    let displayHeightInPoints: Int
    let displayFrame: CGRect
    let screenshotWidthInPixels: Int
    let screenshotHeightInPixels: Int

    /// The same capture with set-of-marks boxes drawn on it (Prompt 12K).
    func marked(_ marks: [(rect: CGRect, label: String)]) -> CompanionScreenCapture {
        guard let image = protectedImage.marked(marks) else { return self }
        return CompanionScreenCapture(protectedImage: image, label: label, isCursorScreen: isCursorScreen, displayWidthInPoints: displayWidthInPoints,
                                      displayHeightInPoints: displayHeightInPoints, displayFrame: displayFrame,
                                      screenshotWidthInPixels: screenshotWidthInPixels, screenshotHeightInPixels: screenshotHeightInPixels)
    }
}

@MainActor
enum CompanionScreenCaptureUtility {
    /// The last key-down's per-display filters (own windows excluded), kept
    /// so pointing snap can grab a native-resolution crop in one fast call
    /// without asking ScreenCaptureKit for shareable content again.
    private static var recentDisplayFilters: [(displayFrame: CGRect, filter: SCContentFilter)] = []

    /// Captures all connected displays as JPEG data, labeling each with
    /// whether the user's cursor is on that screen. This gives the AI
    /// full context across multiple monitors.
    static func captureAllScreensAsJPEG() async throws -> [CompanionScreenCapture] {
        guard AXIsProcessTrusted() else { throw BrainFailure("Accessibility access is required to inspect secure fields.") }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)

        guard !content.displays.isEmpty else {
            throw NSError(domain: "CompanionScreenCapture", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "No display available for capture"])
        }

        let mouseLocation = NSEvent.mouseLocation

        // Exclude all windows belonging to this app so the AI sees
        // only the user's content, not our overlays or panels.
        let ownAppWindows = content.windows.filter { window in
            window.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
        }

        let visibleWindows = content.windows.filter { $0.isOnScreen && !ownAppWindows.contains($0) }
        let secureRegions = Task {
            await SecureFieldLocator.regions(in: visibleWindows.map {
                SecureFieldLocator.Window(pid: $0.owningApplication?.processID ?? -1, frame: $0.frame)
            })
        }

        // Build a lookup from display ID to NSScreen so we can use AppKit-coordinate
        // frames instead of CG-coordinate frames. NSEvent.mouseLocation and NSScreen.frame
        // both use AppKit coordinates (bottom-left origin), while SCDisplay.frame uses
        // Core Graphics coordinates (top-left origin). On multi-display setups, the Y
        // origins differ for secondary displays, which breaks cursor-contains checks
        // and downstream coordinate conversions.
        var nsScreenByDisplayID: [CGDirectDisplayID: NSScreen] = [:]
        for screen in NSScreen.screens {
            if let screenNumber = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID {
                nsScreenByDisplayID[screenNumber] = screen
            }
        }

        // Sort displays so the cursor screen is always first
        let sortedDisplays = content.displays.sorted { displayA, displayB in
            let frameA = nsScreenByDisplayID[displayA.displayID]?.frame ?? displayA.frame
            let frameB = nsScreenByDisplayID[displayB.displayID]?.frame ?? displayB.frame
            let aContainsCursor = frameA.contains(mouseLocation)
            let bContainsCursor = frameB.contains(mouseLocation)
            if aContainsCursor != bContainsCursor { return aContainsCursor }
            return false
        }

        // Keep ScreenCaptureKit objects on the main actor. Each job suspends
        // inside captureImage, so every display can capture concurrently.
        let captures = sortedDisplays.enumerated().map { index, display in
            let frame = nsScreenByDisplayID[display.displayID]?.frame ?? display.frame
            return Task {
                try await captureDisplay(display, number: index + 1, displayFrame: frame,
                                         isCursorScreen: frame.contains(mouseLocation), ownAppWindows: ownAppWindows, secureRegions: secureRegions)
            }
        }
        recentDisplayFilters = sortedDisplays.map { display in
            (nsScreenByDisplayID[display.displayID]?.frame ?? display.frame, SCContentFilter(display: display, excludingWindows: ownAppWindows))
        }
        return try await withTaskCancellationHandler {
            defer { captures.forEach { $0.cancel() } }
            var screens: [CompanionScreenCapture] = []
            for capture in captures { screens.append(try await capture.value) }
            return screens
        } onCancel: {
            secureRegions.cancel()
            captures.forEach { $0.cancel() }
        }
    }

    private static func captureDisplay(_ display: SCDisplay, number: Int, displayFrame: CGRect,
                                       isCursorScreen: Bool, ownAppWindows: [SCWindow], secureRegions: Task<[CGRect], Never>) async throws -> CompanionScreenCapture {
        try Task.checkCancellation()
        let filter = SCContentFilter(display: display, excludingWindows: ownAppWindows)

        let configuration = SCStreamConfiguration()
        // Inspect native pixels first so reducing a Retina screenshot to 1280
        // pixels cannot make small secrets unreadable to local recognition.
        configuration.width = max(1, Int(filter.contentRect.width * CGFloat(filter.pointPixelScale)))
        configuration.height = max(1, Int(filter.contentRect.height * CGFloat(filter.pointPixelScale)))

        let cgImage = try await SCScreenshotManager.captureImage(
            contentFilter: filter,
            configuration: configuration
        )

        let regions = await secureRegions.value
        try Task.checkCancellation()
        let displayBounds = display.frame
        let protection = Task.detached(priority: .userInitiated) {
            try PrivacyShield.protect(cgImage, display: displayBounds, secureFields: regions)
        }
        let protected = try await withTaskCancellationHandler { try await protection.value } onCancel: { protection.cancel() }

        let screenLabel = "screen\(number) · \(protected.width)×\(protected.height) pixels" + (isCursorScreen ? " · cursor here" : "")

        return CompanionScreenCapture(
            protectedImage: protected,
            label: screenLabel,
            isCursorScreen: isCursorScreen,
            displayWidthInPoints: Int(displayFrame.width),
            displayHeightInPoints: Int(displayFrame.height),
            displayFrame: displayFrame,
            screenshotWidthInPixels: protected.width,
            screenshotHeightInPixels: protected.height
        )
    }

    /// Captures `regionInDisplayPoints` (display-local, top-left origin) at
    /// the display's native pixel density, for OCR. nil when this display
    /// wasn't part of the last key-down capture.
    static func captureNativeRegion(_ regionInDisplayPoints: CGRect, onDisplayWithFrame displayFrame: CGRect) async throws -> CGImage? {
        guard let filter = recentDisplayFilters.first(where: { $0.displayFrame == displayFrame })?.filter else { return nil }
        let displayBounds = CGRect(origin: .zero, size: displayFrame.size)
        let region = regionInDisplayPoints.intersection(displayBounds).integral
        guard !region.isNull, region.width >= 8, region.height >= 8 else { return nil }
        let pixelScale = CGFloat(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.sourceRect = region
        configuration.width = Int(region.width * pixelScale)
        configuration.height = Int(region.height * pixelScale)
        configuration.showsCursor = false
        return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
    }
}
