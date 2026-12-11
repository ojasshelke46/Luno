//
//  SceneBuilder.swift
//  Luno
//
//  Explain Mode (12L): a scene spec as SceneKit nodes, and everything a beat
//  can do to them. Each part is a transform node holding a content node, so
//  a reveal grows the shape in place (scale 0.85 → 1 with a fade, 500 ms)
//  without moving its children. Arrays clone one geometry. The object is
//  centred and scaled to a unit-ish radius so the camera can frame anything.
//

import AppKit
import SceneKit
import simd

@MainActor
final class ExplainScene {
    let spec: SceneSpec
    let scene = SCNScene()
    /// Holds every part; centred on the origin and scaled to fit.
    let objectRoot = SCNNode()
    let yawNode = SCNNode()
    let pitchNode = SCNNode()
    let cameraNode = SCNNode()
    private(set) var partNodes: [String: SCNNode] = [:]
    private(set) var contentNodes: [String: SCNNode] = [:]
    private(set) var flowNodes: [String: SCNNode] = [:]
    /// Parts used as the template of an array: not shown on their own.
    private(set) var templateParts: Set<String> = []
    /// The object's radius after fitting (about 1).
    private(set) var radius: Float = 1
    private(set) var currentPose: SceneSpec.CameraPose
    private var cutawayTasks: [String: Task<Void, Never>] = [:]

    static let revealDuration = 0.5
    static let cameraMoveDuration = 0.9

    /// Beats are still arriving: labels and flows wait until a beat names them.
    private(set) var isStreaming: Bool

    init(spec: SceneSpec, streaming: Bool = false) {
        self.spec = spec
        isStreaming = streaming
        partsEverLabelled = streaming ? Set(spec.labels.map(\.part)) : Self.labelledByBeats(spec.beats)
        currentPose = spec.camera.start
        scene.background.contents = ClayLook.canvas
        objectRoot.name = "object"
        scene.rootNode.addChildNode(objectRoot)
        buildParts()
        fitObject()
        // Flows go in after fitting: a long arrow shouldn't shrink the object.
        buildFlows()
        ClayLook.addLights(to: scene, floorY: floorY, radius: radius)
        buildCamera()
    }

    // MARK: Building

    private func buildParts() {
        templateParts = Set(spec.parts.compactMap { part -> String? in
            if case .array(let source, _, _, _, _) = part.geometry { return source }
            return nil
        })
        // Geometry first (arrays need their template), then the hierarchy.
        for part in spec.parts {
            let holder = SCNNode()
            holder.name = "part.\(part.id)"
            apply(part.transform, to: holder)
            let content = SCNNode()
            content.name = "content.\(part.id)"
            holder.addChildNode(content)
            partNodes[part.id] = holder
            contentNodes[part.id] = content
            if let geometry = geometry(for: part) { content.geometry = geometry }
            content.castsShadow = true
        }
        for part in spec.parts {
            guard case .array(let source, let count, let radial, let radius, let step) = part.geometry,
                  let template = partNodes[source], let content = contentNodes[part.id] else { continue }
            for copy in 0..<count {
                let slot = SCNNode()
                if radial {
                    slot.eulerAngles.y = CGFloat(Double(copy) / Double(count) * 2 * .pi)
                } else {
                    slot.position = SCNVector3(CGFloat(step.x * Double(copy)), CGFloat(step.y * Double(copy)), CGFloat(step.z * Double(copy)))
                }
                // A clone shares its geometry; only the transform differs.
                let instance = template.clone()
                if radial && radius > 0 { instance.position.x += CGFloat(radius) }
                instance.opacity = 1
                slot.addChildNode(instance)
                content.addChildNode(slot)
            }
        }
        for part in spec.parts {
            guard let holder = partNodes[part.id] else { continue }
            let parentNode = part.parent.flatMap { partNodes[$0] } ?? objectRoot
            parentNode.addChildNode(holder)
            if templateParts.contains(part.id) { holder.isHidden = true }
            if part.startsHidden { contentNodes[part.id]?.opacity = 0 }
        }
    }

