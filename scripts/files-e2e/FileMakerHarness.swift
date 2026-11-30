//
//  FileMakerHarness.swift
//  Prompt 12E Part C: every file format from one document with English,
//  Hindi and Marathi text, a table and a chart, checked by independent
//  readers: PDFKit, textutil, an XML parse of every Office part and Quick
//  Look thumbnails. Then "make a PDF about X" through the real
//  CompanionManager (stub brain, temporary home folder, no network).
//
//    scripts/test-files.sh [output dir]
//

import AppKit
import PDFKit

@MainActor
final class DocumentBrain: LLMProvider {
    let displayName = "Document stub"
    private(set) var requests: [LunoBrainRequest] = []
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        requests.append(request)
        let json = #"""
        Here is the file: ```json
        {"title": "Black holes", "subtitle": "A short guide for students", "sections": [
          {"heading": "What they are", "paragraphs": ["A black hole is a region where gravity is so strong that nothing, not even light, escapes."], "bullets": ["Event horizon: the point of no return", "Singularity: where density becomes infinite"]},
          {"heading": "Types", "table": {"columns": ["Type", "Mass (suns)"], "rows": [["Stellar", "5-100"], ["Intermediate", "100-100000"], ["Supermassive", "millions+"]]}}
        ], "sources": ["NASA Science: Black Holes"]}
        ```
        """#
        return AsyncThrowingStream { continuation in
            continuation.yield(json)
            continuation.finish()
        }
    }
}

@main
struct FileMakerHarness {
    static var failures = 0
    static func check(_ condition: Bool, _ what: String) {
        print(condition ? "PASS  \(what)" : "FAIL  \(what)")
        if !condition { failures += 1 }
    }

    static let sample = LunoDocument(
        title: "OJT progress / ओजेटी प्रगति",
        subtitle: "Week 6 report — मराठी: आठवडा सहावा",
        sections: [
            .init(heading: "Summary", paragraphs: ["Luno now routes by intent & makes files without any app's GUI.", "हिंदी: लूनो अब बिना किसी ऐप के फ़ाइलें बनाता है।"],
                  bullets: ["Intent router", "Refusal guard", "मराठी: फाईल मेकर"], table: nil),
            .init(heading: "Numbers", paragraphs: nil, bullets: nil,
                  table: .init(columns: ["Week", "Tasks done", "Notes"], rows: [["1", "4", "setup, \"quotes\""], ["2", "7", "a, b"], ["3", "12", "हिंदी"]])),
        ],
        slides: nil,
        table: nil,
        chart: .init(kind: .bar, title: "Tasks per week", labels: ["Week 1", "Week 2", "Week 3"], series: [.init(name: "Tasks", values: [4, 7, 12])]),
        sources: ["Luno's own task log"])

    static func run(_ tool: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        try? process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }

    /// Unzips an Office file and parses every XML part.
    static func officeParts(_ url: URL) -> (parts: [String], badXML: [String], text: String) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-unzip-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let unzip = run("/usr/bin/unzip", ["-q", "-o", url.path, "-d", folder.path])
        guard unzip.status == 0 else { return ([], ["unzip failed: \(unzip.output)"], "") }
        let root = folder.resolvingSymlinksInPath()
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        var parts: [String] = [], bad: [String] = [], text = ""
        while let file = enumerator?.nextObject() as? URL {
            guard !file.hasDirectoryPath else { continue }
            let relative = String(file.resolvingSymlinksInPath().path.dropFirst(root.path.count + 1))
            parts.append(relative)
            if file.pathExtension == "xml" || file.pathExtension == "rels" {
                let parser = XMLParser(contentsOf: file)!
                if !parser.parse() { bad.append("\(relative): \(parser.parserError?.localizedDescription ?? "?")") }
                text += (try? String(contentsOf: file, encoding: .utf8)) ?? ""
            }
        }
        return (parts.sorted(), bad, text)
    }

    static func main() async {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        let output = CommandLine.arguments.count > 1 ? URL(fileURLWithPath: CommandLine.arguments[1])
            : FileManager.default.temporaryDirectory.appendingPathComponent("luno-files-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        LunoDS.FontFace.registerBundledFonts(in: URL(fileURLWithPath: "Luno/Fonts"))

        // 1. Every format from one document.
        var written: [FileFormat: URL] = [:]
        for format in FileFormat.allCases {
            let url = FileMaker.uniqueURL(in: output, name: "Sample", fileExtension: format.fileExtension)
            let started = ContinuousClock.now
            do {
                try await FileMaker.write(sample, format: format, to: url)
                written[format] = url
                let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
                print("INFO  \(format.rawValue): \(url.lastPathComponent), \(size) bytes in \(started.duration(to: .now))")
            } catch {
                check(false, "\(format.rawValue) written: \(error)")
            }
        }

        if let pdfURL = written[.pdf], let pdf = PDFDocument(url: pdfURL), let page = pdf.page(at: 0) {
            let text = pdf.string ?? ""
            let size = page.bounds(for: .mediaBox).size
            check(abs(size.width - 595) < 1 && abs(size.height - 842) < 1, "PDF is A4 (\(pdf.pageCount) page(s))")
            // PDF text extraction stores the pre-base "ि" in visual order, so check words without it.
            check(text.contains("Tasks done") && text.contains("लूनो") && text.contains("मराठी"), "PDF has the table and searchable Hindi and Marathi text")
        } else { check(false, "PDF opens in PDFKit") }

        for format in [FileFormat.docx, .pptx, .xlsx] {
            guard let url = written[format] else { continue }
            let (parts, bad, text) = officeParts(url)
            check(bad.isEmpty && parts.contains("[Content_Types].xml"), "\(format.rawValue): \(parts.count) parts, every XML part parses\(bad.isEmpty ? "" : " — \(bad)")")
            check(text.contains("ओजेटी प्रगति") || text.contains("हिंदी"), "\(format.rawValue) keeps the Devanagari text")
        }
        if let docx = written[.docx] {
            let plain = run("/usr/bin/textutil", ["-convert", "txt", "-stdout", docx.path])
            check(plain.status == 0 && plain.output.contains("Intent router") && plain.output.contains("Tasks done") && plain.output.contains("हिंदी"),
                  "textutil reads the Word file (headings, bullets, table, Hindi)")
            check(officeParts(docx).parts.contains("word/media/chart.png"), "the Word file embeds the chart")
        }
        if let pptx = written[.pptx] {
            let parts = officeParts(pptx).parts
            let slides = parts.filter { $0.hasPrefix("ppt/slides/slide") && $0.hasSuffix(".xml") }.count
            check(slides == 4 && parts.contains("ppt/media/chart.png"), "the deck has a cover, 2 content slides and a chart slide (\(slides) slides)")
        }
        if let xlsx = written[.xlsx] {
            let sheet = officeParts(xlsx).text
            check(sheet.contains(#"<c r="B2"><v>4</v></c>"#) && sheet.contains("state=\"frozen\""), "Excel stores numbers as numbers and freezes the header row")
        }
        if let csv = written[.csv], let bytes = try? Data(contentsOf: csv) {
            let text = String(decoding: bytes.dropFirst(3), as: UTF8.self)
            check(bytes.prefix(3) == Data([0xEF, 0xBB, 0xBF]) && text.hasPrefix("Week,Tasks done,Notes") && text.contains(#""setup, ""quotes""""#), "CSV has a BOM, a header and RFC 4180 quoting")
        }
        if let png = written[.png], let image = NSImage(contentsOf: png) {
            check(image.size.width >= 900, "chart PNG renders (\(Int(image.size.width))×\(Int(image.size.height)))")
        } else { check(false, "chart PNG decodes") }
        if let md = written[.markdown], let text = try? String(contentsOf: md, encoding: .utf8) {
            check(text.hasPrefix("# OJT progress") && text.contains("| Week | Tasks done | Notes |"), "Markdown has the title and a pipe table")
        }

        // Quick Look renders the Office files as macOS shows them in Finder.
        let thumbs = output.appendingPathComponent("thumbnails")
        try? FileManager.default.createDirectory(at: thumbs, withIntermediateDirectories: true)
        for format in [FileFormat.docx, .pptx, .xlsx, .pdf] {
            guard let url = written[format] else { continue }
            _ = run("/usr/bin/qlmanage", ["-t", "-s", "900", "-o", thumbs.path, url.path])
            let thumbnail = thumbs.appendingPathComponent(url.lastPathComponent + ".png")
            check(FileManager.default.fileExists(atPath: thumbnail.path), "Quick Look renders the \(format.rawValue) (\(thumbnail.lastPathComponent))")
        }

        // 2. Save locations.
        let home = URL(fileURLWithPath: "/Users/test")
        check(FileMaker.folder(for: "make a pdf about x", home: home).path == "/Users/test/Desktop", "default folder is the Desktop")
        check(FileMaker.folder(for: "save a csv in my Documents", home: home).path == "/Users/test/Documents", "\"in my Documents\" goes to Documents")
        check(FileMaker.folder(for: "put the deck in the OJT folder on my Desktop", home: home).path == "/Users/test/Desktop/OJT", "\"the OJT folder on my Desktop\" goes there")

        // 3. "make a PDF about black holes" through the real CompanionManager.
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("luno-files-manager-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let brain = DocumentBrain()
        let manager = CompanionManager(codexProvider: CodexProvider(), sentRequests: SentRequestLog(directory: root.appendingPathComponent("sent")),
                                       brainProviders: [brain], agents: AgentCenter(workspace: AgentWorkspace(root: root.appendingPathComponent("jobs"))))
        manager.configureCapabilities()
        manager.capabilities.sources.brains = { [("Document stub", true)] }
        manager.fileMaker.home = root
        manager.fileCards.visibleFor = .seconds(2)
        var spoken: [String] = []
        manager.spokenLineObserver = { spoken.append($0) }
        let started = ContinuousClock.now
        check(manager.routeIntent("make a PDF about black holes", source: .typed), "\"make a PDF about black holes\" goes to the file maker")
        let made = root.appendingPathComponent("Desktop/Black holes.pdf")
        let deadline = ContinuousClock.now + .seconds(20)
        while !FileManager.default.fileExists(atPath: made.path) && ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        try? await Task.sleep(for: .milliseconds(300))
        let elapsed = started.duration(to: .now)
        check(PDFDocument(url: made)?.string?.contains("Supermassive") == true, "the PDF is on the (test) Desktop with the brain's table, in \(elapsed)")
        check(brain.requests.first?.plannerInstructions?.contains("one JSON object") == true && brain.requests.first?.capabilities != nil,
              "the brain got the file instructions and the capability block")
        check(manager.fileCards.isVisible, "the file card is showing (Open, Show in Finder)")
        check(spoken.contains { $0.hasPrefix("I made Black holes") }, "Luno said where it saved it: \"\(spoken.last ?? "")\"")
        let exchanges = manager.chatStore.flatMap { store in store.currentChatID.map(store.exchanges(in:)) } ?? []
        check(exchanges.last?.answer.contains("I made Black holes") == true, "the chat records the file")
        check(manager.referents(for: nil).lastFile?.lastPathComponent == "Black holes.pdf", "\"open it\" now means this file")
        if let card = NSApp.windows.first(where: { $0 is NSPanel && $0.isVisible && $0.frame.width < 500 }),
           let host = card.contentView, let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
            host.cacheDisplay(in: host.bounds, to: bitmap)
            try? bitmap.representation(using: .png, properties: [:])?.write(to: output.appendingPathComponent("file-card.png"))
        }
        print("INFO  outputs in \(output.path)")
        print(failures == 0 ? "All file checks passed" : "\(failures) file check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }
}
