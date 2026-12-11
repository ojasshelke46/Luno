//
//  AgentPDFRenderer.swift
//  Luno
//
//  The render_pdf tool behind background agents: Luno lays out the agent's
//  self-contained HTML in WebKit and writes an A4 PDF. The sandboxed agent
//  has no network and no PDF tooling, and WebKit gives real typography,
//  tables and CSS. One-page mode scales the whole document onto one sheet.
//

import AppKit
import PDFKit
import WebKit

@MainActor
enum AgentPDFRenderer {
    /// A4 in PostScript points.
    static let pageSize = CGSize(width: 595, height: 842)
    /// CSS pixels across an A4 page at 96 dpi.
    static let layoutWidth: CGFloat = 794
    /// Half an inch on every side.
    nonisolated static let margin: CGFloat = 36

    struct Rendered: Equatable {
        let pageCount: Int
        let scaledToFit: Bool
        /// Lines or pictures cut at a page edge because they were taller than a page (0 for text).
        var unavoidableCuts = 0
    }

    static func render(html: URL, readAccess: URL, to pdf: URL, onePage: Bool) async throws -> Rendered {
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: layoutWidth, height: 1123),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: layoutWidth, height: 1123))
        window.contentView = webView
        window.orderBack(nil)
        defer { window.close() }

        let navigation = NavigationWatcher()
        webView.navigationDelegate = navigation
        webView.loadFileURL(html, allowingReadAccessTo: readAccess)
        let deadline = ContinuousClock.now + .seconds(20)
        while !navigation.finished {
            if let failure = navigation.failure { throw BrainFailure("The HTML didn't load: \(failure)") }
            guard ContinuousClock.now < deadline else { throw BrainFailure("The HTML took too long to load") }
            try await Task.sleep(for: .milliseconds(40))
        }
        // Fonts and layout settle after "complete".
        try await Task.sleep(for: .milliseconds(150))
        let contentHeight = max(1, (try? await webView.evaluateJavaScript("Math.ceil(document.documentElement.scrollHeight)") as? Double) ?? 1123)
        webView.frame = CGRect(x: 0, y: 0, width: layoutWidth, height: contentHeight)

        let output = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw BrainFailure("Couldn't create the PDF") }

        // WebKit's PDF export has no print margins, so every page gets a
        // margin here; the content box is the page inside it.
        let content = CGRect(origin: .zero, size: pageSize).insetBy(dx: margin, dy: margin)
        let widthScale = content.width / layoutWidth
        var pageCount = 1
        var scaledToFit = false
        var unavoidableCuts = 0
        if onePage {
            // Fit the whole document on one sheet, top-aligned.
            let source = try await capture(webView, band: 0..<contentHeight)
            defer { withExtendedLifetime(source.document) {} }
            let bounds = source.page.bounds(for: .mediaBox)
            let scale = min(content.width / bounds.width, content.height / bounds.height)
            scaledToFit = scale < content.width / bounds.width
            context.beginPDFPage(nil)
            context.translateBy(x: content.minX + (content.width - bounds.width * scale) / 2, y: content.maxY - bounds.height * scale)
            context.scaleBy(x: scale, y: scale)
            source.page.draw(with: .mediaBox, to: context)
            context.endPDFPage()
        } else {
            // Prompt 12K: pages break between lines, rows and pictures, never through them, and each
            // page holds only its own text (the old slicer drew the whole document clipped on every page).
            let boxes = await layoutBoxes(in: webView)
            let plan = PageBreaker.plan(boxes: boxes, totalHeight: contentHeight, pageHeight: content.height / widthScale)
            unavoidableCuts = plan.unavoidableCuts
            pageCount = plan.bands.count
            for band in plan.bands {
                let source = try await capture(webView, band: band)
                defer { withExtendedLifetime(source.document) {} }
                let height = (band.upperBound - band.lowerBound) * widthScale
                context.beginPDFPage(nil)
                context.saveGState()
                context.clip(to: CGRect(x: content.minX, y: content.maxY - height, width: content.width, height: height))
                context.translateBy(x: content.minX, y: content.maxY - height)
                context.scaleBy(x: widthScale, y: widthScale)
                source.page.draw(with: .mediaBox, to: context)
                context.restoreGState()
                context.endPDFPage()
            }
        }
        context.closePDF()
        try FileManager.default.createDirectory(at: pdf.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (output as Data).write(to: pdf, options: .atomic)
        return Rendered(pageCount: pageCount, scaledToFit: scaledToFit, unavoidableCuts: unavoidableCuts)
    }

    /// One band of the laid-out page as a single-page PDF, holding only that band's content.
    private static func capture(_ webView: WKWebView, band: Range<CGFloat>) async throws -> (document: PDFDocument, page: PDFPage) {
        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: band.lowerBound, width: layoutWidth, height: max(1, band.upperBound - band.lowerBound))
        let data: Data = try await withCheckedThrowingContinuation { continuation in
            webView.createPDF(configuration: configuration) { continuation.resume(with: $0) }
        }
        guard let document = PDFDocument(data: data), let page = document.page(at: 0) else { throw BrainFailure("WebKit produced no PDF") }
        return (document, page)
    }

    /// Every text line, picture, table row and heading on the page, top to bottom (CSS pixels).
    private static func layoutBoxes(in webView: WKWebView) async -> [PageBreaker.Box] {
        let script = """
        (() => {
          const out = [];
          const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
          const range = document.createRange();
          let node;
          while ((node = walker.nextNode())) {
            if (!node.textContent.trim()) continue;
            range.selectNodeContents(node);
            for (const r of range.getClientRects()) if (r.height > 0) out.push([r.top + scrollY, r.bottom + scrollY, 0]);
          }
          for (const el of document.querySelectorAll('img,svg,canvas,video,tr,figure,hr,blockquote.keep,.keep'))
            { const r = el.getBoundingClientRect(); if (r.height > 0) out.push([r.top + scrollY, r.bottom + scrollY, 0]); }
          for (const el of document.querySelectorAll('h1,h2,h3,h4,thead'))
            { const r = el.getBoundingClientRect(); if (r.height > 0) out.push([r.top + scrollY, r.bottom + scrollY, 1]); }
          return JSON.stringify(out);
        })()
        """
        guard let json = try? await webView.evaluateJavaScript(script) as? String,
              let rows = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [[Double]] else { return [] }
        return rows.compactMap { row in
            row.count == 3 ? PageBreaker.Box(top: row[0], bottom: row[1], keepsWithNext: row[2] == 1) : nil
        }
    }
}