    private func apply(_ transform: SceneSpec.Transform, to node: SCNNode) {
        node.position = SCNVector3(CGFloat(transform.position.x), CGFloat(transform.position.y), CGFloat(transform.position.z))
        let degrees = CGFloat.pi / 180
        node.eulerAngles = SCNVector3(CGFloat(transform.rotation.x) * degrees, CGFloat(transform.rotation.y) * degrees, CGFloat(transform.rotation.z) * degrees)
        node.scale = SCNVector3(CGFloat(transform.scale.x), CGFloat(transform.scale.y), CGFloat(transform.scale.z))
    }

    private func materials(for part: SceneSpec.Part) -> (surface: SCNMaterial, cut: SCNMaterial) {
        let spec = self.spec.materials[part.material] ?? SceneSpec.Material(color: "#D8CFC0")
        return (ClayLook.material(spec), ClayLook.cutMaterial(for: spec))
    }

    private func geometry(for part: SceneSpec.Part) -> SCNGeometry? {
        let (surface, cut) = materials(for: part)
        let geometry: SCNGeometry
        switch part.geometry {
        case .box(let size, let chamfer):
            let smallest = min(size.x, size.y, size.z)
            geometry = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: CGFloat(min(chamfer, smallest / 2)))
        case .sphere(let radius):
            let sphere = SCNSphere(radius: CGFloat(radius))
            sphere.segmentCount = 48
            geometry = sphere
        case .cylinder(let radius, let height):
            geometry = SCNCylinder(radius: CGFloat(radius), height: CGFloat(height))
        case .cone(let top, let bottom, let height):
            geometry = SCNCone(topRadius: CGFloat(top), bottomRadius: CGFloat(bottom), height: CGFloat(height))
        case .torus(let ring, let pipe):
            geometry = SCNTorus(ringRadius: CGFloat(ring), pipeRadius: CGFloat(min(pipe, ring)))
        case .capsule(let radius, let height):
            geometry = SCNCapsule(capRadius: CGFloat(radius), height: CGFloat(max(height, radius * 2)))
        case .plane(let width, let height):
            geometry = SCNPlane(width: CGFloat(width), height: CGFloat(height))
        case .lathe(let profile, let sweep):
            geometry = Self.geometry(from: ExplainMeshes.lathe(profile: profile, sweepDegrees: sweep), surface: surface, cut: cut)
            return geometry
        case .extrude(let shape, let depth, let bevel):
            let path = NSBezierPath()
            path.move(to: shape[0])
            for point in shape.dropFirst() { path.line(to: point) }
            path.close()
            let extruded = SCNShape(path: path, extrusionDepth: CGFloat(depth))
            extruded.chamferRadius = CGFloat(min(bevel, depth / 2))
            path.flatness = 0.002
            geometry = extruded
        case .tube(let points, let radius, let closed):
            let mesh = ExplainMeshes.tube(points: points.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }, radius: Float(radius), closed: closed)
            return Self.geometry(from: mesh, surface: surface, cut: cut)
        case .blob(let spheres):
            return Self.geometry(from: ExplainMeshes.blob(spheres: spheres), surface: surface, cut: cut)
        case .array:
            return nil
        case .text3d(let text, let size, let depth):
            let shape = SCNText(string: text, extrusionDepth: CGFloat(depth / max(size, 0.01)))
            shape.font = LunoDS.Explain.lettering
            shape.flatness = 0.005
            shape.chamferRadius = 0.02
            shape.materials = [surface]
            // SCNText is laid out from its baseline: wrap it so it's centred and sized.
            let (low, high) = shape.boundingBox
            let wrapper = SCNNode(geometry: shape)
            wrapper.pivot = SCNMatrix4MakeTranslation((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
            wrapper.scale = SCNVector3(CGFloat(size), CGFloat(size), CGFloat(size))
            wrapper.castsShadow = true
            contentNodes[part.id]?.addChildNode(wrapper)
            return nil
        }
        geometry.materials = [surface]
        return geometry
    }

