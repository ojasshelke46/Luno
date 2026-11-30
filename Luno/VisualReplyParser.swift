import CoreGraphics
import Foundation

struct DrawingInstruction: Equatable {
    enum Kind: String { case arrow, circle, box, highlight, label }

    let kind: Kind
    let screenNumber: Int
    let start: CGPoint
    let end: CGPoint
    let label: String?

    init?(_ record: Substring) {
        let fields = record.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count == 4, let kind = Kind(rawValue: String(fields[0])),
              fields[1].hasPrefix("screen"), let number = Int(fields[1].dropFirst(6)), number > 0 else { return nil }
        func pixel(_ pair: Substring) -> CGPoint? {
            let values = pair.split(separator: ",", omittingEmptySubsequences: false)
            guard values.count == 2, let horizontal = Int(values[0]), let vertical = Int(values[1]),
                  horizontal >= 0, vertical >= 0 else { return nil }
            return CGPoint(x: horizontal, y: vertical)
        }
        guard let start = pixel(fields[2]) else { return nil }
        if kind == .label {
            let text = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 48, !text.contains(where: { $0.isNewline || $0 == "[" }) else { return nil }
            label = text
            end = start
        } else {
            guard let finish = pixel(fields[3]), start != finish,
                  kind == .arrow || (start.x != finish.x && start.y != finish.y) else { return nil }
            end = finish
            label = nil
        }
        self.kind = kind
        self.start = start
        screenNumber = number
    }
}

/// A cheap action the voice lane can ask for: `[DO:open_url:https://…]`.
nonisolated struct QuickAction: Equatable, Sendable {
    enum Kind: String, Sendable { case openURL = "open_url", openApp = "open_app", system, search }
    let kind: Kind
    let value: String

    init(kind: Kind, value: String) {
        self.kind = kind
        self.value = value
    }

    init?(_ record: Substring) {
        let fields = record.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
        guard fields.count == 2, let kind = Kind(rawValue: String(fields[0])) else { return nil }
        let value = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, value.count <= 300 else { return nil }
        if kind == .openURL {
            guard let url = URL(string: value), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        }
        self.kind = kind
        self.value = value
    }
}

/// Parses the stream after the mandatory POINT header. Only a possible control
/// prefix is held back, so ordinary prose still reaches speech immediately.
struct VisualReplyParser {
    struct Update {
        var speech = ""
        var drawings: [DrawingInstruction] = []
        var actions: [QuickAction] = []
    }

    private var pending = ""
    private var droppingOversizedRecord = false
    private var drawingCount = 0
    private var actionCount = 0
    private(set) var cardMarkdown: String?

    mutating func append(_ delta: String) -> Update {
        var update = Update()
        if cardMarkdown != nil {
            cardMarkdown?.append(delta)
            return update
        }
        for character in delta {
            if cardMarkdown != nil {
                cardMarkdown?.append(character)
            } else if droppingOversizedRecord {
                if character == "]" || character.isNewline { droppingOversizedRecord = false }
            } else if pending.hasPrefix("[DRAW:") || pending.hasPrefix("[DO:") {
                if character == "]" {
                    if pending.hasPrefix("[DO:") {
                        if actionCount < 4, let action = QuickAction(pending.dropFirst(4)) {
                            update.actions.append(action)
                            actionCount += 1
                        }
                    } else if drawingCount < 24, let drawing = DrawingInstruction(pending.dropFirst(6)) {
                        update.drawings.append(drawing)
                        drawingCount += 1
                    }
                    pending = ""
                } else if character == "[" {
                    pending = "["
                } else if character.isNewline {
                    pending = ""
                    update.speech.append(character)
                } else if pending.utf8.count >= 256 {
                    pending = ""
                    droppingOversizedRecord = true
                } else {
                    pending.append(character)
                }
            } else if character == "[" {
                update.speech += pending
                pending = "["
            } else if !pending.isEmpty {
                pending.append(character)
                if pending == "[CARD]" {
                    cardMarkdown = ""
                    pending = ""
                } else if !"[DRAW:".hasPrefix(pending) && !"[CARD]".hasPrefix(pending) && !"[DO:".hasPrefix(pending) {
                    update.speech += pending
                    pending = ""
                }
            } else {
                update.speech.append(character)
            }
        }
        return update
    }

    mutating func finish() -> String {
        defer { pending = "" }
        if pending.hasPrefix("[DRAW:") || pending.hasPrefix("[DO:") { return "" }
        if pending.count > 1 && ("[DRAW:".hasPrefix(pending) || "[CARD]".hasPrefix(pending) || "[DO:".hasPrefix(pending)) { return "" }
        return pending
    }
}
