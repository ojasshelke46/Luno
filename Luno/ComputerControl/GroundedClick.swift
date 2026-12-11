//
//  GroundedClick.swift
//  Luno
//
//  Prompt 12K: a click is checked, not assumed. AXPress on a web radio
//  button can report success while the option stays unselected (the quiz
//  answers were "clicked" and nothing was chosen). For controls whose state
//  a click must change (radio buttons, checkboxes, tabs, selectable rows),
//  Luno reads the element before and after, and when nothing changed it
//  tries the next method: Accessibility → a real click at the element's
//  centre → focus and Space. Plain buttons are never retried: a second
//  Submit or Send must not happen by accident.
//

import ApplicationServices
import Foundation

nonisolated struct ElementState: Equatable, Sendable {
    var role: String?
    var value: String?
    var selected: Bool?
    var focused: Bool?
    var expanded: Bool?

    /// Something a click is expected to change, changed (or the element went away: the page moved on).
    func differs(from other: ElementState) -> Bool {
        role != other.role || value != other.value || selected != other.selected || expanded != other.expanded
    }
}

nonisolated enum GroundedClick {
    /// Roles whose state a click must change, so the result can be checked and retried safely.
    static let checkedRoles: Set<String> = ["AXRadioButton", "AXCheckBox", "AXSwitch", "AXToggle", "AXTab", "AXTabButton",
                                            "AXCell", "AXRow", "AXDisclosureTriangle", "AXMenuItemRadio"]

    /// The methods, in order (for logs and the trace).
    enum Method: String, Sendable { case accessibility, click, keyboard }

    static func isChecked(role: String?) -> Bool { role.map(checkedRoles.contains) ?? false }

    static func state(of element: AXUIElement) -> ElementState {
        func copy(_ attribute: String) -> CFTypeRef? {
            var value: CFTypeRef?
            return AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success ? value : nil
        }
        func text(_ value: CFTypeRef?) -> String? {
            guard let value else { return nil }
            if let string = value as? String { return string }
            if let number = value as? NSNumber { return number.stringValue }
            return nil
        }
        return ElementState(role: copy("AXRole") as? String, value: text(copy("AXValue")),
                            selected: (copy("AXSelected") as? NSNumber)?.boolValue, focused: (copy("AXFocused") as? NSNumber)?.boolValue,
                            expanded: (copy("AXExpanded") as? NSNumber)?.boolValue)
    }

    /// Tries each method until the element's state changes. `methods` run in order; each returns false when it couldn't run.
    /// Runs on the caller's actor (the controller), so the element and the closures never cross isolation.
    static func click(_ element: AXUIElement, label: String, isolation: isolated (any Actor)? = #isolation,
                      methods: [(Method, () async throws -> Bool)]) async throws -> (method: Method, changed: Bool)? {
        let before = state(of: element)
        for (method, run) in methods {
            guard try await run() else { continue }
            // Web pages update the accessibility tree a beat after the click.
            for _ in 0..<4 {
                try await Task.sleep(for: .milliseconds(80))
                if state(of: element).differs(from: before) {
                    LunoLog.note(LunoLog.controller, "controller", "grounded click · \(label) changed via \(method.rawValue)")
                    return (method, true)
                }
            }
            LunoLog.note(LunoLog.controller, "controller", "grounded click · \(label) unchanged after \(method.rawValue); trying the next method")
        }
        return nil
    }
}
