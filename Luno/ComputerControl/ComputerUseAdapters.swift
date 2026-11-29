//
//  ComputerUseAdapters.swift
//  Luno
//
//  Providers with a native computer-use tool describe actions their own
//  way. These adapters turn them into Luno's `ComputerAction`s, so the same
//  executor, safety checks and kill switch apply whichever brain decides.
//   - Claude's computer tool: pixel coordinates in the screenshot it was
//     given, xdotool-style key names.
//   - Gemini's computer-use model: coordinates normalised to 0–999.
//  The JSON planner works with every provider today; these are used once
//  the Worker forwards tool definitions (it pins models and strips tools).
//

import CoreGraphics
import Foundation

nonisolated enum ComputerUseAdapterError: Error, Equatable {
    case unsupported(String)
    case missing(String)
}

nonisolated enum ClaudeComputerToolAdapter {
    /// xdotool names Claude uses → Luno's key names.
    static let keyNames: [String: String] = [
        "return": "enter", "enter": "enter", "kp_enter": "enter", "escape": "escape", "esc": "escape", "tab": "tab",
        "backspace": "delete", "delete": "forwarddelete", "space": "space", "up": "up", "down": "down", "left": "left", "right": "right",
        "page_up": "pageup", "page_down": "pagedown", "prior": "pageup", "next": "pagedown", "home": "home", "end": "end",
        "super": "cmd", "cmd": "cmd", "command": "cmd", "meta": "cmd", "ctrl": "ctrl", "control": "ctrl", "alt": "option",
        "option": "option", "shift": "shift", "fn": "fn",
    ]

    /// "ctrl+Return", "super+shift+s" → "ctrl+enter", "cmd+shift+s".
    static func keyCombo(_ xdotool: String) -> String {
        xdotool.split(separator: "+").map { part in
            let lower = part.lowercased()
            return keyNames[lower] ?? lower
        }.joined(separator: "+")
    }

    /// One `tool_use` input → actions (most map one to one; `screenshot`
    /// needs none, since every step sends a fresh one).
    static func actions(for input: [String: Any], capture: CaptureGeometry, primaryHeight: CGFloat) throws -> [ComputerAction] {
        guard let action = input["action"] as? String else { throw ComputerUseAdapterError.missing("action") }
        func point(_ key: String = "coordinate") throws -> CGPoint {
            guard let pair = input[key] as? [Any], pair.count == 2,
                  let x = (pair[0] as? NSNumber)?.doubleValue, let y = (pair[1] as? NSNumber)?.doubleValue else {
                throw ComputerUseAdapterError.missing(key)
            }
            return capture.globalPoint(forPixel: CGPoint(x: x, y: y), primaryHeight: primaryHeight)
        }
        switch action {
        case "left_click": return [.click(.point(try point(), label: nil))]
        case "double_click": return [.doubleClick(.point(try point(), label: nil))]
        case "right_click": return [.rightClick(.point(try point(), label: nil))]
        case "left_click_drag": return [.drag(from: try point("start_coordinate"), to: try point())]
        case "type":
            guard let text = input["text"] as? String else { throw ComputerUseAdapterError.missing("text") }
            return [.typeText(text, into: nil)]
        case "key":
            guard let text = input["text"] as? String else { throw ComputerUseAdapterError.missing("text") }
            return [.key(keyCombo(text))]
        case "scroll":
            let amount = CGFloat((input["scroll_amount"] as? NSNumber)?.doubleValue ?? 3) * 100
            let at = input["coordinate"] != nil ? try point() : nil
            switch input["scroll_direction"] as? String {
            case "down": return [.scroll(dx: 0, dy: amount, at: at)]
            case "up": return [.scroll(dx: 0, dy: -amount, at: at)]
            case "right": return [.scroll(dx: amount, dy: 0, at: at)]
            case "left": return [.scroll(dx: -amount, dy: 0, at: at)]
            default: throw ComputerUseAdapterError.missing("scroll_direction")
            }
        case "screenshot", "cursor_position", "mouse_move": return []
        case "wait":
            return [.pause(seconds: (input["duration"] as? NSNumber)?.doubleValue ?? 1)]
        default: throw ComputerUseAdapterError.unsupported(action)
        }
    }
}

nonisolated enum GeminiComputerUseAdapter {
    /// Gemini's normalised 0–999 coordinates → a global point on the screen it saw.
    static func point(x: Double, y: Double, capture: CaptureGeometry, primaryHeight: CGFloat) -> CGPoint {
        let pixel = CGPoint(x: x / 1000 * capture.pixelSize.width, y: y / 1000 * capture.pixelSize.height)
        return capture.globalPoint(forPixel: pixel, primaryHeight: primaryHeight)
    }

    /// "Control+Shift+T" → "ctrl+shift+t".
    static func keyCombo(_ keys: String) -> String {
        ClaudeComputerToolAdapter.keyCombo(keys.replacingOccurrences(of: " ", with: ""))
    }

    /// One function call (name + args) → actions.
    static func actions(name: String, args: [String: Any], capture: CaptureGeometry, primaryHeight: CGFloat) throws -> [ComputerAction] {
        func value(_ key: String) -> Double? { (args[key] as? NSNumber)?.doubleValue }
        func at(_ xKey: String = "x", _ yKey: String = "y") throws -> CGPoint {
            guard let x = value(xKey), let y = value(yKey) else { throw ComputerUseAdapterError.missing("\(xKey),\(yKey)") }
            return point(x: x, y: y, capture: capture, primaryHeight: primaryHeight)
        }
        switch name {
        case "click_at": return [.click(.point(try at(), label: nil))]
        case "hover_at": return []
        case "type_text_at":
            guard let text = args["text"] as? String else { throw ComputerUseAdapterError.missing("text") }
            var actions: [ComputerAction] = [.click(.point(try at(), label: nil))]
            if args["clear_before_typing"] as? Bool ?? true { actions.append(.key("cmd+a")) }
            actions.append(.typeText(text, into: nil))
            if args["press_enter"] as? Bool ?? false { actions.append(.key("enter")) }
            return actions
        case "key_combination":
            guard let keys = args["keys"] as? String else { throw ComputerUseAdapterError.missing("keys") }
            return [.key(keyCombo(keys))]
        case "scroll_document", "scroll_at":
            let magnitude = CGFloat(value("magnitude") ?? 800)
            let where_ = name == "scroll_at" ? try at() : nil
            switch args["direction"] as? String {
            case "down": return [.scroll(dx: 0, dy: magnitude, at: where_)]
            case "up": return [.scroll(dx: 0, dy: -magnitude, at: where_)]
            case "right": return [.scroll(dx: magnitude, dy: 0, at: where_)]
            case "left": return [.scroll(dx: -magnitude, dy: 0, at: where_)]
            default: throw ComputerUseAdapterError.missing("direction")
            }
        case "drag_and_drop": return [.drag(from: try at(), to: try at("destination_x", "destination_y"))]
        case "navigate":
            guard let url = args["url"] as? String else { throw ComputerUseAdapterError.missing("url") }
            return [.openURL(url)]
        case "search": return [.openURL("https://www.google.com")]
        case "go_back": return [.key("cmd+[")]
        case "go_forward": return [.key("cmd+]")]
        case "wait_5_seconds": return [.pause(seconds: 5)]
        case "open_web_browser": return [.openApp("Safari")]
        default: throw ComputerUseAdapterError.unsupported(name)
        }
    }
}
