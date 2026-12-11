//
//  ExplainInstructions.swift
//  Luno
//
//  Explain Mode (12L): what the brain is told. It answers with one JSON
//  scene spec (SceneSpec), never code. The schema is a JSON Schema so the
//  shape is exact; the guidance teaches how to compose any object from the
//  primitives, never what a particular subject looks like.
//

import Foundation

nonisolated enum ExplainInstructions {
    /// The JSON Schema of the reply (kept small: the model reads it every time).
    static let schemaJSON = #"""
    {
      "$schema": "https://json-schema.org/draft/2020-12/schema",
      "title": "Luno explainer scene",
      "type": "object",
      "required": ["title", "visual", "beats"],
      "properties": {
        "title": {"type": "string", "maxLength": 48, "description": "2 to 5 lowercase words"},
        "visual": {"enum": ["model3d", "diagram2d", "math", "chart", "code", "timeline"]},
        "intro": {"type": "string", "description": "one or two short spoken sentences naming the thing, said while the picture builds"},
        "mark": {"type": "object", "description": "what to mark on the user's real screen",
          "properties": {
            "type": {"enum": ["outline", "target", "arrow", "underline", "label"]},
            "box": {"type": "array", "items": {"type": "number"}, "minItems": 4, "maxItems": 4,
                    "description": "x1,y1,x2,y2 in the labelled screenshot's pixels; omit to use the inked region"},
            "screen": {"type": "integer", "minimum": 1},
            "text": {"type": "string"}}},
        "materials": {"type": "object", "additionalProperties": {"type": "object",
          "properties": {
            "color": {"type": "string", "pattern": "^#[0-9A-Fa-f]{6}$"},
            "finish": {"enum": ["clay", "glossy", "metal", "glass", "glow"]},
            "opacity": {"type": "number", "minimum": 0.1, "maximum": 1},
            "hatch": {"type": "boolean"}}}},
        "parts": {"type": "array", "maxItems": 60, "items": {"type": "object", "required": ["id", "geometry"],
          "properties": {
            "id": {"type": "string"}, "name": {"type": "string"}, "parent": {"type": "string"}, "hidden": {"type": "boolean"},
            "material": {"type": "string"},
            "position": {"$ref": "#/$defs/vec3"}, "rotation": {"$ref": "#/$defs/vec3"},
            "scale": {"oneOf": [{"type": "number"}, {"$ref": "#/$defs/vec3"}]},
            "geometry": {"type": "object", "required": ["type"], "properties": {
              "type": {"enum": ["box", "sphere", "cylinder", "cone", "torus", "capsule", "plane", "lathe", "extrude", "tube", "blob", "array", "text3d"]},
              "size": {"$ref": "#/$defs/vec3"}, "radius": {"type": "number"}, "height": {"type": "number"},
              "radiusTop": {"type": "number"}, "radiusBottom": {"type": "number"},
              "ring": {"type": "number"}, "pipe": {"type": "number"},
              "profile": {"type": "array", "items": {"$ref": "#/$defs/vec2"}, "description": "lathe: [radius, y] from bottom to top"},
              "sweepAngle": {"type": "number", "description": "lathe: degrees, 360 = closed, 270 = cut open"},
              "shape": {"type": "array", "items": {"$ref": "#/$defs/vec2"}, "description": "extrude: closed outline in x,y"},
              "depth": {"type": "number"}, "bevel": {"type": "number"},
              "points": {"type": "array", "items": {"$ref": "#/$defs/vec3"}, "description": "tube: path"},
              "closed": {"type": "boolean"},
              "spheres": {"type": "array", "items": {"type": "array", "items": {"type": "number"}, "minItems": 4, "maxItems": 4},
                          "description": "blob: [x, y, z, radius] each"},
              "part": {"type": "string", "description": "array: id of the part to repeat"},
              "count": {"type": "integer", "maximum": 64}, "layout": {"enum": ["radial", "linear"]},
              "step": {"$ref": "#/$defs/vec3"}, "text": {"type": "string"}}}}}},
        "labels": {"type": "array", "items": {"type": "object", "required": ["text", "part"],
          "properties": {"text": {"type": "string", "maxLength": 40}, "part": {"type": "string"},
                         "point": {"$ref": "#/$defs/vec3"}, "side": {"enum": ["auto", "left", "right", "top", "bottom"]}}}},
        "flows": {"type": "array", "items": {"type": "object", "required": ["id", "path"],
          "properties": {"id": {"type": "string"}, "path": {"type": "array", "items": {"$ref": "#/$defs/vec3"}},
                         "color": {"type": "string"}, "speed": {"type": "number"},
                         "kind": {"enum": ["arrows", "particles", "pulse"]}, "label": {"type": "string"}}}},
        "camera": {"type": "object", "properties": {
          "start": {"$ref": "#/$defs/pose"}, "orbit": {"type": "number", "description": "degrees per second"},
          "poses": {"type": "object", "additionalProperties": {"$ref": "#/$defs/pose"}}}},
        "beats": {"type": "array", "maxItems": 24, "items": {"type": "object", "required": ["say"],
          "properties": {
            "say": {"type": "string", "description": "one or two short spoken sentences"},
            "focus": {"type": "string", "description": "part id the pointer goes to"},
            "pointScreen": {"type": "boolean"},
            "actions": {"type": "array", "items": {"type": "object", "required": ["do"], "properties": {
              "do": {"enum": ["reveal", "hide", "cutaway", "label", "flow", "camera", "point", "highlight", "step"]},
              "parts": {"type": "array", "items": {"type": "string"}},
              "flow": {"type": "string"}, "text": {"type": "string"}, "pose": {"type": "string"},
              "index": {"type": "integer"}}}}}}},
        "steps": {"type": "array", "description": "math: each {\"expr\": string, \"note\": string}"},
        "chart": {"type": "object", "description": "chart: {kind: bar|line|pie, categories: [string], series: [{name, values: [number]}], xLabel, yLabel}"},
        "code": {"type": "object", "description": "code: {language, lines: [string], steps: [{line, note, vars: {name: value}}]}"},
        "events": {"type": "array", "description": "timeline: each {\"when\": string, \"title\": string, \"detail\": string}"},
        "followUps": {"type": "array", "maxItems": 3, "items": {"type": "string", "maxLength": 48}},
        "sources": {"type": "array", "items": {"type": "object", "properties": {"title": {"type": "string"}, "url": {"type": "string"}}}}
      },
      "$defs": {
        "vec2": {"type": "array", "items": {"type": "number"}, "minItems": 2, "maxItems": 2},
        "vec3": {"type": "array", "items": {"type": "number"}, "minItems": 3, "maxItems": 3},
        "pose": {"type": "array", "items": {"type": "number"}, "minItems": 3, "maxItems": 3, "description": "[yaw degrees, pitch degrees, distance (1 = fits)]"}
      }
    }
    """#

    /// The system instructions for an explainer turn.
    static func system(languageName: String, visualHint: SceneSpec.Visual?) -> String {
        """
        You are Luno's explainer. The user pointed at something on their screen (marked with red ink in the second image, \
        cropped in the third) and asked how it works or what it is. Teach it with a small animated scene that builds while you speak.

        Reply with ONE JSON object that follows this schema, and nothing else. Never write code, HTML or Markdown.
        \(schemaJSON)

        Write the fields in this order so the window can start before you finish: title, visual, intro, mark, materials, parts, labels, flows, camera, steps, chart, code, events, beats, followUps, sources.
        intro is spoken the moment it arrives, while you are still writing the parts: one or two short sentences, in \(languageName), that name the thing and say what it does. The beats carry on from it; don't repeat it.

        Choosing the visual:
        - model3d for physical things, machines, organs, structures, devices, anything with parts in space.
        - diagram2d for processes, systems, relationships and cycles (parts become boxes, flows become arrows). Give each
          part a position [x, y, 0] between -1 and 1 for a readable layout (left to right for a process, around a circle
          for a cycle, y up), and run each flow's path from one part's position to the next. Geometry can be a small box.
        - For math, chart, code and timeline, beats move through the content with {"do": "step", "index": n} (0-based).
        - math for working through an equation or proof (steps), chart for numbers and comparisons (chart),
          code for how a program runs (code), timeline for events in order (events).
        \(visualHint.map { "- The question suggests \($0.rawValue); use it unless it clearly doesn't fit." } ?? "")

        Building a 3D object (object space: the whole object fits inside a 2-unit cube centred on the origin, y is up):
        - Compose recognisable shapes from a few well-chosen parts: 5 to 14 parts. Fewer parts appear sooner; every part costs the user waiting time.
        - Keep numbers short (two decimals) and lathe profiles to 4 to 8 points.
        - Round and turned things (bodies, shells, vessels, shafts, nozzles) are a lathe: a profile of [radius, y] points from
          bottom to top. sweepAngle 270 leaves a quarter open to show the inside: use it for cutaways.
        - Flat outlined things (plates, blades, fins, brackets, organs seen from the front) are an extrude of an outline.
        - Pipes, vessels, wires and paths are a tube through points. Soft organic forms are a blob of overlapping spheres.
        - Repeated things (blades, teeth, spokes, cells, rungs) are one part plus an array with a count; never list copies one by one.
        - Use parent to attach a part to another; positions are then relative to the parent.
        - Materials are flat clay colours. Give neighbouring parts clearly different colours. Mark cut faces with hatch.
        - Labels name the parts the narration names, in the user's language, 1 to 4 words each.
        - Flows show movement (air, blood, current, data) as a path of points through the parts, with a colour per kind:
          cool colours for cold or incoming, warm colours for hot or outgoing.

        Beats (the narration):
        - 4 to 10 beats. Each "say" is one or two short spoken sentences, in \(languageName), as you'd explain it to a friend.
        - After the intro, each beat introduces one part or one idea.
        - A beat's actions happen when its sentence starts: reveal the parts it introduces, label what it names,
          run the flow it describes, cut away to show what's inside, move the camera to a named pose.
        - Every part that a beat reveals stays hidden until then; parts no beat reveals are there from the start.
          Set "hidden": true on each part a later beat reveals, so the window can show the opening view before the beats arrive.
        - "focus" is the part the pointer moves to while the beat is spoken. Set pointScreen when the sentence refers to
          what's on the user's screen.
        - Never state a fact you're unsure of. Prefer a simpler true sentence to a detailed doubtful one.

        mark: how to mark the thing on the user's real screen. outline for an object, target for a point or small control,
        underline for text, arrow to show a direction, label for a name. Give box in the first screenshot's pixels when you
        can see the object; omit it to use the inked region.

        followUps: up to three short next questions the user might ask, in \(languageName).
        sources: the references you relied on for facts, when there are any.
        """
    }

    /// Display name for a reply language from a Sarvam or BCP 47 code.
    static func languageName(for code: String?, transcript: String) -> String {
        switch ExplainPhrases.baseLanguage(code) {
        case "hi":
            // Romanised Hindi is Hinglish: answer the way the user spoke.
            return transcript.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) } ? "Hindi" : "Hinglish (Hindi in Latin letters, mixed with English)"
        case "mr": return "Marathi"
        case "bn": return "Bengali"
        case "ta": return "Tamil"
        case "te": return "Telugu"
        case "gu": return "Gujarati"
        case "kn": return "Kannada"
        case "ml": return "Malayalam"
        case "pa": return "Punjabi"
        case "od", "or": return "Odia"
        default: return "English"
        }
    }
}
