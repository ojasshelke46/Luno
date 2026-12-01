//
//  BrowserTabSurface.swift
//  Luno
//
//  A computer task inside its own background Chrome tab. The planner and the
//  WhatsApp flow speak ComputerAction; this maps each one onto the Luno
//  extension's agent.* commands (Chrome DevTools Protocol in that tab):
//  real mouse and key events, text inserted without the clipboard, DOM
//  elements with their boxes, and tab screenshots. The user's tab and window
//  are never touched unless the task was started "on this page".
//

import AppKit
import CoreGraphics

@MainActor
final class BrowserTabSurface: ComputerSurface {
    let bridge: BrowserBridge
    let taskID: String
    let kind: SubagentKind
    let shade: Int
    let title: String
    /// "On this page": the user's own tab is the task's tab.
    let onThisPage: Bool
    /// All agent tabs in a separate "Luno workspace" window behind the user's.
    var usesWorkspaceWindow = false
    /// The user's rule says to work in their tab: pages load there.
    var navigatesUserTab = false
    /// Agent tabs are muted with autoplay blocked unless the request asked to play.
    var allowsMedia = false
    let systemControls = SystemControls()
    private(set) var tabID: Int?
    private(set) var pageTitle = ""
    private(set) var pageURL: String?
    private(set) var viewport = CGSize(width: 1280, height: 800)
    private(set) var lastScreenshot: Data?
    private(set) var isUserTab = false
    /// Where the ghost is inside the page (CSS pixels), for the preview.
    private(set) var ghostInPage: CGPoint?

    init(bridge: BrowserBridge, taskID: String, kind: SubagentKind = .browser, shade: Int = 0, title: String, onThisPage: Bool = false) {
        self.bridge = bridge
        self.taskID = taskID
        self.kind = kind
        self.shade = shade
        self.title = title
        self.onThisPage = onThisPage
    }

    var engine: TaskEngine { .browser }
    var displayName: String { pageTitle.isEmpty ? "Chrome" : "Chrome · \(pageTitle)" }
    var lockKey: String? { tabID.map { "tab:\($0)" } }
    /// A background tab is out of sight by design; "on this page" is in front.
    var isHidden: Bool { !isUserTab }

    private var style: [String: Any] {
        ["color": kind.shade(shade).css, "label": "\(kind.title): \(String(title.prefix(24)))"]
    }

    private func command(_ name: String, _ params: [String: Any], timeout: Duration = .seconds(30)) async throws -> [String: Any] {
        var params = params
        params["taskId"] = taskID
        if let tabID, params["tabId"] == nil { params["tabId"] = tabID }
        let reply: [String: Any]
        do { reply = try await bridge.send(name, params, timeout: timeout) } catch { throw bridge.explain(error) }
        if let title = reply["title"] as? String { pageTitle = title }
        if let url = reply["url"] as? String { pageURL = url }
        return reply
    }

