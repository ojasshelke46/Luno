//
//  ExplainJSON.swift
//  Luno
//
//  Explain Mode (12L): the scene spec arrives as one JSON object streamed a
//  few characters at a time. `ExplainJSONStream` finds each top-level field
//  and each element of a top-level array the moment its closing bracket
//  arrives, so the window can show the title and build the first parts
//  while the model is still writing the rest. `JSONValue` is a lenient,
//  Sendable view of a parsed fragment: numbers given as strings and
//  trailing commas are accepted, because models write both.
//

import Foundation

nonisolated indirect enum JSONValue: Equatable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(any: Any) {
        switch any {
        case let number as NSNumber:
            // NSNumber also carries booleans; tell them apart by their type.
            if CFGetTypeID(number) == CFBooleanGetTypeID() { self = .bool(number.boolValue) } else { self = .number(number.doubleValue) }
        case let string as String: self = .string(string)
        case let array as [Any]: self = .array(array.map(JSONValue.init(any:)))
        case let dictionary as [String: Any]: self = .object(dictionary.mapValues(JSONValue.init(any:)))
        default: self = .null
        }
    }

    /// Parses one JSON value (object, array or scalar). Trailing commas are removed first.
    static func parse(_ text: String) -> JSONValue? {
        let cleaned = removingTrailingCommas(text)
        guard let data = cleaned.data(using: .utf8),
              let any = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { return nil }
        return JSONValue(any: any)
    }

    /// `[1, 2,]` → `[1, 2]`, outside strings only.
    static func removingTrailingCommas(_ text: String) -> String {
        var result = ""
        result.reserveCapacity(text.count)
        var inString = false
        var escaped = false
        var pendingComma = false
        var pendingWhitespace = ""
        for character in text {
            if inString {
                result.append(character)
                if escaped { escaped = false } else if character == "\\" { escaped = true } else if character == "\"" { inString = false }
                continue
            }
            if pendingComma {
                if character.isWhitespace { pendingWhitespace.append(character); continue }
                if character != "}" && character != "]" { result.append(",") }
                result += pendingWhitespace
                pendingComma = false
                pendingWhitespace = ""
            }
            if character == "," { pendingComma = true; continue }
            if character == "\"" { inString = true }
            result.append(character)
        }
        return result
    }

    subscript(key: String) -> JSONValue? {
        if case .object(let dictionary) = self { return dictionary[key] }
        return nil
    }

    var object: [String: JSONValue]? { if case .object(let value) = self { return value }; return nil }
    var array: [JSONValue]? { if case .array(let value) = self { return value }; return nil }

    var double: Double? {
        switch self {
        case .number(let value): return value.isFinite ? value : nil
        case .string(let text): return Double(text.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
        case .bool(let value): return value ? 1 : 0
        default: return nil
        }
    }

    var string: String? {
        switch self {
        case .string(let value): return value
        case .number(let value): return value == value.rounded() && abs(value) < 1e15 ? String(Int(value)) : String(value)
        case .bool(let value): return value ? "true" : "false"
        default: return nil
        }
    }

    var bool: Bool? {
        switch self {
        case .bool(let value): return value
        case .number(let value): return value != 0
        case .string(let text): return ["true", "yes", "1"].contains(text.lowercased())
        default: return nil
        }
    }

    /// A list of numbers, also from a single number.
    var doubles: [Double]? {
        if let array { let values = array.compactMap(\.double); return values.isEmpty ? nil : values }
        return double.map { [$0] }
    }

    var strings: [String]? {
        if let array { return array.compactMap(\.string) }
        return string.map { [$0] }
    }
}

