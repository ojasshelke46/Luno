import Foundation

struct ScreenPoint: Equatable {
    let x: Int
    let y: Int
    let label: String
    let screenNumber: Int
}

/// Only the leading control record is buffered. Once its closing bracket
/// arrives the cursor can move, even if the answer hasn't started yet.
struct PointingStreamParser {
    private var header = ""
    private(set) var receivedHeader = false

    mutating func append(_ delta: String) throws -> (point: ScreenPoint?, speech: String) {
        guard !receivedHeader else { return (nil, delta) }
        header += delta
        let prefix = header.drop(while: \.isWhitespace)
        guard let close = prefix.firstIndex(of: "]") else {
            guard header.utf8.count <= 256, "[POINT:".hasPrefix(prefix) || prefix.hasPrefix("[POINT:") else {
                throw BrainFailure("Invalid pointing header")
            }
            return (nil, "")
        }
        let tag = prefix[...close]
        guard tag.utf8.count <= 256, tag.hasPrefix("[POINT:") else { throw BrainFailure("Invalid pointing header") }
        let point: ScreenPoint?
        if tag == "[POINT:none]" {
            point = nil
        } else {
            let fields = tag.dropFirst(7).dropLast().split(separator: ":", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[2].hasPrefix("screen"),
                  let screenNumber = Int(fields[2].dropFirst(6)), screenNumber > 0 else {
                throw BrainFailure("Invalid screen in pointing header")
            }
            let coords = fields[0].split(separator: ",", omittingEmptySubsequences: false)
            let label = fields[1].trimmingCharacters(in: .whitespacesAndNewlines)
            guard coords.count == 2, let x = Int(coords[0]), let y = Int(coords[1]), x >= 0, y >= 0,
                  !label.isEmpty, !label.contains(where: \.isNewline) else { throw BrainFailure("Invalid pointing target") }
            point = ScreenPoint(x: x, y: y, label: label, screenNumber: screenNumber)
        }
        let speech = String(prefix[prefix.index(after: close)...])
        receivedHeader = true
        header = ""
        return (point, speech)
    }
}
