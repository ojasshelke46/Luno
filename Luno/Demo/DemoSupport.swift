//
//  DemoSupport.swift
//  Luno
//
//  Demo Day helpers: the lecture's text and the quiz made from it, reading
//  text near a point on screen, recording a beat to its fallback video
//  (screen plus Luno's own sound), and Stage Mode (focus, hidden Dock and
//  desktop icons, a clean wallpaper, no sleep, permission checks).
//

import AppKit
import AVFoundation
import ApplicationServices
import IOKit.pwr_mgt
import PDFKit
import ScreenCaptureKit

// MARK: - Lecture and quiz

nonisolated enum DemoLecture {
    static func text(of url: URL) -> String {
        guard let document = PDFDocument(url: url) else { return "" }
        return (0..<document.pageCount).compactMap { document.page(at: $0)?.string }.joined(separator: "\n\n")
    }

    static func quizPrompt(_ text: String) -> String {
        """
        Make a 3 question quiz from this lecture for a student revising the night before. Short questions, one-sentence answers. \
        Reply with only JSON: {"title": "...", "questions": [{"q": "...", "a": "..."}]}.

        Lecture:
        \(text.prefix(6000))
        """
    }

    static func parseQuiz(_ reply: String) -> DemoQuiz? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"),
              case .object(let root)? = JSONValue.parse(String(reply[start...end])),
              case .array(let items)? = root["questions"] else { return nil }
        let questions: [DemoQuiz.Question] = items.compactMap { item in
            guard case .object(let object) = item,
                  case .string(let prompt)? = object["q"] ?? object["question"],
                  case .string(let answer)? = object["a"] ?? object["answer"] else { return nil }
            return DemoQuiz.Question(prompt: prompt, answer: answer)
        }
        guard questions.count >= 3 else { return nil }
        var title = "Quiz"
        if case .string(let text)? = root["title"] { title = text }
        return DemoQuiz(title: title, questions: Array(questions.prefix(3)))
    }

    /// Used when the brain is slow at prewarm; it follows the generated lecture.
    static let fallbackQuiz = DemoQuiz(title: "CPU Scheduling: quick quiz", questions: [
        .init(prompt: "What decides how Round Robin behaves?", answer: "The time quantum: too big becomes first-come, first-served; too small wastes the CPU on context switches."),
        .init(prompt: "Why can priority scheduling starve a process?", answer: "Higher priority work can keep arriving, so a low priority process never runs."),
        .init(prompt: "How does aging fix starvation?", answer: "A waiting process's priority rises over time until it runs."),
    ])
}

// MARK: - Text near a point

extension DemoScreenText {
    /// The OCR'd line of text that contains `rect` (AppKit global), for reading a number next to a match.
    @MainActor
    static func text(around rect: CGRect) async -> String? {
        guard let screen = NSScreen.screens.first,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let display = content.displays.first else { return nil }
        let excluded = content.windows.filter { $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier }
        let configuration = SCStreamConfiguration()
        configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
        configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: excluded),
                                                                    configuration: configuration),
              let candidates = try? ScreenTextLocator.candidates(in: image, imageFrame: CGRect(origin: .zero, size: screen.frame.size)) else { return nil }
        let local = CGRect(x: rect.minX - screen.frame.minX, y: screen.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
        return candidates.filter { $0.frame.intersects(local.insetBy(dx: -2, dy: -2)) }.max { $0.frame.width < $1.frame.width }?.texts.first
    }
}

// MARK: - Recording fallbacks

/// Records the main display with Luno's own sound (macOS 15 or later).
@available(macOS 15.0, *)
@MainActor
final class DemoScreenRecorder: NSObject, SCRecordingOutputDelegate {
    private var stream: SCStream?
    private var output: SCRecordingOutput?

    func start(to url: URL) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = content.displays.first else { throw DemoError("no display to record") }
        let configuration = SCStreamConfiguration()
        configuration.width = display.width * 2
        configuration.height = display.height * 2
        configuration.capturesAudio = true
        configuration.excludesCurrentProcessAudio = false
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
        let stream = SCStream(filter: SCContentFilter(display: display, excludingWindows: []), configuration: configuration, delegate: nil)
        let settings = SCRecordingOutputConfiguration()
        try? FileManager.default.removeItem(at: url)
        settings.outputURL = url
        settings.outputFileType = .mp4
        let output = SCRecordingOutput(configuration: settings, delegate: self)
        try stream.addRecordingOutput(output)
        try await stream.startCapture()
        self.stream = stream
        self.output = output
    }

    func stop() async {
        guard let stream else { return }
        try? await stream.stopCapture()
        self.stream = nil
        output = nil
    }

    nonisolated func recordingOutputDidFinishRecording(_ recordingOutput: SCRecordingOutput) {}
}

