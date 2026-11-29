//
//  TutorialExporter.swift
//  Luno
//
//  Turns a `WalkthroughRecord` into an annotated step-by-step guide: per
//  step, the screenshot with an arrow and ring on the control Luno pointed
//  at, the brain's drawings, a numbered badge, and the instruction. Saved as
//  a PDF (a cover page, then one page per step) and a self-contained HTML
//  file (images inlined), under ~/Documents/Luno Guides/.
//
//  Everything runs locally; nothing is uploaded.
//

import AppKit
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

enum TutorialExporter {
    static var defaultDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Luno Guides", isDirectory: true)
    }

    /// Writes guide.pdf and guide.html into a new folder named after the
    /// walkthrough and the time it finished.
    static func export(_ record: WalkthroughRecord, to baseDirectory: URL = defaultDirectory) throws -> (pdf: URL, html: URL) {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        let folderName = "\(sanitizedFileName(record.title)) \(formatter.string(from: record.finishedAt))"
        let directory = baseDirectory.appendingPathComponent(folderName, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pdfURL = directory.appendingPathComponent("\(sanitizedFileName(record.title)).pdf")
        let htmlURL = directory.appendingPathComponent("\(sanitizedFileName(record.title)).html")
        try pdfData(record).write(to: pdfURL, options: .atomic)
        try Data(html(record).utf8).write(to: htmlURL, options: .atomic)
        return (pdfURL, htmlURL)
    }

    // MARK: - Annotated screenshots

    static let accentColor = CGColor(red: 0.42, green: 0.36, blue: 0.98, alpha: 1)

    /// The step's screenshot with its pointer arrow, drawings and number.
    static func annotatedImage(for step: WalkthroughRecord.Step) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(step.screenshotJPEG as CFData, nil),
              let screenshot = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        let width = screenshot.width, height = screenshot.height
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.draw(screenshot, in: CGRect(x: 0, y: 0, width: width, height: height))
        // Record coordinates are the screenshot's pixels from the top left.
        context.translateBy(x: 0, y: CGFloat(height))
        context.scaleBy(x: 1, y: -1)
        // Scale strokes with the image so they read the same on any display.
        let unit = max(CGFloat(max(width, height)) / 1280, 0.6)

        for annotation in step.annotations {
            drawAnnotation(annotation, in: context, unit: unit)
        }
        if let target = step.pointedAt {
            drawPointer(at: target, in: context, imageSize: CGSize(width: width, height: height), unit: unit)
        }
        drawBadge(number: step.number, in: context, unit: unit)
        return context.makeImage()
    }

    private static func drawAnnotation(_ annotation: WalkthroughRecord.Annotation, in context: CGContext, unit: CGFloat) {
        let color = CGColor(red: 1, green: 0.27, blue: 0.35, alpha: 0.95)
        context.saveGState()
        context.setStrokeColor(color)
        context.setLineWidth(4 * unit)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        let rect = CGRect(x: min(annotation.start.x, annotation.end.x), y: min(annotation.start.y, annotation.end.y),
                          width: abs(annotation.end.x - annotation.start.x), height: abs(annotation.end.y - annotation.start.y))
        switch annotation.kind {
        case "arrow":
            drawArrow(from: annotation.start, to: annotation.end, in: context, color: color, unit: unit)
        case "circle":
            context.strokeEllipse(in: rect.insetBy(dx: -4 * unit, dy: -4 * unit))
        case "box":
            context.addPath(CGPath(roundedRect: rect.insetBy(dx: -3 * unit, dy: -3 * unit), cornerWidth: 6 * unit, cornerHeight: 6 * unit, transform: nil))
            context.strokePath()
        case "highlight":
            context.setFillColor(CGColor(red: 1, green: 0.85, blue: 0.1, alpha: 0.35))
            context.fill(rect)
        case "label":
            drawText(annotation.label ?? "", at: annotation.start, in: context, unit: unit)
        default:
            break
        }
        context.restoreGState()
    }

    /// An arrow coming in from the emptier side, ending on a ring around the target.
    private static func drawPointer(at target: CGPoint, in context: CGContext, imageSize: CGSize, unit: CGFloat) {
        let horizontalDirection: CGFloat = target.x > imageSize.width * 0.7 ? -1 : 1
        let verticalDirection: CGFloat = target.y > imageSize.height * 0.7 ? -1 : 1
        let tail = CGPoint(x: target.x + horizontalDirection * 120 * unit, y: target.y + verticalDirection * 90 * unit)
        let ringRadius = 22 * unit
        let tip = CGPoint(x: target.x + horizontalDirection * ringRadius * 0.75, y: target.y + verticalDirection * ringRadius * 0.75)
        context.saveGState()
        // A white halo keeps the arrow visible on dark and light screens.
        context.setStrokeColor(CGColor(gray: 1, alpha: 0.9))
        context.setLineWidth(9 * unit)
        context.strokeEllipse(in: CGRect(x: target.x - ringRadius, y: target.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
        drawArrow(from: tail, to: tip, in: context, color: CGColor(gray: 1, alpha: 0.9), unit: unit, lineWidth: 10 * unit)
        context.setStrokeColor(accentColor)
        context.setLineWidth(4.5 * unit)
        context.strokeEllipse(in: CGRect(x: target.x - ringRadius, y: target.y - ringRadius, width: ringRadius * 2, height: ringRadius * 2))
        drawArrow(from: tail, to: tip, in: context, color: accentColor, unit: unit, lineWidth: 5 * unit)
        context.restoreGState()
    }

    private static func drawArrow(from start: CGPoint, to end: CGPoint, in context: CGContext, color: CGColor, unit: CGFloat, lineWidth: CGFloat? = nil) {
        let angle = atan2(end.y - start.y, end.x - start.x)
        let headLength = 18 * unit
        context.saveGState()
        context.setStrokeColor(color)
        context.setFillColor(color)
        context.setLineWidth(lineWidth ?? 4 * unit)
        context.setLineCap(.round)
        let shaftEnd = CGPoint(x: end.x - cos(angle) * headLength * 0.6, y: end.y - sin(angle) * headLength * 0.6)
        context.move(to: start)
        context.addLine(to: shaftEnd)
        context.strokePath()
        let spread = CGFloat.pi / 7
        let extra = (lineWidth ?? 4 * unit) > 6 * unit ? 4 * unit : 0
        context.move(to: CGPoint(x: end.x + cos(angle) * extra, y: end.y + sin(angle) * extra))
        context.addLine(to: CGPoint(x: end.x - cos(angle - spread) * (headLength + extra), y: end.y - sin(angle - spread) * (headLength + extra)))
        context.addLine(to: CGPoint(x: end.x - cos(angle + spread) * (headLength + extra), y: end.y - sin(angle + spread) * (headLength + extra)))
        context.closePath()
        context.fillPath()
        context.restoreGState()
    }

    private static func drawBadge(number: Int, in context: CGContext, unit: CGFloat) {
        let radius = 24 * unit
        let center = CGPoint(x: 20 * unit + radius, y: 20 * unit + radius)
        context.saveGState()
        context.setFillColor(accentColor)
        context.setShadow(offset: CGSize(width: 0, height: 2 * unit), blur: 6 * unit, color: CGColor(gray: 0, alpha: 0.35))
        context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        context.restoreGState()
        let text = "\(number)" as NSString
        let font = NSFont.systemFont(ofSize: 24 * unit, weight: .bold)
        let size = text.size(withAttributes: [.font: font])
        withFlippedGraphicsContext(context) {
            text.draw(at: CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2), withAttributes: [.font: font, .foregroundColor: NSColor.white])
        }
    }

    private static func drawText(_ text: String, at point: CGPoint, in context: CGContext, unit: CGFloat) {
        let font = NSFont.systemFont(ofSize: 18 * unit, weight: .semibold)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        let size = (text as NSString).size(withAttributes: attributes)
        let background = CGRect(x: point.x - 6 * unit, y: point.y - 4 * unit, width: size.width + 12 * unit, height: size.height + 8 * unit)
        context.setFillColor(CGColor(red: 1, green: 0.27, blue: 0.35, alpha: 0.95))
        context.addPath(CGPath(roundedRect: background, cornerWidth: 6 * unit, cornerHeight: 6 * unit, transform: nil))
        context.fillPath()
        withFlippedGraphicsContext(context) {
            (text as NSString).draw(at: point, withAttributes: attributes)
        }
    }

    /// AppKit text drawing into a context whose y axis already points down.
    private static func withFlippedGraphicsContext(_ context: CGContext, _ draw: () -> Void) {
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
    }

    // MARK: - PDF

    /// A4 landscape: a cover page with the goal and step list, then a page per step.
    static func pdfData(_ record: WalkthroughRecord) throws -> Data {
        let pageSize = CGSize(width: 842, height: 595)
        let margin: CGFloat = 40
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, [kCGPDFContextTitle as String: record.title, kCGPDFContextCreator as String: "Luno"] as CFDictionary) else {
            throw BrainFailure("Couldn't create the PDF")
        }

        func page(_ draw: () -> Void) {
            context.beginPDFPage(nil)
            // Top-left origin for the layout below.
            context.translateBy(x: 0, y: pageSize.height)
            context.scaleBy(x: 1, y: -1)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            draw()
            NSGraphicsContext.restoreGraphicsState()
            context.endPDFPage()
        }

        @discardableResult
        func text(_ string: String, in rect: CGRect, size: CGFloat, weight: NSFont.Weight = .regular, color: NSColor = .black) -> CGFloat {
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = .byWordWrapping
            let attributed = NSAttributedString(string: string, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color, .paragraphStyle: paragraph])
            let bounds = attributed.boundingRect(with: CGSize(width: rect.width, height: rect.height), options: [.usesLineFragmentOrigin, .usesFontLeading])
            attributed.draw(with: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: min(rect.height, ceil(bounds.height))), options: [.usesLineFragmentOrigin, .usesFontLeading])
            return ceil(bounds.height)
        }

        let contentWidth = pageSize.width - margin * 2
        let accent = NSColor(cgColor: accentColor) ?? .systemIndigo
        page {
            var y = margin + 20
            y += text("Step-by-step guide", in: CGRect(x: margin, y: y, width: contentWidth, height: 20), size: 12, weight: .semibold, color: accent) + 6
            y += text(record.title, in: CGRect(x: margin, y: y, width: contentWidth, height: 80), size: 30, weight: .bold) + 10
            if !record.goal.isEmpty {
                y += text(record.goal, in: CGRect(x: margin, y: y, width: contentWidth, height: 60), size: 14, color: .darkGray) + 18
            }
            for step in record.steps {
                let height = text("\(step.number).  \(step.instruction)", in: CGRect(x: margin, y: y, width: contentWidth, height: 60), size: 12)
                y += height + 6
                if y > pageSize.height - margin - 40 { break }
            }
            let footer = "Made with Luno · \(DateFormatter.localizedString(from: record.finishedAt, dateStyle: .medium, timeStyle: .short))"
                + (record.outcome == .stopped ? " · stopped before the end" : "")
            text(footer, in: CGRect(x: margin, y: pageSize.height - margin - 14, width: contentWidth, height: 16), size: 9, color: .gray)
        }

        for step in record.steps {
            page {
                var y = margin
                y += text("Step \(step.number) of \(record.steps.count)", in: CGRect(x: margin, y: y, width: contentWidth, height: 18), size: 11, weight: .semibold, color: accent) + 4
                y += text(step.instruction, in: CGRect(x: margin, y: y, width: contentWidth, height: 70), size: 15, weight: .semibold) + 10
                let guidanceHeight: CGFloat = step.spokenGuidance.isEmpty || step.spokenGuidance == step.instruction ? 0 : 34
                let imageArea = CGRect(x: margin, y: y, width: contentWidth, height: pageSize.height - y - margin - guidanceHeight)
                if let image = annotatedImage(for: step) {
                    let scale = min(imageArea.width / CGFloat(image.width), imageArea.height / CGFloat(image.height))
                    let drawSize = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                    let drawRect = CGRect(x: imageArea.midX - drawSize.width / 2, y: imageArea.minY, width: drawSize.width, height: drawSize.height)
                    // The page is flipped; draw the image upright.
                    context.saveGState()
                    context.translateBy(x: drawRect.minX, y: drawRect.maxY)
                    context.scaleBy(x: 1, y: -1)
                    context.draw(image, in: CGRect(origin: .zero, size: drawSize))
                    context.restoreGState()
                    context.setStrokeColor(CGColor(gray: 0.8, alpha: 1))
                    context.setLineWidth(0.5)
                    context.stroke(drawRect)
                    y = drawRect.maxY + 8
                }
                if guidanceHeight > 0 {
                    text("Luno said: \"\(step.spokenGuidance)\"", in: CGRect(x: margin, y: y, width: contentWidth, height: guidanceHeight), size: 10, color: .darkGray)
                }
            }
        }
        context.closePDF()
        return data as Data
    }

    // MARK: - HTML

    static func html(_ record: WalkthroughRecord) -> String {
        let finished = DateFormatter.localizedString(from: record.finishedAt, dateStyle: .medium, timeStyle: .short)
        var sections: [String] = []
        for step in record.steps {
            var imageTag = ""
            if let image = annotatedImage(for: step), let jpeg = jpegData(image) {
                imageTag = "<img src=\"data:image/jpeg;base64,\(jpeg.base64EncodedString())\" alt=\"Step \(step.number): \(escape(step.instruction))\">"
            }
            let guidance = step.spokenGuidance.isEmpty || step.spokenGuidance == step.instruction
                ? "" : "<p class=\"said\">Luno said: “\(escape(step.spokenGuidance))”</p>"
            sections.append("""
            <section class="step" id="step-\(step.number)">
              <div class="number">\(step.number)</div>
              <div class="body">
                <h2>\(escape(step.instruction))</h2>
                \(guidance)
                \(imageTag)
              </div>
            </section>
            """)
        }
        return """
        <!doctype html>
        <html lang="en">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(escape(record.title))</title>
        <style>
          :root { color-scheme: light dark; --accent: #6b5cfa; --muted: #6e6e73; }
          body { font: 16px/1.5 -apple-system, BlinkMacSystemFont, "Helvetica Neue", sans-serif; max-width: 980px; margin: 40px auto; padding: 0 20px; }
          header .kicker { color: var(--accent); font-weight: 600; font-size: 13px; letter-spacing: .02em; }
          h1 { font-size: 34px; margin: 4px 0 8px; }
          header p { color: var(--muted); margin: 0 0 32px; }
          .step { display: grid; grid-template-columns: 40px 1fr; gap: 16px; margin: 0 0 48px; }
          .number { width: 36px; height: 36px; border-radius: 50%; background: var(--accent); color: #fff; font-weight: 700; display: grid; place-items: center; }
          h2 { font-size: 19px; margin: 4px 0 8px; }
          .said { color: var(--muted); font-size: 14px; margin: 0 0 12px; }
          img { width: 100%; height: auto; border-radius: 10px; border: 1px solid rgba(127,127,127,.3); }
          footer { color: var(--muted); font-size: 12px; margin-top: 24px; }
        </style>
        </head>
        <body>
        <header>
          <div class="kicker">Step-by-step guide</div>
          <h1>\(escape(record.title))</h1>
          <p>\(escape(record.goal))</p>
        </header>
        \(sections.joined(separator: "\n"))
        <footer>Made with Luno · \(escape(finished))\(record.outcome == .stopped ? " · stopped before the end" : "")</footer>
        </body>
        </html>
        """
    }

    static func jpegData(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func sanitizedFileName(_ title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Luno guide" : String(cleaned.prefix(80))
    }
}
