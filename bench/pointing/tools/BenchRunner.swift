// Pointing benchmark: raw [POINT] vs snapped, against hand-labelled boxes.
// Run through bench/pointing/run.sh. For each case it asks the brain (the
// installed Codex app-server on your ChatGPT plan, the app's primary brain)
// for a [POINT] on the same 1280 px JPEG the app sends, caches that raw point,
// then snaps it with the app's own PointSnapper using the case's saved
// Accessibility elements and Vision OCR on the native-resolution screenshot.
import AppKit

@main
struct BenchRunner {
    struct RawPoint: Codable {
        var screenshotFingerprint: String
        var label: String
        var x: Double
        var y: Double
        var provider: String
    }

    struct CaseResult: Codable {
        var id: String
        var app: String
        var target: String
        var label: String
        var raw: CGPoint
        var snapped: CGPoint
        var accessibilityOnly: CGPoint
        var textOnly: CGPoint
        var rawHit: Bool
        var snappedHit: Bool
        var accessibilityOnlyHit: Bool
        var textOnlyHit: Bool
        var snapSource: String
        var matchedText: String?
        var textRecognitionMilliseconds: Int
        var error: String?
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    static func run() async throws {
        let arguments = CommandLine.arguments
        func value(after flag: String) -> String? {
            arguments.firstIndex(of: flag).flatMap { arguments.indices.contains($0 + 1) ? arguments[$0 + 1] : nil }
        }
        let benchDirectory = URL(fileURLWithPath: value(after: "--bench") ?? "bench/pointing")
        let documentURL = URL(fileURLWithPath: value(after: "--doc") ?? "docs/pointing-benchmark.md")
        let radius = value(after: "--radius").flatMap(Double.init).map { CGFloat($0) } ?? PointSnapper.defaultSearchRadius

        if arguments.contains("--self-test") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("luno-pointing-selftest-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: directory) }
            let rawPoints = try SyntheticPointingCases.generate(into: directory)
            let results = try await evaluate(casesDirectory: directory, radius: radius) { benchCase, _ in rawPoints[benchCase.id] }
            let report = markdownReport(results, radius: radius, title: "Synthetic self-test (\(results.count) generated cases, scripted raw points)")
            print(report)
            try replaceSection("selftest", in: documentURL, with: report)
            try checkSelfTestExpectations(results)
            return
        }

        let casesDirectory = benchDirectory.appendingPathComponent("cases")
        let rawPointsURL = benchDirectory.appendingPathComponent("results/raw-points.json")
        var rawPoints = (try? JSONDecoder().decode([String: RawPoint].self, from: Data(contentsOf: rawPointsURL))) ?? [:]
        let refresh = arguments.contains("--refresh-raw")
        let codex = CodexProvider()
        defer { codex.close() }
        let router = LunoBrainRouter(providersInPriorityOrder: [codex])

        let results = try await evaluate(casesDirectory: casesDirectory, radius: radius) { benchCase, screenshot in
            let fingerprint = "\(screenshot.width)x\(screenshot.height)-\(benchCase.capturedAt.timeIntervalSince1970)"
            if !refresh, let cached = rawPoints[benchCase.id], cached.screenshotFingerprint == fingerprint {
                return (CGPoint(x: cached.x, y: cached.y), cached.label)
            }
            print("   asking the brain: \(benchCase.id)")
            guard let (point, label) = try await askBrain(router: router, benchCase: benchCase, screenshot: screenshot) else { return nil }
            rawPoints[benchCase.id] = RawPoint(screenshotFingerprint: fingerprint, label: label, x: point.x, y: point.y, provider: codex.displayName)
            try FileManager.default.createDirectory(at: rawPointsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try PointingBenchCase.encoder.encode(rawPoints).write(to: rawPointsURL)
            return (point, label)
        }
        guard !results.isEmpty else {
            throw BenchFailure("No cases in \(casesDirectory.path). Capture them first: bench/pointing/capture.sh")
        }
        try PointingBenchCase.encoder.encode(results).write(to: benchDirectory.appendingPathComponent("results/latest.json"))
        let report = markdownReport(results, radius: radius, title: "Real screenshots (\(results.count) cases, \(codex.displayName) raw points)")
        print(report)
        try replaceSection("results", in: documentURL, with: report)
        print("Updated \(documentURL.path)")
    }

    // MARK: - Evaluation

    static func evaluate(
        casesDirectory: URL,
        radius: CGFloat,
        rawPoint: (PointingBenchCase, CGImage) async throws -> (CGPoint, String)?
    ) async throws -> [CaseResult] {
        let caseDirectories = (try? FileManager.default.contentsOfDirectory(at: casesDirectory, includingPropertiesForKeys: nil)) ?? []
        var results: [CaseResult] = []
        for directory in caseDirectories.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
        where FileManager.default.fileExists(atPath: directory.appendingPathComponent("case.json").path) {
            let (benchCase, screenshot) = try PointingBenchCase.load(from: directory)
            let raw: (CGPoint, String)?
            var failure: String?
            do { raw = try await rawPoint(benchCase, screenshot) } catch { raw = nil; failure = error.localizedDescription }
            guard let (rawPoint, label) = raw else {
                results.append(CaseResult(id: benchCase.id, app: benchCase.app, target: benchCase.target, label: "—", raw: .zero, snapped: .zero,
                                          accessibilityOnly: .zero, textOnly: .zero, rawHit: false, snappedHit: false, accessibilityOnlyHit: false,
                                          textOnlyHit: false, snapSource: "no point", matchedText: nil, textRecognitionMilliseconds: 0,
                                          error: failure ?? "The brain answered [POINT:none]"))
                continue
            }

            let searchRect = PointSnapper.accessibilitySearchRect(around: rawPoint, radius: radius)
            let accessibilityCandidates = benchCase.accessibilityElements.filter { $0.frame.intersects(searchRect) }
            let displayBounds = CGRect(x: 0, y: 0, width: benchCase.displayWidthInPoints, height: benchCase.displayHeightInPoints)
            let region = PointSnapper.textRecognitionRect(around: rawPoint, radius: radius).intersection(displayBounds).integral
            let startedAt = ContinuousClock.now
            var textCandidates: [PointingCandidate] = []
            let scale = benchCase.pixelScale
            if !region.isNull, let crop = screenshot.cropping(to: CGRect(x: region.minX * scale, y: region.minY * scale,
                                                                          width: region.width * scale, height: region.height * scale).integral) {
                textCandidates = try ScreenTextLocator.candidates(in: crop, imageFrame: region)
            }
            let elapsed = startedAt.duration(to: .now).components
            let textMilliseconds = Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000)

            let both = PointSnapper.snap(rawPoint: rawPoint, label: label, candidates: accessibilityCandidates + textCandidates, radius: radius)
            let accessibilityOnly = PointSnapper.snap(rawPoint: rawPoint, label: label, candidates: accessibilityCandidates, radius: radius)
            let textOnly = PointSnapper.snap(rawPoint: rawPoint, label: label, candidates: textCandidates, radius: radius)
            let box = benchCase.targetBox
            let source = both.matchedCandidate.map { $0.source == .accessibility ? ($0.role ?? "ax") : "ocr" } ?? "kept raw"
            results.append(CaseResult(
                id: benchCase.id, app: benchCase.app, target: benchCase.target, label: label,
                raw: rawPoint, snapped: both.snappedPoint, accessibilityOnly: accessibilityOnly.snappedPoint, textOnly: textOnly.snappedPoint,
                rawHit: box.contains(rawPoint), snappedHit: box.contains(both.snappedPoint),
                accessibilityOnlyHit: box.contains(accessibilityOnly.snappedPoint), textOnlyHit: box.contains(textOnly.snappedPoint),
                snapSource: source, matchedText: both.matchedText, textRecognitionMilliseconds: textMilliseconds, error: nil
            ))
        }
        return results
    }

