//
//  SceneSpec.swift
//  Luno
//
//  Explain Mode (12L): the explainer the brain describes. Never code: a
//  scene of simple parts (primitives, lathed and extruded shapes, tubes,
//  blobs, arrays, 3D text) with materials, labels, flows, a camera and
//  beats, each beat a sentence to say and what happens while it's said.
//  Other visual types (2D diagram, math steps, chart, code trace,
//  timeline) carry their own content on the same beats.
//
//  Parsing is lenient and repairs as it goes; `SceneSpec.parse` never
//  throws. `validate()` says whether what is left can be shown.
//

import CoreGraphics
import Foundation

nonisolated struct SceneSpec: Equatable, Sendable {
    enum Visual: String, CaseIterable, Sendable {
        case model3d, diagram2d, math, chart, code, timeline
    }

    struct Vector3: Equatable, Sendable {
        var x: Double, y: Double, z: Double
        static let zero = Vector3(x: 0, y: 0, z: 0)
        static let one = Vector3(x: 1, y: 1, z: 1)
    }

    struct Transform: Equatable, Sendable {
        var position = Vector3.zero
        /// Degrees about x, y and z.
        var rotation = Vector3.zero
        var scale = Vector3.one
    }

    struct Material: Equatable, Sendable {
        enum Finish: String, CaseIterable, Sendable { case clay, glossy, metal, glass, glow }
        /// "#RRGGBB".
        var color: String
        var finish: Finish = .clay
        var opacity: Double = 1
        /// Diagonal hatching, for cut faces and hidden parts.
        var hatch = false
    }

    enum Geometry: Equatable, Sendable {
        case box(size: Vector3, chamfer: Double)
        case sphere(radius: Double)
        case cylinder(radius: Double, height: Double)
        case cone(topRadius: Double, bottomRadius: Double, height: Double)
        case torus(ringRadius: Double, pipeRadius: Double)
        case capsule(radius: Double, height: Double)
        case plane(width: Double, height: Double)
        /// A profile of (radius, y) points swept about the y axis by `sweepAngle` degrees.
        case lathe(profile: [CGPoint], sweepAngle: Double)
        /// A closed 2D outline in x/y, pushed out along z.
        case extrude(shape: [CGPoint], depth: Double, bevel: Double)
        /// A tube through points (a smooth spline).
        case tube(points: [Vector3], radius: Double, closed: Bool)
        /// Overlapping spheres (x, y, z, radius) melted into one soft shape.
        case blob(spheres: [[Double]])
        /// `count` copies of another part, around the y axis or along a step.
        case array(of: String, count: Int, radial: Bool, radius: Double, step: Vector3)
        case text3d(text: String, size: Double, depth: Double)

        var kind: String {
            switch self {
            case .box: "box"
            case .sphere: "sphere"
            case .cylinder: "cylinder"
            case .cone: "cone"
            case .torus: "torus"
            case .capsule: "capsule"
            case .plane: "plane"
            case .lathe: "lathe"
            case .extrude: "extrude"
            case .tube: "tube"
            case .blob: "blob"
            case .array: "array"
            case .text3d: "text3d"
            }
        }
    }

    struct Part: Equatable, Sendable {
        var id: String
        var name: String
        var parent: String?
        var geometry: Geometry
        var material: String
        var transform = Transform()
        /// Hidden until a beat reveals it (true for every part named in a reveal action).
        var startsHidden = false
    }

    struct Label: Equatable, Sendable {
        enum Side: String, CaseIterable, Sendable { case auto, left, right, top, bottom }
        var text: String
        var part: String
        /// A point on the part, in its own space; nil: the part's centre.
        var point: Vector3?
        var side: Side = .auto
    }

    struct Flow: Equatable, Sendable {
        enum Kind: String, CaseIterable, Sendable { case arrows, particles, pulse }
        var id: String
        var path: [Vector3]
        /// "#RRGGBB".
        var color: String
        var speed: Double = 1
        var kind: Kind = .arrows
        var label: String?
    }

    struct CameraPose: Equatable, Sendable {
        /// Degrees around the object, degrees above it, and a distance factor (1: fits).
        var yaw: Double
        var pitch: Double
        var distance: Double
    }

    struct Camera: Equatable, Sendable {
        var start = CameraPose(yaw: 30, pitch: 20, distance: 1)
        /// Slow turn while nothing else moves, degrees per second (0: still).
        var orbit: Double = 6
        var poses: [String: CameraPose] = [:]
    }

    struct Action: Equatable, Sendable {
        enum Kind: String, CaseIterable, Sendable {
            /// Show parts (they build in), hide them, cut them open, label, run a flow,
            /// move the camera, point the ghost at a part, highlight it, or show step n
            /// of a 2D visual.
            case reveal, hide, cutaway, label, flow, camera, point, highlight, step
        }
        var kind: Kind
        var targets: [String] = []
        /// The label text for `label`, the pose name for `camera`.
        var text: String?
        /// The step index for `step`.
        var index: Int?
    }

    struct Beat: Equatable, Sendable {
        var say: String
        var focus: String?
        var actions: [Action] = []
        /// Also point at the screen mark during this beat.
        var pointsAtScreen = false
        /// The spoken opening that comes before the parts: it plays while the picture is still being built.
        var isIntro = false
    }

    struct ScreenMark: Equatable, Sendable {
        enum Kind: String, CaseIterable, Sendable { case outline, target, arrow, underline, label }
        var kind: Kind
        /// Pixels in the labelled screenshot (x1, y1, x2, y2); nil: the inked or pointed region.
        var box: [Double]?
        var screen: Int = 1
        var text: String?
    }

    struct Source: Equatable, Sendable {
        var title: String
        var url: String?
    }

    // MARK: Other visual types

    struct MathStep: Equatable, Sendable {
        var expression: String
        var note: String
    }

    struct Chart: Equatable, Sendable {
        enum Kind: String, CaseIterable, Sendable { case bar, line, pie }
        struct Series: Equatable, Sendable {
            var name: String
            var values: [Double]
        }
        var kind: Kind = .bar
        var categories: [String] = []
        var series: [Series] = []
        var xLabel: String?
        var yLabel: String?
    }

    struct CodeTrace: Equatable, Sendable {
        struct Step: Equatable, Sendable {
            /// 1-based line.
            var line: Int
            var note: String
            var variables: [String: String] = [:]
        }
        var language: String = ""
        var lines: [String] = []
        var steps: [Step] = []
    }

    struct TimelineEvent: Equatable, Sendable {
        var when: String
        var title: String
        var detail: String = ""
    }

    var title: String
    var visual: Visual = .model3d
    var materials: [String: Material] = [:]
    var parts: [Part] = []
    var labels: [Label] = []
    var flows: [Flow] = []
    var camera = Camera()
    var beats: [Beat] = []
    var mark: ScreenMark?
    var followUps: [String] = []
    var sources: [Source] = []
    var mathSteps: [MathStep] = []
    var chart: Chart?
    var code: CodeTrace?
    var timeline: [TimelineEvent] = []

    // MARK: Limits

    enum Limits {
        static let parts = 60
        static let arrayCopies = 64
        static let triangles = 150_000
        static let profilePoints = 64
        static let tubePoints = 64
        static let blobSpheres = 24
        static let beats = 24
        static let labels = 40
        static let flows = 12
        static let position = 4.0
        static let size = 0.002...4.0
        static let scale = 0.05...8.0
        static let titleLength = 48
        static let labelLength = 40
        static let chartValues = 48
        static let codeLines = 60
        static let mathSteps = 16
        static let timelineEvents = 20
    }
}

