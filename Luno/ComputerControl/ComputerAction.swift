//
//  ComputerAction.swift
//  Luno
//
//  Everything Luno can do to the Mac, as one value type, and what each
//  action reports back. Points are global Core Graphics coordinates (points,
//  top-left origin of the main display), the same space as Accessibility
//  frames. Element ids ("e12") come from the latest `readScreen`.
//

import CoreGraphics
import Foundation

nonisolated enum ActionTarget: Equatable, Sendable, CustomStringConvertible {
    /// An element from the latest screen read: preferred.
    case element(String)
    /// A point, optionally with the label the planner expects there, which
    /// snaps the point onto the matching control.
    case point(CGPoint, label: String?)

    var description: String {
        switch self {
        case .element(let id): id
        case .point(let point, let label): "\(Int(point.x)),\(Int(point.y))" + (label.map { " (\($0))" } ?? "")
        }
    }
}

nonisolated enum WaitCondition: Equatable, Sendable, CustomStringConvertible {
    /// The frontmost window's title contains this text.
    case windowTitled(String)
    /// An element whose label contains this text is on screen.
    case elementExists(String)
    /// That element exists and is enabled.
    case elementEnabled(String)
    /// This app (name or bundle id) is frontmost.
    case appFrontmost(String)

    var description: String {
        switch self {
        case .windowTitled(let title): "a window titled \u{201C}\(title)\u{201D}"
        case .elementExists(let label): "\u{201C}\(label)\u{201D} to appear"
        case .elementEnabled(let label): "\u{201C}\(label)\u{201D} to be enabled"
        case .appFrontmost(let app): "\(app) to be in front"
        }
    }
}

nonisolated enum ComputerAction: Equatable, Sendable {
    case click(ActionTarget)
    case doubleClick(ActionTarget)
    case rightClick(ActionTarget)
    /// Types with keyboard events, so it works in any app and any script
    /// (Hindi, Marathi, emoji). With an element, focuses it first.
    case typeText(String, into: String?)
    /// Sets a field's value through Accessibility (fast, exact), when the
    /// field allows it.
    case setValue(element: String, text: String)
    case key(String)
    /// Positive `dy` moves down the page (reveals what's below); positive `dx` moves right.
    case scroll(dx: CGFloat, dy: CGFloat, at: CGPoint?)
    case scrollTo(element: String)
    case drag(from: CGPoint, to: CGPoint)
    case openApp(String)
    case quitApp(String)
    case focusApp(String)
    case openURL(String)
    case waitFor(WaitCondition, timeout: Double)
    case readScreen
    /// Brightness, volume, dark mode, Wi‑Fi and the rest, by direct API.
    case system(SystemCommand)
    /// Waits a fixed time (a page loading with nothing specific to wait for).
    case pause(seconds: Double)

    /// Short name used in logs and the action schema.
    var name: String {
        switch self {
        case .click: "click"
        case .doubleClick: "double_click"
        case .rightClick: "right_click"
        case .typeText: "type_text"
        case .setValue: "set_value"
        case .key: "key"
        case .scroll: "scroll"
        case .scrollTo: "scroll_to"
        case .drag: "drag"
        case .openApp: "open_app"
        case .quitApp: "quit_app"
        case .focusApp: "focus_app"
        case .openURL: "open_url"
        case .waitFor: "wait_for"
        case .readScreen: "read_screen"
        case .system(let command): command.name
        case .pause: "wait"
        }
    }
}

nonisolated struct ComputerActionResult: Equatable, Sendable {
    enum Route: String, Sendable {
        /// AXPress, AXSetValue, AXScrollToVisible…
        case accessibility
        /// Synthetic mouse and keyboard events.
        case events
        /// NSWorkspace: apps and links.
        case workspace
        /// A direct system API (Core Audio, DisplayServices, CoreWLAN, AppleScript, Shortcuts).
        case system
        /// Reading only.
        case none
    }

    let succeeded: Bool
    /// The chat chip: "clicked Send", "typed 24 characters", "scrolled down".
    let summary: String
    var detail: String?
    var route: Route = .none
    var elapsed: Duration = .zero

    static func failed(_ summary: String, _ detail: String? = nil) -> ComputerActionResult {
        ComputerActionResult(succeeded: false, summary: summary, detail: detail)
    }
}

// MARK: - What's on screen

nonisolated struct ScreenElement: Equatable, Sendable {
    let id: String
    let role: String
    /// Title, description, placeholder or (short) value.
    let label: String
    /// A field's current value; nil for secure fields and long documents.
    let value: String?
    let frame: CGRect
    let isEnabled: Bool
    let isFocused: Bool
    let isSecure: Bool
    let actions: [String]

    var roleName: String {
        role.hasPrefix("AX") ? String(role.dropFirst(2)).lowercased() : role.lowercased()
    }

    /// One compact line for the planner: `e4 textfield "To" = "Rahul" [focused] @ 120,88 300x24`.
    var line: String {
        var parts = ["\(id) \(roleName)"]
        if !label.isEmpty { parts.append("\u{201C}\(label)\u{201D}") }
        // Prompt 12K: an option's state in words, so a quiz answer can be checked ("= 1" was easy to misread).
        if ["AXRadioButton", "AXCheckBox", "AXSwitch", "AXToggle", "AXMenuItemRadio"].contains(role), let value, ["0", "1", "2"].contains(value) {
            parts.append(value == "1" ? "[selected]" : value == "2" ? "[partly selected]" : "[not selected]")
        } else if isSecure { parts.append("(password field)") } else if let value, !value.isEmpty, value != label { parts.append("= \u{201C}\(value)\u{201D}") }
        if !isEnabled { parts.append("[disabled]") }
        if isFocused { parts.append("[focused]") }
        parts.append("@ \(Int(frame.midX)),\(Int(frame.midY)) \(Int(frame.width))x\(Int(frame.height))")
        return parts.joined(separator: " ")
    }
}

nonisolated struct ScreenSummary: Equatable, Sendable {
    let appName: String
    let bundleID: String?
    let windowTitle: String?
    let windowFrame: CGRect?
    var elements: [ScreenElement]
    /// OCR text of the front window, credential-looking text redacted.
    var recognizedText: [String] = []
    var truncated = false
    /// The page address when a browser (or web view) is in front.
    var url: String?
    /// The focused field's full text (not shown to the planner; used by confirm cards).
    var focusedText: String?

    var host: String? { url.flatMap { URL(string: $0)?.host?.lowercased() } }

    /// The text the planner reads.
    var text: String {
        var lines = ["App: \(appName)" + (bundleID.map { " (\($0))" } ?? ""), "Window: \(windowTitle ?? "none")"]
        if let url { lines.append("Page: \(url.count > 200 ? String(url.prefix(200)) + "…" : url)") }
        lines.append("Elements:")
        lines.append(contentsOf: elements.map { "  " + $0.line })
        if truncated { lines.append("  … more elements not listed") }
        if !recognizedText.isEmpty {
            lines.append("Text on screen:")
            lines.append(contentsOf: recognizedText.prefix(80).map { "  " + $0 })
        }
        return lines.joined(separator: "\n")
    }

    /// Elements whose label or value contains `text` (case-insensitive), best first.
    func elements(matching text: String) -> [ScreenElement] {
        let query = text.lowercased()
        return elements
            .filter { $0.label.lowercased().contains(query) || ($0.value?.lowercased().contains(query) ?? false) }
            .sorted { first, second in
                let firstExact = first.label.lowercased() == query, secondExact = second.label.lowercased() == query
                if firstExact != secondExact { return firstExact }
                return first.label.count < second.label.count
            }
    }
}
