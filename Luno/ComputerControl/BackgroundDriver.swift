//
//  BackgroundDriver.swift
//  Luno
//
//  Drives one app's window in the background while the user keeps working:
//
//    1. Accessibility on the window, wherever it is: AXPress, AXConfirm,
//       AXFocused, inserting at the caret through AXSelectedText, AXValue,
//       AXSelectedTextRange (select all), AXScrollToVisible.
//    2. Events posted to that process only (CGEvent.postToPid) with the
//       target window in the event's window fields: the real cursor never
//       moves, focus never changes and nothing reaches the user's app.
//    3. Seeing: ScreenCaptureKit captures that one window, even behind others.
//
//  Never the clipboard and never the global event tap. Our own technique,
//  after reading how background computer-use drivers describe theirs.
//

import AppKit
import CoreGraphics
import ScreenCaptureKit

extension ComputerController {
    /// The window being driven: the one with the requested CG window id, else
    /// the app's focused or first window.
    func targetWindow(of application: AXUIElement) -> AXUIElement? {
        let windows = Self.elements(application, "AXWindows")
        if case .process(let pid, let windowID?) = target, let bounds = BackgroundWindows.bounds(of: windowID, pid: pid) {
            if let match = windows.first(where: { Self.frame($0).map { abs($0.minX - bounds.minX) < 3 && abs($0.minY - bounds.minY) < 3 && abs($0.width - bounds.width) < 3 } ?? false }) {
                return match
            }
        }
        return Self.element(application, "AXFocusedWindow") ?? Self.element(application, "AXMainWindow") ?? windows.first
    }

    private static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXSearchField", "AXComboBox"]

