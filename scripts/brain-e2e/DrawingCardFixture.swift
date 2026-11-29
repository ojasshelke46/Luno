// The model sees only this generated settings image. Its labels and targets
// stay fixed even on a Retina display or a display with a different aspect.
import SwiftUI

enum DrawingCardFixture {
    static func capture(on screen: NSScreen) throws -> CompanionScreenCapture {
        let width = 1280, height = 720
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0), let context = NSGraphicsContext(bitmapImageRep: bitmap) else {
            throw BrainFailure("Could not create settings fixture")
        }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        CGRect(x: 0, y: 0, width: width, height: height).fill()
        func title(_ text: String, x: CGFloat, y: CGFloat, size: CGFloat) {
            (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [
                .font: NSFont.systemFont(ofSize: size, weight: .medium), .foregroundColor: NSColor.black])
        }
        title("Settings", x: 56, y: 630, size: 44)
        for (column, button) in ["Settings", "Appearance", "Dark"].enumerated() {
            let horizontal = CGFloat([55, 435, 855][column])
            title(["Workspace", "Preferences", "Appearance options"][column], x: horizontal, y: 440, size: 25)
            NSColor(calibratedWhite: 0.88, alpha: 1).setFill()
            NSBezierPath(roundedRect: CGRect(x: horizontal, y: 336, width: 250, height: 88), xRadius: 12, yRadius: 12).fill()
            title(button, x: horizontal + 25, y: 363, size: 28)
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let source = bitmap.cgImage else {
            throw BrainFailure("Could not encode settings fixture")
        }
        let protected = try PrivacyShield.protect(source, display: CGRect(x: 0, y: 0, width: source.width, height: source.height), secureFields: [])
        return CompanionScreenCapture(protectedImage: protected, label: "screen1 · 1280×720 pixels · cursor here", isCursorScreen: true,
            displayWidthInPoints: Int(screen.frame.width), displayHeightInPoints: Int(screen.frame.height), displayFrame: screen.frame,
            screenshotWidthInPixels: width, screenshotHeightInPixels: height)
    }

    static func ask(_ text: String, manager: CompanionManager, capture: CompanionScreenCapture) async throws {
        let (timer, screens) = manager.prepareBrainTurn { [capture] }
        _ = try await screens.value
        timer.mark(.hotkeyReleased)
        manager.sendTranscriptToBrainWithScreenshot(transcript: text, screens: screens)
        let deadline = ContinuousClock.now + .seconds(65)
        while ContinuousClock.now < deadline {
            if let turn = LatencyLog.shared.turns.first, turn.turnNumber == timer.turnNumber {
                if turn.offset(.turnFailed) != nil { throw BrainFailure(turn.stageDetails[.turnFailed] ?? "Turn failed") }
                if turn.offset(.brainComplete) != nil { return }
            }
            try await Task.sleep(for: .milliseconds(10))
        }
        throw BrainFailure("Timed out waiting for the settings answer")
    }

