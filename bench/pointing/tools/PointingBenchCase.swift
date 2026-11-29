// One labelled benchmark case: bench/pointing/cases/<id>/{screenshot.png, case.json}.
// Everything is in display-local points, top-left origin (the space the app
// snaps in); `pixelScale` converts to screenshot pixels.
import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct PointingBenchCase: Codable {
    var id: String
    var app: String
    /// What the user asks Luno, sent to the brain to get the raw point.
    var question: String
    /// Human description of the true target, for the report.
    var target: String
    var displayWidthInPoints: Double
    var displayHeightInPoints: Double
    var pixelScale: Double
    /// The true target box.
    var targetBox: CGRect
    /// "accessibility" (the element under the mouse) or "manual" (two corners).
    var targetBoxSource: String
    var frontmostBundleIdentifier: String?
    /// The frontmost app's Accessibility elements at capture time, replayed
    /// in place of live Accessibility queries.
    var accessibilityElements: [PointingCandidate]
    var capturedAt: Date

    static func load(from directory: URL) throws -> (PointingBenchCase, CGImage) {
        let data = try Data(contentsOf: directory.appendingPathComponent("case.json"))
        let benchCase = try decoder.decode(PointingBenchCase.self, from: data)
        let screenshotURL = directory.appendingPathComponent("screenshot.png")
        guard let source = CGImageSourceCreateWithURL(screenshotURL as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw BenchFailure("Can't read \(screenshotURL.path)")
        }
        return (benchCase, image)
    }

    func save(to directory: URL, screenshot: CGImage) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.encoder.encode(self).write(to: directory.appendingPathComponent("case.json"))
        try Self.writePNG(screenshot, to: directory.appendingPathComponent("screenshot.png"))
    }

    static func writePNG(_ image: CGImage, to url: URL) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw BenchFailure("Can't write \(url.path)")
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw BenchFailure("Can't write \(url.path)") }
    }

    static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()

    static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

struct BenchFailure: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
