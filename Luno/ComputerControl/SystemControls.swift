//
//  SystemControls.swift
//  Luno
//
//  Performs a `SystemCommand` with a direct API, so common requests happen
//  instantly with no clicking. Each result reads like a chat chip
//  ("brightness 40%", "dark mode on") and, when something can't be done,
//  says why in plain words (a monitor that ignores brightness, a missing
//  Automation permission, the helper shortcut not added yet).
//

import AppKit
import CoreWLAN
import Foundation

@MainActor
final class SystemControls {
    let helper = HelperShortcut()

    func perform(_ command: SystemCommand) async -> ComputerActionResult {
        let started = ContinuousClock.now
        var result: ComputerActionResult
        switch command {
        case .brightness(let change): result = brightness(change)
        case .volume(let change): result = volume(change)
        case .mute(let state): result = mute(state)
        case .darkMode(let state): result = darkMode(state)
        case .doNotDisturb(let on): result = await helper.run(on ? "focus on" : "focus off", summary: "Do Not Disturb \(on ? "on" : "off")")
        case .bluetooth(let on): result = await helper.run(on ? "bluetooth on" : "bluetooth off", summary: "Bluetooth \(on ? "on" : "off")")
        case .wifi(let on): result = wifi(on)
        case .media(let key, let player): result = media(key, player: player)
        case .runShortcut(let name): result = await runShortcut(name)
        case .lockScreen: result = lockScreen()
        case .sleepDisplay: result = await sleepDisplay()
        case .screenshot: result = await screenshot()
        case .showDesktop: result = showDesktop()
        case .openSettings(let pane): result = await openSettings(pane)
        case .installHelperShortcut: result = await helper.install()
        }
        result.elapsed = ContinuousClock.now - started
        return result
    }

    // MARK: - Brightness and sound

    private func brightness(_ change: LevelChange) -> ComputerActionResult {
        let outcome = DisplayBrightness.apply(change)
        guard !outcome.changed.isEmpty else {
            let names = outcome.uncontrollable.joined(separator: " and ")
            return .failed("couldn't change the brightness",
                           "\(names.isEmpty ? "Your display" : names) doesn't accept brightness changes from apps. Use the monitor's own buttons.")
        }
        let levels = Set(outcome.changed.map(\.level).filter { $0 >= 0 }.map { Int(($0 * 100).rounded()) })
        let summary: String
        if levels.count == 1, let percent = levels.first {
            summary = "brightness \(percent)%"
        } else if outcome.usedKeys || levels.isEmpty {
            summary = change.isIncrease ? "brightness up" : "brightness down"
        } else {
            summary = outcome.changed.map { "\($0.name) \(Int(($0.level * 100).rounded()))%" }.joined(separator: ", ")
        }
        var detail: String?
        if !outcome.uncontrollable.isEmpty {
            detail = "\(outcome.uncontrollable.joined(separator: " and ")) doesn't accept brightness changes from apps, so only \(outcome.changed.map(\.name).joined(separator: " and ")) changed."
        }
        return ComputerActionResult(succeeded: true, summary: summary, detail: detail, route: outcome.usedKeys ? .events : .system)
    }

    private func volume(_ change: LevelChange) -> ComputerActionResult {
        guard let device = SystemVolume.defaultOutputDevice() else { return .failed("no sound output found") }
        guard let current = SystemVolume.volume(of: device) else {
            // Some outputs (HDMI, some USB DACs) ignore software volume entirely.
            let name = SystemVolume.deviceName(device)
            return .failed("can't change the volume of \(name)", "\(name) sets its own volume, so use its buttons or remote.")
        }
        let level = change.apply(to: Double(current))
        guard SystemVolume.setVolume(of: device, to: Float(level)) else { return .failed("couldn't change the volume") }
        // Like the volume keys: turning it up also unmutes.
        if level > 0, SystemVolume.isMuted(device) == true { _ = SystemVolume.setMuted(device, false) }
        return ComputerActionResult(succeeded: true, summary: "volume \(Int((level * 100).rounded()))%", route: .system)
    }

    private func mute(_ state: Bool?) -> ComputerActionResult {
        guard let device = SystemVolume.defaultOutputDevice() else { return .failed("no sound output found") }
        guard let current = SystemVolume.isMuted(device) else {
            SystemKeys.press(.mute)
            return ComputerActionResult(succeeded: true, summary: "pressed mute", route: .events)
        }
        let target = state ?? !current
        guard target != current else { return ComputerActionResult(succeeded: true, summary: target ? "already muted" : "sound is already on", route: .system) }
        guard SystemVolume.setMuted(device, target) else { return .failed("couldn't change mute") }
        return ComputerActionResult(succeeded: true, summary: target ? "muted" : "unmuted", route: .system)
    }

