//
//  DiagramSpec.swift
//  Luno
//
//  Prompt 12H FIX 1: a diagram about a topic when nothing on screen can be
//  drawn on. The brain returns this JSON (boxes, arrows, labels and the
//  spoken steps that reveal them); Luno turns it into Mermaid and renders it
//  offline in a LunoDS-styled card. Sequence and timeline diagrams may come
//  as raw Mermaid instead, shown whole.
//

import Foundation

nonisolated struct DiagramSpec: Codable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable { case flowchart, mindmap, sequence, timeline }

    struct Node: Codable, Equatable, Sendable {
        var id: String
        var label: String
        /// 0…5: the LunoDS colour group (yellow, green, purple, pink, cyan, orange).
        var group: Int?
    }

    struct Edge: Codable, Equatable, Sendable {
        var from: String
        var to: String
        var label: String?
    }

    struct Step: Codable, Equatable, Sendable {
        /// One spoken sentence.
        var say: String
        /// Node ids that appear with it.
        var show: [String]
    }

    var title: String
    var kind: Kind
    /// "TD" (top-down) or "LR".
    var direction: String?
    var nodes: [Node]
    var edges: [Edge]
    var steps: [Step]
    /// The card's Markdown details under the diagram.
    var details: String?
    /// Raw Mermaid for sequence and timeline diagrams.
    var mermaid: String?

    static let maximumNodes = 24
    /// lunoYellow, researchGreen, browserPurple, writerPink, coderCyan, workflowOrange.
    static let groupFills = ["#FFD22E", "#5BF29B", "#C9A8FF", "#FF8CC6", "#7DE9FA", "#FFAA66"]

    /// Box ids in the order a mind map draws them (depth first), for revealing them one by one.
    var drawingOrder: [String] {
        guard kind == .mindmap, let root = nodes.first else { return nodes.map(\.id) }
        var children: [String: [String]] = [:]
        var placed: Set<String> = [root.id]
        for edge in edges where !placed.contains(edge.to) { children[edge.from, default: []].append(edge.to); placed.insert(edge.to) }
        var order: [String] = []
        func visit(_ id: String) { order.append(id); for child in children[id] ?? [] { visit(child) } }
        visit(root.id)
        order += nodes.dropFirst().map(\.id).filter { !placed.contains($0) }
        return order
    }

    // MARK: Parsing

    /// The first JSON object in a reply, validated and repaired: ids made safe,
    /// arrows to unknown boxes dropped, every box shown in some step.
    static func parse(_ reply: String) -> DiagramSpec? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
              let data = String(reply[start...end]).data(using: .utf8),
              var spec = try? JSONDecoder().decode(DiagramSpec.self, from: data) else { return nil }
        spec.repair()
        guard spec.mermaid != nil || !spec.nodes.isEmpty else { return nil }
        return spec
    }

    static func safeID(_ id: String) -> String {
        let cleaned = id.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(String.init).joined()
        return cleaned.isEmpty ? "n" : (cleaned.first?.isNumber == true ? "n" + cleaned : cleaned)
    }

    mutating func repair() {
        var renamed: [String: String] = [:]
        var seen: Set<String> = []
        nodes = Array(nodes.prefix(Self.maximumNodes)).compactMap { node in
            var id = Self.safeID(node.id)
            while seen.contains(id) { id += "x" }
            seen.insert(id)
            renamed[node.id] = id
            let label = node.label.trimmingCharacters(in: .whitespacesAndNewlines)
            return label.isEmpty ? nil : Node(id: id, label: String(label.prefix(60)), group: node.group.map { min(max($0, 0), 5) })
        }
        let known = Set(nodes.map(\.id))
        edges = edges.compactMap { edge in
            guard let from = renamed[edge.from], let to = renamed[edge.to], known.contains(from), known.contains(to), from != to else { return nil }
            return Edge(from: from, to: to, label: edge.label.map { String($0.prefix(30)) }.flatMap { $0.isEmpty ? nil : $0 })
        }
        steps = steps.compactMap { step in
            let say = step.say.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !say.isEmpty else { return nil }
            return Step(say: say, show: step.show.compactMap { renamed[$0] }.filter(known.contains))
        }
        // Boxes no step mentions appear with the last step (or a closing one).
        let shown = Set(steps.flatMap(\.show))
        let leftover = nodes.map(\.id).filter { !shown.contains($0) }
        if !leftover.isEmpty {
            if steps.isEmpty { steps = [Step(say: title, show: leftover)] } else { steps[steps.count - 1].show += leftover }
        }
        if direction != "LR" { direction = "TD" }
        if let mermaid, mermaid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { self.mermaid = nil }
    }

    // MARK: Mermaid

    static func escaped(_ label: String) -> String {
        label.replacingOccurrences(of: "\"", with: "'").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "<", with: "‹").replacingOccurrences(of: ">", with: "›")
    }

    /// What Mermaid renders. Flowcharts and mind maps come from the boxes; the
    /// other kinds use the model's own Mermaid when it sent some.
    var mermaidSource: String {
        if kind == .sequence || kind == .timeline, let mermaid { return mermaid }
        if kind == .mindmap, let tree = mindmapSource { return tree }
        var lines = ["flowchart \(direction ?? "TD")"]
        for node in nodes {
            lines.append("    \(node.id)[\"\(Self.escaped(node.label))\"]:::g\(node.group ?? (nodes.firstIndex(of: node) ?? 0) % 6)")
        }
        for edge in edges {
            if let label = edge.label { lines.append("    \(edge.from) -->|\"\(Self.escaped(label))\"| \(edge.to)") }
            else { lines.append("    \(edge.from) --> \(edge.to)") }
        }
        // LunoDS fills, ink outlines.
        for (index, fill) in Self.groupFills.enumerated() {
            lines.append("    classDef g\(index) fill:\(fill),stroke:#121212,stroke-width:3px,color:#121212")
        }
        return lines.joined(separator: "\n")
    }

    /// A mind map needs a tree: the first box is the root, arrows give the children.
    private var mindmapSource: String? {
        guard let root = nodes.first else { return nil }
        var children: [String: [String]] = [:]
        var placed: Set<String> = [root.id]
        for edge in edges where !placed.contains(edge.to) {
            children[edge.from, default: []].append(edge.to)
            placed.insert(edge.to)
        }
        let labels = Dictionary(uniqueKeysWithValues: nodes.map { ($0.id, $0.label) })
        var lines = ["mindmap", "  \(root.id)((\"\(Self.escaped(root.label))\"))"]
        func add(_ id: String, depth: Int) {
            for child in children[id] ?? [] {
                lines.append(String(repeating: "  ", count: depth + 2) + "\(child)[\"\(Self.escaped(labels[child] ?? child))\"]")
                add(child, depth: depth + 1)
            }
        }
        add(root.id, depth: 0)
        // Boxes no arrow reaches hang off the root.
        for node in nodes.dropFirst() where !placed.contains(node.id) { lines.append("    \(node.id)[\"\(Self.escaped(node.label))\"]") }
        return lines.joined(separator: "\n")
    }

    /// Whether boxes can appear one by one (flowcharts and mind maps).
    var revealsStepByStep: Bool { kind == .flowchart || kind == .mindmap || mermaid == nil }

    /// Everything said, for the chat and the history.
    var spokenText: String { steps.map(\.say).joined(separator: " ") }

    // MARK: The brain's instructions

    static let instructions = """
    You make one clear diagram that explains a topic to a student, and the spoken walkthrough that goes with it.
    Reply with ONLY one JSON object, no Markdown fence, in this shape:
    {"title": "...", "kind": "flowchart" | "mindmap" | "sequence" | "timeline", "direction": "TD" | "LR",
     "nodes": [{"id": "studio", "label": "Roblox Studio", "group": 0}],
     "edges": [{"from": "studio", "to": "explorer", "label": "opens"}],
     "steps": [{"say": "One spoken sentence.", "show": ["studio"]}],
     "details": "Markdown with the facts behind each box (short bullets)",
     "mermaid": "only for sequence or timeline: valid Mermaid source"}
    Rules:
    - 5 to 14 boxes. Labels of 1 to 5 words. ids are short lowercase letters only.
    - group is 0-5 and colours related boxes alike (0 yellow, 1 green, 2 purple, 3 pink, 4 cyan, 5 orange).
    - 3 to 8 steps, in teaching order. Each "say" is ONE natural spoken sentence about the boxes it shows, under 30 words, no Markdown.
    - Every box appears in exactly one step's "show". A box's arrows appear once both ends are shown.
    - The topic is what the user asked about. "It", "this" or "that" in a follow-up means the topic of the conversation so far; stay on it.
    - Use "flowchart" for processes, architectures and how parts connect; "mindmap" for a topic's parts; "sequence" for messages between parties
      (still fill nodes and steps for the parties); "timeline" for dated events.
    - Speak in the user's language when the request isn't in English; ids stay English.
    """
}