    static func geometry(from mesh: ExplainMesh, surface: SCNMaterial, cut: SCNMaterial) -> SCNGeometry {
        let vertices = SCNGeometrySource(vertices: mesh.positions.map { SCNVector3(CGFloat($0.x), CGFloat($0.y), CGFloat($0.z)) })
        let normals = SCNGeometrySource(normals: mesh.normals.map { SCNVector3(CGFloat($0.x), CGFloat($0.y), CGFloat($0.z)) })
        // Hatching needs texture coordinates: the mesh's own, or a planar x/y projection.
        let uvs = mesh.uvs.count == mesh.positions.count ? mesh.uvs : mesh.positions.map { SIMD2($0.x + $0.z, $0.y) }
        let texture = SCNGeometrySource(textureCoordinates: uvs.map { CGPoint(x: CGFloat($0.x), y: CGFloat($0.y)) })
        var elements = [SCNGeometryElement(indices: mesh.indices, primitiveType: .triangles)]
        var materials = [surface]
        if !mesh.cutIndices.isEmpty {
            elements.append(SCNGeometryElement(indices: mesh.cutIndices, primitiveType: .triangles))
            materials.append(cut)
        }
        let geometry = SCNGeometry(sources: [vertices, normals, texture], elements: elements)
        geometry.materials = materials
        return geometry
    }

    private func buildFlows() {
        let runByBeat = isStreaming ? Set(spec.flows.map(\.id)) : Set(spec.beats.flatMap { $0.actions.filter { $0.kind == .flow }.flatMap(\.targets) })
        for flow in spec.flows {
            let node = FlowArrows.node(for: flow)
            node.name = "flow.\(flow.id)"
            // A flow a beat runs appears then; others run from the start.
            node.opacity = runByBeat.contains(flow.id) ? 0 : 1
            objectRoot.addChildNode(node)
            flowNodes[flow.id] = node
        }
    }

    /// Centre the object on the origin and scale it to a radius of about 1.
    private func fitObject() {
        let (low, high) = objectRoot.boundingBox
        let lowVector = SIMD3(Float(low.x), Float(low.y), Float(low.z)), highVector = SIMD3(Float(high.x), Float(high.y), Float(high.z))
        guard simd_length(highVector - lowVector) > 1e-4 else { return }
        let centre = (lowVector + highVector) / 2
        let rawRadius = max(simd_length(highVector - lowVector) / 2, 0.05)
        let scale = 1 / rawRadius
        objectRoot.pivot = SCNMatrix4MakeTranslation(CGFloat(centre.x), CGFloat(centre.y), CGFloat(centre.z))
        objectRoot.scale = SCNVector3(CGFloat(scale), CGFloat(scale), CGFloat(scale))
        radius = 1
        halfHeight = (highVector.y - lowVector.y) / 2 * scale
    }

    private var halfHeight: Float = 1
    private var floorY: Float { -halfHeight - 0.002 }

    private func buildCamera() {
        let camera = SCNCamera()
        ClayLook.configure(camera)
        cameraNode.camera = camera
        cameraNode.name = "camera"
        scene.rootNode.addChildNode(yawNode)
        yawNode.addChildNode(pitchNode)
        pitchNode.addChildNode(cameraNode)
        place(currentPose)
        frameVisible(animated: false)
    }

    /// The radius the camera frames: what's visible now, never less than a third of the whole.
    private(set) var framedRadius: Float = 1

    func distance(for pose: SceneSpec.CameraPose) -> CGFloat {
        let fieldOfView = Double(cameraNode.camera?.fieldOfView ?? 32) * .pi / 180
        return CGFloat(Double(framedRadius) / sin(fieldOfView / 2) * 0.95 * pose.distance)
    }

