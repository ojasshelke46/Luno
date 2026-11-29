//
//  GallerySnapshots.swift
//  Renders the Luno Gallery and key components in light and dark through a
//  real NSHostingView (so AppKit-backed controls render too), then records
//  them into docs/design/snapshots/ or compares against what's there.
//
//    gallery-snapshots <repo> record|verify <output dir>
//

import AppKit
import SwiftUI

@main
struct GallerySnapshots {
    static func main() {
        let arguments = CommandLine.arguments
        let repo = URL(fileURLWithPath: arguments[1])
        let mode = arguments[2]
        let output = URL(fileURLWithPath: arguments[3])
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        LunoDS.FontFace.registerBundledFonts(in: repo.appendingPathComponent("Luno/Fonts"))
        guard NSFont(name: LunoDS.FontFace.headingBold, size: 12) != nil, NSFont(name: LunoDS.FontFace.bodySemibold, size: 12) != nil else {
            fail("Space Grotesk / Inter did not register")
        }
        print("PASS  Space Grotesk Bold and Inter registered from Luno/Fonts")

        let toasts = LunoToastCenter()
        let shots: [(String, AnyView, CGFloat)] = [
            ("gallery-light", AnyView(LunoGalleryContent(toasts: toasts, includesInteractiveDemos: false).lunoPalette(.light)), 1100),
            ("gallery-dark", AnyView(LunoGalleryContent(toasts: toasts, includesInteractiveDemos: false).lunoPalette(.dark)), 1100),
            ("toasts-light", AnyView(toastSamples.padding(24).background(LunoPalette.light.background).lunoPalette(.light)), 380),
            ("panel-light", AnyView(LunoPanelChrome(size: CGSize(width: 380, height: 230)) { panelSample }.padding(24).background(LunoPalette.light.background).lunoPalette(.light)), 440),
        ]
        let snapshots = repo.appendingPathComponent("docs/design/snapshots")
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        var failures = 0
        for (name, view, width) in shots {
            let png = render(view, width: width)
            let rendered = output.appendingPathComponent("\(name).png")
            try! png.write(to: rendered)
            let reference = snapshots.appendingPathComponent("\(name).png")
            if mode == "record" {
                try! png.write(to: reference)
                print("REC   \(name).png")
            } else {
                guard let expected = try? Data(contentsOf: reference) else { print("FAIL  \(name): no recorded snapshot (run with --record)"); failures += 1; continue }
                let difference = compare(png, expected)
                if difference.sizeMismatch || difference.fraction > 0.003 {
                    print("FAIL  \(name): \(difference.sizeMismatch ? "size changed" : String(format: "%.2f%% of pixels differ", difference.fraction * 100)) (new render: \(rendered.path))")
                    failures += 1
                } else {
                    print(String(format: "PASS  %@ matches its snapshot (%.3f%% pixels differ)", name, difference.fraction * 100))
                }
            }
        }
        if failures > 0 { exit(1) }
    }

    static var toastSamples: some View {
        VStack(alignment: .trailing, spacing: 12) {
            LunoToastView(toast: .init(kind: .success, title: "Laptop comparison is ready", detail: "1 PDF in your job folder."))
            LunoToastView(toast: .init(kind: .error, title: "Couldn't reach Sarvam", detail: "Luno will use the Mac voice until it's back."))
            LunoToastView(toast: .init(kind: .info, title: "Routine added", detail: "Every morning at 9: summarise my unread Gmail."))
        }
    }

    static var panelSample: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Ask anything.\nSee it done.").lunoText(.title)
            LunoInput(placeholder: "Ask Luno anything…", text: .constant(""), systemImage: "sparkle", trailingSystemImage: "mic")
            HStack { LunoChip(title: "Listening", systemImage: "mic.fill", fill: LunoDS.Colors.lunoYellow); Spacer(); LunoButton(title: "Ask", kind: .primary, size: .small) {} }
        }
        .padding(24)
    }

    /// Lays the view out at a fixed width, lets entrance animations settle, and captures it.
    static func render(_ view: AnyView, width: CGFloat) -> Data {
        let host = NSHostingView(rootView: view.frame(width: width).fixedSize(horizontal: false, vertical: true)
            .transaction { $0.disablesAnimations = true })
        let size = host.fittingSize
        host.frame = CGRect(origin: .zero, size: CGSize(width: width, height: size.height))
        let window = NSWindow(contentRect: CGRect(x: -30_000, y: -30_000, width: width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderBack(nil)
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        host.layoutSubtreeIfNeeded()
        let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds)!
        host.cacheDisplay(in: host.bounds, to: bitmap)
        window.orderOut(nil)
        return bitmap.representation(using: .png, properties: [:])!
    }

    static func compare(_ first: Data, _ second: Data) -> (fraction: Double, sizeMismatch: Bool) {
        guard let a = NSBitmapImageRep(data: first), let b = NSBitmapImageRep(data: second),
              a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh else { return (1, true) }
        var different = 0
        let step = 2
        var sampled = 0
        for y in stride(from: 0, to: a.pixelsHigh, by: step) {
            for x in stride(from: 0, to: a.pixelsWide, by: step) {
                sampled += 1
                guard let first = a.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), let second = b.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { continue }
                let delta = max(abs(first.redComponent - second.redComponent), abs(first.greenComponent - second.greenComponent), abs(first.blueComponent - second.blueComponent))
                if delta > 0.1 { different += 1 }
            }
        }
        return (Double(different) / Double(max(sampled, 1)), false)
    }

    static func fail(_ message: String) -> Never { print("FAIL  \(message)"); exit(1) }
}
