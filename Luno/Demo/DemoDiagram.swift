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
        // A wide, nearly flat row: 1.6 between centres for 0.7-wide blocks, so neither the blocks nor their
        // labels overlap, even turned. (At 1.04 apart on a deep arc they hid each other once the model turned.)
        let spacing = 1.6
        func position(_ index: Int) -> [Double] {
            let fraction = count == 1 ? 0.5 : Double(index) / Double(count - 1)
            let x = (Double(index) - Double(count - 1) / 2) * spacing
            let z = -0.35 * sin(fraction * .pi)
            let y = index.isMultiple(of: 2) ? 0.0 : 0.3
            return [x, y, z]
        }
        var parts: [[String: Any]] = [], labels: [[String: Any]] = [], flows: [[String: Any]] = [], materials: [String: Any] = [:]
        for (index, node) in nodes.enumerated() {
            materials[node.id] = ["color": node.color, "finish": "clay"]
            parts.append(["id": node.id, "name": node.label, "material": node.id, "hidden": true, "position": position(index),
                          "geometry": ["type": "box", "size": [0.7, 0.46, 0.46], "chamfer": 0.09]])
            // Every name below its block: a label above ran its leader line through the block and sat on it.
            labels.append(["part": node.id, "text": node.label, "side": "bottom"])
            if index > 0 {
                let from = position(index - 1), to = position(index)
                flows.append(["id": "arrow\(index)", "kind": "arrows", "color": "#121212", "speed": 1.2,
                              "path": [[from[0] + 0.4, from[1], from[2]], [to[0] - 0.4, to[1], to[2]]]])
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
        needsRebuild = false
        return true
    }

    /// Everything ahead of the run: the scene, its shaders (compiled off the main thread) and a hidden window.
    func prewarm() async -> Bool {
        if !isFresh { prepare(nodes: nodes, title: title) }
        guard let scene, let screen = NSScreen.screens.first else { return false }
        window.prewarmPanel(on: screen, busy: BusyRegion())
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            window.sceneView.prepare([scene.scene]) { success in continuation.resume(returning: success) }
        }
    }

    func show() {
        guard let screen = NSScreen.screens.first else { return }
        if !isFresh { prepare(nodes: nodes, title: title) }
        guard let scene else { return }
        window.show(title: title, on: screen, busy: BusyRegion())
        window.setScene(scene)
    }

    func hide() {
        window.close()
        // The next run needs a fresh scene, but building one here cost a 53 ms frame mid-show: it's rebuilt
        // at the next prewarm or start instead.
        needsRebuild = true
    }

    /// Built and not yet used by a run.
    var isFresh: Bool { scene != nil && !needsRebuild }
    private var needsRebuild = false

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

    /// A small snap: the camera jiggles for 140 ms as a SceneKit action on the render thread. (Shaking the
    /// view through Core Animation turned on layer backing for the 3D view and made every frame cost ~80 ms.)
    private func shake() {
        guard let camera = scene?.cameraNode else { return }
        let step = 0.006
        let jiggle = SCNAction.sequence([
            .moveBy(x: step, y: 0, z: 0, duration: 0.035), .moveBy(x: -2 * step, y: 0, z: 0, duration: 0.035),
            .moveBy(x: 1.5 * step, y: 0, z: 0, duration: 0.035), .moveBy(x: -0.5 * step, y: 0, z: 0, duration: 0.035),
        ])
        camera.runAction(jiggle, forKey: "snap", completionHandler: nil)
    }

    /// The arrows draw in one after another, then a pulse runs along them twice.
    func drawArrows() async {
        guard let scene else { return }
        for index in 1..<max(nodes.count, 2) {
            scene.runFlows(["arrow\(index)"])
            try? await Task.sleep(for: .milliseconds(220))
        }
        // The pulse runs along them twice on its own; speech only waits for the arrows.
        scene.runFlows(["pulse"])
        let pulse = scene.flowNodes["pulse"]
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.6))
            pulse?.runAction(.fadeOut(duration: 0.3), completionHandler: nil)
        }
    }

    /// Where the scene's centre is on screen (AppKit global), for the cursor to grab.
    var grabPoint: CGPoint? {
        let view = window.sceneView
        guard let host = view.window else { return nil }
        let local = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        return host.convertPoint(toScreen: view.convert(local, to: nil))
    }

    /// Turns the model through an arc over `seconds`, as if dragged.
    /// Turns the model through an arc, eased in and out, as one SceneKit action on the render thread
    /// (it was 84 main-thread nudges 16 ms apart, which stuttered whenever the main thread was busy).
    func spin(degrees: Double = 35, seconds: Double = 1.8) async {
        guard let scene else { return }
        scene.stopOrbit()
        scene.isUserSteering = true
        // Out and back: the swing shows it's 3D and ends on the readable front view (a one-way 70° turn
        // lined the blocks up behind each other).
        let out = SCNAction.rotateBy(x: 0, y: CGFloat(degrees * .pi / 180), z: 0, duration: seconds / 2)
        out.timingMode = .easeInEaseOut
        let back = SCNAction.rotateBy(x: 0, y: CGFloat(-degrees * .pi / 180), z: 0, duration: seconds / 2)
        back.timingMode = .easeInEaseOut
        let turn = SCNAction.sequence([out, back])
        let tilt = SCNAction.sequence([SCNAction.rotateBy(x: 0.12, y: 0, z: 0, duration: seconds / 2), SCNAction.rotateBy(x: -0.12, y: 0, z: 0, duration: seconds / 2)])
        tilt.timingMode = .easeInEaseOut
        scene.yawNode.runAction(turn, completionHandler: nil)
        scene.pitchNode.runAction(tilt, completionHandler: nil)
        try? await Task.sleep(for: .seconds(seconds))
    }
}