    /// Visible parts' bounds in world space (templates and hidden parts left out).
    func visibleBounds() -> (centre: SIMD3<Float>, radius: Float)? {
        var low = SIMD3<Float>(repeating: .greatestFiniteMagnitude), high = SIMD3<Float>(repeating: -.greatestFiniteMagnitude)
        var found = false
        for (id, content) in contentNodes where isVisible(id) {
            let (boxLow, boxHigh) = content.boundingBox
            guard boxHigh.x >= boxLow.x else { continue }
            for corner in 0..<8 {
                let local = SCNVector3(corner & 1 == 0 ? boxLow.x : boxHigh.x, corner & 2 == 0 ? boxLow.y : boxHigh.y, corner & 4 == 0 ? boxLow.z : boxHigh.z)
                let world = content.convertPosition(local, to: nil)
                let point = SIMD3(Float(world.x), Float(world.y), Float(world.z))
                low = simd_min(low, point)
                high = simd_max(high, point)
                found = true
            }
        }
        guard found else { return nil }
        return ((low + high) / 2, simd_length(high - low) / 2)
    }

    /// Points the camera at what's visible, close enough that it fills the view.
    func frameVisible(animated: Bool) {
        guard let bounds = visibleBounds() else { return }
        framedRadius = max(bounds.radius, radius * 0.35)
        let centre = SCNVector3(CGFloat(bounds.centre.x), CGFloat(bounds.centre.y), CGFloat(bounds.centre.z))
        let distance = distance(for: currentPose)
        guard animated else {
            yawNode.position = centre
            cameraNode.position = SCNVector3(0, 0, distance)
            return
        }
        let move = SCNAction.move(to: centre, duration: Self.cameraMoveDuration)
        move.timingMode = .easeInEaseOut
        yawNode.runAction(move, forKey: "frame")
        let dolly = SCNAction.move(to: SCNVector3(0, 0, distance), duration: Self.cameraMoveDuration)
        dolly.timingMode = .easeInEaseOut
        cameraNode.runAction(dolly, forKey: "dolly")
    }

    private func place(_ pose: SceneSpec.CameraPose) {
        yawNode.eulerAngles.y = CGFloat(pose.yaw * .pi / 180)
        pitchNode.eulerAngles.x = CGFloat(-pose.pitch * .pi / 180)
        cameraNode.position = SCNVector3(0, 0, distance(for: pose))
    }

    // MARK: Beat actions

    func reveal(_ ids: [String], animated: Bool = true) {
        for id in ids {
            guard let content = contentNodes[id], content.opacity < 1 || content.action(forKey: "reveal") != nil else { continue }
            content.removeAction(forKey: "reveal")
            guard animated else { content.opacity = 1; content.scale = SCNVector3(1, 1, 1); continue }
            content.scale = SCNVector3(0.85, 0.85, 0.85)
            let grow = SCNAction.scale(to: 1, duration: Self.revealDuration)
            grow.timingMode = .easeOut
            let fade = SCNAction.fadeIn(duration: Self.revealDuration * 0.7)
            fade.timingMode = .easeOut
            content.runAction(.group([grow, fade]), forKey: "reveal")
        }
    }

    func hide(_ ids: [String]) {
        for id in ids {
            guard let content = contentNodes[id] else { continue }
            let fade = SCNAction.fadeOut(duration: 0.3)
            fade.timingMode = .easeIn
            content.runAction(fade, forKey: "reveal")
        }
    }

    /// Opens a wedge of each part towards the camera, growing over 500 ms.
    func cutaway(_ ids: [String], animated: Bool = true) {
        for id in ids {
            guard let content = contentNodes[id] else { continue }
            ClayLook.enableCutaway(on: content)
            cutawayTasks[id]?.cancel()
            guard animated else { ClayLook.setCutAngle(.pi / 2, on: content); continue }
            cutawayTasks[id] = Task { [weak content] in
                let start = Date()
                while true {
                    let progress = min(1, Date().timeIntervalSince(start) / Self.revealDuration)
                    let eased = 1 - pow(1 - progress, 3)
                    if let content { ClayLook.setCutAngle(Float(eased) * .pi / 2, on: content) }
                    if progress >= 1 || Task.isCancelled { break }
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }
    }

    /// A short swell and glow so the eye finds the part.
    func highlight(_ ids: [String]) {
        for id in ids {
            guard let content = contentNodes[id] else { continue }
            let up = SCNAction.scale(to: 1.07, duration: 0.18)
            up.timingMode = .easeOut
            let down = SCNAction.scale(to: 1, duration: 0.32)
            down.timingMode = .easeInEaseOut
            content.runAction(.sequence([up, down]), forKey: "highlight")
            let materials = content.geometry?.materials ?? []
            let previous = materials.map { $0.emission.contents }
            for material in materials { material.emission.contents = LunoDS.Explain.highlightGlow }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(700))
                for (material, emission) in zip(materials, previous) { material.emission.contents = emission }
            }
        }
    }

