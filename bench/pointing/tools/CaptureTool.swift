// Guided capture of labelled pointing cases. Run through bench/pointing/capture.sh.
// For each row of cases.tsv without a folder yet: you put the target app in
// front and rest the mouse on the target; the tool saves a native-resolution
// screenshot of that display, the true target box (the Accessibility element
// under the mouse, or two corners you mark) and the app's Accessibility
// elements, then shows a preview with the box drawn so you can check it.
import AppKit
import ScreenCaptureKit

@main
struct CaptureTool {
    struct CaseRow {
        let id, app, target, question: String
    }

    static func main() async {
        let arguments = CommandLine.arguments
        let benchDirectory = URL(fileURLWithPath: arguments.count > 1 ? arguments[1] : "bench/pointing")
        let onlyCaseID = arguments.firstIndex(of: "--retake").flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        do {
            guard AXIsProcessTrusted() else {
                print("""
                This terminal needs Accessibility (to read the element under the mouse) and Screen Recording.
                System Settings → Privacy & Security → Accessibility and Screen & System Audio Recording:
                turn on your terminal app (Terminal, iTerm or Visual Studio Code), quit and reopen it, then run again.
                """)
                exit(2)
            }
            let rows = try loadRows(from: benchDirectory.appendingPathComponent("cases.tsv"))
            let pending = rows.filter { row in
                if let onlyCaseID { return row.id == onlyCaseID }
                return !FileManager.default.fileExists(atPath: benchDirectory.appendingPathComponent("cases/\(row.id)/case.json").path)
            }
            guard !pending.isEmpty else {
                print("All \(rows.count) cases in cases.tsv are captured. Use --retake <id> to redo one.")
                return
            }
            print("\(rows.count - pending.count)/\(rows.count) cases already captured; \(pending.count) to go. Ctrl-C stops; progress is kept.\n")
            for (index, row) in pending.enumerated() {
                try await capture(row, number: index + 1, of: pending.count, into: benchDirectory.appendingPathComponent("cases/\(row.id)"))
            }
            print("\nDone. Run bench/pointing/run.sh to measure raw vs snapped hit rate.")
        } catch {
            print("FAIL  \(error.localizedDescription)")
            exit(1)
        }
    }

    static func loadRows(from url: URL) throws -> [CaseRow] {
        try String(contentsOf: url, encoding: .utf8).split(separator: "\n").compactMap { line in
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard columns.count >= 4, !columns[0].hasPrefix("#"), columns[0] != "id" else { return nil }
            return CaseRow(id: columns[0], app: columns[1], target: columns[2], question: columns[3])
        }
    }

