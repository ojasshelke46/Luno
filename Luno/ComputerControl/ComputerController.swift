//
//  ComputerController.swift
//  Luno
//
//  Does things to the Mac: reads the front window, presses controls, types,
//  scrolls, drags and waits. Accessibility first (AXPress, AXSetValue,
//  AXScrollToVisible are faster and don't depend on pixels); synthetic
//  mouse and keyboard events when an element can't do it itself.
//
//  It's an actor: Accessibility calls are synchronous IPC into other apps
//  and must never block the main thread. Every event Luno posts carries
//  `ComputerController.eventTag` in its user data, so the kill switch can
//  tell Luno's input from the user's.
//

import ApplicationServices
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import Vision

actor ComputerController {
    /// "LUNO" in the user-data field of every event Luno posts.
    static let eventTag: Int64 = 0x4C55_4E4F

    /// Which app this controller drives. `.frontmost` is foreground control
    /// (the real cursor and keyboard, used only in borrow mode); `.process`
    /// drives one app in the background: Accessibility first, then events
    /// posted to that process only, so the user's cursor and focus are untouched.
    enum Target: Equatable, Sendable {
        case frontmost
        case process(pid_t, windowID: CGWindowID?)
    }
    private(set) var target: Target

    init(target: Target = .frontmost) {
        self.target = target
    }

    func setTarget(_ target: Target) {
        self.target = target
        elementsByID = [:]
    }

    var isBackground: Bool { target != .frontmost }

    /// From the app capability table: this app's buttons ignore Accessibility clicks.
    private(set) var clickPrefersEvents = false
    func setClickPrefersEvents(_ value: Bool) { clickPrefersEvents = value }

    /// The app being driven.
    func targetApplication() -> NSRunningApplication? {
        switch target {
        case .frontmost: Self.frontApplication()
        case .process(let pid, _): NSRunningApplication(processIdentifier: pid)
        }
    }

    /// Elements from the latest read, by id.
    private var elementsByID: [String: AXUIElement] = [:]
    /// Apps already asked to expose their full tree (AXManualAccessibility).
    private var manualAccessibilityRequested: Set<pid_t> = []
    private var lastSummary: ScreenSummary?

    enum Failure: Error, LocalizedError, Equatable {
        case notTrusted
        case noFrontApp
        case unknownElement(String)
        case secureField
        case timedOut(String)
        /// Only the real cursor can do this (drag and drop, canvas apps): borrow mode.
        case needsBorrow(String)

        var errorDescription: String? {
            switch self {
            case .notTrusted: "Luno needs Accessibility access to control the Mac."
            case .noFrontApp: "No app is in front."
            case .unknownElement(let id): "\(id) isn't on screen any more; read the screen again."
            case .secureField: "That's a password field. Luno never types passwords: you type it."
            case .needsBorrow(let what): "\(what) needs the real cursor (borrow mode)."
            case .timedOut(let what): "Timed out waiting for \(what)."
            }
        }
    }

    // MARK: - Reading the screen

    /// The front window's controls and text, with ids for later actions.
    /// `includeText` adds OCR of the window (slower; needs Screen Recording).
    func readScreen(includeText: Bool = true, maximumElements: Int = 350) async throws -> ScreenSummary {
        guard AXIsProcessTrusted() else { throw Failure.notTrusted }
        guard let app = targetApplication() else { throw Failure.noFrontApp }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.25)
        // Chrome and Electron apps only build their web content's tree once
        // an assistive app asks for it.
        if !manualAccessibilityRequested.contains(app.processIdentifier) {
            manualAccessibilityRequested.insert(app.processIdentifier)
            AXUIElementSetAttributeValue(application, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        let window = targetWindow(of: application)
        let windowTitle = window.flatMap { Self.string($0, "AXTitle") }
        let windowFrame = window.flatMap(Self.frame)
        let focused = Self.element(application, "AXFocusedUIElement")

        var collected: [(AXUIElement, ScreenElement)] = []
        var truncated = false
        var pageURL: String?
        if let window {
            (collected, truncated, pageURL) = Self.walk(window, focused: focused, limit: maximumElements)
            // Web content fills its tree in lazily: a nearly empty first read gets one more look.
            if collected.count < 4 {
                try? await Task.sleep(for: .milliseconds(200))
                (collected, truncated, pageURL) = Self.walk(window, focused: focused, limit: maximumElements)
            }
        }
        elementsByID = Dictionary(uniqueKeysWithValues: collected.map { ($0.1.id, $0.0) })
        var summary = ScreenSummary(appName: app.localizedName ?? "Unknown app", bundleID: app.bundleIdentifier,
                                    windowTitle: windowTitle, windowFrame: windowFrame, elements: collected.map(\.1), truncated: truncated)
        summary.url = pageURL
        // The whole draft in the focused field (never a password), for confirm cards.
        if let focused, !Self.isSecure(focused), let text = Self.string(focused, "AXValue") { summary.focusedText = String(text.prefix(4000)) }
        // Prompt 12K: set-of-marks. When Accessibility names few controls (canvas apps, unlabelled web
        // pages), the text Vision reads becomes clickable marks m1, m2… drawn on the screenshot.
        let actionable = collected.filter { Self.actionableRoles.contains($0.1.role) }.count
        let wantsMarks = actionable < Self.marksBelowActionable
        markFrames = [:]
        if (includeText || wantsMarks), let windowFrame {
            let lines = (try? await Self.recognizeTextLines(inWindowOf: app.processIdentifier, frame: windowFrame, onScreenOnly: !isBackground)) ?? []
            if includeText { summary.recognizedText = lines.map(\.text) }
            if wantsMarks {
                let marks = Self.marks(from: lines)
                markFrames = Dictionary(uniqueKeysWithValues: marks.map { ($0.id, $0.frame) })
                summary.elements += marks
                LunoLog.note(LunoLog.controller, "controller", "set-of-marks · \(actionable) actionable elements · \(marks.count) text marks")
            }
        }
        lastSummary = summary
        return summary
    }

    /// Frames of the text marks (m1…) from the last read, in global coordinates.
    private(set) var markFrames: [String: CGRect] = [:]
    static let marksBelowActionable = 6
    static let actionableRoles: Set<String> = ["AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXTextField",
                                               "AXSearchField", "AXTextArea", "AXComboBox", "AXLink", "AXTab", "AXSwitch", "AXToggle", "AXCell", "AXRow"]

    /// Recognized lines as mark elements, top to bottom (at most 80).
    nonisolated static func marks(from lines: [(text: String, frame: CGRect)]) -> [ScreenElement] {
        lines.filter { $0.frame.width > 2 && $0.frame.height > 2 }
            .sorted { abs($0.frame.minY - $1.frame.minY) > 6 ? $0.frame.minY < $1.frame.minY : $0.frame.minX < $1.frame.minX }
            .prefix(80).enumerated().map { index, line in
                ScreenElement(id: "m\(index + 1)", role: "AXMark", label: String(line.text.prefix(120)), value: nil, frame: line.frame,
                              isEnabled: true, isFocused: false, isSecure: false, actions: ["click"])
            }
    }

    private static let interestingRoles: Set<String> = [
        "AXButton", "AXPopUpButton", "AXMenuButton", "AXCheckBox", "AXRadioButton", "AXTextField", "AXSearchField", "AXSecureTextField",
        "AXTextArea", "AXComboBox", "AXSlider", "AXLink", "AXMenuItem", "AXMenuBarItem", "AXDisclosureTriangle", "AXTab", "AXRow",
        "AXCell", "AXStaticText", "AXImage", "AXIncrementor", "AXColorWell", "AXSwitch", "AXToggle", "AXHeading",
    ]

    private static func walk(_ root: AXUIElement, focused: AXUIElement?, limit: Int) -> ([(AXUIElement, ScreenElement)], Bool, String?) {
        var pageURL: String?
        let deadline = ContinuousClock.now + .milliseconds(900)
        var results: [(AXUIElement, ScreenElement)] = []
        var stack: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        var truncated = false
        while let (element, depth) = stack.popLast() {
            guard visited < 4000, ContinuousClock.now < deadline else { truncated = true; break }
            visited += 1
            let attributes = readAttributes(element)
            // Browsers expose the page's address on the web area.
            if pageURL == nil, attributes.role == "AXWebArea" {
                var value: CFTypeRef?
                if AXUIElementCopyAttributeValue(element, "AXURL" as CFString, &value) == .success {
                    pageURL = (value as? URL)?.absoluteString ?? (value as? String)
                }
            }
            if let frame = attributes.frame, frame.width < 1 || frame.height < 1 {
                // Hidden or collapsed: its children aren't visible either.
                if attributes.role != "AXGroup" && attributes.role != "AXScrollArea" { continue }
            }
            if let role = attributes.role, interestingRoles.contains(role), let frame = attributes.frame, frame.width >= 1, frame.height >= 1 {
                let isSecure = role == "AXSecureTextField" || attributes.subrole == "AXSecureTextField"
                let label = attributes.label
                // Static text without words adds noise.
                if !(role == "AXStaticText" && label.isEmpty) && !(role == "AXImage" && label.isEmpty) {
                    if results.count >= limit { truncated = true; break }
                    let value = isSecure ? nil : attributes.value.map { SensitiveText.redacted(String($0.prefix(120))) }
                    let item = ScreenElement(id: "e\(results.count + 1)", role: role, label: SensitiveText.redacted(label), value: value,
                                             frame: frame, isEnabled: attributes.enabled,
                                             isFocused: focused.map { CFEqual($0, element) } ?? false,
                                             isSecure: isSecure, actions: attributes.actions)
                    results.append((element, item))
                }
            }
            guard depth < 45 else { continue }
            for child in attributes.children.reversed() { stack.append((child, depth + 1)) }
        }
        return (results, truncated, pageURL)
    }

    private struct Attributes {
        var role: String?
        var subrole: String?
        var label = ""
        var value: String?
        var frame: CGRect?
        var enabled = true
        var children: [AXUIElement] = []
        var actions: [String] = []
    }

    private static let attributeNames = ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXPlaceholderValue", "AXValue",
                                         "AXPosition", "AXSize", "AXEnabled", "AXChildren", "AXHelp"]

    private static func readAttributes(_ element: AXUIElement) -> Attributes {
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, attributeNames as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
              let values = raw as? [AnyObject], values.count == attributeNames.count else { return Attributes() }
        var attributes = Attributes()
        attributes.role = values[0] as? String
        attributes.subrole = values[1] as? String
        let texts = [values[2], values[3], values[4], values[10]].compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if let string = values[5] as? String { attributes.value = string.trimmingCharacters(in: .whitespacesAndNewlines) }
        else if let number = values[5] as? NSNumber { attributes.value = number.stringValue }
        attributes.label = texts.first ?? ((attributes.role == "AXStaticText" ? attributes.value : nil) ?? "")
        attributes.label = String(attributes.label.prefix(120))
        if let position = axValue(values[6], CGPoint.self, .cgPoint), let size = axValue(values[7], CGSize.self, .cgSize) {
            attributes.frame = CGRect(origin: position, size: size)
        }
        attributes.enabled = (values[8] as? Bool) ?? true
        if let children = values[9] as? [AnyObject] {
            attributes.children = children.compactMap(axElement)
        }
        var actionNames: CFArray?
        if AXUIElementCopyActionNames(element, &actionNames) == .success, let names = actionNames as? [String] {
            attributes.actions = names.filter { ["AXPress", "AXShowMenu", "AXIncrement", "AXDecrement", "AXConfirm", "AXPick", "AXScrollToVisible"].contains($0) }
        }
        return attributes
    }

    // MARK: - Actions

    func perform(_ action: ComputerAction) async -> ComputerActionResult {
        let started = ContinuousClock.now
        var result: ComputerActionResult
        do {
            result = try await run(action)
        } catch {
            result = .failed("couldn't \(action.name.replacingOccurrences(of: "_", with: " "))", error.localizedDescription)
        }
        result.elapsed = ContinuousClock.now - started
        return result
    }

    private func run(_ action: ComputerAction) async throws -> ComputerActionResult {
        guard AXIsProcessTrusted() else { throw Failure.notTrusted }
        if case .process(let pid, let windowID) = target {
            return try await runInBackground(action, pid: pid, windowID: windowID)
        }
        switch action {
        case .click(let target):
            if case .element(let id) = target, let mark = markFrames[id] {
                Self.postClick(at: CGPoint(x: mark.midX, y: mark.midY), button: .left, count: 1)
                return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: id))", route: .events)
            }
            if case .element(let id) = target {
                let element = try element(id)
                // Prompt 12K: options, checkboxes and tabs are checked after the click, with the next method when unchanged.
                if GroundedClick.isChecked(role: Self.string(element, "AXRole")) {
                    let point = try await point(for: target)
                    let name = label(of: id)
                    if let done = try await GroundedClick.click(element, label: name, methods: [
                        (.accessibility, { Self.press(element) }),
                        (.click, { Self.postClick(at: point, button: .left, count: 1); return true }),
                        (.keyboard, {
                            AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
                            Self.postKey(try KeyCombo.parse("space"))
                            return true
                        }),
                    ]) {
                        return ComputerActionResult(succeeded: true, summary: "clicked \(name) (checked: it changed)",
                                                    route: done.method == .accessibility ? .accessibility : .events)
                    }
                    return .failed("clicked \(name) but it didn't change",
                                   "Accessibility, a real click and the keyboard all left it as it was. Scroll it into view, or pick its label or another element.")
                }
                if Self.press(element) {
                    return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: id))", route: .accessibility)
                }
            }
            let point = try await point(for: target)
            Self.postClick(at: point, button: .left, count: 1)
            return ComputerActionResult(succeeded: true, summary: "clicked \(targetName(target))", route: .events)
        case .doubleClick(let target):
            Self.postClick(at: try await point(for: target), button: .left, count: 2)
            return ComputerActionResult(succeeded: true, summary: "double-clicked \(targetName(target))", route: .events)
        case .rightClick(let target):
            if case .element(let id) = target, AXUIElementPerformAction(try element(id), "AXShowMenu" as CFString) == .success {
                return ComputerActionResult(succeeded: true, summary: "opened the menu on \(label(of: id))", route: .accessibility)
            }
            Self.postClick(at: try await point(for: target), button: .right, count: 1)
            return ComputerActionResult(succeeded: true, summary: "right-clicked \(targetName(target))", route: .events)
        case .typeText(let text, let into):
            if let into {
                let element = try element(into)
                if Self.isSecure(element) { throw Failure.secureField }
                AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
                try await Task.sleep(for: .milliseconds(60))
            }
            if focusedElementIsSecure() { throw Failure.secureField }
            try await Self.type(text)
            return ComputerActionResult(succeeded: true, summary: "typed \(text.count) character\(text.count == 1 ? "" : "s")", route: .events)
        case .setValue(let id, let text):
            let element = try element(id)
            if Self.isSecure(element) { throw Failure.secureField }
            var settable: DarwinBoolean = false
            guard AXUIElementIsAttributeSettable(element, "AXValue" as CFString, &settable) == .success, settable.boolValue,
                  AXUIElementSetAttributeValue(element, "AXValue" as CFString, text as CFString) == .success else {
                return .failed("couldn't fill \(label(of: id))", "This field can't be filled directly; type into it instead.")
            }
            return ComputerActionResult(succeeded: true, summary: "filled \(label(of: id))", route: .accessibility)
        case .key(let text):
            let combo = try KeyCombo.parse(text)
            Self.postKey(combo)
            return ComputerActionResult(succeeded: true, summary: "pressed \(combo.text)", route: .events)
        case .scroll(let dx, let dy, let point):
            try await Self.scroll(dx: dx, dy: dy, at: point)
            let direction = abs(dy) >= abs(dx) ? (dy > 0 ? "down" : "up") : (dx > 0 ? "right" : "left")
            return ComputerActionResult(succeeded: true, summary: "scrolled \(direction)", route: .events)
        case .scrollTo(let id):
            guard AXUIElementPerformAction(try element(id), "AXScrollToVisible" as CFString) == .success else {
                return .failed("couldn't scroll to \(label(of: id))", "Scroll instead.")
            }
            return ComputerActionResult(succeeded: true, summary: "scrolled to \(label(of: id))", route: .accessibility)
        case .drag(let from, let to):
            try await Self.drag(from: from, to: to)
            return ComputerActionResult(succeeded: true, summary: "dragged", route: .events)
        case .waitFor(let condition, let timeout):
            try await waitFor(condition, timeout: timeout)
            return ComputerActionResult(succeeded: true, summary: "waited for \(condition)", route: .none)
        case .readScreen:
            let summary = try await readScreen()
            return ComputerActionResult(succeeded: true, summary: "read \(summary.appName)", detail: summary.text, route: .none)
        case .openApp, .quitApp, .focusApp, .openURL, .system, .pause:
            return .failed("\(action.name) runs in ComputerSession")
        }
    }

    func element(_ id: String) throws -> AXUIElement {
        guard let element = elementsByID[id] else { throw Failure.unknownElement(id) }
        return element
    }

    func label(of id: String) -> String {
        let label = lastSummary?.elements.first { $0.id == id }?.label ?? ""
        return label.isEmpty ? id : "\u{201C}\(label)\u{201D}"
    }

    func targetName(_ target: ActionTarget) -> String {
        switch target {
        case .element(let id): label(of: id)
        case .point(_, let label?): "\u{201C}\(label)\u{201D}"
        case .point(let point, nil): "at \(Int(point.x)),\(Int(point.y))"
        }
    }

    /// An element's centre, or a point snapped onto the control its label names.
    func point(for target: ActionTarget) async throws -> CGPoint {
        switch target {
        case .element(let id):
            if let mark = markFrames[id] { return CGPoint(x: mark.midX, y: mark.midY) }
            guard let frame = Self.frame(try element(id)) else { throw Failure.unknownElement(id) }
            return CGPoint(x: frame.midX, y: frame.midY)
        case .point(let point, let label?):
            guard let app = targetApplication() else { return point }
            let candidates = AccessibilityElementLocator.candidates(in: PointSnapper.accessibilitySearchRect(around: point),
                                                                    processID: app.processIdentifier, hitTestPoint: point)
            return PointSnapper.snap(rawPoint: point, label: label, candidates: candidates).snappedPoint
        case .point(let point, nil):
            return point
        }
    }

    // MARK: - Waiting

    func waitFor(_ condition: WaitCondition, timeout: Double) async throws {
        let deadline = ContinuousClock.now + .milliseconds(Int(max(0.1, min(timeout, 60)) * 1000))
        while ContinuousClock.now < deadline {
            if try await isMet(condition) { return }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw Failure.timedOut(condition.description)
    }

    private func isMet(_ condition: WaitCondition) async throws -> Bool {
        switch condition {
        case .appFrontmost(let name):
            // In the background the app never comes to the front: "running" is enough.
            guard let app = isBackground ? targetApplication() : Self.frontApplication() else { return false }
            let query = name.lowercased()
            return app.localizedName?.lowercased() == query || app.bundleIdentifier?.lowercased() == query
        case .windowTitled(let title):
            let summary = try await readScreen(includeText: false, maximumElements: 1)
            return summary.windowTitle?.localizedCaseInsensitiveContains(title) ?? false
        case .elementExists(let label):
            return !(try await readScreen(includeText: false).elements(matching: label).isEmpty)
        case .elementEnabled(let label):
            return try await readScreen(includeText: false).elements(matching: label).contains(where: \.isEnabled)
        }
    }

    // MARK: - Accessibility helpers

    static func frontApplication() -> NSRunningApplication? {
        // Never act on Luno itself: if Luno's own panel is in front, act on
        // the app the user was in (the frontmost regular app that isn't Luno).
        let front = NSWorkspace.shared.frontmostApplication
        guard front?.bundleIdentifier == "in.luno.app" else { return front }
        return NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.bundleIdentifier != "in.luno.app" && $0.ownsMenuBar
        } ?? front
    }

    static func press(_ element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let actions = names as? [String], actions.contains("AXPress") else { return false }
        return AXUIElementPerformAction(element, "AXPress" as CFString) == .success
    }

    static func isSecure(_ element: AXUIElement) -> Bool {
        string(element, "AXRole") == "AXSecureTextField" || string(element, "AXSubrole") == "AXSecureTextField"
    }

    private func focusedElementIsSecure() -> Bool {
        guard let app = targetApplication() else { return false }
        let application = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.2)
        return Self.element(application, "AXFocusedUIElement").map(Self.isSecure) ?? false
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let value,
              let element = axElement(value) else { return nil }
        return element
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success, let array = value as? [AnyObject] else { return [] }
        return array.compactMap(axElement)
    }

    /// A CF object that is an AXUIElement, checked by type id instead of a forced cast.
    static func axElement(_ object: AnyObject) -> AXUIElement? {
        guard CFGetTypeID(object) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(object, to: AXUIElement.self)
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXPosition" as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, "AXSize" as CFString, &size) == .success,
              let point = position.flatMap({ axValue($0, CGPoint.self, .cgPoint) }),
              let extent = size.flatMap({ axValue($0, CGSize.self, .cgSize) }) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    static func axValue<Value>(_ object: AnyObject, _: Value.Type, _ type: AXValueType) -> Value? {
        guard CFGetTypeID(object) == AXValueGetTypeID() else { return nil }
        // The type id was checked, so this can't fail (and never traps).
        let value = unsafeDowncast(object, to: AXValue.self)
        guard AXValueGetType(value) == type else { return nil }
        return withUnsafeTemporaryAllocation(of: Value.self, capacity: 1) { buffer in
            guard let base = buffer.baseAddress, AXValueGetValue(value, type, base) else { return nil }
            return base.pointee
        }
    }

    // MARK: - Synthetic input

    enum MouseButton { case left, right }

    private static func post(_ event: CGEvent?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        event.post(tap: .cghidEventTap)
    }

    static var source: CGEventSource? { CGEventSource(stateID: .hidSystemState) }

    static func postClick(at point: CGPoint, button: MouseButton, count: Int) {
        let (down, up, mouseButton): (CGEventType, CGEventType, CGMouseButton) =
            button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: mouseButton))
        usleep(30_000)
        for clickNumber in 1...max(1, count) {
            let downEvent = CGEvent(mouseEventSource: source, mouseType: down, mouseCursorPosition: point, mouseButton: mouseButton)
            downEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            post(downEvent)
            usleep(15_000)
            let upEvent = CGEvent(mouseEventSource: source, mouseType: up, mouseCursorPosition: point, mouseButton: mouseButton)
            upEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            post(upEvent)
            usleep(40_000)
        }
    }

    static func postKey(_ combo: KeyCombo) {
        let down = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: true)
        down?.flags = combo.flags
        post(down)
        usleep(12_000)
        let up = CGEvent(keyboardEventSource: source, virtualKey: combo.keyCode, keyDown: false)
        up?.flags = combo.flags
        post(up)
        usleep(12_000)
    }

    /// Types any Unicode text (Devanagari, emoji) independent of the keyboard
    /// layout: each event carries its characters. Newlines and tabs are keys.
    static func type(_ text: String) async throws {
        var chunk = ""
        func flush() {
            guard !chunk.isEmpty else { return }
            let units = Array(chunk.utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: keyDown)
                event?.flags = []
                units.withUnsafeBufferPointer { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                post(event)
            }
            chunk = ""
        }
        for character in text {
            try Task.checkCancellation()
            if character == "\n" || character == "\r\n" {
                flush(); postKey(KeyCombo(keyCode: 36, flags: [], text: "enter"))
            } else if character == "\t" {
                flush(); postKey(KeyCombo(keyCode: 48, flags: [], text: "tab"))
            } else {
                // A grapheme (conjuncts like "क्ष" included) is never split between events.
                if chunk.utf16.count + String(character).utf16.count > 16 { flush(); try await Task.sleep(for: .milliseconds(6)) }
                chunk.append(character)
            }
        }
        flush()
    }

    static func scroll(dx: CGFloat, dy: CGFloat, at point: CGPoint?) async throws {
        if let point {
            post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
            try await Task.sleep(for: .milliseconds(30))
        }
        // Smooth: many small pixel steps instead of one jump.
        let steps = max(1, Int(max(abs(dx), abs(dy)) / 40))
        for _ in 0..<steps {
            try Task.checkCancellation()
            let event = CGEvent(scrollWheelEvent2Source: source, units: .pixel, wheelCount: 2,
                                wheel1: Int32(-dy / CGFloat(steps)), wheel2: Int32(-dx / CGFloat(steps)), wheel3: 0)
            post(event)
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    static func drag(from: CGPoint, to: CGPoint) async throws {
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: from, mouseButton: .left))
        try await Task.sleep(for: .milliseconds(40))
        post(CGEvent(mouseEventSource: source, mouseType: .leftMouseDown, mouseCursorPosition: from, mouseButton: .left))
        try await Task.sleep(for: .milliseconds(60))
        let steps = 24
        for step in 1...steps {
            let progress = CGFloat(step) / CGFloat(steps)
            let point = CGPoint(x: from.x + (to.x - from.x) * progress, y: from.y + (to.y - from.y) * progress)
            post(CGEvent(mouseEventSource: source, mouseType: .leftMouseDragged, mouseCursorPosition: point, mouseButton: .left))
            try await Task.sleep(for: .milliseconds(12))
        }
        post(CGEvent(mouseEventSource: source, mouseType: .leftMouseUp, mouseCursorPosition: to, mouseButton: .left))
    }

    // MARK: - OCR

    /// Text in the given app's window (ScreenCaptureKit, then Vision), with
    /// credential-looking text redacted.
    static func recognizeText(inWindowOf processID: pid_t, frame: CGRect, onScreenOnly: Bool = true) async throws -> [String] {
        try await recognizeTextLines(inWindowOf: processID, frame: frame, onScreenOnly: onScreenOnly).map(\.text)
    }

    /// Each recognized line with its frame in global coordinates (top-left origin), for set-of-marks.
    static func recognizeTextLines(inWindowOf processID: pid_t, frame: CGRect, onScreenOnly: Bool = true) async throws -> [(text: String, frame: CGRect)] {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: onScreenOnly)
        guard let window = content.windows.first(where: {
            $0.owningApplication?.processID == processID && $0.windowLayer == 0 && abs($0.frame.minX - frame.minX) < 4 && abs($0.frame.width - frame.width) < 4
        }) ?? content.windows.first(where: { $0.owningApplication?.processID == processID && $0.windowLayer == 0 && $0.isOnScreen }) else { return [] }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.automaticallyDetectsLanguage = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        let windowFrame = window.frame
        return (request.results ?? []).compactMap { observation -> (text: String, frame: CGRect)? in
            guard let text = observation.topCandidates(1).first?.string else { return nil }
            let redacted = SensitiveText.redacted(text)
            guard !redacted.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
            // Vision's box is normalized with its origin bottom left.
            let box = observation.boundingBox
            let global = CGRect(x: windowFrame.minX + box.minX * windowFrame.width, y: windowFrame.minY + (1 - box.maxY) * windowFrame.height,
                                width: box.width * windowFrame.width, height: box.height * windowFrame.height)
            return (redacted, global)
        }
    }
}