    // Send the click only to the harness window. The user's cursor stays put.
    static func clickButton(pinned: Bool = false, close: Bool = false) async throws {
        try await Task.sleep(for: .milliseconds(100))
        let identifier = pinned ? "LunoPinnedCards" : "LunoResponseCard"
        guard let window = NSApp.windows.first(where: { $0.isVisible && $0.identifier?.rawValue == identifier }),
              let view = window.contentView, view.bounds.height > 48 else { throw BrainFailure("Missing visible card panel") }
        window.displayIfNeeded()
        // LunoDS card: 11 pt folder tab, 16 pt padding, 30 pt icon buttons 8 pt
        // apart, and room for the hard shadow on the right.
        let location = CGPoint(x: view.bounds.width - (close ? 37 : 75), y: view.bounds.height - 42)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: location, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1) else { throw BrainFailure("Missing click event") }
            NSApp.postEvent(event, atStart: false)
        }
        try await Task.sleep(for: .milliseconds(50))
    }

    static func testInk(manager: CompanionManager) async throws {
        let keys = manager.globalPushToTalkShortcutMonitor
        keys.handleDrawingShortcut(keyCode: 2, flags: [.maskControl, .maskShift])
        try await Task.sleep(for: .milliseconds(100))
        func input(in view: NSView) -> InkInputView? {
            if let input = view as? InkInputView { return input }
            return view.subviews.lazy.compactMap { input(in: $0) }.first
        }
        guard manager.screenDrawings.isInking, let pad = NSApp.windows.filter(\.isVisible)
            .compactMap(\.contentView).compactMap({ input(in: $0) }).first,
              let window = pad.window, let surface = pad.surface, !window.ignoresMouseEvents else {
            throw BrainFailure("Ink shortcut did not open an interactive surface")
        }
        for (index, type) in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp].enumerated() {
            guard let event = NSEvent.mouseEvent(with: type, location: CGPoint(x: 100 + index * 10, y: 150),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: index,
                clickCount: 1, pressure: 1) else { throw BrainFailure("Could not create fixture pen input") }
            switch type {
            case .leftMouseDown: pad.mouseDown(with: event)
            case .leftMouseDragged: pad.mouseDragged(with: event)
            default: pad.mouseUp(with: event)
            }
        }
        guard surface.strokes.first?.count == 3 else { throw BrainFailure("Hand stroke missing") }
        let data = try ScreenDrawingController.inkPDF([(surface.frame.size, surface.strokes)])
        let destination = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".pdf")
        defer { try? FileManager.default.removeItem(at: destination) }
        try data.write(to: destination, options: .atomic)
        guard CGPDFDocument(destination as CFURL)?.numberOfPages == 1 else { throw BrainFailure("Could not reopen ink note") }
        keys.handleDrawingShortcut(keyCode: 2, flags: [.maskControl, .maskShift])
        guard window.ignoresMouseEvents else { throw BrainFailure("Ink surface still intercepts input after Done") }
        keys.handleDrawingShortcut(keyCode: 53, flags: [])
        guard !window.isVisible, manager.screenDrawings.marks.isEmpty else { throw BrainFailure("Escape failed to clear the display") }
        print("PASS  ink shortcut, hand stroke, PDF save/reopen, click-through and Escape")
    }

    static func run(manager: CompanionManager) async throws {
        guard let screen = NSScreen.main else { throw BrainFailure("A display is required for overlay testing") }
        let screenshot = try capture(on: screen)
        guard let image = NSImage(data: screenshot.imageData) else { throw BrainFailure("Missing settings image") }
        let editor = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        editor.isReleasedWhenClosed = false
        editor.ignoresMouseEvents = true
        let backdrop = NSImageView(image: image)
        backdrop.imageScaling = .scaleAxesIndependently
        editor.contentView = backdrop
        editor.orderBack(nil)
        defer { editor.close() }
        try await ask("Show me how to get to dark mode settings", manager: manager, capture: screenshot)
        let arrows = manager.screenDrawings.marks.filter { $0.kind == .arrow }
        guard !arrows.isEmpty, arrows.contains(where: { arrow in
            let pixel = CGPoint(x: arrow.end.x * 1280 / screen.frame.width, y: arrow.end.y * 720 / screen.frame.height)
            return CGRect(x: 435, y: 296, width: 250, height: 88).contains(pixel) ||
                   CGRect(x: 855, y: 296, width: 250, height: 88).contains(pixel)
        }) else { throw BrainFailure("Walkthrough missed visible Appearance and Dark controls") }
        print("PASS  dark mode walkthrough drew \(arrows.count) arrow(s) on the settings display")

        try await ask("Compare Light, Dark and Auto in detail in a table.", manager: manager, capture: screenshot)
        guard manager.screenDrawings.marks.isEmpty, let first = manager.responseCards.currentCard,
              first.blocks.contains(where: { if case .table = $0 { true } else { false } }) else {
            throw BrainFailure("Missing comparison table or previous drawings still visible")
        }
        try await clickButton()
        try await ask("Give me a detailed guide to the advantages of automatic appearance.", manager: manager, capture: screenshot)
        guard manager.responseCards.pinnedCards.map(\.id) == [first.id],
              let second = manager.responseCards.currentCard else { throw BrainFailure("Long answer or prior pin missing") }
        try await clickButton()
        guard manager.responseCards.pinnedCards.map(\.id) == [first.id, second.id] else { throw BrainFailure("Two pins did not stack") }
        try await clickButton(pinned: true)
        guard manager.responseCards.pinnedCards.count == 1, manager.responseCards.currentCard != nil else { throw BrainFailure("Unpin failed") }
        try await clickButton(close: true)
        guard manager.responseCards.currentCard == nil else { throw BrainFailure("Close failed") }
        print("PASS  table and long-answer cards, Pin/Unpin/Close buttons and pins surviving the next question")
        try await testInk(manager: manager)
    }
}