    // MARK: - Appearance

    static var isDarkModeOn: Bool {
        // The standard defaults search the global domain, where macOS keeps the appearance.
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }

    private func darkMode(_ state: Bool?) -> ComputerActionResult {
        let current = Self.isDarkModeOn
        let target = state ?? !current
        guard target != current else { return ComputerActionResult(succeeded: true, summary: "dark mode is already \(target ? "on" : "off")", route: .system) }
        let script = "tell application \"System Events\" to tell appearance preferences to set dark mode to \(target)"
        if let failure = AppleScriptRunner.run(script, app: "System Events").failure { return failure }
        return ComputerActionResult(succeeded: true, summary: target ? "dark mode on" : "light mode on", route: .system)
    }

    // MARK: - Wi‑Fi

    private func wifi(_ on: Bool) -> ComputerActionResult {
        guard let interface = CWWiFiClient.shared().interface() else { return .failed("this Mac has no Wi‑Fi") }
        guard interface.powerOn() != on else { return ComputerActionResult(succeeded: true, summary: "Wi‑Fi is already \(on ? "on" : "off")", route: .system) }
        do {
            try interface.setPower(on)
            return ComputerActionResult(succeeded: true, summary: "Wi‑Fi \(on ? "on" : "off")", route: .system)
        } catch {
            return .failed("couldn't turn Wi‑Fi \(on ? "on" : "off")", error.localizedDescription)
        }
    }

    // MARK: - Media