/// Where pages break (Prompt 12K): never through a line of text, a table row or a picture shorter than a page,
/// and never right after a heading. Pure, so tests can check it without WebKit.
nonisolated enum PageBreaker {
    struct Box: Equatable, Sendable {
        let top: CGFloat
        let bottom: CGFloat
        var keepsWithNext = false
        var height: CGFloat { bottom - top }
    }

    struct Plan: Equatable, Sendable {
        let bands: [Range<CGFloat>]
        /// Boxes taller than a page that had to be cut anyway.
        let unavoidableCuts: Int
    }

    static func plan(boxes: [Box], totalHeight: CGFloat, pageHeight: CGFloat) -> Plan {
        guard pageHeight > 1, totalHeight > pageHeight else { return Plan(bands: [0..<max(1, totalHeight)], unavoidableCuts: 0) }
        // The page's real end: the last box's bottom (scrollHeight includes the bottom margin).
        let end = min(totalHeight, (boxes.map(\.bottom).max() ?? totalHeight) + 4)
        var bands: [Range<CGFloat>] = []
        var start: CGFloat = 0
        var unavoidable = 0
        while end - start > pageHeight {
            var cut = start + pageHeight
            // Move the cut up above anything it would slice, until nothing straddles it.
            for _ in 0..<50 {
                let straddling = boxes.filter { $0.top < cut - 0.5 && $0.bottom > cut + 0.5 && $0.top > start + 0.5 && $0.height < pageHeight * 0.95 }
                guard let highest = straddling.map(\.top).min() else { break }
                cut = highest
            }
            // A heading at the foot of a page goes with its text onto the next one.
            if let heading = boxes.filter({ $0.keepsWithNext && $0.top >= start + pageHeight * 0.4 && $0.top < cut && $0.bottom > cut - 48 }).map(\.top).min() {
                cut = heading
            }
            // Cut in the middle of the gap, not on a line's edge: glyphs (descenders, accents) reach past the
            // layout boxes, and a cut on the edge prints the line above at the top of the next page too.
            if let above = boxes.filter({ $0.bottom <= cut + 0.5 && $0.top >= start }).map(\.bottom).max(), above < cut {
                cut = (above + cut) / 2
            }
            if cut <= start + pageHeight * 0.25 {
                // A picture or block taller than a page: cut it at the page edge.
                cut = start + pageHeight
                unavoidable += 1
            }
            bands.append(start..<cut)
            start = cut
        }
        bands.append(start..<max(end, start + 1))
        return Plan(bands: bands, unavoidableCuts: unavoidable)
    }
}

/// Records when the page finishes or why it failed.
@MainActor
private final class NavigationWatcher: NSObject, WKNavigationDelegate {
    var finished = false
    var failure: String?

    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        MainActor.assumeIsolated { finished = true }
    }

    nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated { failure = message }
    }

    nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let message = error.localizedDescription
        MainActor.assumeIsolated { failure = message }
    }

    nonisolated func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        MainActor.assumeIsolated { failure = "the web content process stopped" }
    }
}
