// Generated cases for `run.sh --self-test`: a rendered Finder-like window at
// Retina scale with known boxes, scripted Accessibility elements (the "web
// page" area has none, so only OCR can find it) and scripted brain points
// that miss the way real ones do. Proves the runner and the snapper end to
// end without anyone capturing screenshots. Not a substitute for real cases.
import AppKit

enum SyntheticPointingCases {
    struct Control {
        let name: String
        let frame: CGRect
        let role: String?
        let style: Style
        enum Style { case menu, button, row, link, searchField, plainText }
    }

    static let screenSize = CGSize(width: 1440, height: 900)
    static let pixelScale = 2.0

    /// id → (target control, label the "brain" says, offset of its raw point from the target's centre).
    static let scriptedCases: [(id: String, target: String, label: String, offset: CGVector)] = [
        ("01-toolbar-share", "Share", "Share button", CGVector(dx: 38, dy: 26)),
        ("02-toolbar-new-folder", "New Folder", "New Folder", CGVector(dx: -20, dy: 30)),
        ("03-sidebar-downloads", "Downloads", "Downloads folder", CGVector(dx: 60, dy: 4)),
        ("04-menu-view", "View", "View menu", CGVector(dx: 10, dy: 22)),
        ("05-web-pricing", "Pricing", "Pricing link", CGVector(dx: -45, dy: 18)),
        ("06-web-contact-sales", "Contact sales", "Contact sales", CGVector(dx: 30, dy: -28)),
        ("07-dialog-save", "Save", "Save", CGVector(dx: -62, dy: 0)),
        ("08-search-field", "Search", "search field", CGVector(dx: 0, dy: 40)),
        ("09-toolbar-tags-exact", "Tags", "Tags", CGVector(dx: 0, dy: 0)),
        ("10-wrong-label", "Share", "Send", CGVector(dx: 38, dy: 26)),
        ("11-far-miss", "Downloads", "Downloads", CGVector(dx: 0, dy: 170)),
        ("12-typo-applications", "Applications", "Aplications", CGVector(dx: 0, dy: 35)),
    ]

    /// Cases where snapping must not produce a hit: the label is wrong, or
    /// the real target is beyond the radius.
    static let expectedSnappedHit: [String: Bool] = ["10-wrong-label": false, "11-far-miss": false]

    static func controls() -> [Control] {
        var controls: [Control] = []
        let menuFont = NSFont.systemFont(ofSize: 13, weight: .medium)
        var x = 20.0
        for name in ["Finder", "File", "Edit", "View", "Go", "Window", "Help"] {
            let width = textSize(name, font: menuFont).width + 18
            controls.append(Control(name: name, frame: CGRect(x: x, y: 0, width: width, height: 24), role: "AXMenuBarItem", style: .menu))
            x += width
        }
        for (name, left) in [("Back", 230.0), ("Forward", 290.0), ("New Folder", 400.0), ("Share", 520.0), ("Tags", 600.0)] {
            let width = textSize(name, font: .systemFont(ofSize: 13)).width + 24
            controls.append(Control(name: name, frame: CGRect(x: left, y: 60, width: width, height: 28), role: "AXButton", style: .button))
        }
        controls.append(Control(name: "Search", frame: CGRect(x: 1180, y: 60, width: 220, height: 28), role: "AXSearchField", style: .searchField))
        for (index, name) in ["Recents", "Applications", "Desktop", "Documents", "Downloads", "AirDrop"].enumerated() {
            controls.append(Control(name: name, frame: CGRect(x: 20, y: 130 + Double(index) * 28, width: 180, height: 26), role: "AXRow", style: .row))
        }
        // A web view: no Accessibility tree here, so only OCR can snap.
        for (name, origin) in [("Pricing", CGPoint(x: 700, y: 300)), ("Sign in", CGPoint(x: 900, y: 300)), ("Contact sales", CGPoint(x: 760, y: 380))] {
            let size = textSize(name, font: .systemFont(ofSize: 15))
            controls.append(Control(name: name, frame: CGRect(origin: origin, size: size), role: nil, style: .link))
        }
        for (name, left) in [("Cancel", 1150.0), ("Save", 1240.0)] {
            controls.append(Control(name: name, frame: CGRect(x: left, y: 820, width: 80, height: 28), role: "AXButton", style: .button))
        }
        controls.append(Control(name: "Untitled presentation shared with your team", frame: CGRect(x: 650, y: 460, width: 400, height: 20), role: nil, style: .plainText))
        return controls
    }