    /// Opens the task's tab (or claims the user's, "on this page").
    func open(_ url: String?) async throws {
        if tabID != nil {
            guard let url else { return }
            _ = try await command("agent.navigate", ["url": url])
            return
        }
        var params: [String: Any] = ["kind": kind.rawValue, "title": title, "onThisPage": onThisPage,
                                     "workspaceWindow": usesWorkspaceWindow, "allowMedia": allowsMedia, "navigate": navigatesUserTab]
        if let url { params["url"] = url }
        let reply = try await command("agent.open", params)
        tabID = reply["tabId"] as? Int
        isUserTab = onThisPage
        LunoLog.note(LunoLog.browser, "browser", "task \(taskID) has tab \(tabID ?? -1)\(onThisPage ? " (the user's, on this page)" : " in a background group")")
    }

    func perform(_ action: ComputerAction, screenshot: Bool) async -> ComputerStep {
        let result: ComputerActionResult
        do {
            result = try await run(action)
        } catch {
            result = .failed("couldn't \(action.name.replacingOccurrences(of: "_", with: " "))", error.localizedDescription)
        }
        return ComputerStep(action: action, result: result, screenshots: [])
    }

    private func run(_ action: ComputerAction) async throws -> ComputerActionResult {
        switch action {
        case .openURL(let text):
            let url = text.contains("://") ? text : "https://" + text
            try await open(url)
            return ComputerActionResult(succeeded: true, summary: "opened \(URL(string: url)?.host ?? url) \(onThisPage ? "in your tab" : "in a background tab")")
        case .openApp(let name), .focusApp(let name):
            let lowered = name.lowercased()
            if lowered.contains("whatsapp") {
                try await open("https://web.whatsapp.com")
                return ComputerActionResult(succeeded: true, summary: "opened WhatsApp Web in a background tab")
            }
            if ["chrome", "google chrome", "browser"].contains(lowered) {
                if tabID == nil { try await open("https://www.google.com") }
                return ComputerActionResult(succeeded: true, summary: "using a background Chrome tab")
            }
            return .failed("\(name) isn't a web page", "This task runs in a browser tab; use a website instead.")
        case .quitApp:
            return .failed("quitting apps isn't done from a browser task")
        case .click(let target), .doubleClick(let target):
            let count = if case .doubleClick = action { 2 } else { 1 }
            var params: [String: Any] = ["clickCount": count, "style": style]
            switch target {
            case .element(let ref): params["ref"] = ref
            case .point(let point, _): params["x"] = point.x; params["y"] = point.y
            }
            let reply = try await command("agent.click", params)
            if let x = reply["x"] as? Double, let y = reply["y"] as? Double { ghostInPage = CGPoint(x: x, y: y) }
            return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: target))", route: .events)
        case .rightClick(let target):
            var params: [String: Any] = ["button": "right", "style": style]
            if case .element(let ref) = target { params["ref"] = ref }
            if case .point(let point, _) = target { params["x"] = point.x; params["y"] = point.y }
            _ = try await command("agent.click", params)
            return ComputerActionResult(succeeded: true, summary: "right-clicked \(label(of: target))", route: .events)
        case .typeText(let text, let into):
            var params: [String: Any] = ["text": text, "style": style]
            if let into { params["ref"] = into }
            _ = try await command("agent.type", params)
            return ComputerActionResult(succeeded: true, summary: "typed \(text.count) character\(text.count == 1 ? "" : "s")", route: .events)
        case .setValue(let ref, let text):
            _ = try await command("agent.type", ["ref": ref, "text": text, "clear": true, "style": style])
            return ComputerActionResult(succeeded: true, summary: "filled \(label(of: .element(ref)))", route: .events)
        case .key(let key):
            _ = try await command("agent.key", ["key": key])
            return ComputerActionResult(succeeded: true, summary: "pressed \(key)", route: .events)
        case .scroll(let dx, let dy, let point):
            var params: [String: Any] = ["dx": dx, "dy": dy]
            if let point { params["x"] = point.x; params["y"] = point.y }
            _ = try await command("agent.scroll", params)
            return ComputerActionResult(succeeded: true, summary: "scrolled \(dy >= 0 ? "down" : "up")", route: .events)
        case .scrollTo(let ref):
            _ = try await command("agent.scroll", ["ref": ref])
            return ComputerActionResult(succeeded: true, summary: "scrolled to \(label(of: .element(ref)))", route: .events)
        case .drag:
            return .failed("couldn't drag", "Dragging needs the real cursor (borrow mode).")
        case .waitFor(let condition, let timeout):
            let deadline = ContinuousClock.now + .milliseconds(Int(max(0.2, min(timeout, 60)) * 1000))
            while ContinuousClock.now < deadline {
                let screen = try await readScreen(includeText: false)
                let met: Bool = switch condition {
                case .appFrontmost: true
                case .windowTitled(let title): screen.windowTitle?.localizedCaseInsensitiveContains(title) ?? false
                case .elementExists(let label): !screen.elements(matching: label).isEmpty
                case .elementEnabled(let label): screen.elements(matching: label).contains(where: \.isEnabled)
                }
                if met { return ComputerActionResult(succeeded: true, summary: "waited for \(condition)") }
                try await Task.sleep(for: .milliseconds(300))
            }
            return .failed("timed out waiting for \(condition)")
        case .readScreen:
            let screen = try await readScreen(includeText: true)
            return ComputerActionResult(succeeded: true, summary: "read the page", detail: screen.text)
        case .system(let command):
            return await systemControls.perform(command)
        case .pause(let seconds):
            try await Task.sleep(for: .milliseconds(Int(min(max(seconds, 0.1), 10) * 1000)))
            return ComputerActionResult(succeeded: true, summary: "waited")
        }
    }