    private func media(_ key: MediaKey, player: MediaPlayer?) -> ComputerActionResult {
        guard let player else {
            // The media keys go to whatever is playing (Music, Spotify, a browser tab).
            switch key {
            case .play, .pause, .playPause: SystemKeys.press(.play)
            case .next: SystemKeys.press(.next)
            case .previous: SystemKeys.press(.previous)
            }
            let summary = switch key {
            case .play: "pressed play"
            case .pause: "pressed pause"
            case .playPause: "pressed play/pause"
            case .next: "next track"
            case .previous: "previous track"
            }
            return ComputerActionResult(succeeded: true, summary: summary, route: .events)
        }
        let bundleID = player == .spotify ? "com.spotify.client" : "com.apple.Music"
        let isRunning = !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
        guard isRunning || key == .play || key == .playPause else { return ComputerActionResult(succeeded: true, summary: "\(player.rawValue) isn't open") }
        if player == .spotify, NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) == nil {
            return .failed("Spotify isn't installed")
        }
        let verb = switch key {
        case .play: "play"
        case .pause: "pause"
        case .playPause: "playpause"
        case .next: "next track"
        case .previous: "previous track"
        }
        let script = """
        tell application "\(player.rawValue)"
            \(verb)
            delay 0.4
            if player state is playing then return (name of current track) & " by " & (artist of current track)
            return ""
        end tell
        """
        let outcome = AppleScriptRunner.run(script, app: player.rawValue)
        if let failure = outcome.failure { return failure }
        let track = outcome.output ?? ""
        let summary = switch key {
        case .pause: "paused \(player.rawValue)"
        case .next: track.isEmpty ? "next track" : "next: \(track)"
        case .previous: track.isEmpty ? "previous track" : "back to \(track)"
        case .play, .playPause: track.isEmpty ? "paused \(player.rawValue)" : "playing \(track)"
        }
        return ComputerActionResult(succeeded: true, summary: summary, route: .system)
    }

    // MARK: - The user's Shortcuts

    private func runShortcut(_ spokenName: String) async -> ComputerActionResult {
        let names = await ShortcutsCLI.list()
        guard let name = ShortcutsCLI.bestMatch(for: spokenName, in: names) else {
            return .failed("couldn't find a shortcut called \u{201C}\(spokenName)\u{201D}",
                           names.isEmpty ? "You don't have any shortcuts yet." : "Your shortcuts include \(names.prefix(5).joined(separator: ", ")).")
        }
        let output = await ShortcutsCLI.run(name, input: nil, timeout: .seconds(120))
        guard output.status == 0 else {
            return .failed("\u{201C}\(name)\u{201D} didn't finish", output.timedOut ? "It ran for two minutes, so I stopped it." : output.text)
        }
        return ComputerActionResult(succeeded: true, summary: "ran \u{201C}\(name)\u{201D}", route: .system)
    }

    // MARK: - Lock, sleep, screenshot, desktop, Settings

    private func lockScreen() -> ComputerActionResult {
        typealias LockNow = @convention(c) () -> Int32
        if let handle = dlopen("/System/Library/PrivateFrameworks/login.framework/Versions/Current/login", RTLD_LAZY),
           let symbol = dlsym(handle, "SACLockScreenImmediate") {
            _ = unsafeBitCast(symbol, to: LockNow.self)()
            return ComputerActionResult(succeeded: true, summary: "locked the screen", route: .system)
        }
        // The system shortcut for Lock Screen.
        if let combo = try? KeyCombo.parse("ctrl+cmd+q") { ComputerController.postKey(combo) }
        return ComputerActionResult(succeeded: true, summary: "locked the screen", route: .events)
    }

    private func sleepDisplay() async -> ComputerActionResult {
        let output = await ProcessRunner.run("/usr/bin/pmset", ["displaysleepnow"])
        return output.status == 0 ? ComputerActionResult(succeeded: true, summary: "display asleep", route: .system)
                                  : .failed("couldn't sleep the display", output.text)
    }

    /// Where macOS saves screenshots (Screenshot app → Options), else the Desktop.
    static var screenshotFolder: URL {
        let home = FileManager.default.homeDirectoryForCurrentUser
        if let saved = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !saved.isEmpty {
            let expanded = (saved as NSString).expandingTildeInPath
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: expanded, isDirectory: &isDirectory), isDirectory.boolValue { return URL(fileURLWithPath: expanded) }
        }
        return home.appendingPathComponent("Desktop")
    }

    static func screenshotFileNames(at date: Date, displays: Int) -> [String] {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let stamp = "Screenshot \(formatter.string(from: date))"
        return displays <= 1 ? ["\(stamp).png"] : (1...displays).map { "\(stamp) (\($0)).png" }
    }

    private func screenshot() async -> ComputerActionResult {
        let folder = Self.screenshotFolder
        let files = Self.screenshotFileNames(at: Date(), displays: NSScreen.screens.count).map { folder.appendingPathComponent($0) }
        // One file per display, silently (Luno says it instead of the shutter sound).
        let output = await ProcessRunner.run("/usr/sbin/screencapture", ["-x"] + files.map(\.path))
        guard output.status == 0, files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else {
            return .failed("couldn't take a screenshot", output.text.isEmpty ? "Luno needs Screen Recording permission." : output.text)
        }
        let place = folder.lastPathComponent == "Desktop" ? "the Desktop" : folder.lastPathComponent
        return ComputerActionResult(succeeded: true, summary: files.count == 1 ? "screenshot saved to \(place)" : "\(files.count) screenshots saved to \(place)",
                                    detail: files.map(\.path).joined(separator: "\n"), route: .system)
    }

    private func showDesktop() -> ComputerActionResult {
        typealias SendDockNotification = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void
        if let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CoreDockSendNotification") {
            unsafeBitCast(symbol, to: SendDockNotification.self)("com.apple.showdesktop.awake" as CFString, nil)
            return ComputerActionResult(succeeded: true, summary: "showing the desktop", route: .system)
        }
        // Fallback: hide every other app.
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular && app != NSRunningApplication.current {
            app.hide()
        }
        return ComputerActionResult(succeeded: true, summary: "hid all windows", route: .workspace)
    }

    private func openSettings(_ pane: SettingsPane) async -> ComputerActionResult {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(pane.url, configuration: configuration)
            return ComputerActionResult(succeeded: true, summary: "opened \(pane.name) settings", route: .workspace)
        } catch {
            return .failed("couldn't open \(pane.name) settings", error.localizedDescription)
        }
    }
}

extension LevelChange {
    var isIncrease: Bool {
        switch self {
        case .up: true
        case .down: false
        case .by(let points): points > 0
        case .to(let percent): percent >= 50
        }
    }
}

// MARK: - AppleScript

@MainActor
enum AppleScriptRunner {
    struct Outcome {
        var output: String?
        var failure: ComputerActionResult?
    }

    /// NSAppleScript must run on the main thread. The first run against an
    /// app asks the user for Automation permission (NSAppleEventsUsageDescription).
    static func run(_ source: String, app: String) -> Outcome {
        guard let script = NSAppleScript(source: source) else { return Outcome(failure: .failed("couldn't talk to \(app)")) }
        var error: NSDictionary?
        let descriptor = script.executeAndReturnError(&error)
        if let error {
            let number = error[NSAppleScript.errorNumber] as? Int ?? 0
            let message = error[NSAppleScript.errorMessage] as? String
            return Outcome(failure: failure(number: number, message: message, app: app))
        }
        return Outcome(output: descriptor.stringValue)
    }