/// Incremental scanner for one streamed JSON object.
/// Feed text as it arrives; each call returns what completed in that text.
nonisolated struct ExplainJSONStream: Sendable {
    enum Event: Equatable, Sendable {
        /// A top-level member whose value just closed.
        case field(key: String, value: JSONValue)
        /// One element of a top-level array member, as soon as it closes.
        case element(key: String, index: Int, value: JSONValue)
        /// The root object closed.
        case finished
    }

    private var buffer: [Character] = []
    private var position = 0
    private var started = false
    private var finished = false
    private var depth = 0
    private var inString = false
    private var escaped = false
    /// Top-level key being read, and the key whose value is being read.
    private var keyStart: Int?
    private var lastKey: String?
    private var currentKey: String?
    private var valueStart: Int?
    /// The current top-level value is an array: where its open element began, and how many closed.
    private var topValueIsArray = false
    private var elementStart: Int?
    private var elementIndex = 0
    /// Whether the next string at depth 1 is a key (true after `{` or `,`).
    private var expectingKey = false

    var isFinished: Bool { finished }

    mutating func feed(_ text: String) -> [Event] {
        buffer.append(contentsOf: text)
        var events: [Event] = []
        while position < buffer.count, !finished {
            let character = buffer[position]
            defer { position += 1 }
            if !started {
                // Prose or a ```json fence before the object is skipped.
                if character == "{" { started = true; depth = 1; expectingKey = true }
                continue
            }
            if inString {
                if escaped { escaped = false; continue }
                if character == "\\" { escaped = true; continue }
                if character == "\"" {
                    inString = false
                    if depth == 1, let start = keyStart {
                        lastKey = String(buffer[(start + 1)..<position])
                        keyStart = nil
                    }
                }
                continue
            }
            switch character {
            case "\"":
                inString = true
                if depth == 1 && expectingKey { keyStart = position; expectingKey = false }
                else { beginScalarIfNeeded() }
            case ":" where depth == 1:
                currentKey = lastKey
                valueStart = nil
            case "{", "[":
                if depth == 1 {
                    valueStart = position
                    topValueIsArray = character == "["
                    elementIndex = 0
                    elementStart = nil
                } else if depth == 2 && topValueIsArray {
                    elementStart = position
                }
                depth += 1
            case "}", "]":
                depth -= 1
                if depth == 0 {
                    closeTopValue(endingBefore: position, into: &events)
                    finished = true
                    events.append(.finished)
                } else if depth == 1 {
                    closeTopValue(endingAt: position, into: &events)
                } else if depth == 2 && topValueIsArray, let start = elementStart {
                    emitElement(from: start, through: position, into: &events)
                    elementStart = nil
                }
            case ",":
                if depth == 1 {
                    closeTopValue(endingBefore: position, into: &events)
                    expectingKey = true
                } else if depth == 2 && topValueIsArray, let start = elementStart {
                    // A scalar element (a number or string in a top-level array).
                    emitElement(from: start, through: position - 1, into: &events)
                    elementStart = nil
                }
            default:
                if !character.isWhitespace { beginScalarIfNeeded() }
            }
        }
        return events
    }

    /// A number, string, true/false/null starts a value at depth 1 or an element at depth 2.
    private mutating func beginScalarIfNeeded() {
        if depth == 1, currentKey != nil, valueStart == nil {
            valueStart = position
            topValueIsArray = false
        } else if depth == 2, topValueIsArray, elementStart == nil {
            elementStart = position
        }
    }

    private mutating func closeTopValue(endingAt end: Int, into events: inout [Event]) {
        emitField(through: end, into: &events)
    }

    private mutating func closeTopValue(endingBefore end: Int, into events: inout [Event]) {
        // A scalar element still open at the array's close (e.g. `["a", "b"]`) was handled at `]`.
        emitField(through: end - 1, into: &events)
    }

    private mutating func emitField(through end: Int, into events: inout [Event]) {
        guard let key = currentKey, let start = valueStart, end >= start else {
            currentKey = nil
            valueStart = nil
            return
        }
        // A last scalar element of an array closes with the array.
        if topValueIsArray, let elementStart, end - 1 >= elementStart {
            emitElement(from: elementStart, through: end - 1, into: &events)
        }
        let text = String(buffer[start...end]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let value = JSONValue.parse(text) { events.append(.field(key: key, value: value)) }
        currentKey = nil
        valueStart = nil
        elementStart = nil
        topValueIsArray = false
    }

    private mutating func emitElement(from start: Int, through end: Int, into events: inout [Event]) {
        guard let key = currentKey, end >= start else { return }
        let text = String(buffer[start...end]).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let value = JSONValue.parse(text) {
            events.append(.element(key: key, index: elementIndex, value: value))
            elementIndex += 1
        }
    }
}