// MARK: - Parsing with repair

nonisolated extension SceneSpec {
    /// A reply (prose or fences around one JSON object) as a spec, or nil without one.
    static func parse(_ reply: String) -> SceneSpec? {
        var stream = ExplainJSONStream()
        var assembler = SceneSpecAssembler()
        for event in stream.feed(reply) { _ = assembler.apply(event) }
        guard stream.isFinished || assembler.sawAnyField else {
            // Not streamed in one object: fall back to the outermost braces.
            guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end,
                  let value = JSONValue.parse(String(reply[start...end])) else { return nil }
            return from(value)
        }
        var spec = assembler.spec
        spec.repair()
        return spec
    }

    /// A whole parsed object as a spec, repaired.
    static func from(_ value: JSONValue) -> SceneSpec? {
        guard let object = value.object else { return nil }
        var assembler = SceneSpecAssembler()
        for (key, member) in object.sorted(by: { Self.fieldOrder($0.key) < Self.fieldOrder($1.key) }) {
            _ = assembler.apply(.field(key: key, value: member))
        }
        var spec = assembler.spec
        spec.repair()
        return spec
    }

    /// The order fields are applied in when a whole object arrives at once (materials before parts).
    static func fieldOrder(_ key: String) -> Int {
        ["title", "visual", "intro", "mark", "materials", "parts", "labels", "flows", "camera", "beats"].firstIndex(of: key) ?? 99
    }

    static func vector(_ value: JSONValue?, default fallback: Vector3) -> Vector3 {
        guard let value else { return fallback }
        if let numbers = value.doubles {
            if numbers.count >= 3 { return Vector3(x: numbers[0], y: numbers[1], z: numbers[2]) }
            if numbers.count == 1 { return Vector3(x: numbers[0], y: numbers[0], z: numbers[0]) }
            if numbers.count == 2 { return Vector3(x: numbers[0], y: numbers[1], z: fallback.z) }
        }
        if let object = value.object {
            return Vector3(x: object["x"]?.double ?? fallback.x, y: object["y"]?.double ?? fallback.y, z: object["z"]?.double ?? fallback.z)
        }
        return fallback
    }

    static func points2D(_ value: JSONValue?) -> [CGPoint] {
        (value?.array ?? []).compactMap { point in
            if let numbers = point.doubles, numbers.count >= 2 { return CGPoint(x: numbers[0], y: numbers[1]) }
            if let object = point.object, let x = object["x"]?.double ?? object["r"]?.double, let y = object["y"]?.double { return CGPoint(x: x, y: y) }
            return nil
        }
    }

    static func points3D(_ value: JSONValue?) -> [Vector3] {
        (value?.array ?? []).compactMap { point in
            guard point.doubles.map({ $0.count >= 2 }) == true || point.object != nil else { return nil }
            return vector(point, default: .zero)
        }
    }

    /// "#abc", "#AABBCC" or a few colour words → "#RRGGBB"; anything else → nil.
    static func hexColor(_ text: String?) -> String? {
        guard var text = text?.trimmingCharacters(in: .whitespaces).lowercased(), !text.isEmpty else { return nil }
        let named = ["red": "#e5533d", "blue": "#3d7be5", "orange": "#f28c28", "yellow": "#f2c23d", "green": "#4caf6a",
                     "purple": "#8b5cf6", "pink": "#ec6fa8", "white": "#f4f1ea", "black": "#2a2a2a", "grey": "#9a968f",
                     "gray": "#9a968f", "brown": "#9c6b43", "cyan": "#38c6d9", "teal": "#2a9d8f"]
        if let color = named[text] { return color.uppercased() }
        if text.hasPrefix("#") { text.removeFirst() }
        guard text.allSatisfy(\.isHexDigit) else { return nil }
        if text.count == 3 { text = text.map { "\($0)\($0)" }.joined() }
        return text.count == 6 ? "#" + text.uppercased() : nil
    }

    static func clamp(_ value: Double, _ range: ClosedRange<Double>) -> Double { min(max(value, range.lowerBound), range.upperBound) }

    static func material(_ value: JSONValue) -> Material? {
        if let color = hexColor(value.string) { return Material(color: color) }
        guard let object = value.object else { return nil }
        let finish = object["finish"]?.string.flatMap { Material.Finish(rawValue: $0.lowercased()) } ?? .clay
        return Material(color: hexColor(object["color"]?.string) ?? "#D8CFC0", finish: finish,
                        opacity: clamp(object["opacity"]?.double ?? 1, 0.1...1), hatch: object["hatch"]?.bool ?? false)
    }

    static func geometry(_ value: JSONValue?) -> Geometry? {
        guard let value, let object = value.object else {
            // A bare type name: its default size.
            return value?.string.flatMap { geometry(.object(["type": .string($0)])) }
        }
        let type = (object["type"]?.string ?? object["kind"]?.string ?? "").lowercased()
        func number(_ keys: String..., default fallback: Double) -> Double {
            for key in keys { if let value = object[key]?.double { return clamp(abs(value), Limits.size) } }
            return fallback
        }
        switch type {
        case "box", "cube":
            let size = vector(object["size"], default: Vector3(x: 1, y: 1, z: 1))
            return .box(size: Vector3(x: clamp(abs(size.x), Limits.size), y: clamp(abs(size.y), Limits.size), z: clamp(abs(size.z), Limits.size)),
                        chamfer: clamp(object["chamfer"]?.double ?? 0.04, 0...0.5))
        case "sphere", "ball": return .sphere(radius: number("radius", "r", default: 0.5))
        case "cylinder", "disc", "disk": return .cylinder(radius: number("radius", "r", default: 0.4), height: number("height", "h", default: 1))
        case "cone", "frustum":
            return .cone(topRadius: clamp(abs(object["radiusTop"]?.double ?? object["topRadius"]?.double ?? 0), 0...4),
                         bottomRadius: number("radiusBottom", "bottomRadius", "radius", default: 0.5), height: number("height", "h", default: 1))
        case "torus", "ring", "donut": return .torus(ringRadius: number("ring", "ringRadius", "radius", default: 0.6), pipeRadius: number("pipe", "pipeRadius", default: 0.15))
        case "capsule", "pill": return .capsule(radius: number("radius", "r", default: 0.3), height: number("height", "h", default: 1))
        case "plane", "panel":
            let size = object["size"]?.doubles ?? [object["width"]?.double ?? 1, object["height"]?.double ?? 1]
            return .plane(width: clamp(abs(size.first ?? 1), Limits.size), height: clamp(abs(size.count > 1 ? size[1] : size[0]), Limits.size))
        case "lathe", "revolve":
            let profile = Array(points2D(object["profile"]).prefix(Limits.profilePoints)).map {
                CGPoint(x: clamp(abs($0.x), 0...4), y: clamp($0.y, -4...4))
            }
            guard profile.count >= 2 else { return nil }
            return .lathe(profile: profile, sweepAngle: clamp(object["sweepAngle"]?.double ?? object["sweep"]?.double ?? 360, 10...360))
        case "extrude", "extrusion":
            let shape = Array(points2D(object["shape"] ?? object["outline"]).prefix(Limits.profilePoints)).map {
                CGPoint(x: clamp($0.x, -4...4), y: clamp($0.y, -4...4))
            }
            guard shape.count >= 3 else { return nil }
            return .extrude(shape: shape, depth: number("depth", default: 0.2), bevel: clamp(object["bevel"]?.double ?? 0.02, 0...0.3))
        case "tube", "pipe", "spline":
            let points = Array(points3D(object["points"] ?? object["path"]).prefix(Limits.tubePoints)).map(clampPosition)
            guard points.count >= 2 else { return nil }
            return .tube(points: points, radius: number("radius", "r", default: 0.06), closed: object["closed"]?.bool ?? false)
        case "blob", "metaball":
            let spheres = (object["spheres"]?.array ?? []).compactMap { sphere -> [Double]? in
                guard let numbers = sphere.doubles, numbers.count >= 4 else { return nil }
                return [clamp(numbers[0], -4...4), clamp(numbers[1], -4...4), clamp(numbers[2], -4...4), clamp(abs(numbers[3]), 0.02...2)]
            }
            guard !spheres.isEmpty else { return nil }
            return .blob(spheres: Array(spheres.prefix(Limits.blobSpheres)))
        case "array", "repeat":
            guard let source = object["part"]?.string ?? object["of"]?.string else { return nil }
            let count = Int(clamp((object["count"]?.double ?? 6).rounded(), 1...Double(Limits.arrayCopies)))
            let radial = (object["layout"]?.string ?? object["mode"]?.string ?? (object["step"] == nil ? "radial" : "linear")).lowercased() != "linear"
            return .array(of: source, count: count, radial: radial, radius: clamp(object["radius"]?.double ?? 0, 0...4),
                          step: clampPosition(vector(object["step"], default: Vector3(x: 0.2, y: 0, z: 0))))
        case "text3d", "text":
            let text = (object["text"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return .text3d(text: String(text.prefix(24)), size: number("size", default: 0.3), depth: number("depth", default: 0.05))
        default:
            return nil
        }
    }

    static func clampPosition(_ vector: Vector3) -> Vector3 {
        let limit = -Limits.position...Limits.position
        return Vector3(x: clamp(vector.x, limit), y: clamp(vector.y, limit), z: clamp(vector.z, limit))
    }

    static func transform(_ object: [String: JSONValue]) -> Transform {
        let source = object["transform"]?.object ?? object
        let position = clampPosition(vector(source["position"] ?? source["at"], default: .zero))
        let rotation = vector(source["rotation"] ?? source["rotate"], default: .zero)
        let scale = vector(source["scale"], default: .one)
        return Transform(position: position,
                         rotation: Vector3(x: rotation.x.truncatingRemainder(dividingBy: 360), y: rotation.y.truncatingRemainder(dividingBy: 360),
                                           z: rotation.z.truncatingRemainder(dividingBy: 360)),
                         scale: Vector3(x: clamp(abs(scale.x), Limits.scale), y: clamp(abs(scale.y), Limits.scale), z: clamp(abs(scale.z), Limits.scale)))
    }

    static func safeID(_ text: String) -> String {
        let cleaned = text.lowercased().unicodeScalars.map { scalar -> Character in
            CharacterSet.alphanumerics.contains(scalar) && scalar.isASCII ? Character(scalar) : "_"
        }
        let collapsed = String(cleaned).split(separator: "_").joined(separator: "_")
        return collapsed.isEmpty ? "part" : String(collapsed.prefix(32))
    }

    static func pose(_ value: JSONValue?) -> CameraPose? {
        guard let value else { return nil }
        if let numbers = value.doubles, numbers.count >= 2 {
            return CameraPose(yaw: numbers[0], pitch: clamp(numbers[1], -85...85), distance: clamp(numbers.count > 2 ? numbers[2] : 1, 0.3...3))
        }
        guard let object = value.object else { return nil }
        return CameraPose(yaw: object["yaw"]?.double ?? 30, pitch: clamp(object["pitch"]?.double ?? 20, -85...85),
                          distance: clamp(object["distance"]?.double ?? object["zoom"].flatMap { $0.double.map { 1 / max($0, 0.3) } } ?? 1, 0.3...3))
    }

    static func sentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let enders: Set<Character> = [".", "!", "?", "।", "॥"]
        let characters = Array(text)
        for (index, character) in characters.enumerated() {
            current.append(character)
            let next = index + 1 < characters.count ? characters[index + 1] : " "
            // A decimal point ("3.5") or an abbreviation without a following space isn't an end.
            if enders.contains(character), next.isWhitespace {
                let sentence = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !sentence.isEmpty { result.append(sentence) }
                current = ""
            }
        }
        let rest = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rest.isEmpty { result.append(rest) }
        return result
    }
}

// MARK: - Repair and validation

nonisolated extension SceneSpec {
    /// Fixes what can be fixed in place. See the design doc's repair list.
    /// Repaired for building while beats still stream: parts declared hidden stay hidden (a later beat may reveal them).
    func repairedWhileStreaming() -> SceneSpec {
        let declared = Set(parts.filter(\.startsHidden).map(\.id))
        var copy = self
        copy.repair()
        for index in copy.parts.indices where declared.contains(copy.parts[index].id) { copy.parts[index].startsHidden = true }
        return copy
    }

    /// A title as the window shows it: trimmed, at most 48 characters, lowercase.
    static func displayTitle(_ raw: String) -> String {
        String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.titleLength)).lowercased()
    }

    mutating func repair() {
        title = Self.displayTitle(title)
        if title.isEmpty { title = Self.displayTitle(parts.first?.name ?? "explainer") }

        // Parts: unique ids, at most 60, known parents (else root), known materials (else a default), no cycles.
        var seen: Set<String> = []
        parts = Array(parts.prefix(Limits.parts)).map { part in
            var part = part
            var id = Self.safeID(part.id)
            var suffix = 2
            while seen.contains(id) { id = Self.safeID(part.id) + "_\(suffix)"; suffix += 1 }
            seen.insert(id)
            part.id = id
            if part.name.trimmingCharacters(in: .whitespaces).isEmpty { part.name = part.id.replacingOccurrences(of: "_", with: " ") }
            return part
        }
        let ids = Set(parts.map(\.id))
        for index in parts.indices {
            if let parent = parts[index].parent.map(Self.safeID), ids.contains(parent), parent != parts[index].id {
                parts[index].parent = parent
            } else {
                parts[index].parent = nil
            }
            if materials[parts[index].material] == nil {
                let generated = "auto_\(materials.count)"
                materials[generated] = Material(color: Self.defaultPalette[index % Self.defaultPalette.count])
                parts[index].material = generated
            }
            if case .array(let source, let count, let radial, let radius, let step) = parts[index].geometry {
                let sourceID = Self.safeID(source)
                if !ids.contains(sourceID) || sourceID == parts[index].id {
                    parts[index].geometry = .sphere(radius: 0.1)
                } else {
                    parts[index].geometry = .array(of: sourceID, count: count, radial: radial, radius: radius, step: step)
                }
            }
        }
        breakParentCycles()
        // Over the triangle budget: halve the biggest array until it fits (arrays are where it explodes).
        while estimatedTriangles > Limits.triangles,
              let index = parts.indices.filter({ if case .array(_, let count, _, _, _) = parts[$0].geometry { count > 1 } else { false } })
                .max(by: { Self.arrayCount(parts[$0].geometry) < Self.arrayCount(parts[$1].geometry) }),
              case .array(let source, let count, let radial, let radius, let step) = parts[index].geometry {
            parts[index].geometry = .array(of: source, count: count / 2, radial: radial, radius: radius, step: step)
        }

        // Labels on known parts (else the nearest part to their point), short, deduplicated.
        var labelKeys: Set<String> = []
        labels = Array(labels.prefix(Limits.labels)).compactMap { label in
            var label = label
            label.text = String(label.text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Limits.labelLength))
            guard !label.text.isEmpty, !parts.isEmpty else { return nil }
            let partID = Self.safeID(label.part)
            label.part = ids.contains(partID) ? partID : nearestPart(to: label.point)
            guard labelKeys.insert("\(label.part)|\(label.text.lowercased())").inserted else { return nil }
            return label
        }

        flows = Array(flows.prefix(Limits.flows)).filter { $0.path.count >= 2 }
        var flowIDs: Set<String> = []
        for index in flows.indices {
            var id = Self.safeID(flows[index].id)
            while !flowIDs.insert(id).inserted { id += "_b" }
            flows[index].id = id
        }

        // Beats: no empty ones, at most 2 sentences each (longer ones split; actions stay with the first).
        var repairedBeats: [Beat] = []
        for beat in beats {
            let sentences = Self.sentences(beat.say)
            guard !sentences.isEmpty else {
                if !beat.actions.isEmpty, !repairedBeats.isEmpty { repairedBeats[repairedBeats.count - 1].actions += beat.actions }
                continue
            }
            var first = beat
            first.say = sentences.prefix(2).joined(separator: " ")
            repairedBeats.append(first)
            var rest = Array(sentences.dropFirst(2))
            while !rest.isEmpty {
                repairedBeats.append(Beat(say: rest.prefix(2).joined(separator: " "), focus: beat.focus))
                rest = Array(rest.dropFirst(2))
            }
        }
        beats = Array(repairedBeats.prefix(Limits.beats))
        let flowSet = Set(flows.map(\.id))
        for beatIndex in beats.indices {
            if let focus = beats[beatIndex].focus.map(Self.safeID) { beats[beatIndex].focus = ids.contains(focus) ? focus : nil }
            beats[beatIndex].actions = beats[beatIndex].actions.compactMap { action in
                var action = action
                switch action.kind {
                case .flow: action.targets = action.targets.map(Self.safeID).filter(flowSet.contains)
                case .camera, .step: break
                default: action.targets = action.targets.map(Self.safeID).filter(ids.contains)
                }
                switch action.kind {
                case .camera: return action.text == nil ? nil : action
                case .step: return action.index == nil ? nil : action
                case .label: return action.targets.isEmpty ? nil : action
                default: return action.targets.isEmpty ? nil : action
                }
            }
        }
        // A part revealed by a beat starts hidden; the rest are there from the start. A part
        // declared hidden stays hidden only if some beat shows it (reveal or label), or it would never appear.
        let revealed = Set(beats.flatMap { $0.actions.filter { $0.kind == .reveal }.flatMap(\.targets) })
        let shownLater = revealed.union(beats.flatMap { $0.actions.filter { $0.kind == .label }.flatMap(\.targets) })
        for index in parts.indices {
            let id = parts[index].id
            parts[index].startsHidden = revealed.contains(id) || (parts[index].startsHidden && shownLater.contains(id))
        }

        followUps = Array(followUps.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }.prefix(3))
        if let box = mark?.box, box.count < 4 || box[2] <= box[0] || box[3] <= box[1] { mark?.box = nil }
        mathSteps = Array(mathSteps.filter { !$0.expression.isEmpty }.prefix(Limits.mathSteps))
        timeline = Array(timeline.filter { !$0.title.isEmpty }.prefix(Limits.timelineEvents))
        if var chart {
            chart.series = chart.series.map { .init(name: $0.name, values: Array($0.values.prefix(Limits.chartValues))) }.filter { !$0.values.isEmpty }
            self.chart = chart.series.isEmpty ? nil : chart
        }
        if var code {
            code.lines = Array(code.lines.prefix(Limits.codeLines))
            code.steps = code.steps.filter { $0.line >= 1 && $0.line <= max(code.lines.count, 1) }
            self.code = code.lines.isEmpty ? nil : code
        }
    }

    static func arrayCount(_ geometry: Geometry) -> Int {
        if case .array(_, let count, _, _, _) = geometry { return count }
        return 0
    }

    static let defaultPalette = ["#E8826A", "#7FB3D5", "#F2C46D", "#9CCB86", "#C39BD3", "#F0A3B5", "#D8CFC0"]

    private func nearestPart(to point: Vector3?) -> String {
        guard let point, !parts.isEmpty else { return parts.first?.id ?? "" }
        return parts.min { lhs, rhs in
            distanceSquared(lhs.transform.position, point) < distanceSquared(rhs.transform.position, point)
        }?.id ?? parts[0].id
    }

    private func distanceSquared(_ lhs: Vector3, _ rhs: Vector3) -> Double {
        let dx = lhs.x - rhs.x, dy = lhs.y - rhs.y, dz = lhs.z - rhs.z
        return dx * dx + dy * dy + dz * dz
    }

    private mutating func breakParentCycles() {
        let parentOf = Dictionary(parts.map { ($0.id, $0.parent) }, uniquingKeysWith: { first, _ in first })
        for index in parts.indices {
            var visited: Set<String> = [parts[index].id]
            var current = parts[index].parent
            while let next = current {
                if visited.contains(next) { parts[index].parent = nil; break }
                visited.insert(next)
                current = parentOf[next] ?? nil
            }
        }
    }

    /// A rough triangle count for the limit (arrays multiply their source).
    var estimatedTriangles: Int {
        let byID = Dictionary(parts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        func triangles(_ geometry: Geometry, depth: Int = 0) -> Int {
            switch geometry {
            case .box: 12 * 9
            case .sphere: 48 * 24 * 2
            case .cylinder, .cone: 48 * 4
            case .torus: 48 * 24 * 2
            case .capsule: 48 * 28 * 2
            case .plane: 2
            case .lathe(let profile, _): profile.count * 64 * 2
            case .extrude(let shape, _, _): shape.count * 8 + shape.count * 2
            case .tube(let points, _, _): points.count * 8 * 12 * 2
            case .blob(let spheres): 40 * 40 * 6 + spheres.count * 10
            case .array(let source, let count, _, _, _):
                depth > 2 ? 0 : count * (byID[source].map { triangles($0.geometry, depth: depth + 1) } ?? 0)
            case .text3d(let text, _, _): text.count * 400
            }
        }
        return parts.reduce(0) { $0 + triangles($1.geometry) }
    }

    enum Problem: Equatable, Sendable {
        case noParts, noBeats, tooManyTriangles(Int), missingContent(Visual)
    }

    /// What still stops it being shown after repair. Empty: show it.
    func validate() -> [Problem] {
        var problems: [Problem] = []
        if beats.isEmpty { problems.append(.noBeats) }
        switch visual {
        case .model3d:
            if parts.isEmpty { problems.append(.noParts) }
            let triangles = estimatedTriangles
            if triangles > Limits.triangles { problems.append(.tooManyTriangles(triangles)) }
        case .diagram2d: if parts.isEmpty { problems.append(.noParts) }
        case .math: if mathSteps.isEmpty { problems.append(.missingContent(.math)) }
        case .chart: if chart == nil { problems.append(.missingContent(.chart)) }
        case .code: if code == nil { problems.append(.missingContent(.code)) }
        case .timeline: if timeline.isEmpty { problems.append(.missingContent(.timeline)) }
        }
        return problems
    }
}