    func runInBackground(_ action: ComputerAction, pid: pid_t, windowID: CGWindowID?) async throws -> ComputerActionResult {
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.4)
        switch action {
        case .click(let target):
            if case .element(let id) = target, let mark = markFrames[id] {
                Self.postClick(at: CGPoint(x: mark.midX, y: mark.midY), button: .left, count: 1, pid: pid, windowID: windowID)
                return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: id))", route: .events)
            }
            if case .element(let id) = target {
                let element = try element(id)
                let role = Self.string(element, "AXRole") ?? ""
                if Self.textRoles.contains(role) {
                    // Clicking a text box means putting the caret in it.
                    if AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue) == .success {
                        return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: id))", route: .accessibility)
                    }
                }
                // Prompt 12K: options, checkboxes and tabs are checked after the click, with the next method when unchanged.
                if GroundedClick.isChecked(role: role) {
                    let point = try await point(for: target)
                    let name = label(of: id)
                    if let done = try await GroundedClick.click(element, label: name, methods: [
                        (.accessibility, { !self.clickPrefersEvents && (Self.perform("AXPress", on: element) || Self.perform("AXPick", on: element)) }),
                        (.click, { Self.postClick(at: point, button: .left, count: 1, pid: pid, windowID: windowID); return true }),
                        (.keyboard, {
                            AXUIElementSetAttributeValue(element, "AXFocused" as CFString, kCFBooleanTrue)
                            Self.postKey(try KeyCombo.parse("space"), pid: pid)
                            return true
                        }),
                    ]) {
                        return ComputerActionResult(succeeded: true, summary: "clicked \(name) (checked: it changed)",
                                                    route: done.method == .accessibility ? .accessibility : .events)
                    }
                    return .failed("clicked \(name) but it didn't change",
                                   "Accessibility, a real click and the keyboard all left it as it was. Scroll it into view, or pick its label or another element.")
                }
                for name in ["AXPress", "AXConfirm", "AXPick", "AXOpen"] where !clickPrefersEvents && Self.perform(name, on: element) {
                    return ComputerActionResult(succeeded: true, summary: "clicked \(label(of: id))", route: .accessibility)
                }
            }
            let point = try await point(for: target)
            Self.postClick(at: point, button: .left, count: 1, pid: pid, windowID: windowID)
            return ComputerActionResult(succeeded: true, summary: "clicked \(targetName(target))", route: .events)
        case .doubleClick(let target):
            if case .element(let id) = target, Self.perform("AXOpen", on: try element(id)) {
                return ComputerActionResult(succeeded: true, summary: "opened \(label(of: id))", route: .accessibility)
            }
            Self.postClick(at: try await point(for: target), button: .left, count: 2, pid: pid, windowID: windowID)
            return ComputerActionResult(succeeded: true, summary: "double-clicked \(targetName(target))", route: .events)
        case .rightClick(let target):
            if case .element(let id) = target, Self.perform("AXShowMenu", on: try element(id)) {
                return ComputerActionResult(succeeded: true, summary: "opened the menu on \(label(of: id))", route: .accessibility)
            }
            Self.postClick(at: try await point(for: target), button: .right, count: 1, pid: pid, windowID: windowID)
            return ComputerActionResult(succeeded: true, summary: "right-clicked \(targetName(target))", route: .events)
        case .typeText(let text, let into):
            let field = try into.map(element) ?? Self.element(application, "AXFocusedUIElement")
            guard let field else { return .failed("couldn't type", "Nothing in the app has the caret; click a text box first.") }
            if Self.isSecure(field) { throw Failure.secureField }
            if into != nil { AXUIElementSetAttributeValue(field, "AXFocused" as CFString, kCFBooleanTrue) }
            if Self.insert(text, into: field) {
                return ComputerActionResult(succeeded: true, summary: "typed \(text.count) character\(text.count == 1 ? "" : "s")", route: .accessibility)
            }
            try await Self.typeToProcess(text, pid: pid)
            return ComputerActionResult(succeeded: true, summary: "typed \(text.count) character\(text.count == 1 ? "" : "s")", route: .events)
        case .setValue(let id, let text):
            let element = try element(id)
            if Self.isSecure(element) { throw Failure.secureField }
            guard AXUIElementSetAttributeValue(element, "AXValue" as CFString, text as CFString) == .success else {
                return .failed("couldn't fill \(label(of: id))", "This field can't be filled directly; type into it instead.")
            }
            return ComputerActionResult(succeeded: true, summary: "filled \(label(of: id))", route: .accessibility)
        case .key(let text):
            let combo = try KeyCombo.parse(text)
            let focused = Self.element(application, "AXFocusedUIElement")
            if let focused, combo.text == "cmd+a", let value = Self.string(focused, "AXValue") {
                // Select all without the keyboard.
                var range = CFRange(location: 0, length: (value as NSString).length)
                if let axRange = AXValueCreate(.cfRange, &range),
                   AXUIElementSetAttributeValue(focused, "AXSelectedTextRange" as CFString, axRange) == .success {
                    return ComputerActionResult(succeeded: true, summary: "selected all", route: .accessibility)
                }
            }
            if let focused, combo.text == "enter" || combo.text == "return", Self.perform("AXConfirm", on: focused) {
                return ComputerActionResult(succeeded: true, summary: "pressed enter", route: .accessibility)
            }
            Self.postKey(combo, pid: pid)
            return ComputerActionResult(succeeded: true, summary: "pressed \(combo.text)", route: .events)
        case .scroll(let dx, let dy, let point):
            let location = point ?? BackgroundWindows.bounds(of: windowID ?? 0, pid: pid).map { CGPoint(x: $0.midX, y: $0.midY) } ?? .zero
            try await Self.scroll(dx: dx, dy: dy, at: location, pid: pid, windowID: windowID)
            let direction = abs(dy) >= abs(dx) ? (dy > 0 ? "down" : "up") : (dx > 0 ? "right" : "left")
            return ComputerActionResult(succeeded: true, summary: "scrolled \(direction)", route: .events)
        case .scrollTo(let id):
            guard Self.perform("AXScrollToVisible", on: try element(id)) else {
                return .failed("couldn't scroll to \(label(of: id))", "Scroll instead.")
            }
            return ComputerActionResult(succeeded: true, summary: "scrolled to \(label(of: id))", route: .accessibility)
        case .drag:
            throw Failure.needsBorrow("Dragging")
        case .waitFor(let condition, let timeout):
            try await waitFor(condition, timeout: timeout)
            return ComputerActionResult(succeeded: true, summary: "waited for \(condition)", route: .none)
        case .readScreen:
            let summary = try await readScreen()
            return ComputerActionResult(succeeded: true, summary: "read \(summary.appName)", detail: summary.text, route: .none)
        case .openApp, .quitApp, .focusApp, .openURL, .system, .pause:
            return .failed("\(action.name) runs in the surface")
        }
    }

    static func perform(_ name: String, on element: AXUIElement) -> Bool {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success, let actions = names as? [String], actions.contains(name) else { return false }
        return AXUIElementPerformAction(element, name as CFString) == .success
    }

    /// Inserts at the caret like typing (replacing any selection), then checks it landed.
    static func insert(_ text: String, into field: AXUIElement) -> Bool {
        let before = string(field, "AXValue") ?? ""
        var settable: DarwinBoolean = false
        if AXUIElementIsAttributeSettable(field, "AXSelectedText" as CFString, &settable) == .success, settable.boolValue,
           AXUIElementSetAttributeValue(field, "AXSelectedText" as CFString, text as CFString) == .success,
           (string(field, "AXValue") ?? "").contains(text) || (string(field, "AXValue") ?? "") != before {
            return true
        }
        // Some fields only take a whole value: append to what's there.
        if AXUIElementIsAttributeSettable(field, "AXValue" as CFString, &settable) == .success, settable.boolValue,
           AXUIElementSetAttributeValue(field, "AXValue" as CFString, (before + text) as CFString) == .success,
           (string(field, "AXValue") ?? "").hasSuffix(text) {
            return true
        }
        return false
    }

    // MARK: Events to one process

    /// A private event source, so posted events never change the shared key or button state.
    static var processSource: CGEventSource? { CGEventSource(stateID: .privateState) }

    /// Posts to one process. AppKit routes a mouse event by the window number
    /// in the event record (field 51) and its window-relative location; without
    /// them an app that isn't in front drops the click. The location setter is
    /// looked up at run time, and the click is skipped (not misdelivered) if it's missing.
    static func postToProcess(_ event: CGEvent?, pid: pid_t, windowID: CGWindowID?) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: eventTag)
        if let windowID {
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
            if let windowNumberField { event.setIntegerValueField(windowNumberField, value: Int64(windowID)) }
            if let setWindowLocation, let bounds = BackgroundWindows.bounds(of: windowID, pid: pid) {
                setWindowLocation(event, CGPoint(x: event.location.x - bounds.minX, y: event.location.y - bounds.minY))
            }
        }
        event.postToPid(pid)
    }

    /// The event record's window number (not in CGEventField's public cases).
    private static let windowNumberField = CGEventField(rawValue: 51)
    private typealias SetWindowLocation = @convention(c) (CGEvent, CGPoint) -> Void
    private static let setWindowLocation: SetWindowLocation? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") else { return nil }
        return unsafeBitCast(symbol, to: SetWindowLocation.self)
    }()

    static func postClick(at point: CGPoint, button: MouseButton, count: Int, pid: pid_t, windowID: CGWindowID?) {
        let (down, up, mouseButton): (CGEventType, CGEventType, CGMouseButton) =
            button == .left ? (.leftMouseDown, .leftMouseUp, .left) : (.rightMouseDown, .rightMouseUp, .right)
        for clickNumber in 1...max(1, count) {
            let downEvent = CGEvent(mouseEventSource: processSource, mouseType: down, mouseCursorPosition: point, mouseButton: mouseButton)
            downEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            postToProcess(downEvent, pid: pid, windowID: windowID)
            usleep(15_000)
            let upEvent = CGEvent(mouseEventSource: processSource, mouseType: up, mouseCursorPosition: point, mouseButton: mouseButton)
            upEvent?.setIntegerValueField(.mouseEventClickState, value: Int64(clickNumber))
            postToProcess(upEvent, pid: pid, windowID: windowID)
            usleep(40_000)
        }
    }

    static func postKey(_ combo: KeyCombo, pid: pid_t) {
        for keyDown in [true, false] {
            let event = CGEvent(keyboardEventSource: processSource, virtualKey: combo.keyCode, keyDown: keyDown)
            event?.flags = combo.flags
            postToProcess(event, pid: pid, windowID: nil)
            usleep(12_000)
        }
    }

    static func typeToProcess(_ text: String, pid: pid_t) async throws {
        for character in text {
            try Task.checkCancellation()
            if character == "\n" { postKey(KeyCombo(keyCode: 36, flags: [], text: "enter"), pid: pid); continue }
            let units = Array(String(character).utf16)
            for keyDown in [true, false] {
                let event = CGEvent(keyboardEventSource: processSource, virtualKey: 0, keyDown: keyDown)
                event?.flags = []
                units.withUnsafeBufferPointer { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                postToProcess(event, pid: pid, windowID: nil)
            }
            try await Task.sleep(for: .milliseconds(4))
        }
    }

    static func scroll(dx: CGFloat, dy: CGFloat, at point: CGPoint, pid: pid_t, windowID: CGWindowID?) async throws {
        let steps = max(1, Int(max(abs(dx), abs(dy)) / 40))
        for _ in 0..<steps {
            try Task.checkCancellation()
            let event = CGEvent(scrollWheelEvent2Source: processSource, units: .pixel, wheelCount: 2,
                                wheel1: Int32(-dy / CGFloat(steps)), wheel2: Int32(-dx / CGFloat(steps)), wheel3: 0)
            event?.location = point
            postToProcess(event, pid: pid, windowID: windowID)
            try await Task.sleep(for: .milliseconds(10))
        }
    }
}