nonisolated enum DemoRecorder {
    static func duration(of url: URL) async -> Double {
        (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
    }

    /// Trims quiet seconds at the start and end (by the audio track's level) into `destination`.
    nonisolated static func trimSilence(_ source: URL, to destination: URL, threshold: Float = 0.01) async throws {
        let asset = AVURLAsset(url: source)
        let total = try await asset.load(.duration)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else {
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.copyItem(at: source, to: destination)
            return
        }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32,
                                                                             AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
                                                                             AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 1])
        reader.add(output)
        reader.startReading()
        var first: Double?, last = 0.0
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            let time = CMSampleBufferGetPresentationTimeStamp(buffer).seconds
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            guard CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer) == noErr,
                  let pointer else { continue }
            let count = length / MemoryLayout<Float>.size
            let loud = pointer.withMemoryRebound(to: Float.self, capacity: count) { samples in (0..<count).contains { abs(samples[$0]) > threshold } }
            if loud {
                if first == nil { first = time }
                last = time + CMSampleBufferGetDuration(buffer).seconds
            }
        }
        let start = max(0, (first ?? 0) - 0.25), end = min(total.seconds, (first == nil ? total.seconds : last) + 0.4)
        guard let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough) else { throw DemoError("can't trim") }
        try? FileManager.default.removeItem(at: destination)
        export.timeRange = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), end: CMTime(seconds: end, preferredTimescale: 600))
        if #available(macOS 15.0, *) {
            try await export.export(to: destination, as: .mp4)
        } else {
            export.outputURL = destination
            export.outputFileType = .mp4
            await export.export()
            if let error = export.error { throw error }
        }
    }
}

// MARK: - Stage Mode

@MainActor
enum DemoStageMode {
    private static var sleepAssertion: IOPMAssertionID = 0
    private static let savedKey = "demoStageSaved"