    /// The same request the app builds: one labelled JPEG, longest side at
    /// most 1280 px (or the display's point width), quality 0.8.
    static func askBrain(router: LunoBrainRouter, benchCase: PointingBenchCase, screenshot: CGImage) async throws -> (CGPoint, String)? {
        let pointWidth = benchCase.displayWidthInPoints, pointHeight = benchCase.displayHeightInPoints
        let maximumDimension = min(1280, max(pointWidth, pointHeight))
        let jpegWidth = Int(pointWidth >= pointHeight ? maximumDimension : maximumDimension * pointWidth / pointHeight)
        let jpegHeight = Int(pointWidth >= pointHeight ? maximumDimension * pointHeight / pointWidth : maximumDimension)
        guard let context = CGContext(data: nil, width: jpegWidth, height: jpegHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(screenshot, in: CGRect(x: 0, y: 0, width: jpegWidth, height: jpegHeight))
        guard let scaled = context.makeImage(),
              let jpeg = NSBitmapImageRep(cgImage: scaled).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
        let capture = CompanionScreenCapture(
            imageData: jpeg, label: "screen1 · \(jpegWidth)×\(jpegHeight) pixels · cursor here", isCursorScreen: true,
            displayWidthInPoints: Int(pointWidth), displayHeightInPoints: Int(pointHeight),
            displayFrame: CGRect(x: 0, y: 0, width: pointWidth, height: pointHeight),
            screenshotWidthInPixels: jpegWidth, screenshotHeightInPixels: jpegHeight
        )
        var point: ScreenPoint?
        _ = try await router.streamReply(
            for: LunoBrainRequest(userTranscript: benchCase.question, screenCaptures: [capture], conversationHistory: []),
            onPoint: { point = $0 },
            onTextChunk: { _ in }
        )
        guard let point else { return nil }
        return (CGPoint(x: Double(point.x) * pointWidth / Double(jpegWidth), y: Double(point.y) * pointHeight / Double(jpegHeight)), point.label)
    }

    // MARK: - Report

    static func markdownReport(_ results: [CaseResult], radius: CGFloat, title: String) -> String {
        let total = results.count
        func rate(_ hits: Int) -> String { total == 0 ? "—" : String(format: "%d/%d (%.0f%%)", hits, total, Double(hits) * 100 / Double(total)) }
        let rawHits = results.filter(\.rawHit).count
        let snappedHits = results.filter(\.snappedHit).count
        let fixed = results.filter { !$0.rawHit && $0.snappedHit }.count
        let broken = results.filter { $0.rawHit && !$0.snappedHit }.count
        let ocrTimes = results.map(\.textRecognitionMilliseconds).filter { $0 > 0 }.sorted()
        let medianOCR = ocrTimes.isEmpty ? 0 : ocrTimes[ocrTimes.count / 2]

        var lines = [
            "### \(title)", "",
            "Snap radius \(Int(radius)) pt. Run \(ISO8601DateFormatter().string(from: Date())).", "",
            "| Variant | Hits | Hit rate |", "| --- | --- | --- |",
            "| Raw brain point | \(rawHits) | \(rate(rawHits)) |",
            "| Snapped: Accessibility only | \(results.filter(\.accessibilityOnlyHit).count) | \(rate(results.filter(\.accessibilityOnlyHit).count)) |",
            "| Snapped: OCR only | \(results.filter(\.textOnlyHit).count) | \(rate(results.filter(\.textOnlyHit).count)) |",
            "| **Snapped: Accessibility + OCR (shipped)** | **\(snappedHits)** | **\(rate(snappedHits))** |", "",
            "Snapping fixed \(fixed) miss\(fixed == 1 ? "" : "es") and broke \(broken) hit\(broken == 1 ? "" : "s"). Median OCR time per crop: \(medianOCR) ms.", "",
            "| Case | App | Brain label | Raw | Snapped | Snapped to | Δ pt |", "| --- | --- | --- | --- | --- | --- | --- |",
        ]
        for result in results {
            let mark: (Bool) -> String = { $0 ? "✅" : "❌" }
            let delta = Int(hypot(result.snapped.x - result.raw.x, result.snapped.y - result.raw.y).rounded())
            let snappedTo = result.error ?? (result.matchedText.map { "\(result.snapSource) '\($0)'" } ?? result.snapSource)
            lines.append("| \(result.id) | \(result.app) | \(result.label) | \(mark(result.rawHit)) | \(mark(result.snappedHit)) | \(snappedTo.replacingOccurrences(of: "|", with: "/")) | \(delta) |")
        }
        return lines.joined(separator: "\n")
    }

    static func replaceSection(_ name: String, in documentURL: URL, with report: String) throws {
        let start = "<!-- \(name):start -->", end = "<!-- \(name):end -->"
        var document = (try? String(contentsOf: documentURL, encoding: .utf8)) ?? ""
        guard let startRange = document.range(of: start), let endRange = document.range(of: end), startRange.upperBound <= endRange.lowerBound else {
            throw BenchFailure("\(documentURL.path) needs \(start) and \(end) markers")
        }
        document.replaceSubrange(startRange.upperBound..<endRange.lowerBound, with: "\n" + report + "\n")
        try document.write(to: documentURL, atomically: true, encoding: .utf8)
    }

    /// The synthetic set is built so snapping must fix some misses, keep
    /// hits, and leave wrong labels and far misses alone.
    static func checkSelfTestExpectations(_ results: [CaseResult]) throws {
        for result in results {
            let expected = SyntheticPointingCases.expectedSnappedHit[result.id] ?? true
            guard result.snappedHit == expected else {
                throw BenchFailure("Self-test case \(result.id): expected snapped hit = \(expected), got \(result.snappedHit) (\(result.snapSource) '\(result.matchedText ?? "")')")
            }
        }
        guard results.filter(\.snappedHit).count > results.filter(\.rawHit).count else { throw BenchFailure("Snapping didn't beat raw on the self-test") }
        print("PASS  self-test: every case snapped as expected")
    }
}
