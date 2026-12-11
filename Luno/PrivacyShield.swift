import CoreImage
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers
import Vision

/// Card, Aadhaar and phone-length numbers (12–19 digits, grouped or not),
/// OTP-like codes (6–8 digits alone, 3+3 or digit-by-digit, or anything after
/// an OTP/password label), masked password bullets and password-like tokens.
/// Shorter bare numbers (years, prices, cells, times) stay readable: a 4–5
/// digit code is only caught next to its label.
nonisolated enum SensitiveText {
    private static let patterns = [
        #"(?<![\p{L}\d])(?:\d[\p{Zs}‐‑–-]?){11,18}\d(?!\d)"#,
        #"(?<![\p{L}\d.,:/])\d{6,8}(?![\p{L}\d]|[.,:/]\d)"#,
        #"(?<![\p{L}\d])(?:\d{3}[ -]\d{3}|\d{2}(?:[ -]\d{2}){2}|\d(?:[ -]\d){5})(?![\p{L}\d])"#,
        #"(?i)\b(?:password|passwd|passphrase|pwd|otp|one[- ]time (?:code|password)|verification code|security code)\s*(?:[:=]|\bis\b)\s*[^\r\n]+"#,
        // Vision reads password bullets as bullets, asterisks or long dot runs.
        #"[•●∙◦]{3,}|\*{4,}|\.{8,}"#,
        // Password-like tokens; URLs, paths and emails are left readable.
        #"(?<!\S)(?![^\s]*(?:://|www\.|/|@))(?=[^\s]{8,})(?=[^\s]*[a-zA-Z])(?=[^\s]*[0-9])(?=[^\s]*[!#$%^&*_+?])[\S]+"#
    ].map { try! NSRegularExpression(pattern: $0) }

    static func ranges(in text: String) -> [NSRange] {
        let full = NSRange(text.startIndex..., in: text)
        let hits = patterns.flatMap { $0.matches(in: text, range: full).map(\.range) }
            .sorted { $0.location < $1.location }
        var merged: [NSRange] = []
        for hit in hits {
            if let previous = merged.last, NSMaxRange(previous) >= hit.location {
                merged[merged.count - 1] = NSUnionRange(previous, hit)
            } else { merged.append(hit) }
        }
        return merged
    }

    static func redacted(_ text: String) -> String {
        let result = NSMutableString(string: text)
        for range in ranges(in: text).reversed() { result.replaceCharacters(in: range, with: "[redacted]") }
        return result as String
    }

    static func isCredentialLabel(_ text: String) -> Bool {
        text.range(of: #"(?i)\b(password|passphrase|passwd|pwd|otp|verification code|one[- ]time (password|code))\b"#,
                   options: .regularExpression) != nil
    }
}

/// The only image type accepted by a brain request. Its bytes can only be
/// produced after local Vision inspection and irreversible region blurring.
nonisolated struct ShieldedJPEG: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let regionCount: Int
    fileprivate init(data: Data, width: Int, height: Int, regionCount: Int) {
        self.data = data
        self.width = width
        self.height = height
        self.regionCount = regionCount
    }
}

extension ShieldedJPEG {
    /// Set-of-marks (Prompt 12K): numbered boxes drawn over an already-shielded screenshot, so the model
    /// can answer "m7" for a target the Accessibility tree doesn't name. Drawing on top keeps the shield intact.
    func marked(_ marks: [(rect: CGRect, label: String)]) -> ShieldedJPEG? {
        guard !marks.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let red = CGColor(red: 0.92, green: 0.1, blue: 0.2, alpha: 1)
        let font = CTFontCreateWithName("Menlo-Bold" as CFString, 13, nil)
        for mark in marks {
            // Pixel rects come top-left; Core Graphics draws bottom-left.
            let box = CGRect(x: mark.rect.minX, y: height - mark.rect.maxY, width: mark.rect.width, height: mark.rect.height)
            context.setStrokeColor(red)
            context.setLineWidth(2)
            context.stroke(box)
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: mark.label, attributes: [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 1, green: 1, blue: 1, alpha: 1),
            ]))
            let textWidth = CTLineGetTypographicBounds(line, nil, nil, nil)
            let tag = CGRect(x: box.minX, y: min(height - 16, box.maxY), width: CGFloat(textWidth) + 6, height: 16)
            context.setFillColor(red)
            context.fill(tag)
            context.textPosition = CGPoint(x: tag.minX + 3, y: tag.minY + 4)
            CTLineDraw(line, context)
        }
        guard let output = context.makeImage() else { return nil }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ShieldedJPEG(data: encoded as Data, width: width, height: self.height, regionCount: regionCount)
    }
}

