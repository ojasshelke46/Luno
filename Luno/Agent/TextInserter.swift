//
//  TextInserter.swift
//  Luno
//
//  Prompt 12J phase 3: "do it, don't tell". Puts text where the user asked:
//  the focused field (Accessibility first, else a paste that gives the
//  clipboard back), or a named app or chat ("the Claude chat", "Notes"),
//  which is a browser tab (the extension's tabs.insertText), a running app
//  or an installed one, brought forward with its main text box focused.
//  Nothing is ever submitted: no Enter, no Send. The result is read back.
//

import AppKit
import ApplicationServices
import Carbon.HIToolbox
import Foundation

/// Which open tab or app a spoken name means. Pure, so it's tested on its own.
nonisolated enum InsertTargetMatcher {
    /// Words that describe the place rather than name it ("the Claude chat window" → claude).
    static let genericWords: Set<String> = ["the", "a", "an", "my", "chat", "window", "app", "box", "field", "input", "tab", "page", "composer",
                                            "editor", "message", "text", "website", "site", "browser", "in", "on", "into", "mein", "me", "pe", "par"]

    static func tokens(_ name: String) -> [String] {
        name.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { !genericWords.contains($0) && $0.count > 1 }
    }

    /// How well a tab or app label matches: every name token present is best; 0 is no match.
    static func score(name: String, label: String, host: String? = nil) -> Double {
        let wanted = tokens(name)
        guard !wanted.isEmpty else { return 0 }
        let haystack = (label + " " + (host ?? "")).lowercased()
        let words = Set(haystack.split { !$0.isLetter && !$0.isNumber }.map(String.init))
        let hits = wanted.filter { words.contains($0) || (host?.lowercased().contains($0) ?? false) }.count
        return Double(hits) / Double(wanted.count)
    }

    /// The best of several labels (ties: the first, which callers order by preference), or nil under the bar.
    static func best<Item>(_ items: [Item], name: String, label: (Item) -> String, host: (Item) -> String? = { _ in nil }, minimum: Double = 1) -> Item? {
        var bestItem: Item?
        var bestScore = 0.0
        for item in items {
            let value = score(name: name, label: label(item), host: host(item))
            if value > bestScore { bestScore = value; bestItem = item }
        }
        return bestScore >= minimum ? bestItem : nil
    }

    /// "the Claude chat tab" leans to the browser; "Notes" to an app.
    static func prefersBrowser(_ hint: String?) -> Bool {
        guard let hint = hint?.lowercased() else { return false }
        return ["tab", "page", "website", "site", "browser"].contains(hint)
    }
}

@MainActor
final class TextInserter {
    struct Outcome: Equatable {
        var inserted: Bool
        /// "accessibility", "paste", "browser tab".
        var method: String
        /// Where it went: "Claude (Chrome tab)", "Notes".
        var place: String
        /// The text was read back in the field.
        var verified: Bool
        /// What Luno says.
        var message: String
    }

    var bridge: BrowserBridge?
    /// Seconds to wait for an app to come forward.
    var activationTimeout: Duration = .seconds(6)

    init(bridge: BrowserBridge?) { self.bridge = bridge }

    func insert(_ text: String, into target: InsertTarget) async -> Outcome {
        switch target {
        case .focused:
            return await insertIntoFocusedField(text, place: NSWorkspace.shared.frontmostApplication?.localizedName ?? "the front app")
        case .named(let name, let hint):
            if InsertTargetMatcher.prefersBrowser(hint), let outcome = await insertIntoTab(text, name: name) { return outcome }
            if let app = runningApp(named: name) { return await insert(text, intoApp: app) }
            if let outcome = await insertIntoTab(text, name: name) { return outcome }
            if let app = await launchApp(named: name) { return await insert(text, intoApp: app) }
            return Outcome(inserted: false, method: "none", place: name, verified: false,
                           message: "I couldn't find \(name) open in an app or a Chrome tab. Open it and say \u{201C}paste it\u{201D} again, or put your cursor where it should go and say \u{201C}paste it here\u{201D}.")
        }
    }

