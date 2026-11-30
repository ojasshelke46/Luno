//
//  FileMaker.swift
//  Luno
//
//  "Make a PDF about X": the brain writes the content once as a
//  LunoDocument (JSON), and Luno renders it without any app's GUI: PDF
//  through WebKit (A4, Devanagari fonts, tables and charts), Word,
//  PowerPoint and Excel as Office XML, CSV, a chart PNG or Markdown. Saved
//  to the Desktop unless the request names another folder.
//

import AppKit
import Foundation

@MainActor
final class FileMaker {
    var complete: (LunoBrainRequest) async throws -> (text: String, providerName: String)
    /// Where Desktop, Documents and Downloads live (tests use a temporary folder).
    var home = FileManager.default.homeDirectoryForCurrentUser

    init(complete: @escaping (LunoBrainRequest) async throws -> (text: String, providerName: String)) {
        self.complete = complete
    }

    static func instructions(for format: FileFormat) -> String {
        let focus: String = switch format {
        case .pptx: "Write 5 to 8 slides in \"slides\": a clear title and 3 to 5 short bullets each (no paragraphs on slides)."
        case .xlsx, .csv: "Put the data in \"table\" with clear column names and one row per item; numbers as plain digits."
        case .png: "Put the numbers in \"chart\" (kind bar, line or pie; labels and one or more series)."
        case .pdf, .docx, .markdown: "Write 3 to 6 sections with headings, short paragraphs and bullets; add a table when comparing things."
        }
        return """
        You write the content of a file Luno will save on the user's Mac as a \(format.displayName). Reply with one JSON object and nothing else:
        {"title": string, "subtitle": string?, "sections": [{"heading": string?, "paragraphs": [string]?, "bullets": [string]?, "table": {"columns": [string], "rows": [[string]]}?}], "slides": [{"title": string, "bullets": [string]?, "table": table?, "showsChart": bool?}]?, "table": table?, "chart": {"kind": "bar"|"line"|"pie", "title": string?, "labels": [string], "series": [{"name": string, "values": [number]}]}?, "sources": [string]?}
        \(focus)
        Write in the language the user asked in (Hindi or Marathi in Devanagari when they used it). Be accurate and useful; never invent statistics, prices or quotes. If a fact needs live data you don't have, say so in the text.
        """
    }

    /// Writes the file and returns where it went.
    func make(request: String, format: FileFormat) async throws -> URL {
        var brainRequest = LunoBrainRequest(userTranscript: request, screenCaptures: [], conversationHistory: [])
        brainRequest.plannerInstructions = Self.instructions(for: format)
        brainRequest.effort = "medium"
        brainRequest.workerLane = nil
        let reply = try await complete(brainRequest)
        let document = try LunoDocument.parse(reply.text)
        let folder = Self.folder(for: request, home: home)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = Self.uniqueURL(in: folder, name: document.title, fileExtension: format.fileExtension)
        try await Self.write(document, format: format, to: url)
        LunoLog.note(LunoLog.tools, "tools", "file maker wrote \(format.rawValue) via \(reply.providerName)", detail: url.path)
        return url
    }

