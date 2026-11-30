//
//  DrawFixtures.swift
//  Prompt 12F: pictures with nothing clickable in them, drawn at 2× (Retina)
//  for the display they're "on", each with the true place of what Luno
//  should mark (display points, top-left origin).
//

import AppKit
import CoreGraphics

struct Truth {
    let name: String
    let rect: CGRect
    var center: CGPoint { CGPoint(x: rect.midX, y: rect.midY) }
}

struct Fixture {
    let name: String
    let size: CGSize
    let image: CGImage
    var truths: [Truth]
    func truth(_ name: String) -> Truth { truths.first { $0.name == name }! }
}

enum DrawFixtures {
    static let scale: CGFloat = 2

    /// Draws in points with a top-left origin into a 2× bitmap.
    static func render(_ size: CGSize, _ draw: () -> Void) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: 0, y: size.height)
        context.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        draw()
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage()!
    }

    @discardableResult
    static func text(_ string: String, at point: CGPoint, size: CGFloat, bold: Bool = false, color: NSColor = .black, centered: Bool = false) -> CGRect {
        let font = bold ? NSFont.boldSystemFont(ofSize: size) : NSFont.systemFont(ofSize: size)
        let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
        let measured = (string as NSString).size(withAttributes: attributes)
        let origin = centered ? CGPoint(x: point.x - measured.width / 2, y: point.y - measured.height / 2) : point
        (string as NSString).draw(at: origin, withAttributes: attributes)
        // The glyphs, not the line box: cap height to baseline plus descender.
        return CGRect(x: origin.x, y: origin.y + (font.ascender - font.capHeight), width: measured.width, height: font.capHeight - font.descender)
    }

    static func line(_ from: CGPoint, _ to: CGPoint, width: CGFloat = 2.4, color: NSColor = .black) {
        let path = NSBezierPath()
        path.move(to: from)
        path.line(to: to)
        path.lineWidth = width
        color.setStroke()
        path.stroke()
    }

    // MARK: The NCERT page

    /// Resonance structures of nitrobenzene: four rings, the nitro group, + charges at ortho and para.
    static func nitrobenzene(_ size: CGSize) -> Fixture {
        var truths: [Truth] = []
        let image = render(size) {
            NSColor(white: 0.985, alpha: 1).setFill()
            CGRect(origin: .zero, size: size).fill()
            text("13.9.2  Resonance structures of nitrobenzene", at: CGPoint(x: size.width * 0.08, y: size.height * 0.1), size: 26, bold: true)
            let radius = min(size.width, size.height) * 0.075
            for index in 0..<4 {
                let center = CGPoint(x: size.width * (0.16 + CGFloat(index) * 0.23), y: size.height * 0.47)
                let vertices = (0..<6).map { k -> CGPoint in
                    let angle = (-90 + 60 * CGFloat(k)) * .pi / 180
                    return CGPoint(x: center.x + radius * cos(angle), y: center.y + radius * sin(angle))
                }
                for k in 0..<6 { line(vertices[k], vertices[(k + 1) % 6]) }
                // Double bonds inside the ring: all three in (I), two in the others.
                let doubles = index == 0 ? [0, 2, 4] : index == 1 ? [2, 4] : index == 2 ? [0, 4] : [0, 2]
                for k in doubles {
                    let a = vertices[k], b = vertices[(k + 1) % 6]
                    let inset: (CGPoint) -> CGPoint = { CGPoint(x: $0.x + (center.x - $0.x) * 0.2, y: $0.y + (center.y - $0.y) * 0.2) }
                    line(inset(CGPoint(x: a.x * 0.85 + b.x * 0.15, y: a.y * 0.85 + b.y * 0.15)), inset(CGPoint(x: a.x * 0.15 + b.x * 0.85, y: a.y * 0.15 + b.y * 0.85)))
                    if index == 0 && k == 0 { truths.append(Truth(name: "ring double bond", rect: CGRect(x: (a.x + b.x) / 2 - 4, y: (a.y + b.y) / 2 - 4, width: 8, height: 8))) }
                }
                // The nitro group above the ring.
                let nitrogen = CGPoint(x: center.x, y: center.y - radius * 1.85)
                line(vertices[0], CGPoint(x: nitrogen.x, y: nitrogen.y + 15))
                if index == 0 { truths.append(Truth(name: "C–N bond between N+ and the ring", rect: CGRect(x: nitrogen.x - 4, y: nitrogen.y + 15, width: 8, height: vertices[0].y - nitrogen.y - 15))) }
                let n = text("N+", at: nitrogen, size: 26, bold: true, centered: true)
                if index == 0 { truths.append(Truth(name: "N+", rect: n)) }
                line(CGPoint(x: nitrogen.x - 14, y: nitrogen.y - 12), CGPoint(x: nitrogen.x - radius * 0.7, y: nitrogen.y - radius * 0.55))
                line(CGPoint(x: nitrogen.x + 14, y: nitrogen.y - 12), CGPoint(x: nitrogen.x + radius * 0.7, y: nitrogen.y - radius * 0.55))
                text(index == 0 ? "O" : "O−", at: CGPoint(x: nitrogen.x - radius * 0.85, y: nitrogen.y - radius * 0.72), size: 24, centered: true)
                text("O−", at: CGPoint(x: nitrogen.x + radius * 0.9, y: nitrogen.y - radius * 0.72), size: 24, centered: true)
                // The positive charge: ortho (II), para (III), ortho (IV).
                if index > 0 {
                    let vertex = vertices[[1, 3, 5][index - 1]]
                    let out = CGPoint(x: vertex.x + (vertex.x - center.x) * 0.42, y: vertex.y + (vertex.y - center.y) * 0.42)
                    truths.append(Truth(name: "+", rect: text("+", at: out, size: 34, bold: true, centered: true)))
                }
                text(["(I)", "(II)", "(III)", "(IV)"][index], at: CGPoint(x: center.x, y: center.y + radius + 34), size: 22, centered: true)
                if index == 0 { truths.append(Truth(name: "Nitrobenzene", rect: text("Nitrobenzene", at: CGPoint(x: center.x, y: center.y + radius + 72), size: 24, bold: true, centered: true))) }
                if index < 3 { text("⟷", at: CGPoint(x: center.x + size.width * 0.115, y: center.y), size: 34, centered: true) }
            }
            truths.append(Truth(name: "Fig. 13.3 caption: the nitro group withdraws electrons, so the ring is deactivated",
                                rect: text("Fig. 13.3  The nitro group withdraws electrons, so the ring is deactivated.", at: CGPoint(x: size.width * 0.08, y: size.height * 0.8), size: 20,
                                           color: NSColor(white: 0.25, alpha: 1))))
        }
        return Fixture(name: "NCERT nitrobenzene", size: size, image: image, truths: truths)
    }

    // MARK: A chart

    static let chartValues: [CGFloat] = [32, 45, 38, 71, 54]

    static func chart(_ size: CGSize) -> Fixture {
        var truths: [Truth] = []
        let image = render(size) {
            NSColor.white.setFill()
            CGRect(origin: .zero, size: size).fill()
            text("Monthly active users (thousands)", at: CGPoint(x: size.width * 0.2, y: size.height * 0.1), size: 26, bold: true)
            let base = size.height * 0.78, left = size.width * 0.2, plotHeight = size.height * 0.55
            line(CGPoint(x: left, y: base), CGPoint(x: size.width * 0.82, y: base))
            line(CGPoint(x: left, y: base), CGPoint(x: left, y: base - plotHeight))
            let barWidth = size.width * 0.07
            for (index, value) in chartValues.enumerated() {
                let x = left + size.width * 0.04 + CGFloat(index) * size.width * 0.12
                let height = plotHeight * value / 80
                let bar = CGRect(x: x, y: base - height, width: barWidth, height: height)
                NSColor(calibratedRed: 0.27, green: 0.45, blue: 0.85, alpha: 1).setFill()
                bar.fill()
                text("\(2020 + index)", at: CGPoint(x: bar.midX, y: base + 22), size: 20, centered: true)
                text("\(Int(value))", at: CGPoint(x: bar.midX, y: bar.minY - 18), size: 18, color: .darkGray, centered: true)
                if value == chartValues.max() { truths.append(Truth(name: "tallest bar", rect: bar)) }
            }
        }
        return Fixture(name: "bar chart", size: size, image: image, truths: truths)
    }

    // MARK: A real PDF page in a viewer

    static let pdfLines = ["Plants make glucose from carbon dioxide and water.", "The process takes place in the chloroplasts.",
                           "Chlorophyll absorbs mostly red and blue light.", "Green light is reflected, so leaves look green.",
                           "Oxygen is released as a by-product."]
    static let pdfTarget = "Chlorophyll absorbs mostly red and blue light"

    /// Writes a one-page PDF (Core Graphics), then shows it the way a PDF viewer does.
    static func pdf(_ size: CGSize) -> Fixture {
        let pageSize = CGSize(width: 612, height: 792)
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        let pdfContext = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &mediaBox, nil)!
        pdfContext.beginPDFPage(nil)
        pdfContext.translateBy(x: 0, y: pageSize.height)
        pdfContext.scaleBy(x: 1, y: -1)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: pdfContext, flipped: true)
        text("Chapter 6 · Photosynthesis", at: CGPoint(x: 72, y: 80), size: 22, bold: true)
        var lineRects: [CGRect] = []
        for (index, sentence) in pdfLines.enumerated() {
            lineRects.append(text(sentence, at: CGPoint(x: 72, y: 140 + CGFloat(index) * 30), size: 15))
        }
        NSGraphicsContext.restoreGraphicsState()
        pdfContext.endPDFPage()
        pdfContext.closePDF()
        let page = CGPDFDocument(CGDataProvider(data: data)!)!.page(at: 1)!

        let pageHeight = size.height * 0.86
        let pageScale = pageHeight / pageSize.height
        let pageRect = CGRect(x: (size.width - pageSize.width * pageScale) / 2, y: size.height * 0.1, width: pageSize.width * pageScale, height: pageHeight)
        let image = render(size) {
            NSColor(calibratedRed: 0.32, green: 0.34, blue: 0.35, alpha: 1).setFill()
            CGRect(origin: .zero, size: size).fill()
            NSColor(calibratedRed: 0.2, green: 0.21, blue: 0.22, alpha: 1).setFill()
            CGRect(x: 0, y: 0, width: size.width, height: size.height * 0.06).fill()
            text("biology-notes.pdf", at: CGPoint(x: 24, y: size.height * 0.015), size: 16, color: .white)
            text("1 / 3", at: CGPoint(x: size.width / 2, y: size.height * 0.03), size: 16, color: .white, centered: true)
            NSColor.white.setFill()
            pageRect.fill()
            let context = NSGraphicsContext.current!.cgContext
            context.saveGState()
            context.translateBy(x: pageRect.minX, y: pageRect.maxY)
            context.scaleBy(x: pageScale, y: -pageScale)
            context.drawPDFPage(page)
            context.restoreGState()
        }
        let target = lineRects[2]
        let rect = CGRect(x: pageRect.minX + target.minX * pageScale, y: pageRect.minY + target.minY * pageScale,
                          width: target.width * pageScale, height: target.height * pageScale)
        return Fixture(name: "PDF page", size: size, image: image, truths: [Truth(name: pdfTarget, rect: rect)])
    }

    // MARK: A paused video

    static func pausedVideo(_ size: CGSize) -> Fixture {
        var truths: [Truth] = []
        let image = render(size) {
            NSColor(white: 0.06, alpha: 1).setFill()
            CGRect(origin: .zero, size: size).fill()
            text("Projectile motion, explained", at: CGPoint(x: size.width * 0.15, y: size.height * 0.05), size: 24, bold: true, color: .white)
            let video = CGRect(x: size.width * 0.15, y: size.height * 0.12, width: size.width * 0.7, height: size.width * 0.7 * 9 / 16)
            NSGradient(starting: NSColor(calibratedRed: 0.45, green: 0.7, blue: 0.95, alpha: 1), ending: NSColor(calibratedRed: 0.8, green: 0.9, blue: 1, alpha: 1))!
                .draw(in: video, angle: -90)
            NSColor(calibratedRed: 0.3, green: 0.6, blue: 0.25, alpha: 1).setFill()
            CGRect(x: video.minX, y: video.maxY - video.height * 0.22, width: video.width, height: video.height * 0.22).fill()
            // The trail of the ball, then the ball at the top of its path.
            NSColor.white.withAlphaComponent(0.8).setFill()
            for step in 0..<9 {
                let t = CGFloat(step) / 8
                let x = video.minX + video.width * (0.12 + 0.5 * t), y = video.maxY - video.height * 0.22 - video.height * 0.5 * (1 - pow(1 - t, 2))
                NSBezierPath(ovalIn: CGRect(x: x - 4, y: y - 4, width: 8, height: 8)).fill()
            }
            let ball = CGRect(x: video.minX + video.width * 0.62 - 24, y: video.minY + video.height * 0.28 - 24, width: 48, height: 48)
            NSColor(calibratedRed: 1, green: 0.82, blue: 0.1, alpha: 1).setFill()
            NSBezierPath(ovalIn: ball).fill()
            truths.append(Truth(name: "yellow ball", rect: ball))
            // Paused: the big play button and the control bar.
            NSColor.black.withAlphaComponent(0.55).setFill()
            NSBezierPath(ovalIn: CGRect(x: video.midX - 40, y: video.midY - 40, width: 80, height: 80)).fill()
            text("▶", at: CGPoint(x: video.midX + 4, y: video.midY), size: 40, color: .white, centered: true)
            NSColor.white.withAlphaComponent(0.4).setFill()
            CGRect(x: video.minX + 16, y: video.maxY - 30, width: video.width - 32, height: 5).fill()
            NSColor.red.setFill()
            CGRect(x: video.minX + 16, y: video.maxY - 30, width: (video.width - 32) * 0.4, height: 5).fill()
            text("1:24 / 3:30", at: CGPoint(x: video.minX + 20, y: video.maxY - 22), size: 14, color: .white)
        }
        return Fixture(name: "paused video", size: size, image: image, truths: truths)
    }

    // MARK: An empty desktop

    static func emptyDesktop(_ size: CGSize) -> Fixture {
        let image = render(size) {
            NSGradient(starting: NSColor(calibratedRed: 0.16, green: 0.2, blue: 0.42, alpha: 1), ending: NSColor(calibratedRed: 0.55, green: 0.35, blue: 0.6, alpha: 1))!
                .draw(in: CGRect(origin: .zero, size: size), angle: -60)
        }
        return Fixture(name: "empty desktop", size: size, image: image, truths: [Truth(name: "screen centre", rect: CGRect(x: size.width / 2 - 1, y: size.height / 2 - 1, width: 2, height: 2))])
    }
}