    // MARK: Browser tabs

    private func insertIntoTab(_ text: String, name: String) async -> Outcome? {
        guard let bridge, bridge.isConnected,
              let listed = try? await bridge.send("tabs.list", [:], timeout: .seconds(5), waitsForReconnect: false),
              let tabs = listed["tabs"] as? [[String: Any]] else { return nil }
        // The active tab first, so ties go to what the user is looking at.
        let ordered = tabs.sorted { ($0["active"] as? Bool ?? false) && !($1["active"] as? Bool ?? false) }
        guard let tab = InsertTargetMatcher.best(ordered, name: name, label: { $0["title"] as? String ?? "" },
                                                 host: { ($0["url"] as? String).flatMap { URL(string: $0)?.host } }),
              let tabID = tab["tabId"] as? Int else { return nil }
        let title = tab["title"] as? String ?? name
        do {
            let result = try await bridge.send("tabs.insertText", ["tabId": tabID, "text": text], timeout: .seconds(15), waitsForReconnect: false)
            let verified = result["inserted"] as? Bool ?? false
            return Outcome(inserted: true, method: "browser tab", place: "\(title) (Chrome tab)", verified: verified,
                           message: verified ? "It's in the \(name) box. I didn't send it." : "I put it in the \(name) tab's text box; check it there. I didn't send it.")
        } catch {
            return Outcome(inserted: false, method: "browser tab", place: title, verified: false,
                           message: "I found the \(name) tab but couldn't put the text in: \(error.localizedDescription)")
        }
    }

    // MARK: Apps

    private func runningApp(named name: String) -> NSRunningApplication? {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
        return InsertTargetMatcher.best(apps, name: name, label: { $0.localizedName ?? "" })
    }