    static func write(_ document: LunoDocument, format: FileFormat, to url: URL) async throws {
        let chart = ChartRenderer.chart(for: document)
        switch format {
        case .pdf:
            let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-file-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: folder) }
            let html = folder.appendingPathComponent("document.html")
            let chartPNG = document.chart != nil ? chart.flatMap { ChartRenderer.png($0) } : nil
            try Self.html(document, chartPNG: chartPNG).write(to: html, atomically: true, encoding: .utf8)
            _ = try await AgentPDFRenderer.render(html: html, readAccess: folder, to: url, onePage: false)
        case .docx:
            try OfficeWriters.docx(document, chartPNG: document.chart != nil ? chart.flatMap { ChartRenderer.png($0) } : nil).write(to: url)
        case .pptx:
            let wantsChart = document.chart != nil || document.slides?.contains { $0.showsChart == true } == true
            try OfficeWriters.pptx(document, chartPNG: wantsChart ? chart.flatMap { ChartRenderer.png($0) } : nil).write(to: url)
        case .xlsx:
            try OfficeWriters.xlsx(document).write(to: url)
        case .csv:
            try document.csv().write(to: url, atomically: true, encoding: .utf8)
        case .png:
            guard let chart, let png = ChartRenderer.png(chart) else { throw BrainFailure("There were no numbers to chart.") }
            try png.write(to: url)
        case .markdown:
            try document.markdown().write(to: url, atomically: true, encoding: .utf8)
        }
    }

    /// "…in my Documents", "save it to Downloads", "on the Desktop" (default).
    static func folder(for request: String, home: URL) -> URL {
        let lowered = request.lowercased()
        for (word, folder) in [("documents", "Documents"), ("downloads", "Downloads"), ("desktop", "Desktop")] where lowered.contains(word) {
            // "…in the OJT folder on my Desktop"
            if let match = lowered.range(of: #"in (?:the |my )?([a-z0-9 _-]{1,30}) folder"#, options: .regularExpression) {
                let name = String(lowered[match]).replacingOccurrences(of: #"^in (the |my )?| folder$"#, with: "", options: .regularExpression)
                if !["desktop", "documents", "downloads"].contains(name) {
                    let original = request[match].split(separator: " ").dropFirst().filter { !["the", "my", "folder"].contains($0.lowercased()) }.joined(separator: " ")
                    return home.appendingPathComponent(folder).appendingPathComponent(original.isEmpty ? name : original)
                }
            }
            return home.appendingPathComponent(folder)
        }
        return home.appendingPathComponent("Desktop")
    }

    /// "Black holes.pdf", then "Black holes 2.pdf".
    static func uniqueURL(in folder: URL, name: String, fileExtension: String) -> URL {
        var base = name.components(separatedBy: CharacterSet(charactersIn: "/:\\?%*|\"<>\n\r")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        if base.isEmpty { base = "Luno file" }
        base = String(base.prefix(80))
        var candidate = folder.appendingPathComponent(base).appendingPathExtension(fileExtension)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(base) \(number)").appendingPathExtension(fileExtension)
            number += 1
        }
        return candidate
    }

    /// Print-ready HTML: A4, system fonts with Devanagari fallbacks, tables and the chart.
    static func html(_ document: LunoDocument, chartPNG: Data?) -> String {
        func x(_ text: String) -> String { XMLText.escape(text) }
        func table(_ table: LunoDocument.Table) -> String {
            "<table><thead><tr>" + table.columns.map { "<th>\(x($0))</th>" }.joined() + "</tr></thead><tbody>"
                + table.rows.map { "<tr>" + $0.map { "<td>\(x($0))</td>" }.joined() + "</tr>" }.joined() + "</tbody></table>"
        }
        var body = "<h1>\(x(document.title))</h1>"
        if let subtitle = document.subtitle { body += "<p class=\"subtitle\">\(x(subtitle))</p>" }
        for section in document.sections {
            if let heading = section.heading { body += "<h2>\(x(heading))</h2>" }
            body += (section.paragraphs ?? []).map { "<p>\(x($0))</p>" }.joined()
            if let bullets = section.bullets, !bullets.isEmpty { body += "<ul>" + bullets.map { "<li>\(x($0))</li>" }.joined() + "</ul>" }
            if let sectionTable = section.table { body += table(sectionTable) }
        }
        if let main = document.table { body += table(main) }
        if let chartPNG { body += "<figure><img src=\"data:image/png;base64,\(chartPNG.base64EncodedString())\" alt=\"Chart\"></figure>" }
        if let sources = document.sources, !sources.isEmpty {
            body += "<h2>Sources</h2><ul class=\"sources\">" + sources.map { "<li>\(x($0))</li>" }.joined() + "</ul>"
        }
        // Document styling for print; the app's own UI uses LunoDS.
        let ink = "#121212", accent = "#FFD22E", muted = "#5A5A5A", rule = "#D8D2C6"
        return """
        <!doctype html><html><head><meta charset="utf-8"><style>
        body { font-family: -apple-system, "Helvetica Neue", "Kohinoor Devanagari", "Devanagari Sangam MN", "Noto Sans Devanagari", sans-serif;
               color: \(ink); font-size: 15px; line-height: 1.55; margin: 0; }
        h1 { font-size: 32px; line-height: 1.15; margin: 0 0 6px; padding-bottom: 10px; border-bottom: 6px solid \(accent); }
        .subtitle { color: \(muted); font-size: 17px; margin-top: 8px; }
        h2 { font-size: 21px; margin: 26px 0 8px; break-after: avoid; }
        p, li { orphans: 3; widows: 3; }
        table { border-collapse: collapse; width: 100%; margin: 12px 0 18px; font-size: 13.5px; break-inside: auto; }
        th { background: \(accent); text-align: left; }
        th, td { border: 1.5px solid \(ink); padding: 6px 8px; vertical-align: top; }
        tr { break-inside: avoid; }
        figure { margin: 18px 0; text-align: center; break-inside: avoid; }
        figure img { max-width: 100%; border: 1.5px solid \(rule); }
        .sources li { color: \(muted); font-size: 12.5px; overflow-wrap: anywhere; }
        </style></head><body>\(body)</body></html>
        """
    }
}
