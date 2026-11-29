// Hosts Luno's real SwiftUI cursor view over a synthetic editor. The harness
// supplies the transcript and display image, so it needs no mic/screen grants.
import SwiftUI

@main
struct VoicePointingHarness {
    static let frame = CGRect(x: 0, y: 0, width: 1280, height: 720)
    static let shareButton = CGRect(x: 1130, y: 655, width: 128, height: 48)

    static func fixture() throws -> (NSImage, CompanionScreenCapture) {
        let image = NSImage(size: frame.size, flipped: false) { _ in
            NSColor.windowBackgroundColor.setFill()
            frame.fill()
            NSColor.systemPurple.setFill()
            CGRect(x: 0, y: 640, width: 1280, height: 80).fill()
            NSColor.white.setFill()
            NSBezierPath(roundedRect: shareButton, xRadius: 8, yRadius: 8).fill()
            CGRect(x: 230, y: 100, width: 820, height: 460).fill()
            func label(_ text: String, at point: CGPoint, color: NSColor) {
                (text as NSString).draw(at: point, withAttributes: [.font: NSFont.systemFont(ofSize: 23), .foregroundColor: color])
            }
            label("Canva     File     Resize", at: CGPoint(x: 24, y: 663), color: .white)
            label("Untitled presentation", at: CGPoint(x: 465, y: 663), color: .white)
            label("Share", at: CGPoint(x: 1164, y: 664), color: .black)
            label("Design", at: CGPoint(x: 25, y: 550), color: .labelColor)
            label("Elements", at: CGPoint(x: 25, y: 465), color: .labelColor)
            return true
        }
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let source = bitmap.cgImage else { throw BrainFailure("Fixture encoding failed") }
        let protected = try PrivacyShield.protect(source, display: CGRect(x: 0, y: 0, width: source.width, height: source.height), secureFields: [])
        let capture = CompanionScreenCapture(protectedImage: protected, label: "screen1 · \(protected.width)×\(protected.height) pixels",
            isCursorScreen: true, displayWidthInPoints: 1280, displayHeightInPoints: 720, displayFrame: frame,
            screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
        return (image, capture)
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        Task { @MainActor in
            do { try await run(); exit(0) }
            catch { print("FAIL  \(error.localizedDescription)"); exit(1) }
        }
        app.run()
    }

    static func run() async throws {
        let mock = CommandLine.arguments.contains("--mock")
        var receivedLoginURL: URL?
        let codex = mock ? CodexProvider { receivedLoginURL = $0; return true } : CodexProvider()
        let logDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: logDirectory) }
        let manager = CompanionManager(codexProvider: codex, sentRequests: SentRequestLog(directory: logDirectory))
        if mock {
            await codex.connectChatGPT()
            let deadline = ContinuousClock.now + .seconds(3)
            while codex.connecting && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(5)) }
            guard receivedLoginURL?.absoluteString == "https://login.invalid/fixture", codex.accountStatus == "ChatGPT connected" else {
                throw BrainFailure("Managed sign-in did not complete")
            }
            print("PASS  managed ChatGPT sign-in URL and completion notification")
        }
        if CommandLine.arguments.contains("--privacy") {
            defer { manager.stop() }
            try await PrivacyLoginFixture.run(manager)
            return
        }
        if CommandLine.arguments.contains("--drawing") {
            defer { manager.stop() }
            try await DrawingCardFixture.run(manager: manager)
            return
        }
        let (image, screen) = try fixture()
        let panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
        panel.contentView = NSHostingView(rootView: ZStack {
            Image(nsImage: image).resizable()
            BlueCursorView(screenFrame: frame, isFirstAppearance: false, companionManager: manager)
        }.frame(width: frame.width, height: frame.height))
        panel.orderBack(nil)
        defer { panel.close(); manager.stop() }
        let (timer, screens) = manager.prepareBrainTurn { [screen] }
        _ = try await screens.value
        try await Task.sleep(for: .milliseconds(250))
        timer.mark(.hotkeyReleased)
        timer.mark(.transcriptFinal)
        manager.sendTranscriptToBrainWithScreenshot(transcript: "Where is the export button in Canva?", screens: screens)
        let deadline = ContinuousClock.now + .seconds(55)
        var sawShare = false
        while ContinuousClock.now < deadline {
            if let location = manager.detectedElementScreenLocation, shareButton.contains(location) { sawShare = true }
            if let turn = LatencyLog.shared.turns.first, turn.offset(.turnFailed) != nil {
                throw BrainFailure(turn.stageDetails[.turnFailed] ?? "Turn failed")
            }
            if let turn = LatencyLog.shared.turns.first, let move = turn.offset(.pointingStarted), let audio = turn.offset(.firstAudio),
               let token = turn.keyUpToFirstTokenMilliseconds, let release = turn.offset(.hotkeyReleased),
               turn.stageDetails[.brainComplete] == BrainProviderID.codex.rawValue {
                guard sawShare else { throw BrainFailure("Point missed the visible Share control: \(String(describing: manager.detectedElementScreenLocation))") }
                guard move <= audio else { throw BrainFailure("First movement \(move) ms occurred after speech onset \(audio) ms") }
                print("PASS  release → first token \(token) ms, first cursor movement \(move - release) ms, first answer audio \(audio - release) ms")
                return
            }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw BrainFailure("Timed out waiting for the fixture's cursor and speech")
    }
}
