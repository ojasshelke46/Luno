//
//  ExplainBoardsHarness.swift
//  Prompt 12L slice L7: the 2D visuals (diagram, math, chart, code, timeline).
//
//  Each fixture in tests/ExplainEval/fixtures-2d/ is streamed into a real
//  session and window: the 2D visual must appear while the reply is still
//  streaming, every beat must play, the steps must reach the end, and the
//  picture at each beat end must not be blank. Then the reply ladder: an
//  unusable reply asks again, then for a diagram, then shows text.
//

import AppKit
import SwiftUI

extension ExplainHarness {
    static func boardFixtures(_ repo: URL) -> [(String, String)] {
        let folder = repo.appendingPathComponent("tests/ExplainEval/fixtures-2d")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            (try? String(contentsOf: url, encoding: .utf8)).map { (url.deletingPathExtension().lastPathComponent, $0) }
        }
    }

    /// Share of pixels that differ clearly from the canvas: 0 is a blank picture.
    static func inkCoverage(_ image: NSImage) -> Double {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return 0 }
        let width = 160, height = max(1, 160 * cgImage.height / max(cgImage.width, 1))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 0 }
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        let canvas = LunoDS.Explain.canvas.usingColorSpace(.deviceRGB) ?? LunoDS.Explain.canvas
        let reference = [canvas.redComponent, canvas.greenComponent, canvas.blueComponent].map { Int($0 * 255) }
        var differing = 0
        for index in stride(from: 0, to: pixels.count, by: 4) {
            let distance = abs(Int(pixels[index]) - reference[0]) + abs(Int(pixels[index + 1]) - reference[1]) + abs(Int(pixels[index + 2]) - reference[2])
            if distance > 40 { differing += 1 }
        }
        return Double(differing) / Double(width * height)
    }

    static func boards(repo: URL, output: URL) async -> Int {
        var failures = 0
        guard let screen = NSScreen.main ?? NSScreen.screens.first else { print("FAIL  no screen"); return 1 }
        let snapshots = repo.appendingPathComponent("docs/evals/12L-snapshots")
        try? FileManager.default.createDirectory(at: snapshots, withIntermediateDirectories: true)
        for (name, text) in boardFixtures(repo) {
            var problems: [String] = []
            let speaker = TimedSpeaker()
            let window = ExplainerWindowController()
            let session = ExplainSession(speaker: speaker, languageCode: "en-IN", window: window, screen: screen)
            var boardDuringStream = false
            let started = Date()
            var offset = text.startIndex
            while offset < text.endIndex {
                let end = text.index(offset, offsetBy: 48, limitedBy: text.endIndex) ?? text.endIndex
                session.feed(String(text[offset..<end]))
                if session.board != nil { boardDuringStream = true }
                offset = end
                try? await Task.sleep(for: .milliseconds(15))
            }
            session.finish()
            guard let board = session.board, let spec = session.finalSpec else {
                print("FAIL  \(name): no 2D visual (\(window.model.fallbackText != nil ? "fell back to text" : "nothing shown"))")
                failures += 1
                session.close()
                continue
            }
            if !boardDuringStream { problems.append("the visual waited for the end of the reply") }
            if let visible = session.firstVisibleAt, visible.timeIntervalSince(started) > 2 { problems.append("window took over 2 s") }
            let finished = await waitUntil(30) { session.player.state == .finished }
            if !finished { problems.append("never finished") }
            if board.beatIndex != spec.beats.count - 1 { problems.append("reached beat \(board.beatIndex + 1) of \(spec.beats.count)") }
            if board.stepCount > 0, spec.visual != .chart, board.step != board.stepCount - 1 { problems.append("ended on step \(board.step + 1) of \(board.stepCount)") }
            if spec.visual == .diagram2d {
                if board.shown.count != spec.parts.count { problems.append("\(board.shown.count) of \(spec.parts.count) boxes shown at the end") }
                if board.layout.edges.isEmpty { problems.append("no arrows") }
                let centres = board.layout.nodes.map(\.centre)
                if Diagram2DLayout.overlaps(centres) { problems.append("boxes overlap") }
            }
            // Every beat end has something on it.
            let size = CGSize(width: 720, height: 540)
            var lowest = 1.0
            for index in spec.beats.indices {
                guard let image = ExplainSave.boardImage(board.replayed(through: index), size: size, scale: 1) else { problems.append("beat \(index + 1) didn't render"); continue }
                lowest = min(lowest, inkCoverage(image))
            }
            if lowest < 0.01 { problems.append(String(format: "a beat end is nearly blank (%.1f%% ink)", lowest * 100)) }
            if let final = ExplainSave.boardImage(board.replayed(through: spec.beats.count - 1), size: size, scale: 1),
               let cgImage = final.cgImage(forProposedRect: nil, context: nil, hints: nil), let png = ExplainSave.pngData(cgImage) {
                try? png.write(to: snapshots.appending(path: "2d-\(name).png"))
                try? png.write(to: output.appending(path: "2d-\(name).png"))
            }
            session.close()
            if problems.isEmpty {
                print(String(format: "PASS  %@ (%@): %d beats, steps and boxes in order, least ink %.1f%%", name, spec.visual.rawValue, spec.beats.count, lowest * 100))
            } else {
                print("FAIL  \(name): " + problems.joined(separator: "; "))
                failures += 1
            }
        }
        failures += ladderCheck(screen: screen)
        return failures
    }

    /// Unusable replies are reported (so the caller asks again); an unusable last reply still shows words.
    static func ladderCheck(screen: NSScreen) -> Int {
        var problems: [String] = []
        let cases: [(String, Bool)] = [
            ("I can't draw that, sorry.", true),
            (#"{"title": "x", "visual": "model3d", "beats": [{"say": "Just words."}]}"#, true),
            (#"{"title": "x", "visual": "chart", "beats": [{"say": "No numbers."}]}"#, true),
            (#"{"title": "x", "visual": "math", "steps": [{"expr": "1 + 1 = 2", "note": "add"}], "beats": [{"say": "One and one."}]}"#, false),
        ]
        for (reply, unusable) in cases {
            let window = ExplainerWindowController()
            let session = ExplainSession(speaker: nil, languageCode: nil, window: window, screen: screen)
            session.feed(reply)
            let reported = session.unusableProblems() != nil
            if reported != unusable { problems.append("\(unusable ? "missed" : "flagged") \(reply.prefix(40))") }
            if unusable {
                // The last try: whatever it is, the window shows something.
                session.finish()
                if !window.model.hasContent && window.isShowing { problems.append("empty window after \(reply.prefix(30))") }
            }
            session.close()
        }
        if problems.isEmpty {
            print("PASS  reply ladder: unusable replies are retried, the last one still shows its words")
            return 0
        }
        print("FAIL  reply ladder: " + problems.joined(separator: "; "))
        return 1
    }
}