    func runFlows(_ ids: [String]) {
        for id in ids {
            guard let node = flowNodes[id] else { continue }
            let fade = SCNAction.fadeIn(duration: 0.4)
            fade.timingMode = .easeOut
            node.runAction(fade)
        }
    }

    func move(toPose name: String) {
        guard let pose = spec.camera.poses[name] else { return }
        move(to: pose)
    }

    func move(to pose: SceneSpec.CameraPose, animated: Bool = true) {
        currentPose = pose
        guard animated else { stopOrbit(); place(pose); return }
        stopOrbit()
        let yaw = SCNAction.rotateTo(x: 0, y: CGFloat(pose.yaw * .pi / 180), z: 0, duration: Self.cameraMoveDuration, usesShortestUnitArc: true)
        yaw.timingMode = .easeInEaseOut
        let pitch = SCNAction.rotateTo(x: CGFloat(-pose.pitch * .pi / 180), y: 0, z: 0, duration: Self.cameraMoveDuration, usesShortestUnitArc: true)
        pitch.timingMode = .easeInEaseOut
        let dolly = SCNAction.move(to: SCNVector3(0, 0, distance(for: pose)), duration: Self.cameraMoveDuration)
        dolly.timingMode = .easeInEaseOut
        yawNode.runAction(yaw)
        pitchNode.runAction(pitch)
        cameraNode.runAction(dolly)
    }

    func startOrbit(degreesPerSecond: Double? = nil) {
        let speed = degreesPerSecond ?? spec.camera.orbit
        guard speed != 0 else { return }
        let turn = SCNAction.rotateBy(x: 0, y: CGFloat(speed * .pi / 180), z: 0, duration: 1)
        yawNode.runAction(.repeatForever(turn), forKey: "orbit")
    }

    func stopOrbit() { yawNode.removeAction(forKey: "orbit") }

    /// Turns the camera by a drag (degrees), and zooms (1: fits).
    func nudge(yaw: Double, pitch: Double) {
        stopOrbit()
        isUserSteering = true
        yawNode.eulerAngles.y += CGFloat(yaw * .pi / 180)
        let newPitch = min(max(Double(-pitchNode.eulerAngles.x) * 180 / .pi + pitch, -80), 80)
        pitchNode.eulerAngles.x = CGFloat(-newPitch * .pi / 180)
    }

    func zoom(by factor: Double) {
        isUserSteering = true
        let current = Double(cameraNode.position.z)
        let base = Double(distance(for: SceneSpec.CameraPose(yaw: 0, pitch: 0, distance: 1)))
        cameraNode.position.z = CGFloat(min(max(current * factor, base * 0.35), base * 3))
    }

    /// Every part and flow in its final state (snapshots, "skip to end").
    func showEverything() {
        for content in contentNodes.values { content.removeAllActions(); content.opacity = 1; content.scale = SCNVector3(1, 1, 1) }
        for flow in flowNodes.values { flow.opacity = 1 }
    }

    // MARK: Running a beat

    /// Parts a label action has named so far.
    private(set) var labelledParts: Set<String> = []
    private var partsEverLabelled: Set<String>

    private static func labelledByBeats(_ beats: [SceneSpec.Beat]) -> Set<String> {
        Set(beats.flatMap { $0.actions.filter { $0.kind == .label }.flatMap(\.targets) })
    }

