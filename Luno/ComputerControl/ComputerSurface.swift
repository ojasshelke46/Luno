//
//  ComputerSurface.swift
//  Luno
//
//  What a computer task drives. The planner loop (ComputerTaskRunner) and the
//  WhatsApp flow speak ComputerAction; a surface carries them out:
//
//    BrowserTabSurface     a background Chrome tab, through the extension and CDP
//    BackgroundAppSurface  one app's window in the background (AX, per-process events)
//    ComputerSession       the real cursor and keyboard: borrow mode only, after a yes
//

import AppKit
import CoreGraphics

/// How a task touches the Mac, least intrusive first.
enum TaskEngine: String, Equatable, Sendable {
    case direct, code, browser, background, borrow

    var displayName: String {
        switch self {
        case .direct: "direct"
        case .code: "code"
        case .browser: "background tab"
        case .background: "background window"
        case .borrow: "borrowed cursor"
        }
    }
}

@MainActor
protocol ComputerSurface: AnyObject {
    var engine: TaskEngine { get }
    /// "WhatsApp", "Chrome · Google".
    var displayName: String { get }
    /// One task per window or tab: "window:4821", "tab:55".
    var lockKey: String? { get }
    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep
    func readScreen(includeText: Bool) async throws -> ScreenSummary
    func captureScreens() async throws -> [CompanionScreenCapture]
    /// Where the ghost cursor goes for this action (global, top-left origin); nil if off screen.
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint?
    /// The window or tab is out of the user's sight: show the picture-in-picture preview.
    var isHidden: Bool { get }
    /// A small live picture of what the task is working on (PiP).
    func thumbnail() async -> NSImage?
    /// Where the ghost sits inside that picture, as 0…1 fractions.
    func previewFraction(ghost: CGPoint?) -> CGPoint?
    /// Brings the window or tab forward for the user (PiP click).
    func bringToFront()
    /// Releases locks, detaches the debugger, closes what it opened.
    func finish() async
}

extension ComputerSession: ComputerSurface {
    var engine: TaskEngine { .borrow }
    var displayName: String { ComputerController.frontApplication()?.localizedName ?? "the Mac" }
    var lockKey: String? { "borrow" }
    var isHidden: Bool { false }

    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? {
        ComputerTaskRunner.point(of: action, on: screen)
    }

    func thumbnail() async -> NSImage? { nil }
    func previewFraction(ghost: CGPoint?) -> CGPoint? { nil }
    func bringToFront() {}
    func finish() async {}
}

/// One app's window, driven in the background.
@MainActor
final class BackgroundAppSurface: ComputerSurface {
    let controller = ComputerController(target: .frontmost)
    let systemControls = SystemControls()
    private(set) var app: NSRunningApplication?
    private(set) var windowID: CGWindowID?
    /// How long the UI gets to react before the next look.
    var settleDelay: Duration = .milliseconds(250)
    /// Which method works in which app; every step updates it.
    var capabilities: AppCapabilityTable?
    var engine: TaskEngine { .background }

    init(app: NSRunningApplication? = nil) {
        if let app { Task { await attach(app) } }
    }

    var displayName: String { app?.localizedName ?? "an app" }
    var lockKey: String? { windowID.map { "window:\($0)" } ?? app.map { "app:\($0.processIdentifier)" } }

    var isHidden: Bool {
        guard let app else { return false }
        if app.isHidden { return true }
        guard let windowID else { return true }
        return BackgroundWindows.visibleFraction(of: windowID) < 0.4
    }