// MARK: - Assembling from the stream

/// Builds a spec from stream events, reporting what each one added so the
/// window can show it at once.
nonisolated struct SceneSpecAssembler: Sendable {
    enum Update: Equatable, Sendable {
        case title(String)
        case visual(SceneSpec.Visual)
        case mark(SceneSpec.ScreenMark)
        case part(SceneSpec.Part)
        case beat(SceneSpec.Beat)
        case other(String)
        case ignored
    }

    private(set) var spec = SceneSpec(title: "")
    private(set) var sawAnyField = false
    /// Array elements already applied, so the field event for the whole array doesn't add them twice.
    private var streamedCounts: [String: Int] = [:]

    mutating func apply(_ event: ExplainJSONStream.Event) -> Update {
        switch event {
        case .finished: return .ignored
        case .element(let key, let index, let value):
            sawAnyField = true
            streamedCounts[key] = index + 1
            return applyElement(key: key, value: value)
        case .field(let key, let value):
            sawAnyField = true
            if let array = value.array, Self.streamedArrays.contains(key) {
                // Elements already streamed one by one: add only the ones that weren't.
                var last: Update = .ignored
                for element in array.dropFirst(streamedCounts[key] ?? 0) { last = applyElement(key: key, value: element) }
                streamedCounts[key] = array.count
                return last
            }
            return applyField(key: key, value: value)
        }
    }

    static let streamedArrays: Set<String> = ["parts", "beats", "labels", "flows", "followUps", "sources", "steps", "events"]

    private mutating func applyField(key: String, value: JSONValue) -> Update {
        switch key {
        case "title":
            spec.title = value.string ?? ""
            return .title(spec.title)
        case "visual", "type":
            let raw = (value.string ?? "").lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
            let aliases: [String: SceneSpec.Visual] = ["3d": .model3d, "model": .model3d, "model3d": .model3d, "diagram": .diagram2d,
                                                       "diagram2d": .diagram2d, "2d": .diagram2d, "math": .math, "chart": .chart,
                                                       "graph": .chart, "code": .code, "codetrace": .code, "timeline": .timeline]
            spec.visual = aliases[raw] ?? .model3d
            return .visual(spec.visual)
        case "intro", "opening":
            // Said while the parts are still streaming; the beats carry on from it.
            guard let text = value.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
                  !spec.beats.contains(where: \.isIntro) else { return .ignored }
            let beat = SceneSpec.Beat(say: text, isIntro: true)
            spec.beats.insert(beat, at: 0)
            return .beat(beat)
        case "mark":
            guard let mark = Self.mark(value) else { return .ignored }
            spec.mark = mark
            return .mark(mark)
        case "materials":
            for (id, material) in value.object ?? [:] {
                if let parsed = SceneSpec.material(material) { spec.materials[SceneSpec.safeID(id)] = parsed }
            }
            return .other(key)
        case "camera":
            guard let object = value.object else { return .ignored }
            if let start = SceneSpec.pose(object["start"]) { spec.camera.start = start }
            if let orbit = object["orbit"]?.double { spec.camera.orbit = SceneSpec.clamp(orbit, -30...30) }
            for (name, pose) in object["poses"]?.object ?? [:] { if let parsed = SceneSpec.pose(pose) { spec.camera.poses[name] = parsed } }
            return .other(key)
        case "chart":
            guard let object = value.object else { return .ignored }
            var chart = SceneSpec.Chart()
            chart.kind = object["kind"]?.string.flatMap { SceneSpec.Chart.Kind(rawValue: $0.lowercased()) } ?? .bar
            chart.categories = object["categories"]?.strings ?? []
            chart.series = (object["series"]?.array ?? []).compactMap { series in
                guard let values = series["values"]?.doubles ?? series.doubles else { return nil }
                return .init(name: series["name"]?.string ?? "", values: values)
            }
            chart.xLabel = object["xLabel"]?.string
            chart.yLabel = object["yLabel"]?.string
            spec.chart = chart
            return .other(key)
        case "code":
            guard let object = value.object else { return .ignored }
            var code = SceneSpec.CodeTrace()
            code.language = object["language"]?.string ?? ""
            code.lines = object["lines"]?.strings ?? (object["source"]?.string.map { $0.components(separatedBy: "\n") } ?? [])
            code.steps = (object["steps"]?.array ?? object["trace"]?.array ?? []).compactMap { step in
                guard let line = step["line"]?.double else { return nil }
                let variables = (step["vars"]?.object ?? step["variables"]?.object ?? [:]).compactMapValues(\.string)
                return .init(line: Int(line), note: step["note"]?.string ?? "", variables: variables)
            }
            spec.code = code
            return .other(key)
        default:
            if let array = value.array {
                var last: Update = .ignored
                for element in array { last = applyElement(key: key, value: element) }
                return last
            }
            return .ignored
        }
    }

    private mutating func applyElement(key: String, value: JSONValue) -> Update {
        switch key {
        case "parts":
            guard let object = value.object, let geometry = SceneSpec.geometry(object["geometry"] ?? object["shape"] ?? value) else { return .ignored }
            let id = object["id"]?.string ?? object["name"]?.string ?? "part\(spec.parts.count)"
            var materialID = object["material"]?.string.map(SceneSpec.safeID) ?? ""
            // An inline colour or material object becomes its own material.
            if let inline = object["material"], inline.object != nil || SceneSpec.hexColor(inline.string) != nil,
               let material = SceneSpec.material(inline) {
                materialID = "m_" + SceneSpec.safeID(id)
                spec.materials[materialID] = material
            } else if let color = SceneSpec.hexColor(object["color"]?.string), spec.materials[materialID] == nil {
                materialID = "m_" + SceneSpec.safeID(id)
                spec.materials[materialID] = SceneSpec.Material(color: color)
            }
            let part = SceneSpec.Part(id: SceneSpec.safeID(id), name: object["name"]?.string ?? object["label"]?.string ?? "",
                                      parent: object["parent"]?.string, geometry: geometry, material: materialID,
                                      transform: SceneSpec.transform(object), startsHidden: object["hidden"]?.bool ?? false)
            guard spec.parts.count < SceneSpec.Limits.parts else { return .ignored }
            spec.parts.append(part)
            return .part(part)
        case "labels":
            guard let object = value.object, let text = object["text"]?.string else { return .ignored }
            spec.labels.append(.init(text: text, part: object["part"]?.string ?? "", point: object["point"].map { SceneSpec.vector($0, default: .zero) },
                                     side: object["side"]?.string.flatMap { SceneSpec.Label.Side(rawValue: $0.lowercased()) } ?? .auto))
            return .other(key)
        case "flows":
            guard let object = value.object else { return .ignored }
            let path = SceneSpec.points3D(object["path"] ?? object["points"]).map(SceneSpec.clampPosition)
            spec.flows.append(.init(id: object["id"]?.string ?? "flow\(spec.flows.count)", path: path,
                                    color: SceneSpec.hexColor(object["color"]?.string) ?? "#3D7BE5",
                                    speed: SceneSpec.clamp(object["speed"]?.double ?? 1, 0.1...4),
                                    kind: object["kind"]?.string.flatMap { SceneSpec.Flow.Kind(rawValue: $0.lowercased()) } ?? .arrows,
                                    label: object["label"]?.string))
            return .other(key)
        case "beats":
            guard let beat = Self.beat(value) else { return .ignored }
            spec.beats.append(beat)
            return .beat(beat)
        case "followUps":
            if let text = value.string { spec.followUps.append(text) }
            return .other(key)
        case "sources":
            if let title = value["title"]?.string ?? value.string {
                spec.sources.append(.init(title: title, url: value["url"]?.string))
            }
            return .other(key)
        case "steps":
            // Math: {expr, note} or a bare expression.
            if let expression = value["expr"]?.string ?? value["expression"]?.string ?? value.string {
                spec.mathSteps.append(.init(expression: expression, note: value["note"]?.string ?? ""))
            }
            return .other(key)
        case "events":
            if let title = value["title"]?.string {
                spec.timeline.append(.init(when: value["when"]?.string ?? value["date"]?.string ?? "", title: title, detail: value["detail"]?.string ?? ""))
            }
            return .other(key)
        default:
            return .ignored
        }
    }

    static func mark(_ value: JSONValue) -> SceneSpec.ScreenMark? {
        guard let object = value.object else { return nil }
        let kind = (object["type"]?.string ?? object["kind"]?.string).flatMap { SceneSpec.ScreenMark.Kind(rawValue: $0.lowercased()) } ?? .outline
        var box = object["box"]?.doubles
        if box == nil, let target = object["target"]?.doubles, target.count >= 4 { box = target }
        return SceneSpec.ScreenMark(kind: kind, box: box.map { Array($0.prefix(4)) }, screen: Int(object["screen"]?.double ?? 1),
                                    text: object["text"]?.string)
    }

    static func beat(_ value: JSONValue) -> SceneSpec.Beat? {
        if let say = value.string { return SceneSpec.Beat(say: say) }
        guard let object = value.object, let say = object["say"]?.string else { return nil }
        let actions = (object["actions"]?.array ?? object["do"]?.array ?? []).compactMap(action)
        return SceneSpec.Beat(say: say, focus: object["focus"]?.string, actions: actions, pointsAtScreen: object["pointScreen"]?.bool ?? false)
    }

    /// `{"do": "reveal", "parts": ["fan"]}`, `{"reveal": ["fan"]}` or `"reveal fan"`.
    static func action(_ value: JSONValue) -> SceneSpec.Action? {
        if let text = value.string {
            let words = text.split(separator: " ").map(String.init)
            guard let first = words.first, let kind = SceneSpec.Action.Kind(rawValue: first.lowercased()) else { return nil }
            return SceneSpec.Action(kind: kind, targets: Array(words.dropFirst()))
        }
        guard let object = value.object else { return nil }
        if let name = object["do"]?.string ?? object["action"]?.string ?? object["type"]?.string,
           let kind = SceneSpec.Action.Kind(rawValue: name.lowercased()) {
            let targets = object["parts"]?.strings ?? object["targets"]?.strings ?? object["part"]?.strings ?? object["flow"]?.strings
                ?? object["target"]?.strings ?? []
            return SceneSpec.Action(kind: kind, targets: targets, text: object["text"]?.string ?? object["pose"]?.string,
                                    index: (object["index"]?.double ?? object["step"]?.double).map { Int($0) })
        }
        // The kind as the key.
        for kind in SceneSpec.Action.Kind.allCases {
            if let target = object[kind.rawValue] {
                if kind == .step { return SceneSpec.Action(kind: .step, index: target.double.map { Int($0) }) }
                if kind == .camera { return SceneSpec.Action(kind: .camera, text: target.string) }
                return SceneSpec.Action(kind: kind, targets: target.strings ?? [], text: object["text"]?.string)
            }
        }
        return nil
    }
}
