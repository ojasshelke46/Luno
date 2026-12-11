//
//  DemoDiagram.swift
//  Luno
//
//  The "this is me" diagram for Demo Day, built on Explain Mode's 3D scene
//  (clay blocks, flows, handwritten labels) and shown in the explainer
//  window. Nodes drop in one at a time when their word is spoken, snap with
//  a 2 px shake, the arrows draw in order, a pulse runs along them twice,
//  and the cursor grabs and turns it. Built at prewarm, so it's instant.
//

import AppKit
import SceneKit

nonisolated struct DemoDiagramNode: Equatable, Sendable {
    var id: String
    var label: String
    var color: String
}

@MainActor
final class DemoDiagram {
    let window = ExplainerWindowController()
    private(set) var scene: ExplainScene?
    private(set) var nodes: [DemoDiagramNode] = []
    private var title = "how I work"

    /// The scene spec: chunky blocks on a gentle arc, an arrow between each pair, one pulse along the whole path.
    nonisolated static func spec(nodes: [DemoDiagramNode], title: String) -> SceneSpec? {
        let count = max(nodes.count, 1)
        func position(_ index: Int) -> [Double] {
            let fraction = count == 1 ? 0.5 : Double(index) / Double(count - 1)
            let x = -2.6 + fraction * 5.2
            let z = -0.9 * sin(fraction * .pi)
            let y = index.isMultiple(of: 2) ? 0.0 : 0.35
            return [x, y, z]
        }
        var parts: [[String: Any]] = [], labels: [[String: Any]] = [], flows: [[String: Any]] = [], materials: [String: Any] = [:]
        for (index, node) in nodes.enumerated() {
            materials[node.id] = ["color": node.color, "finish": "clay"]
            parts.append(["id": node.id, "name": node.label, "material": node.id, "hidden": true, "position": position(index),
                          "geometry": ["type": "box", "size": [0.78, 0.5, 0.5], "chamfer": 0.1]])
            labels.append(["part": node.id, "text": node.label, "side": index.isMultiple(of: 2) ? "bottom" : "top"])
            if index > 0 {
                let from = position(index - 1), to = position(index)
                flows.append(["id": "arrow\(index)", "kind": "arrows", "color": "#121212", "speed": 1.2,
                              "path": [[from[0] + 0.42, from[1], from[2]], [to[0] - 0.42, to[1], to[2]]]])
            }
        }
        flows.append(["id": "pulse", "kind": "pulse", "color": "#FFD22E", "speed": 1.6,
                      "path": nodes.indices.map { position($0) }])
        // A beat that runs every flow keeps them hidden until the director draws them.
        let beat: [String: Any] = ["say": "diagram", "actions": flows.map { ["do": "flow", "flow": $0["id"] as? String ?? ""] }]
        let root: [String: Any] = ["title": title, "visual": "model3d", "materials": materials, "parts": parts, "labels": labels,
                                   "flows": flows, "camera": ["start": ["yaw": 0, "pitch": 16, "distance": 1.05], "orbit": 0],
                                   "beats": [beat]]
        guard let data = try? JSONSerialization.data(withJSONObject: root), let text = String(data: data, encoding: .utf8) else { return nil }
        return SceneSpec.parse(text)
    }

    @discardableResult
    func prepare(nodes: [DemoDiagramNode], title: String) -> Bool {
        self.nodes = nodes
        self.title = title
        guard let spec = Self.spec(nodes: nodes, title: title) else { return false }
        let built = ExplainScene(spec: spec, streaming: false)
        built.stopOrbit()
        // Every block waits off stage until its word is spoken.
        for content in built.contentNodes.values { content.opacity = 0 }
        scene = built
        return true
    }

    func show() {
        guard let screen = NSScreen.screens.first else { return }
        if scene == nil { prepare(nodes: nodes, title: title) }
        guard let scene else { return }
        window.show(title: title, on: screen, busy: BusyRegion())
        window.setScene(scene)
    }

    func hide() {
        window.close()
        // Fresh for the next run.
        prepare(nodes: nodes, title: title)
    }

    /// SceneKit calls an action's timing function on its render thread, so it's made here, outside the main actor.
    nonisolated static func overshoot() -> (Float) -> Float {
        { t in
            let s: Float = 1.9
            let u = t - 1
            return u * u * ((s + 1) * u + s) + 1
        }
    }

    /// Drops a node from above; it lands with a little overshoot and the view shakes 2 px.
    func drop(_ id: String) async {
        guard let content = scene?.contentNodes[id] else { return }
        content.removeAllActions()
        let rest = content.position
        content.position = SCNVector3(rest.x, rest.y + 1.6, rest.z)
        content.opacity = 1
        let fall = SCNAction.move(to: rest, duration: 0.42)
        fall.timingFunction = Self.overshoot()
        content.runAction(fall, completionHandler: nil)
        try? await Task.sleep(for: .milliseconds(380))
        shake()
    }

    private func shake() {
        let view = window.sceneView
        let origin = view.frame.origin
        Task { @MainActor in
            for offset in [CGPoint(x: 2, y: -1), CGPoint(x: -2, y: 1), CGPoint(x: 1, y: 0), .zero] {
                view.setFrameOrigin(CGPoint(x: origin.x + offset.x, y: origin.y + offset.y))
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    /// The arrows draw in one after another, then a pulse runs along them twice.
    func drawArrows() async {
        guard let scene else { return }
        for index in 1..<max(nodes.count, 2) {
            scene.runFlows(["arrow\(index)"])
            try? await Task.sleep(for: .milliseconds(220))
        }
        scene.runFlows(["pulse"])
        try? await Task.sleep(for: .seconds(2.6))
        scene.flowNodes["pulse"]?.runAction(.fadeOut(duration: 0.3), completionHandler: nil)
    }

    /// Where the scene's centre is on screen (AppKit global), for the cursor to grab.
    var grabPoint: CGPoint? {
        let view = window.sceneView
        guard let host = view.window else { return nil }
        let local = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return host.convertPoint(toScreen: view.convert(local, to: nil))
    }

    /// Turns the model through an arc over `seconds`, as if dragged.
    func spin(degrees: Double = 70, seconds: Double = 1.4) async {
        guard let scene else { return }
        let steps = Int(seconds * 60)
        for step in 0..<steps {
            let eased = sin(Double(step) / Double(steps) * .pi)
            scene.nudge(yaw: degrees / Double(steps) * eased * 1.57, pitch: step < steps / 2 ? 0.08 : -0.08)
            try? await Task.sleep(for: .milliseconds(16))
        }
    }
}