    /// Writes the cases and returns each case's scripted raw point and label.
    static func generate(into directory: URL) throws -> [String: (CGPoint, String)] {
        let controls = controls()
        let screenshot = try render(controls)
        let accessibilityElements = controls.compactMap { control in
            control.role.map { PointingCandidate(source: .accessibility, frame: control.frame, role: $0, texts: control.style == .searchField ? [] : [control.name]) }
        }
        var rawPoints: [String: (CGPoint, String)] = [:]
        for scripted in scriptedCases {
            guard let target = controls.first(where: { $0.name == scripted.target }) else { throw BenchFailure("No synthetic control \(scripted.target)") }
            let benchCase = PointingBenchCase(
                id: scripted.id, app: "Synthetic", question: "Where is \(scripted.target)?", target: scripted.target,
                displayWidthInPoints: screenSize.width, displayHeightInPoints: screenSize.height, pixelScale: pixelScale,
                targetBox: target.frame, targetBoxSource: "synthetic", frontmostBundleIdentifier: nil,
                accessibilityElements: accessibilityElements, capturedAt: Date(timeIntervalSince1970: 0)
            )
            try benchCase.save(to: directory.appendingPathComponent(scripted.id), screenshot: screenshot)
            rawPoints[scripted.id] = (CGPoint(x: target.frame.midX + scripted.offset.dx, y: target.frame.midY + scripted.offset.dy), scripted.label)
        }
        return rawPoints
    }

    static func render(_ controls: [Control]) throws -> CGImage {
        let pixelWidth = Int(screenSize.width * pixelScale), pixelHeight = Int(screenSize.height * pixelScale)
        guard let context = CGContext(data: nil, width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw BenchFailure("Can't create the synthetic canvas")
        }
        // Top-left origin in points, like the screen.
        context.translateBy(x: 0, y: CGFloat(pixelHeight))
        context.scaleBy(x: pixelScale, y: -pixelScale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        defer { NSGraphicsContext.restoreGraphicsState() }

        NSColor(white: 0.93, alpha: 1).setFill()
        CGRect(origin: .zero, size: screenSize).fill()
        NSColor(white: 0.98, alpha: 1).setFill()
        CGRect(x: 0, y: 0, width: screenSize.width, height: 24).fill()
        NSColor.white.setFill()
        CGRect(x: 220, y: 110, width: 1200, height: 690).fill()

        for control in controls {
            switch control.style {
            case .menu:
                draw(control.name, centeredIn: control.frame, font: .systemFont(ofSize: 13, weight: .medium), color: .black)
            case .button:
                NSColor(white: 0.86, alpha: 1).setFill()
                NSBezierPath(roundedRect: control.frame, xRadius: 6, yRadius: 6).fill()
                draw(control.name, centeredIn: control.frame, font: .systemFont(ofSize: 13), color: .black)
            case .searchField:
                NSColor.white.setFill()
                NSBezierPath(roundedRect: control.frame, xRadius: 7, yRadius: 7).fill()
                NSColor(white: 0.75, alpha: 1).setStroke()
                NSBezierPath(roundedRect: control.frame, xRadius: 7, yRadius: 7).stroke()
                draw("Search", centeredIn: control.frame.insetBy(dx: 10, dy: 0), font: .systemFont(ofSize: 13), color: .gray, alignedLeft: true)
            case .row:
                draw(control.name, centeredIn: control.frame.insetBy(dx: 12, dy: 0), font: .systemFont(ofSize: 13), color: .black, alignedLeft: true)
            case .link:
                draw(control.name, centeredIn: control.frame, font: .systemFont(ofSize: 15), color: .systemBlue)
            case .plainText:
                draw(control.name, centeredIn: control.frame, font: .systemFont(ofSize: 14), color: .darkGray, alignedLeft: true)
            }
        }
        guard let image = context.makeImage() else { throw BenchFailure("Can't render the synthetic screen") }
        return image
    }

    static func textSize(_ text: String, font: NSFont) -> CGSize {
        (text as NSString).size(withAttributes: [.font: font])
    }

    static func draw(_ text: String, centeredIn frame: CGRect, font: NSFont, color: NSColor, alignedLeft: Bool = false) {
        let size = textSize(text, font: font)
        let origin = CGPoint(x: alignedLeft ? frame.minX : frame.midX - size.width / 2, y: frame.midY - size.height / 2)
        (text as NSString).draw(at: origin, withAttributes: [.font: font, .foregroundColor: color])
    }
}