    /// Targets the app's main window without bringing it forward.
    func attach(_ running: NSRunningApplication, windowTitle: String? = nil) async {
        app = running
        // A freshly launched app needs a moment for its first window.
        var window: BackgroundWindows.Window?
        for _ in 0..<30 {
            window = BackgroundWindows.mainWindow(of: running.processIdentifier, titled: windowTitle)
            if window != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        windowID = window?.id
        await controller.setTarget(.process(running.processIdentifier, windowID: window?.id))
        LunoLog.note(LunoLog.controller, "controller", "background target \(running.localizedName ?? "?") window \(window?.id ?? 0)")
    }

    /// Runs the app if needed, never activating it.
    func open(appNamed name: String) async -> ComputerActionResult {
        if let running = Self.runningApp(named: name) {
            await attach(running)
            return ComputerActionResult(succeeded: true, summary: "found \(running.localizedName ?? name) in the background")
        }
        guard let url = AppLocator.url(forName: name) else { return .failed("couldn't find \(name)", "No app called \(name) is installed.") }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        configuration.addsToRecentItems = false
        do {
            let running = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
            await attach(running)
            return ComputerActionResult(succeeded: true, summary: "opened \(running.localizedName ?? name) in the background")
        } catch {
            return .failed("couldn't open \(name)", error.localizedDescription)
        }
    }

    static func runningApp(named name: String) -> NSRunningApplication? {
        let query = (AppLocator.aliases[name.lowercased()] ?? name).lowercased()
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && ($0.localizedName?.lowercased() == query || $0.bundleIdentifier?.lowercased() == query)
        }
    }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        let result: ComputerActionResult
        switch action {
        case .openApp(let name), .focusApp(let name):
            result = await open(appNamed: name)
        case .quitApp(let name):
            if let running = Self.runningApp(named: name) {
                running.terminate()
                result = ComputerActionResult(succeeded: true, summary: "quit \(name)")
            } else {
                result = .failed("\(name) isn't running")
            }
        case .openURL(let text):
            result = await openURL(text)
        case .system(let command):
            result = await systemControls.perform(command)
        case .pause(let seconds):
            try? await Task.sleep(for: .milliseconds(Int(min(max(seconds, 0.1), 10) * 1000)))
            result = ComputerActionResult(succeeded: true, summary: "waited")
        default:
            if app == nil, let front = ComputerController.frontApplication() { await attach(front) }
            let bundleID = app?.bundleIdentifier ?? app?.localizedName
            if let capabilities, AppCapabilityTable.kind(of: action) == .click {
                await controller.setClickPrefersEvents(capabilities.preferred(.click, bundleID: bundleID) == .events)
            }
            result = await controller.perform(action)
            capabilities?.record(bundleID: bundleID, action: action, route: result.route, succeeded: result.succeeded)
        }
        if screenshot { try? await Task.sleep(for: settleDelay) }
        return ComputerStep(action: action, result: result, screenshots: [])
    }

    /// Links open in the target app (whatsapp://…) without coming forward.
    private func openURL(_ text: String) async -> ComputerActionResult {
        guard let url = URL(string: text.contains("://") ? text : "https://" + text) else { return .failed("that isn't a link") }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        if let app, let bundleURL = app.bundleURL {
            _ = try? await NSWorkspace.shared.open([url], withApplicationAt: bundleURL, configuration: configuration)
        } else {
            _ = try? await NSWorkspace.shared.open(url, configuration: configuration)
        }
        return ComputerActionResult(succeeded: true, summary: "opened \(url.host ?? url.absoluteString) in the background")
    }

    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        if app == nil, let front = ComputerController.frontApplication() { await attach(front) }
        return try await controller.readScreen(includeText: includeText)
    }

    func captureScreens() async throws -> [CompanionScreenCapture] {
        guard let app, let windowID else { return [] }
        return [try await BackgroundWindows.capture(windowID: windowID, pid: app.processIdentifier, label: app.localizedName ?? "app")]
    }

    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? {
        ComputerTaskRunner.point(of: action, on: screen)
    }

    /// The preview's picture: a small capture of the window. It stays on the user's
    /// screen (never sent to a model), so it skips the privacy shield's text recognition.
    func thumbnail() async -> NSImage? {
        guard let app, let windowID else { return nil }
        return try? await BackgroundWindows.thumbnail(windowID: windowID, pid: app.processIdentifier)
    }

    func previewFraction(ghost: CGPoint?) -> CGPoint? {
        guard let ghost, let app, let windowID, let bounds = BackgroundWindows.bounds(of: windowID, pid: app.processIdentifier),
              bounds.width > 0, bounds.height > 0 else { return nil }
        return CGPoint(x: (ghost.x - bounds.minX) / bounds.width, y: (ghost.y - bounds.minY) / bounds.height)
    }

    func bringToFront() {
        guard let app else { return }
        app.activate()
        if let windowID, let window = Self.axWindow(app: app, windowID: windowID) {
            AXUIElementPerformAction(window, "AXRaise" as CFString)
        }
    }

    private static func axWindow(app: NSRunningApplication, windowID: CGWindowID) -> AXUIElement? {
        guard let bounds = BackgroundWindows.bounds(of: windowID, pid: app.processIdentifier) else { return nil }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        return ComputerController.elements(application, "AXWindows").first {
            ComputerController.frame($0).map { abs($0.minX - bounds.minX) < 3 && abs($0.minY - bounds.minY) < 3 } ?? false
        }
    }

    func finish() async {}
}