    /// Turns the Mac into a stage. Returns what couldn't be done.
    static func turnOn(wallpaper: URL?) -> [String] {
        var problems: [String] = []
        // Remember what to put back.
        let dockHidden = DemoStageApps.runAppleScript("tell application \"System Events\" to get autohide of dock preferences") == "true"
        let icons = (UserDefaults(suiteName: "com.apple.finder")?.object(forKey: "CreateDesktop") as? Bool) ?? true
        let wallpaperNow = NSScreen.screens.first.flatMap { NSWorkspace.shared.desktopImageURL(for: $0)?.path } ?? ""
        UserDefaults.standard.set(["dock": dockHidden, "icons": icons, "wallpaper": wallpaperNow], forKey: savedKey)

        if DemoStageApps.runAppleScript("tell application \"System Events\" to set autohide of dock preferences to true") == nil { problems.append("Dock (allow Luno to control System Events)") }
        if !setDesktopIcons(visible: false) { problems.append("desktop icons") }
        if let wallpaper, FileManager.default.fileExists(atPath: wallpaper.path) {
            for screen in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(wallpaper, for: screen, options: [:]) }
        }
        if sleepAssertion == 0 {
            IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn),
                                        "Luno Demo Day" as CFString, &sleepAssertion)
        }
        if !runShortcut("Demo Focus On") { problems.append("Do Not Disturb: make a Shortcut named \"Demo Focus On\" (Set Focus → Do Not Disturb → On)") }
        return problems
    }

    static func turnOff() {
        let saved = UserDefaults.standard.dictionary(forKey: savedKey) ?? [:]
        let dock = saved["dock"] as? Bool ?? false
        DemoStageApps.runAppleScript("tell application \"System Events\" to set autohide of dock preferences to \(dock)")
        _ = setDesktopIcons(visible: saved["icons"] as? Bool ?? true)
        if let path = saved["wallpaper"] as? String, !path.isEmpty {
            for screen in NSScreen.screens { try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: screen, options: [:]) }
        }
        if sleepAssertion != 0 {
            IOPMAssertionRelease(sleepAssertion)
            sleepAssertion = 0
        }
        _ = runShortcut("Demo Focus Off")
    }

    private static func setDesktopIcons(visible: Bool) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/defaults")
        process.arguments = ["write", "com.apple.finder", "CreateDesktop", "-bool", visible ? "true" : "false"]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.terminate()
        return process.terminationStatus == 0
    }

    @discardableResult
    private static func runShortcut(_ name: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
        process.arguments = ["run", name]
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Regular apps that aren't on the keep list (closing them is asked about first).
    static func appsToClose(keeping keep: [String]) -> [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            app.activationPolicy == .regular && app.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !keep.contains(app.localizedName ?? "")
        }
    }

    /// Asks once, then quits the listed apps politely (each can still ask to save).
    static func closeOtherApps(keeping keep: [String]) {
        let apps = appsToClose(keeping: keep)
        guard !apps.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Quit \(apps.count) app\(apps.count == 1 ? "" : "s") for the demo?"
        alert.informativeText = apps.compactMap(\.localizedName).joined(separator: ", ")
        alert.addButton(withTitle: "Quit them")
        alert.addButton(withTitle: "Leave them open")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for app in apps { app.terminate() }
    }

    /// (id, title, granted) for each permission the run needs.
    static func permissions() -> [(String, String, Bool)] {
        [
            ("accessibility", "Accessibility", AXIsProcessTrusted()),
            ("screen", "Screen Recording", CGPreflightScreenCaptureAccess()),
            ("microphone", "Microphone", AVCaptureDevice.authorizationStatus(for: .audio) == .authorized),
            ("automation", "Automation (Terminal, Chrome, System Events)", automationAllowed()),
        ]
    }

    private static func automationAllowed() -> Bool {
        ["com.apple.Terminal", "com.google.Chrome", "com.apple.systemevents"].allSatisfy { bundle in
            var target = AEAddressDesc()
            let status: OSStatus = bundle.withCString { pointer in
                AECreateDesc(typeApplicationBundleID, pointer, strlen(pointer), &target) == noErr
                    ? AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, false) : -1
            }
            AEDisposeDesc(&target)
            // procNotFound: the app isn't running, which isn't a refusal.
            return status == noErr || status == OSStatus(procNotFound)
        }
    }

    /// The apps Luno drives during the run, by bundle id and path.
    static let automationTargets: [(bundle: String, name: String, path: String)] = [
        ("com.apple.Terminal", "Terminal", "/System/Applications/Utilities/Terminal.app"),
        ("com.google.Chrome", "Google Chrome", "/Applications/Google Chrome.app"),
        ("com.apple.systemevents", "System Events", "/System/Library/CoreServices/System Events.app"),
    ]

    /// Opens each app (macOS only asks about a running one), then asks for permission to control it.
    /// macOS shows its own "Luno wants to control …" dialog for each; only the user can say OK.
    static func requestAutomation() async -> [String: Bool] {
        var results: [String: Bool] = [:]
        for target in automationTargets {
            guard FileManager.default.fileExists(atPath: target.path) else { results[target.name] = false; continue }
            if NSRunningApplication.runningApplications(withBundleIdentifier: target.bundle).isEmpty {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = false
                _ = try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: target.path), configuration: configuration)
                for _ in 0..<20 where NSRunningApplication.runningApplications(withBundleIdentifier: target.bundle).isEmpty {
                    try? await Task.sleep(for: .milliseconds(150))
                }
            }
            // The call waits for the user's answer, so it runs off the main thread.
            let bundle = target.bundle
            results[target.name] = await Task.detached { askToAutomate(bundle) }.value
        }
        return results
    }

    nonisolated private static func askToAutomate(_ bundle: String) -> Bool {
        var target = AEAddressDesc()
        let status: OSStatus = bundle.withCString { pointer in
            AECreateDesc(typeApplicationBundleID, pointer, strlen(pointer), &target) == noErr
                ? AEDeterminePermissionToAutomateTarget(&target, typeWildCard, typeWildCard, true) : -1
        }
        AEDisposeDesc(&target)
        return status == noErr
    }

    static func openSettings(for permission: String) {
        let pane = switch permission {
        case "accessibility": "Privacy_Accessibility"
        case "screen": "Privacy_ScreenCapture"
        case "microphone": "Privacy_Microphone"
        default: "Privacy_Automation"
        }
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
    }
}
