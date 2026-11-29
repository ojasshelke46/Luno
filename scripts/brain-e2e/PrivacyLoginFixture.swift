import AppKit
import CryptoKit
import WebKit

/// Uses a real local HTML password input. WebKit supplies only this page's
/// pixels, so the harness never takes a screenshot of someone's desktop.
enum PrivacyLoginFixture {
    struct Receipt: Decodable { let text: String; let images: [String] }

    static func run(_ manager: CompanionManager) async throws {
        guard let path = ProcessInfo.processInfo.environment["LUNO_FIXTURE_RECEIPT"],
              let primary = NSScreen.screens.first else { throw BrainFailure("Run --privacy with the local provider fixture.") }
        // App bundles normally have a standard Edit menu for Cmd+V. This
        // standalone harness supplies one so the frontmost WebKit field can paste.
        let previousMenu = NSApp.mainMenu
        let menu = NSMenu()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(withTitle: "Edit", action: nil, keyEquivalent: "").submenu = edit
        NSApp.mainMenu = menu
        defer { NSApp.mainMenu = previousMenu }
        let previous = NSWorkspace.shared.frontmostApplication
        let web = WKWebView(frame: CGRect(x: 0, y: 0, width: 700, height: 420))
        let window = NSWindow(contentRect: web.frame, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "Local login fixture"
        window.contentView = web
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        defer { window.close(); previous?.activate(options: []) }
        web.loadHTMLString("""
            <html><meta name="viewport" content="width=device-width"><style>
            body{margin:0;background:white;color:black;font:22px Helvetica} h1,input,p{position:absolute;margin:0;left:35px}
            h1{top:22px} input{top:114px;font:24px Helvetica;width:320px;height:48px;box-sizing:border-box}
            p{top:225px} textarea{position:absolute;top:300px;left:35px;width:400px;height:55px}
            </style><h1>Account login</h1><input id="secret" aria-label="Private credential" type="password">
            <p>Verification code: 482691</p><textarea id="notes"></textarea></html>
            """, baseURL: nil)
        let deadline = ContinuousClock.now + .seconds(8)
        while (try? await web.evaluateJavaScript("document.readyState") as? String) != "complete" || web.isLoading {
            guard ContinuousClock.now < deadline else { throw BrainFailure("Login page failed to load") }
            try await Task.sleep(for: .milliseconds(30))
        }
        _ = try await web.evaluateJavaScript("secret.focus(); document.execCommand('insertText', false, 'FixturePass123!'); secret.blur();")
        try await Task.sleep(for: .milliseconds(180))
        let snapshot = try await web.takeSnapshot(configuration: nil)
        var rect = CGRect(origin: .zero, size: snapshot.size)
        guard let original = snapshot.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { throw BrainFailure("No login image") }
        func global(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        }
        let contentFrame = global(window.convertToScreen(web.convert(web.bounds, to: nil)))
        var fields: [CGRect] = []
        let passwordCenter = CGPoint(x: contentFrame.minX + 150, y: contentFrame.minY + 138)
        for _ in 0..<4 {
            fields = await SecureFieldLocator.regions(in: [.init(pid: getpid(), frame: global(window.frame))])
            if fields.contains(where: { $0.contains(passwordCenter) && $0.width < 400 }) { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        guard fields.contains(where: { $0.contains(passwordCenter) && $0.width < 400 }) else {
            throw BrainFailure("WebKit's AX secure field was not located independently of OCR (\(fields.count) region(s))")
        }
        let protected = try PrivacyShield.protect(original, display: contentFrame, secureFields: fields)
        let capture = CompanionScreenCapture(protectedImage: protected, label: "screen1 · \(protected.width)×\(protected.height) pixels",
            isCursorScreen: true, displayWidthInPoints: 700, displayHeightInPoints: 420, displayFrame: window.frame,
            screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
        try await DrawingCardFixture.ask("Where do I sign in on this login page? My OTP is 482691", manager: manager, capture: capture)
        guard let entry = manager.sentRequests.entries.first, let logged = entry.images.first,
              let loggedBitmap = NSBitmapImageRep(data: logged.jpeg), let loggedImage = loggedBitmap.cgImage else {
            throw BrainFailure("Sent log is missing the login screenshot")
        }
        if let dump = ProcessInfo.processInfo.environment["LUNO_PRIVACY_DUMP"] {
            // For a human look at exactly what the log (and provider) got.
            try logged.jpeg.write(to: URL(fileURLWithPath: dump + "/sent.jpg"))
            try NSBitmapImageRep(cgImage: original).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dump + "/original.png"))
        }
        let receipt = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        let hash = SHA256.hash(data: logged.jpeg).map { String(format: "%02x", $0) }.joined()
        guard receipt.images == [hash], receipt.text == entry.text, !entry.text.contains("482691") else {
            throw BrainFailure("Logged text or JPEG differs from the provider receipt")
        }
        for box in [CGRect(x: 42, y: 116, width: 215, height: 43), CGRect(x: 42, y: 229, width: 217, height: 18)] {
            guard try contrast(in: original, css: box) > 110, try contrast(in: loggedImage, css: box) < 30 else {
                throw BrainFailure("Login secret still legible or absent from the source image")
            }
        }
        guard try contrast(in: loggedImage, css: CGRect(x: 40, y: 30, width: 190, height: 33)) > 100 else {
            throw BrainFailure("The public login heading disappeared")
        }
        guard SentRequestLog(directory: manager.sentRequests.directory).entries.first?.images.first?.jpeg == logged.jpeg else {
            throw BrainFailure("Redacted request was not saved across launches")
        }
        manager.sentRequests.show()
        guard NSApp.windows.contains(where: { $0.title == "What Luno sent" && $0.isVisible }) else { throw BrainFailure("Missing log viewer") }
        print("PASS  real WebKit password field and OCR code blurred; login heading retained; log JPEG and text match provider receipt")
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        _ = try await web.evaluateJavaScript("notes.focus(); true")
        try await Task.sleep(for: .milliseconds(150))
        try await testShortcut()
        guard let target = DictationDestination(), target.pid == getpid() else { throw BrainFailure("Fixture does not own dictation focus") }
        manager.queueDictation("i has code 482691", destination: target, clean: true, timer: LunoTurnTimer())
        let pasteDeadline = ContinuousClock.now + .seconds(10)
        var inserted = ""
        while ContinuousClock.now < pasteDeadline {
            inserted = (try await web.evaluateJavaScript("notes.value") as? String) ?? ""
            if inserted == "I have code 482691" { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        guard inserted == "I have code 482691", let cleanup = manager.sentRequests.entries.first,
              cleanup.images.isEmpty, cleanup.history.isEmpty, cleanup.text.contains("[PRIVATE_"),
              !cleanup.text.contains("482691") else { throw BrainFailure("Cleanup/paste failed (field \(inserted.debugDescription), sent \(manager.sentRequests.entries.count), pasted \(LatencyLog.shared.turns.first?.offset(.dictationPasted) != nil)): " + manager.dictationMessage) }
        try await Task.sleep(for: .milliseconds(550))
        manager.sentRequests.delete(ids: [entry.id])
        guard SentRequestLog(directory: manager.sentRequests.directory).entries.count == 1 else { throw BrainFailure("Individual deletion failed") }
        let (_, withheld) = manager.prepareBrainTurn { throw BrainFailure("Fixture inspection failed") }
        let screens = try await withheld.value
        guard screens.isEmpty else { throw BrainFailure("Failed inspection returned an image") }
        manager.sendTranscriptToBrainWithScreenshot(transcript: "Continue using text.", screens: withheld)
        let fallbackDeadline = ContinuousClock.now + .seconds(5)
        while LatencyLog.shared.turns.first?.offset(.brainComplete) == nil, ContinuousClock.now < fallbackDeadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        let fallback = try JSONDecoder().decode(Receipt.self, from: Data(contentsOf: URL(fileURLWithPath: path)))
        guard fallback.text == "Continue using text.", fallback.images.isEmpty else { throw BrainFailure("Text-only fallback failed") }
        manager.sentRequests.deleteAll()
        guard SentRequestLog(directory: manager.sentRequests.directory).entries.isEmpty else { throw BrainFailure("Deleted requests reappeared") }
        print("PASS  text-only cleanup, original digits restored, Cmd+V at the focused web caret, text-only fallback and durable log deletion")
    }

    private static func testShortcut() async throws {
        let shortcut = DictationHotkey()
        var edges: [Bool] = []
        shortcut.changed = { edges.append($0) }
        guard shortcut.start() else { throw BrainFailure("The dictation shortcut is already registered.") }
        defer { shortcut.stop() }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid(),
              let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: 49, keyDown: false) else {
            throw BrainFailure("Fixture must own keyboard focus to test dictation")
        }
        down.flags = [.maskControl, .maskShift]
        up.flags = down.flags
        down.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
        up.post(tap: .cghidEventTap)
        try await Task.sleep(for: .milliseconds(100))
        guard edges == [true, false] else { throw BrainFailure("Missing dictation hotkey transition") }
        print("PASS  registered Control + Shift + Space delivered press and release")
    }

    static func contrast(in image: CGImage, css: CGRect) throws -> Int {
        let scale = CGFloat(image.width) / 700
        guard let crop = image.cropping(to: css.applying(CGAffineTransform(scaleX: scale, y: scale))),
              let context = CGContext(data: nil, width: crop.width, height: crop.height, bitsPerComponent: 8,
                                      bytesPerRow: crop.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0),
              let data = context.data else { throw BrainFailure("Could not inspect fixture pixels") }
        context.draw(crop, in: CGRect(x: 0, y: 0, width: crop.width, height: crop.height))
        let bytes = UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: crop.height * crop.width)
        return Int(bytes.max() ?? 0) - Int(bytes.min() ?? 0)
    }
}
