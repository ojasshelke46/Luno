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
    static let margin: CGFloat = 36

    struct Rendered: Equatable {
        let pageCount: Int
        let scaledToFit: Bool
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

        let configuration = WKPDFConfiguration()
        configuration.rect = CGRect(x: 0, y: 0, width: layoutWidth, height: contentHeight)
        let longPage: Data = try await withCheckedThrowingContinuation { continuation in
            webView.createPDF(configuration: configuration) { continuation.resume(with: $0) }
        }
        // Keep the document alive while its page is drawn.
        guard let sourceDocument = PDFDocument(data: longPage), let source = sourceDocument.page(at: 0) else {
            throw BrainFailure("WebKit produced no PDF")
        }
        defer { withExtendedLifetime(sourceDocument) {} }
        let sourceBounds = source.bounds(for: .mediaBox)

        let output = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: output as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw BrainFailure("Couldn't create the PDF") }

        // WebKit's PDF export has no print margins, so every page gets a
        // margin here; the content box is the page inside it.
        let content = CGRect(origin: .zero, size: pageSize).insetBy(dx: margin, dy: margin)
        let widthScale = content.width / sourceBounds.width
        let pageCount: Int
        var scaledToFit = false
        if onePage {
            // Fit the whole document on one sheet, top-aligned.
            let scale = min(widthScale, content.height / sourceBounds.height)
            scaledToFit = scale < widthScale
            context.beginPDFPage(nil)
            context.translateBy(x: content.minX + (content.width - sourceBounds.width * scale) / 2,
                                y: content.maxY - sourceBounds.height * scale)
            context.scaleBy(x: scale, y: scale)
            source.draw(with: .mediaBox, to: context)
            context.endPDFPage()
            pageCount = 1
        } else {
            // Slice the long page into A4 sheets at full content width.
            let sliceHeight = content.height / widthScale
            pageCount = max(1, Int(ceil(sourceBounds.height / sliceHeight - 0.01)))
            for index in 0..<pageCount {
                context.beginPDFPage(nil)
                context.clip(to: content)
                context.translateBy(x: content.minX, y: content.minY)
                context.scaleBy(x: widthScale, y: widthScale)
                // PDF y runs up: page `index` shows the band starting `index` slices from the top.
                context.translateBy(x: 0, y: -(sourceBounds.height - sliceHeight * CGFloat(index + 1)))
                source.draw(with: .mediaBox, to: context)
                context.endPDFPage()
            }
        }
        context.closePDF()
        try FileManager.default.createDirectory(at: pdf.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (output as Data).write(to: pdf, options: .atomic)
        return Rendered(pageCount: pageCount, scaledToFit: scaledToFit)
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
