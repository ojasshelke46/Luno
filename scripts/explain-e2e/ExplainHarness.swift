//
//  ExplainHarness.swift
//  Prompt 12L: Explain Mode end to end without a live brain.
//
//    explain-harness <repo> snapshots <output dir>   10 fixed subjects at each beat end
//    explain-harness <repo> beats <output dir>       streamed sessions, speech sync, window and controls
//    explain-harness <repo> boards <output dir>      2D visuals streamed, every beat end rendered; the retry ladder
//    explain-harness <repo> all <output dir>
//
//  Reads tests/ExplainEval/fixtures/*.json. Never touches the user's data:
//  no database, Keychain, network or real windows other than its own.
//

import AppKit
import SceneKit

@main
struct ExplainHarness {
    static func main() async {
        let arguments = CommandLine.arguments
        guard arguments.count >= 4 else { print("usage: explain-harness <repo> <mode> <output>"); exit(2) }
        let repo = URL(fileURLWithPath: arguments[1])
        let mode = arguments[2]
        let output = URL(fileURLWithPath: arguments[3])
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        LunoDS.FontFace.registerBundledFonts(in: repo.appendingPathComponent("Luno/Fonts"))
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var failures = 0
        switch mode {
        case "snapshots": failures = snapshots(repo: repo, output: output)
        case "beats": failures = await beats(repo: repo, output: output)
        case "window": failures = windowSnapshot(repo: repo, output: output)
        case "boards": failures = await boards(repo: repo, output: output)
        case "all": failures = snapshots(repo: repo, output: output) + (await beats(repo: repo, output: output)) + (await boards(repo: repo, output: output))
            + windowSnapshot(repo: repo, output: output)
        default: print("unknown mode \(mode)"); exit(2)
        }
        print(failures == 0 ? "All explain checks passed" : "\(failures) explain check(s) failed")
        exit(failures == 0 ? 0 : 1)
    }

    static func fixtures(_ repo: URL) -> [(String, SceneSpec)] {
        let folder = repo.appendingPathComponent("tests/ExplainEval/fixtures")
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }.sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap { url in
            guard let text = try? String(contentsOf: url, encoding: .utf8), let spec = SceneSpec.parse(text) else {
                print("FAIL  \(url.lastPathComponent) doesn't parse")
                return nil
            }
            return (url.deletingPathExtension().lastPathComponent, spec)
        }
    }

    // MARK: Snapshots

    struct FrameGrade {
        var coverage: Double
        var borderTouch: Double
        var overlaps: Bool
        var labelsInside: Bool
    }

    static func grade(_ image: NSImage, labels: [LabelLayout.Placed], size: CGSize) -> FrameGrade {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            return FrameGrade(coverage: 0, borderTouch: 1, overlaps: true, labelsInside: false)
        }
        let width = 160, height = Int(Double(width) * Double(cgImage.height) / Double(cgImage.width))
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
        // The canvas colour, read from the top-left corner.
        let canvas = (Int(pixels[0]), Int(pixels[1]), Int(pixels[2]))
        var covered = 0, border = 0, borderCovered = 0
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                let difference = abs(Int(pixels[offset]) - canvas.0) + abs(Int(pixels[offset + 1]) - canvas.1) + abs(Int(pixels[offset + 2]) - canvas.2)
                let isObject = difference > 36
                if isObject { covered += 1 }
                if x == 0 || y == 0 || x == width - 1 || y == height - 1 {
                    border += 1
                    if isObject { borderCovered += 1 }
                }
            }
        }
        let bounds = CGRect(origin: .zero, size: size)
        return FrameGrade(coverage: Double(covered) / Double(width * height), borderTouch: Double(borderCovered) / Double(max(border, 1)),
                          overlaps: LabelLayout.overlaps(labels), labelsInside: labels.allSatisfy { bounds.contains($0.frame) })
    }

    static func snapshots(repo: URL, output: URL) -> Int {
        var failures = 0
        let size = CGSize(width: 640, height: 420)
        let subjects = fixtures(repo)
        if subjects.count < 10 { print("FAIL  only \(subjects.count) fixtures"); failures += 1 }
        let gallery = repo.appendingPathComponent("docs/evals/12L-snapshots")
        try? FileManager.default.createDirectory(at: gallery, withIntermediateDirectories: true)
        for (name, spec) in subjects {
            guard spec.validate().isEmpty else { print("FAIL  \(name): \(spec.validate())"); failures += 1; continue }
            let started = Date()
            let scene = ExplainScene(spec: spec)
            let buildTime = Date().timeIntervalSince(started)
            var problems: [String] = []
            for (index, beat) in spec.beats.enumerated() {
                scene.perform(beat, animated: false)
                guard let (image, labels) = ExplainRender.image(of: scene, size: size) else { problems.append("no renderer"); break }
                let grade = grade(image, labels: labels, size: size)
                if grade.coverage < 0.03 { problems.append("beat \(index + 1) is nearly empty (\(Int(grade.coverage * 100))%)") }
                if grade.borderTouch > 0.2 { problems.append("beat \(index + 1) runs off the frame (\(Int(grade.borderTouch * 100))% of the edge)") }
                if grade.overlaps { problems.append("beat \(index + 1) has overlapping labels") }
                if !grade.labelsInside { problems.append("beat \(index + 1) has a label outside the window") }
                let png = ExplainRender.pngData(image)
                try? png?.write(to: output.appendingPathComponent("\(name)-beat\(index + 1).png"))
                if index == spec.beats.count - 1 {
                    // The final state of each subject is kept for review (1x, small).
                    if let (small, _) = ExplainRender.image(of: scene, size: size, scale: 1), let data = ExplainRender.pngData(small) {
                        try? data.write(to: gallery.appendingPathComponent("\(name).png"))
                    }
                }
            }
            let expectedLabels = Set(spec.labels.filter { !scene.templateParts.contains($0.part) }.map(\.text))
            let shownLabels = Set(scene.visibleLabels().map(\.text))
            if !expectedLabels.isSubset(of: shownLabels) { problems.append("labels never shown: \(expectedLabels.subtracting(shownLabels).sorted())") }
            if buildTime > 1.0 { problems.append(String(format: "building took %.2f s", buildTime)) }
            if problems.isEmpty {
                print(String(format: "PASS  %@: %d beats, %d parts, built in %.0f ms", name, spec.beats.count, spec.parts.count, buildTime * 1000))
            } else {
                print("FAIL  \(name): " + problems.joined(separator: "; "))
                failures += 1
            }
        }
        return failures
    }
}