/// Window lookups and single-window capture for background tasks.
@MainActor
enum BackgroundWindows {
    struct Window: Equatable, Sendable {
        let id: CGWindowID
        let pid: pid_t
        let title: String
        /// Global, top-left origin (CG and AX coordinates).
        let bounds: CGRect
        let isOnScreen: Bool
    }

    /// The app's normal windows, front to back.
    nonisolated static func windows(of pid: pid_t) -> [Window] {
        let list = (CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        return list.compactMap { info in
            guard (info[kCGWindowOwnerPID as String] as? Int).map(pid_t.init) == pid, (info[kCGWindowLayer as String] as? Int) == 0,
                  let number = info[kCGWindowNumber as String] as? Int,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary), bounds.width > 80, bounds.height > 60 else { return nil }
            return Window(id: CGWindowID(number), pid: pid, title: info[kCGWindowName as String] as? String ?? "",
                          bounds: bounds, isOnScreen: info[kCGWindowIsOnscreen as String] as? Bool ?? false)
        }
    }

    /// The window a person would call "the app's window": the one Accessibility
    /// reports as main or focused, else the first visible one. (Apps also own
    /// invisible helper windows and menu-bar strips.)
    nonisolated static func mainWindow(of pid: pid_t, titled title: String? = nil) -> Window? {
        let candidates = windows(of: pid)
        if let title, let match = candidates.first(where: { $0.title.localizedCaseInsensitiveContains(title) }) { return match }
        let application = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(application, 0.3)
        let axWindows = [ComputerController.element(application, "AXMainWindow"), ComputerController.element(application, "AXFocusedWindow")].compactMap { $0 }
            + ComputerController.elements(application, "AXWindows")
        for axWindow in axWindows {
            guard let frame = ComputerController.frame(axWindow) else { continue }
            if let match = candidates.first(where: { abs($0.bounds.minX - frame.minX) < 3 && abs($0.bounds.minY - frame.minY) < 3 && abs($0.bounds.width - frame.width) < 3 }) {
                return match
            }
        }
        return candidates.first(where: \.isOnScreen) ?? candidates.first
    }