    private var lastElements: [ScreenElement] = []

    private func label(of target: ActionTarget) -> String {
        switch target {
        case .element(let ref):
            let label = lastElements.first { $0.id == ref }?.label ?? ""
            return label.isEmpty ? ref : "\u{201C}\(label)\u{201D}"
        case .point(_, let label?): return "\u{201C}\(label)\u{201D}"
        case .point(let point, nil): return "at \(Int(point.x)),\(Int(point.y))"
        }
    }

    /// The page as a screen: ARIA roles become Accessibility roles, so the
    /// planner, safety rules and the WhatsApp flow read it like an app.
    func readScreen(includeText: Bool) async throws -> ScreenSummary {
        if tabID == nil, onThisPage { try await open(nil) }  // the user's tab: claim it on first look
        guard tabID != nil else {
            return ScreenSummary(appName: "Chrome", bundleID: "com.google.Chrome", windowTitle: "No tab yet", windowFrame: nil, elements: [])
        }
        let snapshot = try await command("agent.snapshot", ["screenshot": false])
        return await parsedOffMain(snapshot)
    }

    /// A snapshot from the extension; JSON objects aren't Sendable, but this one is only read.
    nonisolated struct Snapshot: @unchecked Sendable { let object: [String: Any] }

    /// What a snapshot says, worked out off the main thread (redaction runs a few
    /// regexes over every label and line, which stalled the UI on long pages).
    nonisolated struct ParsedSnapshot: Sendable {
        var viewport: CGSize?
        var summary: ScreenSummary
    }

