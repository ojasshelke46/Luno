//
//  LongDocument.swift
//  Luno
//
//  Prompt 12K: documents as long as the user asked. "A 5-page report"
//  came out as one page: one brain call was told to write "3 to 6 short
//  sections" under a 1536-token limit, and the PDF renderer sliced a tall
//  page through lines. Now a length target is read from the request (or a
//  default by kind), the content is written section by section from an
//  outline with room for each section, cut-off sections are detected, and
//  the finished PDF is checked with PDFKit (page count, every heading,
//  every section's last words, no line split across pages) before Luno
//  says it's done.
//

import Foundation
import PDFKit

/// How long a document should be.
nonisolated struct LengthTarget: Equatable, Sendable {
    let minimumPages: Int
    let maximumPages: Int
    /// Why: "asked for 5 pages", "a report (default 4–8 pages)".
    let reason: String

    /// Words that fill one A4 page of Luno's document style (15 px body text, headings, some bullets).
    /// Measured by `scripts/test-brain-rescue.sh` against the real renderer (about 650 for plain prose;
    /// headings, bullets and tables take more room).
    static let wordsPerPage = 620

    /// Words to write: aim inside the range so the page check passes first time.
    var targetWords: Int {
        let pages = minimumPages == maximumPages ? Double(minimumPages) : Double(minimumPages) + Double(maximumPages - minimumPages) * 0.3
        return Int((pages + 0.5) * Double(Self.wordsPerPage))
    }

    /// One outline section per ~350 words, 3 at least.
    var sectionCount: Int { max(3, min(16, Int((Double(targetWords) / 350).rounded()))) }

    func accepts(pages: Int) -> Bool { pages >= minimumPages && pages <= maximumPages + 1 }

    static let numberWords: [String: Int] = [
        "one": 1, "a": 1, "single": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10,
        "eleven": 11, "twelve": 12, "fifteen": 15, "twenty": 20, "ek": 1, "do": 2, "teen": 3, "char": 4, "paanch": 5, "panch": 5, "das": 10,
    ]

    static func parse(_ request: String) -> LengthTarget {
        let lower = request.lowercased().replacingOccurrences(of: "-", with: " ")
        func number(_ token: String) -> Int? { Int(token.replacingOccurrences(of: ",", with: "")) ?? numberWords[token] }
        // "5 page", "five pages", "10 panne", "a one pager".
        if let match = lower.range(of: #"(\d{1,3}|[a-z]+)\s*(pages?|pgs?|pager|panne|panna|पेज|पन्ने)\b"#, options: .regularExpression) {
            let token = String(lower[match]).split(separator: " ").first.map(String.init) ?? ""
            let digits = token.prefix { $0.isNumber }
            if let pages = digits.isEmpty ? number(token) : Int(digits), (1...60).contains(pages) {
                return LengthTarget(minimumPages: pages, maximumPages: pages == 1 ? 1 : pages + 1, reason: "asked for \(pages) page\(pages == 1 ? "" : "s")")
            }
        }
        // "2000 words", "1,500-word essay".
        if let match = lower.range(of: #"(\d[\d,]{1,6})\s*(words?|शब्द)\b"#, options: .regularExpression),
           let words = number(String(lower[match]).split(separator: " ").first.map(String.init) ?? ""), words >= 100 {
            let pages = max(1, Int((Double(words) / Double(wordsPerPage)).rounded()))
            return LengthTarget(minimumPages: pages, maximumPages: pages + 1, reason: "asked for \(words) words")
        }
        let words = Set(lower.split { !$0.isLetter }.map(String.init))
        if lower.contains("one pager") || lower.contains("cheat sheet") || !words.isDisjoint(with: ["summary", "summarise", "summarize", "brief", "tldr", "overview", "short", "flyer", "poster", "letter", "invoice", "resume", "cv"]) {
            return LengthTarget(minimumPages: 1, maximumPages: 1, reason: "a summary (default 1 page)")
        }
        if !words.isDisjoint(with: ["report", "detailed", "comprehensive", "thesis", "guide", "handbook", "ebook", "essay", "paper", "research", "study", "analysis", "whitepaper", "manual", "project"])
            || lower.contains("in depth") {
            return LengthTarget(minimumPages: 4, maximumPages: 8, reason: "a report (default 4–8 pages)")
        }
        return LengthTarget(minimumPages: 2, maximumPages: 4, reason: "notes (default 2–4 pages)")
    }
}

/// Writes a long document from an outline, one call per section (Prompt 12K).
@MainActor
struct DocumentWriter {
    let complete: (LunoBrainRequest) async throws -> (text: String, providerName: String)

    nonisolated struct Outline: Codable, Equatable, Sendable {
        nonisolated struct Item: Codable, Equatable, Sendable {
            var heading: String
            var covers: String?
            var table: Bool?
        }
        var title: String
        var subtitle: String?
        var sections: [Item]
    }

    struct Written: Equatable, Sendable {
        var document: LunoDocument
        var outline: Outline
        /// Sections whose text stopped mid-sentence and were trimmed or retried.
        var repairedSections: [String]
        var providers: [String]
    }

    static func outlineInstructions(sections: Int) -> String {
        """
        You plan a document that Luno will write one section at a time. Reply with one JSON object and nothing else:
        {"title": string, "subtitle": string?, "sections": [{"heading": string, "covers": string, "table": bool}]}
        Plan exactly \(sections) sections that together cover the request in a sensible order, without overlap. "covers" is one sentence \
        on what that section explains. "table": true only where a table really helps (a comparison, specifications, a timeline), at most two.
        Write the title and headings in the language the user asked in.
        """
    }

    static func sectionInstructions(words: Int, wantsTable: Bool, isLast: Bool) -> String {
        """
        You write one section of a longer document. Reply with one JSON object and nothing else:
        {"paragraphs": [string], "bullets": [string]?, "table": {"columns": [string], "rows": [[string]]}?}
        Write about \(words) words of real substance for this section only: no heading, no introduction to the whole document\
        \(isLast ? "" : ", no closing summary"). Use 3 to 6 paragraphs; add bullets only for a genuine list.\
        \(wantsTable ? " Include a table with 3 to 8 rows." : "") Every paragraph ends with a complete sentence. Never invent statistics, \
        prices or quotes; when a fact needs live data you don't have, say so. Write in the language the user asked in (Hindi or Marathi \
        in Devanagari when they used it).
        """
    }

    func request(_ text: String, instructions: String, maxOutputTokens: Int) -> LunoBrainRequest {
        var request = LunoBrainRequest(userTranscript: text, screenCaptures: [], conversationHistory: [])
        request.plannerInstructions = instructions
        request.effort = "medium"
        request.workerLane = nil
        request.maxOutputTokens = maxOutputTokens
        return request
    }

    func write(request userRequest: String, target: LengthTarget) async throws -> Written {
        // 1. The outline.
        let outlineReply = try await complete(request("Request: \(userRequest)\nLength: about \(target.targetWords) words (\(target.reason)).",
                                                      instructions: Self.outlineInstructions(sections: target.sectionCount), maxOutputTokens: 1536))
        var outline = try Self.parseOutline(outlineReply.text)
        if outline.sections.isEmpty { throw BrainFailure("The outline had no sections.") }
        outline.sections = Array(outline.sections.prefix(20))
        var providers = [outlineReply.providerName]
        let wordsEach = max(150, target.targetWords / outline.sections.count)
        LunoLog.note(LunoLog.tools, "tools", "long document · \(target.reason) · \(outline.sections.count) sections × ~\(wordsEach) words")

        // 2. Each section, three at a time.
        var sections = [LunoDocument.Section?](repeating: nil, count: outline.sections.count)
        var repaired: [String] = []
        var next = 0
        while next < outline.sections.count {
            let batch = Array(next..<min(next + 3, outline.sections.count))
            next += batch.count
            // Main-actor tasks: the brain calls overlap while each waits on the network.
            let running = batch.map { index in
                (index, Task { @MainActor in try await writeSection(index, of: outline, request: userRequest, words: wordsEach) })
            }
            var results: [(Int, Result<(LunoDocument.Section, Bool, String), any Error>)] = []
            for (index, task) in running {
                do { results.append((index, .success(try await task.value))) } catch { results.append((index, .failure(error))) }
            }
            for (index, result) in results {
                switch result {
                case .success(let (section, wasRepaired, provider)):
                    sections[index] = section
                    if wasRepaired { repaired.append(outline.sections[index].heading) }
                    if !providers.contains(provider) { providers.append(provider) }
                case .failure(let error):
                    throw BrainFailure("Section “\(outline.sections[index].heading)” failed: \(error.localizedDescription)")
                }
            }
        }
        let document = LunoDocument(title: outline.title, subtitle: outline.subtitle, sections: sections.compactMap { $0 })
        return Written(document: document, outline: outline, repairedSections: repaired, providers: providers)
    }

    /// One section; a reply cut off by the output limit is retried shorter, and a last sentence
    /// that stops mid-way is trimmed back to the last complete one.
    func writeSection(_ index: Int, of outline: Outline, request userRequest: String, words: Int) async throws -> (LunoDocument.Section, Bool, String) {
        let item = outline.sections[index]
        let plan = outline.sections.enumerated().map { "\($0.offset + 1). \($0.element.heading)" }.joined(separator: "\n")
        var wanted = words
        var lastError: (any Error)?
        for attempt in 0..<2 {
            let prompt = """
            Document: \(outline.title)
            The user's request: \(userRequest)
            All sections:
            \(plan)
            Write section \(index + 1): \(item.heading)\(item.covers.map { " — \($0)" } ?? "")
            """
            let limit = min(8192, wanted * 3 + 800)
            do {
                let reply = try await complete(request(prompt, instructions: Self.sectionInstructions(words: wanted, wantsTable: item.table == true,
                                                                                                    isLast: index == outline.sections.count - 1),
                                                       maxOutputTokens: limit))
                var (section, trimmed) = try Self.parseSection(reply.text)
                section.heading = item.heading
                return (section, trimmed || attempt > 0, reply.providerName)
            } catch {
                // Usually the output limit: the JSON never closed. Ask for less.
                lastError = error
                wanted = Int(Double(wanted) * 0.6)
            }
        }
        throw lastError ?? BrainFailure("no reply")
    }

    nonisolated static func parseOutline(_ text: String) throws -> Outline {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { throw BrainFailure("The outline wasn't JSON.") }
        return try JSONDecoder().decode(Outline.self, from: Data(text[start...end].utf8))
    }

    /// The section, and whether its text had to be trimmed because it stopped mid-sentence.
    nonisolated static func parseSection(_ text: String) throws -> (LunoDocument.Section, Bool) {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end else { throw BrainFailure("The section was cut off.") }
        var section = try JSONDecoder().decode(LunoDocument.Section.self, from: Data(text[start...end].utf8))
        var trimmed = false
        if var paragraphs = section.paragraphs, let last = paragraphs.last, !endsSentence(last) {
            let kept = trimToLastSentence(last)
            trimmed = true
            if kept.isEmpty { paragraphs.removeLast() } else { paragraphs[paragraphs.count - 1] = kept }
            section.paragraphs = paragraphs
        }
        guard !(section.paragraphs ?? []).isEmpty || !(section.bullets ?? []).isEmpty || section.table != nil else { throw BrainFailure("The section was empty.") }
        return (section, trimmed)
    }

    nonisolated static let sentenceEnds: Set<Character> = [".", "!", "?", "।", "॥", "\"", "”", "’", ")", ":"]

    nonisolated static func endsSentence(_ text: String) -> Bool {
        guard let last = text.trimmingCharacters(in: .whitespacesAndNewlines).last else { return true }
        return sentenceEnds.contains(last)
    }

    nonisolated static func trimToLastSentence(_ text: String) -> String {
        guard let index = text.lastIndex(where: { [".", "!", "?", "।"].contains($0) }) else { return "" }
        return String(text[...index])
    }
}

/// The finished PDF, read back with PDFKit (Prompt 12K).
nonisolated struct DocumentCheck: Equatable, Sendable {
    var pageCount: Int
    var missingHeadings: [String]
    /// Sections whose closing words aren't in the PDF (cut off).
    var missingEndings: [String]
    /// Lines that appear at the foot of one page and the top of the next (a line split by a page break).
    var splitLines: [String]

    func passes(_ target: LengthTarget) -> Bool { target.accepts(pages: pageCount) && missingHeadings.isEmpty && missingEndings.isEmpty && splitLines.isEmpty }

    var summary: String {
        var parts = ["\(pageCount) page\(pageCount == 1 ? "" : "s")"]
        if !missingHeadings.isEmpty { parts.append("missing headings: \(missingHeadings.joined(separator: ", "))") }
        if !missingEndings.isEmpty { parts.append("cut-off sections: \(missingEndings.joined(separator: ", "))") }
        if !splitLines.isEmpty { parts.append("\(splitLines.count) line(s) split across pages (“\(splitLines[0].prefix(50))”)") }
        return parts.joined(separator: " · ")
    }

    static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "\u{00AD}", with: "")
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: " ")
    }

    /// Letters and digits only, no marks or spaces: PDF text of Indic scripts comes back with vowel
    /// signs reordered and spaces moved, so a complete Hindi section would otherwise look cut off.
    static func skeleton(_ text: String) -> String {
        String(String.UnicodeScalarView(text.lowercased().unicodeScalars.filter {
            switch $0.properties.generalCategory {
            case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter, .otherLetter, .modifierLetter, .decimalNumber: true
            default: false
            }
        }))
    }

    static func check(pdf: URL, document: LunoDocument) -> DocumentCheck {
        guard let file = PDFDocument(url: pdf) else { return DocumentCheck(pageCount: 0, missingHeadings: [], missingEndings: [], splitLines: []) }
        let pages = (0..<file.pageCount).map { file.page(at: $0).map(visibleText) ?? "" }
        return check(pages: pages, document: document)
    }

    /// The text a reader sees on the page. WebKit writes a line whose box touches a page's band into
    /// that band's capture as well, where the page margin clips it out of sight; it stays in the PDF's
    /// text layer. A line counts when at least a quarter of it is inside the printed area, so a line
    /// really cut in two still shows on both pages and is reported.
    static func visibleText(of page: PDFPage) -> String {
        let bounds = page.bounds(for: .mediaBox)
        let area = bounds.insetBy(dx: AgentPDFRenderer.margin - 1, dy: AgentPDFRenderer.margin - 1)
        guard let all = page.selection(for: bounds) else { return page.string ?? "" }
        return all.selectionsByLine().compactMap { line -> String? in
            let box = line.bounds(for: page)
            guard box.height > 0 else { return line.string }
            let inside = box.intersection(area)
            return inside.isNull || inside.height < box.height * 0.25 ? nil : line.string
        }.joined(separator: "\n")
    }

    static func check(pages: [String], document: LunoDocument) -> DocumentCheck {
        let all = normalized(pages.joined(separator: "\n"))
        let allSkeleton = skeleton(pages.joined(separator: "\n"))
        func appears(_ text: String) -> Bool { all.contains(normalized(text)) || allSkeleton.contains(skeleton(text)) }
        let headings = document.sections.compactMap(\.heading).filter { !appears($0) }
        let endings = document.sections.compactMap { section -> String? in
            guard let last = (section.paragraphs ?? []).last ?? (section.bullets ?? []).last else { return nil }
            let words = normalized(last).split(separator: " ").suffix(6).joined(separator: " ")
            return words.isEmpty || appears(words) ? nil : (section.heading ?? "a section")
        }
        var split: [String] = []
        for index in pages.indices.dropLast() {
            let foot = pages[index].split(separator: "\n").last.map { normalized(String($0)) } ?? ""
            let head = pages[index + 1].split(separator: "\n").first.map { normalized(String($0)) } ?? ""
            if foot.count > 12, foot == head { split.append(foot) }
        }
        return DocumentCheck(pageCount: pages.count, missingHeadings: headings, missingEndings: endings, splitLines: split)
    }
}
