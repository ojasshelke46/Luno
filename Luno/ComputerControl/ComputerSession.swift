//
//  ComputerSession.swift
//  Luno
//
//  The one Swift API for controlling the Mac. Each step performs one action
//  and returns its result plus a fresh, privacy-shielded screenshot taken
//  once the UI has settled. Apps and links go through NSWorkspace here (main
//  actor); everything else is done by the ComputerController actor.
//

import AppKit
import Foundation

struct ComputerStep {
    let action: ComputerAction
    let result: ComputerActionResult
    /// Shielded screenshots of every display after the action (empty if not requested or not permitted).
    let screenshots: [CompanionScreenCapture]
}

@MainActor
final class ComputerSession {
    let controller = ComputerController()
    let systemControls = SystemControls()
    /// How long the UI gets to react before the after-screenshot.
    var settleDelay: Duration = .milliseconds(350)
    var screenCapturer: () async throws -> [CompanionScreenCapture] = CompanionScreenCaptureUtility.captureAllScreensAsJPEG

    func captureScreens() async throws -> [CompanionScreenCapture] { try await screenCapturer() }

    func perform(_ action: ComputerAction, screenshot: Bool = true) async -> ComputerStep {
        let result: ComputerActionResult
        switch action {
        case .openApp(let name): result = await openApp(name)
        case .quitApp(let name): result = quitApp(name)
        case .focusApp(let name): result = await focusApp(name)
        case .openURL(let text): result = await openURL(text)
        case .system(let command): result = await systemControls.perform(command)
        case .pause(let seconds):
            let clamped = min(max(seconds, 0.1), 10)
            do {
                try await Task.sleep(for: .milliseconds(Int(clamped * 1000)))
                result = ComputerActionResult(succeeded: true, summary: "waited \(clamped < 1 ? "a moment" : "\(Int(clamped.rounded())) s")")
            } catch {
                result = .failed("stopped")
            }
        default: result = await controller.perform(action)
        }
        var screenshots: [CompanionScreenCapture] = []
        if screenshot {
            try? await Task.sleep(for: settleDelay)
            screenshots = (try? await screenCapturer()) ?? []
        }
        return ComputerStep(action: action, result: result, screenshots: screenshots)
    }

    func readScreen(includeText: Bool = true) async throws -> ScreenSummary {
        try await controller.readScreen(includeText: includeText)
    }

    // MARK: - Apps

    /// A running app or an installed one, by name ("WhatsApp", "system settings") or bundle id.
    static func findApplication(_ name: String) -> (running: NSRunningApplication?, url: URL?) {
        let query = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = query.lowercased()
        let aliases = ["system preferences": "system settings", "settings": "system settings", "chrome": "google chrome",
                       "vs code": "visual studio code", "vscode": "visual studio code", "whatsapp": "whatsapp", "itunes": "music"]
        let wanted = aliases[lowered] ?? lowered
        if let running = NSWorkspace.shared.runningApplications.first(where: {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == wanted || $0.bundleIdentifier?.lowercased() == lowered)
        }) {
            return (running, running.bundleURL)
        }
        if lowered.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: query) { return (nil, url) }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
                       home.appendingPathComponent("Applications").path]
        for folder in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            if let match = names.first(where: { $0.lowercased() == wanted + ".app" }) {
                return (nil, URL(fileURLWithPath: folder).appendingPathComponent(match))
            }
        }
        for folder in folders {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { continue }
            if let match = names.first(where: { $0.hasSuffix(".app") && $0.lowercased().hasPrefix(wanted) }) {
                return (nil, URL(fileURLWithPath: folder).appendingPathComponent(match))
            }
        }
        return (nil, nil)
    }

    private func openApp(_ name: String) async -> ComputerActionResult {
        let found = Self.findApplication(name)
        guard let url = found.url else { return .failed("couldn't find \(name)", "\(name) doesn't seem to be installed.") }
        // This session drives the front: it waits until Luno's drawings are cleared (12G part 5).
        guard await Self.frontIsFree() else { return .failed("didn't open \(name) over the drawing on screen", Self.drawingsBusyDetail) }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            return ComputerActionResult(succeeded: true, summary: "opened \(app.localizedName ?? name)", route: .workspace)
        } catch {
            return .failed("couldn't open \(name)", error.localizedDescription)
        }
    }

    static let drawingsBusyDetail = "Luno's drawings or an explanation are on screen, and switching apps would wipe them. Ask the user, or wait until they're cleared."

    /// Waits up to 20 s for the drawings to go; a background task never needs this.
    private static func frontIsFree() async -> Bool {
        await WindowLayoutManager.shared.waitUntilFrontIsFree(timeout: .seconds(20))
    }

    private func quitApp(_ name: String) -> ComputerActionResult {
        guard let app = Self.findApplication(name).running else { return ComputerActionResult(succeeded: true, summary: "\(name) wasn't open") }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return .failed("won't quit Luno") }
        return app.terminate() ? ComputerActionResult(succeeded: true, summary: "quit \(app.localizedName ?? name)", route: .workspace)
                               : .failed("couldn't quit \(name)")
    }

    private func focusApp(_ name: String) async -> ComputerActionResult {
        guard let app = Self.findApplication(name).running else { return await openApp(name) }
        guard await Self.frontIsFree() else { return .failed("didn't switch to \(name) over the drawing on screen", Self.drawingsBusyDetail) }
        app.unhide()
        guard app.activate() else { return .failed("couldn't switch to \(name)") }
        return ComputerActionResult(succeeded: true, summary: "switched to \(app.localizedName ?? name)", route: .workspace)
    }

    // MARK: - Links

    private func openURL(_ text: String) async -> ComputerActionResult {
        var candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !candidate.contains(":") { candidate = "https://" + candidate }
        guard let url = URL(string: candidate), let scheme = url.scheme?.lowercased() else {
            return .failed("couldn't open that link", "\u{201C}\(text)\u{201D} isn't a valid link.")
        }
        guard !["file", "javascript", "data"].contains(scheme) else { return .failed("won't open \(scheme): links") }
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            return .failed("nothing opens \(scheme): links", scheme == "whatsapp" ? "WhatsApp isn't installed." : nil)
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        do {
            _ = try await NSWorkspace.shared.open(url, configuration: configuration)
            let appName = FileManager.default.displayName(atPath: handler.path).replacingOccurrences(of: ".app", with: "")
            let what = ["http", "https"].contains(scheme) ? (url.host ?? "the page") : "\(scheme): link"
            return ComputerActionResult(succeeded: true, summary: "opened \(what) in \(appName)", route: .workspace)
        } catch {
            return .failed("couldn't open the link", error.localizedDescription)
        }
    }
}