    nonisolated static func parse(_ snapshot: Snapshot) -> ParsedSnapshot {
        let object = snapshot.object
        var viewport: CGSize?
        if let size = object["viewport"] as? [Double], size.count >= 2 { viewport = CGSize(width: size[0], height: size[1]) }
        let raw = object["elements"] as? [[String: Any]] ?? []
        let elements: [ScreenElement] = raw.compactMap { item in
            guard let ref = item["ref"] as? String else { return nil }
            let rect = (item["rect"] as? [Double]).flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil } ?? .zero
            let secret = item["secret"] as? Bool == true
            return ScreenElement(id: ref, role: axRole(item["role"] as? String ?? "", type: item["type"] as? String),
                                 label: SensitiveText.redacted(item["label"] as? String ?? ""),
                                 value: secret ? nil : (item["value"] as? String).map(SensitiveText.redacted),
                                 frame: rect, isEnabled: item["disabled"] as? Bool != true, isFocused: item["focused"] as? Bool == true,
                                 isSecure: secret, actions: [])
        }
        var summary = ScreenSummary(appName: "Chrome", bundleID: "com.google.Chrome", windowTitle: object["title"] as? String,
                                    windowFrame: CGRect(origin: .zero, size: viewport ?? CGSize(width: 1280, height: 800)), elements: elements)
        summary.url = object["url"] as? String
        if let focused = elements.first(where: \.isFocused), !focused.isSecure { summary.focusedText = focused.value }
        // Page text is cheap here and is how messages and ticks show up.
        if let text = object["text"] as? String {
            summary.recognizedText = text.split(separator: "\n").prefix(120).map { SensitiveText.redacted(String($0)) }
        }
        return ParsedSnapshot(viewport: viewport, summary: summary)
    }

    func summary(from snapshot: [String: Any], includeText: Bool) -> ScreenSummary {
        apply(Self.parse(Snapshot(object: snapshot)))
    }

    private func apply(_ parsed: ParsedSnapshot) -> ScreenSummary {
        if let size = parsed.viewport { viewport = size }
        lastElements = parsed.summary.elements
        return parsed.summary
    }

    private func parsedOffMain(_ snapshot: [String: Any]) async -> ScreenSummary {
        let box = Snapshot(object: snapshot)
        return apply(await Task.detached(priority: .userInitiated) { Self.parse(box) }.value)
    }

    nonisolated static func axRole(_ aria: String, type: String?) -> String {
        switch aria {
        case "textbox": type == "search" ? "AXSearchField" : "AXTextArea"
        case "searchbox": "AXSearchField"
        case "button", "summary", "menuitem", "tab", "option", "listitem", "row", "gridcell": "AXButton"
        case "link": "AXLink"
        case "checkbox", "switch": "AXCheckBox"
        case "radio": "AXRadioButton"
        case "combobox", "select": "AXComboBox"
        default: "AXStaticText"
        }
    }

    /// The tab as the planner's screenshot, sized so its pixels map onto page coordinates.
    func captureScreens() async throws -> [CompanionScreenCapture] {
        guard tabID != nil else { return [] }
        let snapshot = try await command("agent.snapshot", ["screenshot": true])
        let summary = await parsedOffMain(snapshot)
        guard let base64 = snapshot["screenshot"] as? String else { return [] }
        // Decoding and the privacy shield (Vision text recognition) run off the main thread.
        let secure = summary.elements.filter(\.isSecure).map { $0.frame }
        let page = viewport
        let shielded = try await Task.detached(priority: .userInitiated) { () throws -> (Data, ShieldedJPEG)? in
            guard let data = Data(base64Encoded: base64),
                  let source = NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
            // Password boxes are blurred like on screen captures.
            return (data, try PrivacyShield.protect(source, display: CGRect(origin: .zero, size: page), secureFields: secure))
        }.value
        guard let (data, protected) = shielded else { return [] }
        lastScreenshot = data
        let primaryHeight = NSScreen.screens.first?.frame.height ?? viewport.height
        return [CompanionScreenCapture(protectedImage: protected, label: "screen1 · Chrome tab \(pageTitle) · \(protected.width)×\(protected.height) pixels",
                                       isCursorScreen: false, displayWidthInPoints: Int(viewport.width), displayHeightInPoints: Int(viewport.height),
                                       // Planner pixels map straight to page (CSS) coordinates.
                                       displayFrame: CGRect(x: 0, y: primaryHeight - viewport.height, width: viewport.width, height: viewport.height),
                                       screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)]
    }

    /// Not on the user's screen: the ghost lives inside the page and in the preview.
    func ghostPoint(for action: ComputerAction, on screen: ScreenSummary?) -> CGPoint? { nil }

    /// The preview's picture: one small screenshot, decoded off the main thread. It
    /// stays on the user's screen (never sent to a model), so no text recognition.
    func thumbnail() async -> NSImage? {
        guard tabID != nil, let reply = try? await command("agent.thumbnail", ["scale": 0.4], timeout: .seconds(4)),
              let base64 = reply["image"] as? String else { return lastScreenshot.flatMap(NSImage.init(data:)) }
        let data = await Task.detached(priority: .utility) { Data(base64Encoded: base64) }.value
        return data.flatMap(NSImage.init(data:))
    }

    func previewFraction(ghost: CGPoint?) -> CGPoint? {
        guard let point = ghostInPage, viewport.width > 0, viewport.height > 0 else { return nil }
        return CGPoint(x: point.x / viewport.width, y: point.y / viewport.height)
    }

    func bringToFront() {
        guard let tabID else { return }
        Task { _ = try? await bridge.send("agent.activate", ["tabId": tabID, "taskId": taskID], timeout: .seconds(5)) }
    }

    func finish() async {
        guard let tabID else { return }
        _ = try? await bridge.send("agent.release", ["tabId": tabID, "taskId": taskID], timeout: .seconds(5))
    }
}