    static func failure(number: Int, message: String?, app: String) -> ComputerActionResult {
        switch number {
        case -1743:
            return .failed("Luno isn't allowed to control \(app)",
                           "Turn on \(app) for Luno in System Settings → Privacy & Security → Automation.")
        case -600, -609:
            return .failed("\(app) isn't open")
        case -128:
            return .failed("cancelled")
        default:
            return .failed("\(app) didn't respond", message)
        }
    }
}

// MARK: - Processes and the Shortcuts command line tool

nonisolated enum ProcessRunner {
    struct Output: Sendable {
        let status: Int32
        let text: String
        let timedOut: Bool
    }

    /// Runs a command off the main thread and returns its exit status and output.
    static func run(_ path: String, _ arguments: [String], timeout: Duration = .seconds(20)) async -> Output {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = pipe
            do { try process.run() } catch { return Output(status: -1, text: error.localizedDescription, timedOut: false) }
            let seconds = Double(timeout.components.seconds) + Double(timeout.components.attoseconds) / 1e18
            DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
                if process.isRunning { process.terminate() }
            }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return Output(status: process.terminationStatus, text: text, timedOut: process.terminationReason == .uncaughtSignal)
        }.value
    }
}

nonisolated enum ShortcutsCLI {
    static let path = "/usr/bin/shortcuts"

    static func list() async -> [String] {
        let output = await ProcessRunner.run(path, ["list"])
        guard output.status == 0 else { return [] }
        return output.text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    /// Exact (ignoring case), then without a trailing "shortcut", then the
    /// only name that contains the spoken words.
    static func bestMatch(for spoken: String, in names: [String]) -> String? {
        let wanted = spoken.lowercased().trimmingCharacters(in: .whitespaces)
        if let exact = names.first(where: { $0.lowercased() == wanted }) { return exact }
        let containing = names.filter { $0.lowercased().contains(wanted) }
        if containing.count == 1 { return containing[0] }
        let words = Set(wanted.split(separator: " ").map(String.init))
        let allWords = names.filter { name in words.allSatisfy { name.lowercased().contains($0) } }
        return allWords.count == 1 ? allWords[0] : nil
    }

    static func run(_ name: String, input: String?, timeout: Duration) async -> ProcessRunner.Output {
        var arguments = ["run", name]
        var inputFile: URL?
        if let input {
            let file = FileManager.default.temporaryDirectory.appendingPathComponent("luno-shortcut-input-\(UUID().uuidString).txt")
            try? input.write(to: file, atomically: true, encoding: .utf8)
            inputFile = file
            arguments += ["--input-path", file.path]
        }
        let output = await ProcessRunner.run(path, arguments, timeout: timeout)
        if let inputFile { try? FileManager.default.removeItem(at: inputFile) }
        return output
    }
}

// MARK: - The helper shortcut (Do Not Disturb, Bluetooth)

/// macOS has no public API for Focus or Bluetooth power, but Shortcuts does.
/// Luno builds a tiny shortcut, "Luno Helper", that turns Do Not Disturb or
/// Bluetooth on or off depending on the text it's given. Adding it is the
/// user's choice: Shortcuts shows its own "Add Shortcut" dialog.
@MainActor
final class HelperShortcut {
    static let name = "Luno Helper"
    private var knownInstalled = false

    func isInstalled() async -> Bool {
        if knownInstalled { return true }
        knownInstalled = await ShortcutsCLI.list().contains(Self.name)
        return knownInstalled
    }

    func run(_ input: String, summary: String) async -> ComputerActionResult {
        guard await isInstalled() else {
            return .failed("needs Luno's helper shortcut",
                           "Do Not Disturb and Bluetooth go through a small shortcut called Luno Helper. Say \u{201C}set up the Luno helper\u{201D} and Shortcuts will ask you to add it.")
        }
        let output = await ShortcutsCLI.run(Self.name, input: input, timeout: .seconds(15))
        guard output.status == 0 else {
            knownInstalled = false
            return .failed("the helper shortcut didn't work", output.text.isEmpty ? nil : output.text)
        }
        return ComputerActionResult(succeeded: true, summary: summary, route: .system)
    }

    /// Builds, signs and opens the helper; Shortcuts asks the user to add it.
    func install() async -> ComputerActionResult {
        if await isInstalled() { return ComputerActionResult(succeeded: true, summary: "Luno Helper is already set up", route: .system) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("luno-helper-\(UUID().uuidString)")
        let unsigned = folder.appendingPathComponent("unsigned").appendingPathComponent("\(Self.name).shortcut")
        let signed = folder.appendingPathComponent("\(Self.name).shortcut")
        do {
            try FileManager.default.createDirectory(at: unsigned.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: Self.workflow(), format: .binary, options: 0)
            try data.write(to: unsigned)
        } catch {
            return .failed("couldn't build the helper shortcut", error.localizedDescription)
        }
        let signing = await ProcessRunner.run(ShortcutsCLI.path, ["sign", "--mode", "people-who-know-me", "--input", unsigned.path, "--output", signed.path])
        guard signing.status == 0, FileManager.default.fileExists(atPath: signed.path) else {
            return .failed("couldn't sign the helper shortcut", signing.text.isEmpty ? nil : signing.text)
        }
        NSWorkspace.shared.open(signed)
        return ComputerActionResult(succeeded: true, summary: "opened Shortcuts to add Luno Helper",
                                    detail: "Click Add Shortcut in Shortcuts, then ask again.", route: .workspace)
    }

    /// The workflow: get the text it was given, then one If per command.
    static func workflow() -> [String: Any] {
        let textActionID = UUID().uuidString
        var actions: [[String: Any]] = [
            ["WFWorkflowActionIdentifier": "is.workflow.actions.comment",
             "WFWorkflowActionParameters": ["WFCommentActionText": "Made by Luno. Turns Do Not Disturb or Bluetooth on or off when Luno asks (\u{201C}focus on\u{201D}, \u{201C}bluetooth off\u{201D}). It's safe to delete; Luno will offer to add it again."]],
            ["WFWorkflowActionIdentifier": "is.workflow.actions.detect.text",
             "WFWorkflowActionParameters": [
                "UUID": textActionID,
                "WFInput": ["Value": ["Type": "ExtensionInput"], "WFSerializationType": "WFTextTokenAttachment"],
             ]],
        ]
        let doNotDisturb: [String: Any] = ["Identifier": "com.apple.donotdisturb.mode.default", "DisplayString": "Do Not Disturb"]
        let branches: [(input: String, action: [String: Any])] = [
            ("focus on", ["WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set",
                          "WFWorkflowActionParameters": ["Enabled": true, "FocusModes": doNotDisturb, "AssertionType": "Turned Off"]]),
            ("focus off", ["WFWorkflowActionIdentifier": "is.workflow.actions.dnd.set",
                           "WFWorkflowActionParameters": ["Enabled": false, "FocusModes": doNotDisturb]]),
            ("bluetooth on", ["WFWorkflowActionIdentifier": "is.workflow.actions.bluetooth.set", "WFWorkflowActionParameters": ["OnValue": true]]),
            ("bluetooth off", ["WFWorkflowActionIdentifier": "is.workflow.actions.bluetooth.set", "WFWorkflowActionParameters": ["OnValue": false]]),
        ]
        for branch in branches {
            let group = UUID().uuidString
            actions.append(["WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
                            "WFWorkflowActionParameters": [
                                "GroupingIdentifier": group, "WFControlFlowMode": 0, "WFCondition": 4,
                                "WFConditionalActionString": branch.input,
                                "WFInput": ["Type": "Variable", "Variable": [
                                    "Value": ["OutputUUID": textActionID, "Type": "ActionOutput", "OutputName": "Text"],
                                    "WFSerializationType": "WFTextTokenAttachment"]],
                            ]])
            actions.append(branch.action)
            actions.append(["WFWorkflowActionIdentifier": "is.workflow.actions.conditional",
                            "WFWorkflowActionParameters": ["GroupingIdentifier": group, "WFControlFlowMode": 2]])
        }
        return [
            "WFWorkflowMinimumClientVersion": 900,
            "WFWorkflowMinimumClientVersionString": "900",
            "WFWorkflowClientVersion": "2607.0.3",
            "WFWorkflowIcon": ["WFWorkflowIconStartColor": 4_282_601_983, "WFWorkflowIconGlyphNumber": 59_511],
            "WFWorkflowImportQuestions": [],
            "WFWorkflowTypes": [],
            "WFWorkflowInputContentItemClasses": ["WFStringContentItem", "WFGenericFileContentItem"],
            "WFWorkflowHasShortcutInputVariables": true,
            "WFWorkflowActions": actions,
        ]
    }
}
