import CoreGraphics
import Foundation

/// One mark the brain draws on screen, in the labelled JPEG's pixels.
///
///   [DRAW:<shape>:screenN:x1,y1:x2,y2|options]   arrow, curve, double, circle, box, underline, highlight, bracket
///   [DRAW:label:screenN:x,y:text|to=x2,y2]       a label, with an optional pointer line
///   [DRAW:badge:screenN:x,y:3]                   a numbered step badge
///   [DRAW:pulse:screenN:x,y]                     a spot that blinks twice
///   [DRAW:path:screenN:x,y;x,y;x,y]              freehand
///
/// Options, after "|": color=yellow|pink|cyan|green|red, bend=-1…1 (curves),
/// thick, dashed, for=what it marks (used to ground it precisely).
/// Drawing needs no UI element: any pixel of any screen.
struct DrawingInstruction: Equatable {
    enum Kind: String, CaseIterable { case arrow, curve, double, circle, box, underline, highlight, bracket, path, label, badge, pulse }
    enum Ink: String, CaseIterable { case yellow, pink, cyan, green, red }

    let kind: Kind
    let screenNumber: Int
    var start: CGPoint
    var end: CGPoint
    let label: String?
    /// Freehand points (path), JPEG pixels.
    var points: [CGPoint] = []
    var ink: Ink?
    var thick = false
    var dashed = false
    /// How far a curve bows, as a fraction of its length (negative: the other side).
    var bend: CGFloat = 0.35
    /// What the mark is for ("nitro group N+"): grounds it on the image.
    var target: String?
    /// A label's pointer line ends here.
    var pointer: CGPoint?
    /// Teaching mode: the sentence this mark belongs to.
    var step = 0

    init(kind: Kind, screenNumber: Int, start: CGPoint, end: CGPoint, label: String? = nil) {
        self.kind = kind
        self.screenNumber = screenNumber
        self.start = start
        self.end = end
        self.label = label
    }

    private static func pixel(_ pair: Substring) -> CGPoint? {
        let values = pair.split(separator: ",", omittingEmptySubsequences: false)
        guard values.count == 2, let horizontal = Int(values[0].trimmingCharacters(in: .whitespaces)),
              let vertical = Int(values[1].trimmingCharacters(in: .whitespaces)), horizontal >= 0, vertical >= 0 else { return nil }
        return CGPoint(x: horizontal, y: vertical)
    }

    init?(_ record: Substring) {
        // Options come after the first "|" (never inside coordinates).
        let parts = record.split(separator: "|", omittingEmptySubsequences: false)
        let main = parts[0]
        let fields = main.split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard fields.count >= 3, let kind = Kind(rawValue: String(fields[0]).lowercased()),
              fields[1].hasPrefix("screen"), let number = Int(fields[1].dropFirst(6)), number > 0 else { return nil }
        self.kind = kind
        screenNumber = number
        switch kind {
        case .path:
            let points = fields[2...].joined(separator: ":").split(separator: ";").compactMap { Self.pixel($0) }
            guard points.count >= 2, points.count <= 80 else { return nil }
            self.points = points
            start = points[0]
            end = points[points.count - 1]
            label = nil
        case .pulse:
            guard fields.count == 3, let point = Self.pixel(fields[2]) else { return nil }
            start = point
            end = point
            label = nil
        case .label, .badge:
            guard fields.count == 4, let point = Self.pixel(fields[2]) else { return nil }
            let text = fields[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let limit = kind == .badge ? 3 : 48
            guard !text.isEmpty, text.count <= limit, !text.contains(where: { $0.isNewline || $0 == "[" }) else { return nil }
            label = text
            start = point
            end = point
        default:
            guard fields.count == 4, let first = Self.pixel(fields[2]), let second = Self.pixel(fields[3]), first != second else { return nil }
            // Shapes drawn around an area need both a width and a height.
            if [.circle, .box, .highlight].contains(kind), first.x == second.x || first.y == second.y { return nil }
            start = first
            end = second
            label = nil
        }
        for option in parts.dropFirst() {
            let pair = option.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            switch pair[0].lowercased() {
            case "color", "colour": ink = pair.count == 2 ? Ink(rawValue: pair[1].lowercased()) : nil
            case "bend": if pair.count == 2, let value = Double(pair[1]) { bend = CGFloat(min(max(value, -1), 1)) }
            case "thick": thick = true
            case "dashed": dashed = true
            case "for": if pair.count == 2, !pair[1].isEmpty { target = String(pair[1].prefix(60)) }
            case "to": if pair.count == 2 { pointer = Self.pixel(Substring(pair[1])) }
            default: break
            }
        }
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
                } else if pending.utf8.count >= 900 {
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
