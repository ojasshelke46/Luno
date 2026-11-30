//
//  LunoDocument.swift
//  Luno
//
//  One content model for every file Luno makes: the brain (or an agent)
//  writes it as JSON once, and each writer renders it as a PDF, Word, PowerPoint,
//  Excel, CSV, chart image or Markdown file.
//

import Foundation

nonisolated struct LunoDocument: Codable, Equatable, Sendable {
    struct Table: Codable, Equatable, Sendable {
        var columns: [String]
        var rows: [[String]]
    }

    struct Chart: Codable, Equatable, Sendable {
        enum Kind: String, Codable, Sendable { case bar, line, pie }
        struct Series: Codable, Equatable, Sendable {
            var name: String
            var values: [Double]
        }
        var kind: Kind
        var title: String?
        var labels: [String]
        var series: [Series]
    }

    struct Section: Codable, Equatable, Sendable {
        var heading: String?
        var paragraphs: [String]?
        var bullets: [String]?
        var table: Table?
    }

    struct Slide: Codable, Equatable, Sendable {
        var title: String
        var bullets: [String]?
        var notes: String?
        var table: Table?
        var showsChart: Bool?
    }

    var title: String
    var subtitle: String?
    var sections: [Section]
    var slides: [Slide]?
    var table: Table?
    var chart: Chart?
    /// Where the facts came from, when the request needed research.
    var sources: [String]?

    /// The deck: the brain's slides, or one per section after a title slide.
    var deck: [Slide] {
        if let slides, !slides.isEmpty { return slides }
        var result = sections.map { section in
            Slide(title: section.heading ?? title,
                  bullets: (section.bullets ?? []) + (section.paragraphs ?? []).prefix(section.bullets == nil ? 4 : 1).map { String($0.prefix(160)) },
                  notes: section.paragraphs?.joined(separator: "\n"), table: section.table, showsChart: nil)
        }
        if chart != nil { result.append(Slide(title: chart?.title ?? "Chart", bullets: nil, notes: nil, table: nil, showsChart: true)) }
        return result
    }

    /// The table for CSV and Excel: the main one, else the first in a section,
    /// else the chart's numbers, else the bullets as one column.
    var primaryTable: Table {
        if let table { return table }
        if let first = sections.lazy.compactMap(\.table).first { return first }
        if let chart, !chart.series.isEmpty {
            return Table(columns: [""] + chart.series.map(\.name),
                         rows: chart.labels.enumerated().map { index, label in
                             [label] + chart.series.map { index < $0.values.count ? Self.number($0.values[index]) : "" }
                         })
        }
        let lines = sections.flatMap { ($0.bullets ?? []) + ($0.paragraphs ?? []) }
        return Table(columns: [title], rows: lines.map { [$0] })
    }

    static func number(_ value: Double) -> String {
        value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
    }

    /// Lenient: strips code fences and prose around the JSON object.
    static func parse(_ text: String) throws -> LunoDocument {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else {
            throw BrainFailure("The file's content didn't come back as JSON.")
        }
        let json = Data(text[start...end].utf8)
        var document = try JSONDecoder().decode(LunoDocument.self, from: json)
        document.title = document.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if document.title.isEmpty { document.title = "Untitled" }
        if let table = document.table { document.table = table.normalised }
        document.sections = document.sections.map { section in
            var copy = section
            copy.table = section.table?.normalised
            return copy
        }
        return document
    }

    /// Markdown (also the .md format and the chat summary).
    func markdown() -> String {
        var lines = ["# \(title)"]
        if let subtitle { lines += ["", "_\(subtitle)_"] }
        for section in sections {
            if let heading = section.heading { lines += ["", "## \(heading)"] }
            for paragraph in section.paragraphs ?? [] { lines += ["", paragraph] }
            if let bullets = section.bullets, !bullets.isEmpty { lines.append(""); lines += bullets.map { "- \($0)" } }
            if let table = section.table { lines += ["", table.markdown()] }
        }
        if let table { lines += ["", table.markdown()] }
        if let sources, !sources.isEmpty { lines += ["", "## Sources", ""] + sources.map { "- \($0)" } }
        return lines.joined(separator: "\n") + "\n"
    }

    /// RFC 4180, with a BOM so Excel reads Hindi and Marathi as UTF-8.
    func csv() -> String {
        let table = primaryTable
        func field(_ value: String) -> String {
            value.contains(where: { $0 == "," || $0 == "\"" || $0.isNewline }) ? "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : value
        }
        return "\u{FEFF}" + ([table.columns] + table.rows).map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }
}

extension LunoDocument.Table {
    /// Every row as wide as the header.
    nonisolated var normalised: Self {
        let width = max(columns.count, rows.map(\.count).max() ?? 0)
        return .init(columns: columns + Array(repeating: "", count: width - columns.count),
                     rows: rows.map { $0 + Array(repeating: "", count: width - $0.count) })
    }

    nonisolated func markdown() -> String {
        func row(_ cells: [String]) -> String { "| " + cells.map { $0.replacingOccurrences(of: "|", with: "\\|") }.joined(separator: " | ") + " |" }
        return ([row(columns), row(columns.map { _ in "---" })] + rows.map(row)).joined(separator: "\n")
    }
}

nonisolated enum XMLText {
    static func escape(_ text: String) -> String {
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            case "'": result += "&apos;"
            default:
                // XML 1.0 forbids most control characters.
                if scalar.value < 0x20 && scalar != "\t" && scalar != "\n" && scalar != "\r" { continue }
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }
}