extension ShieldedJPEG {
    /// Explain Mode (12L): the user's ink drawn over an already-shielded screenshot. Drawing on top
    /// keeps the shield intact. `strokes` are in this image's pixels, top-left origin.
    func inked(_ strokes: [[CGPoint]], color: CGColor, lineWidth: CGFloat = 5) -> ShieldedJPEG? {
        guard !strokes.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        context.setStrokeColor(color)
        context.setLineWidth(lineWidth)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        for stroke in strokes where stroke.count > 1 {
            context.beginPath()
            context.move(to: CGPoint(x: stroke[0].x, y: height - stroke[0].y))
            for point in stroke.dropFirst() { context.addLine(to: CGPoint(x: point.x, y: height - point.y)) }
            context.strokePath()
        }
        guard let output = context.makeImage() else { return nil }
        let encoded = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(encoded, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, output, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return ShieldedJPEG(data: encoded as Data, width: width, height: self.height, regionCount: regionCount)
    }
}

nonisolated enum PrivacyShield {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    /// AX and ScreenCaptureKit report global display points, top left. Core
    /// Image and Vision both use a bottom-left origin inside this one image.
    static func imageRect(for global: CGRect, display: CGRect, pixels: CGSize) -> CGRect {
        let rect = global.intersection(display)
        guard !rect.isNull, !display.isEmpty else { return .null }
        return CGRect(x: (rect.minX - display.minX) * pixels.width / display.width,
                      y: (display.maxY - rect.maxY) * pixels.height / display.height,
                      width: rect.width * pixels.width / display.width,
                      height: rect.height * pixels.height / display.height)
    }

    static func protect(_ image: CGImage, display: CGRect, secureFields: [CGRect], maxDimension: Int = 1280) throws -> ShieldedJPEG {
        try Task.checkCancellation()
        let source = CIImage(cgImage: image)
        let bounds = source.extent
        let recognition = VNRecognizeTextRequest()
        recognition.recognitionLevel = .accurate
        recognition.usesLanguageCorrection = false
        recognition.automaticallyDetectsLanguage = true
        recognition.minimumTextHeight = 0.002
        var regions = secureFields.map { imageRect(for: $0, display: display, pixels: bounds.size) }
        // Settings → Privacy can turn off OCR blurring of codes and numbers;
        // password fields are always blurred.
        if UserDefaults.standard.object(forKey: "blurCodesAndNumbers") as? Bool == false {
            return try encode(source: source, regions: regions, maxDimension: maxDimension)
        }
        try VNImageRequestHandler(cgImage: image).perform([recognition])
        guard let observations = recognition.results else { throw CocoaError(.coderInvalidValue) }
        for observation in observations {
            let candidates = observation.topCandidates(3)
            let box = VNImageRectForNormalizedRect(observation.boundingBox, image.width, image.height)
            if let best = candidates.first, !SensitiveText.ranges(in: best.string).isEmpty {
                // Blur just the matched words, so "Your code is 482691, valid
                // for 10 minutes" keeps its explanation readable.
                for range in SensitiveText.ranges(in: best.string) {
                    if let stringRange = Range(range, in: best.string),
                       let wordBox = try? best.boundingBox(for: stringRange)?.boundingBox {
                        regions.append(VNImageRectForNormalizedRect(wordBox, image.width, image.height))
                    } else {
                        regions.append(box)
                    }
                }
            } else if candidates.contains(where: { !SensitiveText.ranges(in: $0.string).isEmpty }) {
                // Only a less likely reading matches: blur the whole line.
                regions.append(box)
            }
            if candidates.contains(where: { SensitiveText.isCredentialLabel($0.string) }) {
                // A revealed password can be a common word and the field may
                // be a separate OCR line. Cover the value beside/below its label.
                regions.append(CGRect(x: box.minX - box.height, y: box.minY - 4 * box.height,
                                      width: max(box.width, 28 * box.height), height: 5.5 * box.height))
            }
        }
        return try encode(source: source, regions: regions, maxDimension: maxDimension)
    }

    /// Blurs `regions` and encodes the shielded JPEG.
    private static func encode(source: CIImage, regions: [CGRect], maxDimension: Int) throws -> ShieldedJPEG {
        let bounds = source.extent
        var protected = source
        var count = 0
        for region in regions where !region.isNull && !region.isEmpty {
            let rect = region.insetBy(dx: -6, dy: -6).integral.intersection(bounds)
            guard !rect.isNull, !rect.isEmpty else { continue }
            // An area-average blur across the entire sensitive region discards
            // letter shapes, even for large digits. Keep the surrounding UI sharp.
            let average = source.applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: rect)])
            protected = average.clampedToExtent().cropped(to: rect).composited(over: protected)
            count += 1
        }
        try Task.checkCancellation()
        let scale = min(1, CGFloat(maxDimension) / max(bounds.width, bounds.height))
        let output = protected.applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: scale, kCIInputAspectRatioKey: 1])
        let rect = CGRect(x: 0, y: 0, width: max(1, floor(bounds.width * scale)), height: max(1, floor(bounds.height * scale)))
        let bytes = NSMutableData()
        guard let rendered = context.createCGImage(output, from: rect),
              let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CocoaError(.coderInvalidValue) }
        CGImageDestinationAddImage(destination, rendered, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CocoaError(.coderInvalidValue) }
        return ShieldedJPEG(data: bytes as Data, width: rendered.width, height: rendered.height, regionCount: count)
    }
}