    static func capture(_ row: CaseRow, number: Int, of total: Int, into directory: URL) async throws {
        while true {
            print("━━ [\(number)/\(total)] \(row.id) · \(row.app)")
            print("   Target:   \(row.target)")
            print("   Question: \"\(row.question)\"")
            print("   Press Enter, switch to \(row.app) within 5 s and rest the mouse on the target (s = skip).", terminator: " ")
            if readLine()?.lowercased() == "s" { print("   Skipped.\n"); return }
            try await countdown(seconds: 5)

            let mouseLocation = NSEvent.mouseLocation
            guard let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) }),
                  let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID else {
                print("   Couldn't find the display under the mouse. Try again.")
                continue
            }
            let displayFrame = screen.frame
            let mainDisplayHeight = NSScreen.screens.first?.frame.height ?? displayFrame.height
            let displayOriginInGlobalCG = CGPoint(x: displayFrame.minX, y: mainDisplayHeight - displayFrame.maxY)
            let mouseInGlobalCG = CGPoint(x: mouseLocation.x, y: mainDisplayHeight - mouseLocation.y)
            let mouseInDisplay = CGPoint(x: mouseLocation.x - displayFrame.minX, y: displayFrame.maxY - mouseLocation.y)

            let (screenshot, pixelScale) = try await captureDisplay(displayID)
            guard let owner = windowOwnerUnderMouse(mouseInGlobalCG) else {
                print("   No app window under the mouse. Try again.")
                continue
            }
            let displayRectInGlobalCG = CGRect(origin: displayOriginInGlobalCG, size: displayFrame.size)
            let elements = AccessibilityElementLocator.candidates(
                in: displayRectInGlobalCG, processID: owner.processID, hitTestPoint: mouseInGlobalCG,
                maximumElementCount: 12_000, timeBudget: .seconds(10)
            ).map { element in
                var local = element
                local.frame = element.frame.offsetBy(dx: -displayOriginInGlobalCG.x, dy: -displayOriginInGlobalCG.y)
                return local
            }
            let elementUnderMouse = elements
                .filter { $0.frame.contains(mouseInDisplay) && $0.frame.width <= PointSnapper.maximumTargetSize.width && $0.frame.height <= PointSnapper.maximumTargetSize.height }
                .min { $0.frame.width * $0.frame.height < $1.frame.width * $1.frame.height }
            print("   📸 \(screenshot.width)×\(screenshot.height) px of \(owner.name) · \(elements.count) Accessibility elements")

            var targetBox: CGRect
            var targetBoxSource: String
            if let elementUnderMouse {
                targetBox = elementUnderMouse.frame
                targetBoxSource = "accessibility"
                print("   Proposed box: \(elementUnderMouse.role ?? "element") '\(elementUnderMouse.texts.first ?? "")' \(describe(targetBox))")
            } else {
                print("   No Accessibility element under the mouse; mark the box by hand.")
                targetBox = try await markCorners(displayFrame: displayFrame)
                targetBoxSource = "manual"
            }

            while true {
                let previewURL = directory.appendingPathComponent("preview.png")
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try PointingBenchCase.writePNG(drawBox(targetBox, on: screenshot, pixelScale: pixelScale), to: previewURL)
                print("   Preview: \(previewURL.path)")
                print("   [Enter] keep · m = mark corners by hand · o = open preview · r = retake screenshot", terminator: " ")
                let answer = readLine()?.lowercased() ?? ""
                if answer == "o" { NSWorkspace.shared.open(previewURL); continue }
                if answer == "m" {
                    targetBox = try await markCorners(displayFrame: displayFrame)
                    targetBoxSource = "manual"
                    continue
                }
                if answer == "r" { break }
                let benchCase = PointingBenchCase(
                    id: row.id, app: row.app, question: row.question, target: row.target,
                    displayWidthInPoints: displayFrame.width, displayHeightInPoints: displayFrame.height, pixelScale: pixelScale,
                    targetBox: targetBox, targetBoxSource: targetBoxSource, frontmostBundleIdentifier: owner.bundleIdentifier,
                    accessibilityElements: elements, capturedAt: Date()
                )
                try benchCase.save(to: directory, screenshot: screenshot)
                print("   Saved \(directory.path)\n")
                return
            }
        }
    }

    static func countdown(seconds: Int) async throws {
        for remaining in stride(from: seconds, to: 0, by: -1) {
            print("\(remaining)…", terminator: " ")
            fflush(stdout)
            try await Task.sleep(for: .seconds(1))
        }
        print("")
    }

    /// Two hovers, so it works over any app without clicking into it.
    static func markCorners(displayFrame: CGRect) async throws -> CGRect {
        func hover(_ corner: String) async throws -> CGPoint {
            print("   Press Enter, then hover the target's \(corner) corner within 4 s.", terminator: " ")
            _ = readLine()
            try await countdown(seconds: 4)
            let location = NSEvent.mouseLocation
            return CGPoint(x: location.x - displayFrame.minX, y: displayFrame.maxY - location.y)
        }
        let topLeft = try await hover("TOP-LEFT")
        let bottomRight = try await hover("BOTTOM-RIGHT")
        let box = CGRect(x: min(topLeft.x, bottomRight.x), y: min(topLeft.y, bottomRight.y),
                         width: abs(bottomRight.x - topLeft.x), height: abs(bottomRight.y - topLeft.y))
        print("   Marked box \(describe(box))")
        return box
    }

    static func captureDisplay(_ displayID: CGDirectDisplayID) async throws -> (CGImage, Double) {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
            throw BenchFailure("ScreenCaptureKit can't see this display. Is Screen Recording on for this terminal?")
        }
        let filter = SCContentFilter(display: display, excludingWindows: [])
        let pixelScale = Double(filter.pointPixelScale)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(Double(display.width) * pixelScale)
        configuration.height = Int(Double(display.height) * pixelScale)
        configuration.showsCursor = false
        return (try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration), pixelScale)
    }

    /// The topmost normal window under the mouse. NSWorkspace's frontmost
    /// app goes stale in a command-line tool without a run loop.
    static func windowOwnerUnderMouse(_ mouseInGlobalCG: CGPoint) -> (processID: pid_t, name: String, bundleIdentifier: String?)? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        let ownProcessID = ProcessInfo.processInfo.processIdentifier
        for window in windows {
            guard (window[kCGWindowLayer as String] as? Int) == 0,
                  let processID = window[kCGWindowOwnerPID as String] as? pid_t, processID != ownProcessID,
                  let boundsDictionary = window[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary), bounds.contains(mouseInGlobalCG) else { continue }
            let application = NSRunningApplication(processIdentifier: processID)
            return (processID, application?.localizedName ?? (window[kCGWindowOwnerName as String] as? String ?? "app"), application?.bundleIdentifier)
        }
        return nil
    }

    static func drawBox(_ box: CGRect, on image: CGImage, pixelScale: Double) -> CGImage {
        let width = image.width, height = image.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Core Graphics is bottom-left origin; the box is top-left points.
        let pixelBox = CGRect(x: box.minX * pixelScale, y: Double(height) - box.maxY * pixelScale,
                              width: box.width * pixelScale, height: box.height * pixelScale)
        context.setStrokeColor(NSColor.systemRed.cgColor)
        context.setLineWidth(3 * pixelScale)
        context.stroke(pixelBox.insetBy(dx: -2 * pixelScale, dy: -2 * pixelScale))
        return context.makeImage() ?? image
    }

    static func describe(_ box: CGRect) -> String {
        "at \(Int(box.minX)),\(Int(box.minY)) size \(Int(box.width))×\(Int(box.height)) pt"
    }
}