    /// The last beat has arrived: whatever no beat shows (labels, flows, hidden parts) appears now.
    func finishStreaming(beats: [SceneSpec.Beat]) {
        guard isStreaming else { return }
        isStreaming = false
        partsEverLabelled = Self.labelledByBeats(beats)
        let runByBeat = Set(beats.flatMap { $0.actions.filter { $0.kind == .flow }.flatMap(\.targets) })
        runFlows(spec.flows.map(\.id).filter { !runByBeat.contains($0) })
        let shownByBeat = Set(beats.flatMap { $0.actions.filter { $0.kind == .reveal || $0.kind == .label }.flatMap(\.targets) })
        let neverShown = spec.parts.map(\.id).filter { !templateParts.contains($0) && !isVisible($0) && !shownByBeat.contains($0) }
        if !neverShown.isEmpty {
            reveal(neverShown)
            if !isUserSteering { frameVisible(animated: true) }
        }
    }

    func perform(_ action: SceneSpec.Action, animated: Bool) {
        switch action.kind {
        case .reveal: reveal(action.targets, animated: animated)
        case .hide: hide(action.targets)
        case .cutaway: cutaway(action.targets, animated: animated)
        case .label:
            labelledParts.formUnion(action.targets)
            // Labelling a hidden part shows it: a label never points at nothing.
            reveal(action.targets.filter { !isVisible($0) }, animated: animated)
        case .flow: runFlows(action.targets)
        case .camera: if let name = action.text, let pose = spec.camera.poses[name] { move(to: pose, animated: animated) }
        case .point, .highlight: if animated { highlight(action.targets) }
        case .step: break
        }
    }

    /// Everything a beat does to the scene (the pointer and speech are the player's).
    func perform(_ beat: SceneSpec.Beat, animated: Bool) {
        for action in beat.actions { perform(action, animated: animated) }
        // New parts may have changed what there is to see: reframe (unless the user is steering).
        if !isUserSteering {
            if animated {
                // Reveals report visible once their fade passes halfway: measure as if they're done.
                let pending = beat.actions.filter { $0.kind == .reveal || $0.kind == .label }.flatMap(\.targets)
                let saved = pending.compactMap { id in contentNodes[id].map { (id, $0.opacity) } }
                for (id, _) in saved { contentNodes[id]?.opacity = 1 }
                let bounds = visibleBounds()
                for (id, opacity) in saved { contentNodes[id]?.opacity = opacity }
                if bounds != nil { frameVisible(animated: true) }
            } else {
                frameVisible(animated: false)
            }
        }
    }

    /// The user turned or zoomed the model: leave the camera alone.
    var isUserSteering = false

    /// Labels to show now: their part is visible, and a beat has named it (or none ever will).
    func visibleLabels() -> [SceneSpec.Label] {
        spec.labels.filter { label in
            isVisible(label.part) && (labelledParts.contains(label.part) || !partsEverLabelled.contains(label.part))
        }
    }

    // MARK: Positions

    /// A part's centre in world space.
    func worldCentre(of partID: String) -> SCNVector3? {
        guard let content = contentNodes[partID] else { return nil }
        let (low, high) = content.boundingBox
        let centre = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        return content.convertPosition(centre, to: nil)
    }

    /// Where a label points, in world space.
    func anchor(for label: SceneSpec.Label) -> SCNVector3? {
        if let point = label.point, let holder = partNodes[label.part] {
            return holder.convertPosition(SCNVector3(CGFloat(point.x), CGFloat(point.y), CGFloat(point.z)), to: nil)
        }
        return worldCentre(of: label.part)
    }

    func isVisible(_ partID: String) -> Bool {
        guard let content = contentNodes[partID], let holder = partNodes[partID] else { return false }
        return !holder.isHidden && content.opacity > 0.5
    }

    /// The part under a point in the view (for "click a part to ask about it").
    func part(at point: CGPoint, in view: SCNView) -> String? {
        let hits = view.hitTest(point, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue, .ignoreHiddenNodes: true])
        for hit in hits {
            var node: SCNNode? = hit.node
            while let current = node {
                if let name = current.name, name.hasPrefix("content."), let id = name.split(separator: ".", maxSplits: 1).last.map(String.init),
                   !templateParts.contains(id), contentNodes[id]?.opacity ?? 0 > 0.5 {
                    // Clones inside an array belong to the array part.
                    return id
                }
                node = current.parent
            }
        }
        return nil
    }
}