    nonisolated static func bounds(of windowID: CGWindowID, pid: pid_t) -> CGRect? {
        windows(of: pid).first { $0.id == windowID }?.bounds
    }

    /// How much of the window the user can see (0 = hidden behind others or off screen).
    nonisolated static func visibleFraction(of windowID: CGWindowID) -> CGFloat {
        let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
        var above: [CGRect] = []
        for info in list {
            guard let number = info[kCGWindowNumber as String] as? Int,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: dictionary) else { continue }
            if CGWindowID(number) == windowID {
                guard bounds.width > 0, bounds.height > 0 else { return 0 }
                // Sample a grid: the share of points no window above covers.
                var visible = 0, total = 0
                for row in 0..<8 {
                    for column in 0..<8 {
                        let point = CGPoint(x: bounds.minX + bounds.width * (CGFloat(column) + 0.5) / 8, y: bounds.minY + bounds.height * (CGFloat(row) + 0.5) / 8)
                        total += 1
                        if !above.contains(where: { $0.contains(point) }) { visible += 1 }
                    }
                }
                return CGFloat(visible) / CGFloat(total)
            }
            // Only real windows count as covering (not menu bar items or Luno's own overlays).
            if (info[kCGWindowLayer as String] as? Int) == 0, (info[kCGWindowAlpha as String] as? Double ?? 1) > 0.1 { above.append(bounds) }
        }
        return 0
    }

    /// A small picture of one window for Luno's preview (never sent anywhere).
    static func thumbnail(windowID: CGWindowID, pid: pid_t, maxWidth: CGFloat = 520) async throws -> NSImage? {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else { return nil }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let shrink = min(1, maxWidth / max(window.frame.width, 1))
        configuration.width = max(1, Int(window.frame.width * shrink))
        configuration.height = max(1, Int(window.frame.height * shrink))
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }

    /// One window, even behind others, as a shielded capture the planner can use.
    static func capture(windowID: CGWindowID, pid: pid_t, label: String) async throws -> CompanionScreenCapture {
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == windowID }) else { throw BrainFailure("That window is gone.") }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        // Planner screenshots stay within 1280 px, like display captures.
        let shrink = min(1, 1280 / max(window.frame.width * scale, 1))
        configuration.width = max(1, Int(window.frame.width * scale * shrink))
        configuration.height = max(1, Int(window.frame.height * scale * shrink))
        configuration.showsCursor = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        let regions = await SecureFieldLocator.regions(in: [SecureFieldLocator.Window(pid: pid, frame: window.frame)])
        let frame = window.frame
        let protected = try await Task.detached(priority: .userInitiated) {
            try PrivacyShield.protect(image, display: frame, secureFields: regions)
        }.value
        let primaryHeight = NSScreen.screens.first?.frame.height ?? frame.maxY
        let appKitFrame = CGRect(x: frame.minX, y: primaryHeight - frame.maxY, width: frame.width, height: frame.height)
        return CompanionScreenCapture(protectedImage: protected, label: "screen1 · \(label) window · \(protected.width)×\(protected.height) pixels",
                                      isCursorScreen: false, displayWidthInPoints: Int(frame.width), displayHeightInPoints: Int(frame.height),
                                      displayFrame: appKitFrame, screenshotWidthInPixels: protected.width, screenshotHeightInPixels: protected.height)
    }
}
