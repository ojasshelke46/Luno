//
//  FlowArrows.swift
//  Luno
//
//  Explain Mode (12L): movement through the object (air, blood, current,
//  data) as a faint guide tube with arrowheads, beads or a pulse sliding
//  along it. Motion is keyframed with Core Animation so nothing runs a
//  closure on SceneKit's render thread.
//

import AppKit
import QuartzCore
import SceneKit
import simd

@MainActor
enum FlowArrows {
    /// Samples of the smoothed path (object space) and their unit tangents.
    nonisolated static func samples(_ flow: SceneSpec.Flow) -> (points: [SIMD3<Float>], tangents: [SIMD3<Float>], length: Float) {
        let raw = flow.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }
        let points = ExplainMeshes.catmullRom3(raw, samplesPerSegment: 12, closed: false)
        guard points.count >= 2 else { return (points, points.map { _ in SIMD3(0, 1, 0) }, 0) }
        var tangents: [SIMD3<Float>] = []
        var length: Float = 0
        for index in points.indices {
            let before = points[max(index - 1, 0)], after = points[min(index + 1, points.count - 1)]
            let direction = after - before
            tangents.append(simd_length(direction) > 1e-6 ? simd_normalize(direction) : SIMD3(0, 1, 0))
            if index > 0 { length += simd_distance(points[index], points[index - 1]) }
        }
        return (points, tangents, length)
    }

    static func node(for flow: SceneSpec.Flow) -> SCNNode {
        let root = SCNNode()
        let (points, tangents, length) = samples(flow)
        guard points.count >= 2, length > 1e-4 else { return root }
        let color = ClayLook.color(flow.color)
        let thickness = max(length * 0.008, 0.006)

        // The guide: a thin, faint tube along the whole path.
        let guideMaterial = SCNMaterial()
        guideMaterial.lightingModel = .constant
        guideMaterial.diffuse.contents = color.withAlphaComponent(0.35)
        guideMaterial.writesToDepthBuffer = false
        let guideMesh = ExplainMeshes.tube(points: flow.path.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) }, radius: thickness, closed: false, sides: 8)
        let guide = SCNNode(geometry: ExplainScene.geometry(from: guideMesh, surface: guideMaterial, cut: guideMaterial))
        guide.castsShadow = false
        root.addChildNode(guide)

        // Movers: arrowheads, beads, or one long pulse.
        let moverCount = flow.kind == .pulse ? 1 : min(8, max(2, Int(length / 0.35)))
        let duration = Double(length) / (0.55 * max(flow.speed, 0.1))
        let moverGeometry: SCNGeometry
        switch flow.kind {
        case .arrows:
            moverGeometry = SCNCone(topRadius: 0, bottomRadius: CGFloat(thickness * 4.5), height: CGFloat(thickness * 10))
        case .particles:
            moverGeometry = SCNSphere(radius: CGFloat(thickness * 2.6))
        case .pulse:
            moverGeometry = SCNSphere(radius: CGFloat(thickness * 4))
        }
        let moverMaterial = SCNMaterial()
        moverMaterial.lightingModel = .physicallyBased
        moverMaterial.diffuse.contents = color
        moverMaterial.emission.contents = color.withAlphaComponent(0.35)
        moverMaterial.roughness.contents = 0.5
        moverGeometry.materials = [moverMaterial]

        let positions = points.map { NSValue(scnVector3: SCNVector3(CGFloat($0.x), CGFloat($0.y), CGFloat($0.z))) }
        let orientations = tangents.map { tangent -> NSValue in
            // Cones point up (+y); turn each to the path's direction.
            let rotation = simd_quatf(from: SIMD3(0, 1, 0), to: tangent)
            return NSValue(scnVector4: SCNVector4(CGFloat(rotation.imag.x), CGFloat(rotation.imag.y), CGFloat(rotation.imag.z), CGFloat(rotation.real)))
        }
        for index in 0..<moverCount {
            let mover = SCNNode(geometry: moverGeometry)
            mover.castsShadow = false
            let move = CAKeyframeAnimation(keyPath: "position")
            move.values = positions
            move.duration = duration
            move.repeatCount = .infinity
            move.calculationMode = .linear
            move.timeOffset = duration * Double(index) / Double(moverCount)
            mover.addAnimation(SCNAnimation(caAnimation: move), forKey: "move")
            if flow.kind == .arrows {
                let turn = CAKeyframeAnimation(keyPath: "orientation")
                turn.values = orientations
                turn.duration = duration
                turn.repeatCount = .infinity
                turn.timeOffset = move.timeOffset
                mover.addAnimation(SCNAnimation(caAnimation: turn), forKey: "turn")
            }
            if flow.kind == .pulse {
                let breathe = CABasicAnimation(keyPath: "scale")
                breathe.fromValue = NSValue(scnVector3: SCNVector3(0.7, 0.7, 0.7))
                breathe.toValue = NSValue(scnVector3: SCNVector3(1.3, 1.3, 1.3))
                breathe.duration = 0.6
                breathe.autoreverses = true
                breathe.repeatCount = .infinity
                mover.addAnimation(SCNAnimation(caAnimation: breathe), forKey: "breathe")
            }
            mover.position = SCNVector3(CGFloat(points[0].x), CGFloat(points[0].y), CGFloat(points[0].z))
            root.addChildNode(mover)
        }
        return root
    }
}