    private func launchApp(named name: String) async -> NSRunningApplication? {
        let folders = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications"]
        let bundles = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { "\(folder)/\($0)" }
        }
        guard let path = InsertTargetMatcher.best(bundles, name: name, label: { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent }) else { return nil }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return try? await NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: configuration)
    }

    private func insert(_ text: String, intoApp app: NSRunningApplication) async -> Outcome {
        let name = app.localizedName ?? "the app"
        app.activate()
        let deadline = ContinuousClock.now + activationTimeout
        while NSWorkspace.shared.frontmostApplication?.processIdentifier != app.processIdentifier, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
            return Outcome(inserted: false, method: "none", place: name, verified: false, message: "\(name) didn't come to the front, so I didn't paste anything.")
        }
        try? await Task.sleep(for: .milliseconds(250))
        // No text field focused yet: focus the window's main one (the biggest editable area).
        if Self.focusedTextField(app.processIdentifier) == nil, let main = Self.mainTextField(app.processIdentifier) {
            AXUIElementSetAttributeValue(main, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            try? await Task.sleep(for: .milliseconds(150))
        }
        return await insertIntoFocusedField(text, place: name)
    }

    // MARK: The focused field

    private func insertIntoFocusedField(_ text: String, place: String) async -> Outcome {
        guard let app = NSWorkspace.shared.frontmostApplication else {
            return Outcome(inserted: false, method: "none", place: place, verified: false, message: "There's no app in front to paste into.")
        }
        let pid = app.processIdentifier
        let field = Self.focusedTextField(pid)
        // 1. Accessibility: replace the selection (the caret) with the text, then read it back.
        if let field, Self.isSettable(field, kAXSelectedTextAttribute) {
            let before = Self.value(of: field) ?? ""
            if AXUIElementSetAttributeValue(field, kAXSelectedTextAttribute as CFString, text as CFString) == .success {
                try? await Task.sleep(for: .milliseconds(120))
                let after = Self.value(of: field) ?? ""
                if after != before, after.contains(Self.probe(text)) {
                    return Outcome(inserted: true, method: "accessibility", place: place, verified: true, message: "It's in \(place). I didn't send it.")
                }
            }
        }
        // 2. Paste, giving the clipboard back afterwards (a copy made meanwhile wins).
        guard field != nil || Self.acceptsPaste(pid) else {
            return Outcome(inserted: false, method: "none", place: place, verified: false,
                           message: "There's no text box focused in \(place). Click where it should go and say \u{201C}paste it here\u{201D}.")
        }
        do {
            try await DictationInsertion.insert(text) { try Self.postPaste(to: pid) }
        } catch {
            return Outcome(inserted: false, method: "paste", place: place, verified: false, message: "I couldn't paste into \(place): \(error.localizedDescription)")
        }
        let readBack = Self.focusedTextField(pid).flatMap(Self.value(of:))
        let verified = readBack?.contains(Self.probe(text)) ?? false
        return Outcome(inserted: true, method: "paste", place: place, verified: verified,
                       message: verified || readBack == nil ? "It's in \(place). I didn't send it." : "I pasted it into \(place); check it's in the right box. I didn't send it.")
    }

    /// The start of the text, for read-back (fields may reflow long text).
    static func probe(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
    }

    static func postPaste(to pid: pid_t) throws {
        guard CGPreflightPostEventAccess(), let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_V), keyDown: false) else {
            throw BrainFailure("Allow Accessibility access so Luno can paste.")
        }
        down.flags = [.maskCommand]
        up.flags = [.maskCommand]
        down.postToPid(pid)
        up.postToPid(pid)
    }

    // MARK: Accessibility helpers

    private static let textRoles: Set<String> = [kAXTextFieldRole, kAXTextAreaRole, kAXComboBoxRole, "AXSearchField", "AXWebArea"]

    static func focusedTextField(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        // Electron apps build their tree only when asked.
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedUIElementAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        let element = value as! AXUIElement
        let role = string(element, kAXRoleAttribute) ?? ""
        let editable = isSettable(element, kAXValueAttribute) || isSettable(element, kAXSelectedTextAttribute)
        return textRoles.contains(role) || editable ? element : nil
    }

    /// Without a focused field, a paste can still land when the app shows a caret (web views, editors).
    private static func acceptsPaste(_ pid: pid_t) -> Bool {
        mainTextField(pid) != nil
    }

    static func mainTextField(_ pid: pid_t) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.25)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
              let windowValue, CFGetTypeID(windowValue) == AXUIElementGetTypeID() else { return nil }
        var best: (element: AXUIElement, area: CGFloat)?
        var queue: [(AXUIElement, Int)] = [(windowValue as! AXUIElement, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 3000 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            let role = string(element, kAXRoleAttribute) ?? ""
            if [kAXTextAreaRole, kAXTextFieldRole].contains(role) || (role == kAXGroupRole && isSettable(element, kAXValueAttribute)),
               string(element, kAXSubroleAttribute) != kAXSecureTextFieldSubrole, let frame = frame(of: element) {
                let area = frame.width * min(frame.height, 400)
                if area > (best?.area ?? 0) { best = (element, area) }
            }
            guard depth < 40 else { continue }
            var children: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children) == .success, let list = children as? [AXUIElement] {
                queue.append(contentsOf: list.map { ($0, depth + 1) })
            }
        }
        return best?.element
    }

    static func isSettable(_ element: AXUIElement, _ attribute: String) -> Bool {
        var settable = DarwinBoolean(false)
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func value(of element: AXUIElement) -> String? { string(element, kAXValueAttribute) }

    static func frame(of element: AXUIElement) -> CGRect? {
        var positionValue: CFTypeRef?, sizeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &positionValue) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &sizeValue) == .success,
              let positionValue, let sizeValue else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(positionValue as! AXValue, .cgPoint, &point)
        AXValueGetValue(sizeValue as! AXValue, .cgSize, &size)
        return CGRect(origin: point, size: size)
    }
}
