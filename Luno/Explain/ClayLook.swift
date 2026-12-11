//
//  ClayLook.swift
//  Luno
//
//  Explain Mode (12L): the explainer's look. Matte clay colours under a
//  soft key light, a fill and sky ambient, screen-space ambient occlusion,
//  a contact shadow on an invisible floor, and diagonal hatching for cut
//  faces. A cutaway is a shader that opens a wedge of a part towards the
//  camera, growing from nothing so the inside is revealed, not swapped in.
//

import AppKit
import SceneKit

enum ClayLook {
    /// The window's canvas: warm off-white, like the LunoDS cream.
    static let canvas = NSColor(red: 0.984, green: 0.965, blue: 0.933, alpha: 1)

    static func color(_ hex: String) -> NSColor {
        let digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
        let value = UInt32(digits, radix: 16) ?? 0xD8CFC0
        return NSColor(red: CGFloat((value >> 16) & 0xFF) / 255, green: CGFloat((value >> 8) & 0xFF) / 255,
                       blue: CGFloat(value & 0xFF) / 255, alpha: 1)
    }

    static func material(_ spec: SceneSpec.Material) -> SCNMaterial {
        let material = SCNMaterial()
        material.lightingModel = .physicallyBased
        material.isDoubleSided = true
        let base = color(spec.color)
        material.diffuse.contents = spec.hatch ? hatchImage(base) : base
        if spec.hatch {
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.contentsTransform = SCNMatrix4MakeScale(6, 6, 1)
        }
        switch spec.finish {
        case .clay:
            material.roughness.contents = 0.82
            material.metalness.contents = 0.0
        case .glossy:
            material.roughness.contents = 0.32
            material.metalness.contents = 0.0
        case .metal:
            material.roughness.contents = 0.38
            material.metalness.contents = 0.85
        case .glass:
            material.roughness.contents = 0.08
            material.metalness.contents = 0.0
            material.transparencyMode = .dualLayer
        case .glow:
            material.roughness.contents = 0.6
            material.emission.contents = base
        }
        let opacity = spec.finish == .glass ? min(spec.opacity, 0.45) : spec.opacity
        if opacity < 1 {
            material.transparency = CGFloat(opacity)
            material.writesToDepthBuffer = false
        }
        return material
    }

    /// A cut face: the part's colour, lighter, with diagonal hatching.
    static func cutMaterial(for spec: SceneSpec.Material) -> SCNMaterial {
        var cut = spec
        cut.hatch = true
        cut.finish = .clay
        cut.opacity = 1
        let material = material(cut)
        material.diffuse.contents = hatchImage(color(spec.color).blended(withFraction: 0.35, of: .white) ?? color(spec.color))
        return material
    }

    /// 64 px tile: the colour with darker diagonal lines.
    static func hatchImage(_ base: NSColor) -> NSImage {
        let size = NSSize(width: 64, height: 64)
        return NSImage(size: size, flipped: false) { rect in
            base.setFill()
            rect.fill()
            (base.blended(withFraction: 0.45, of: .black) ?? .black).setStroke()
            let path = NSBezierPath()
            path.lineWidth = 5
            for offset in stride(from: -64.0, through: 64.0, by: 16.0) {
                path.move(to: NSPoint(x: offset, y: 0))
                path.line(to: NSPoint(x: offset + 64, y: 64))
            }
            path.stroke()
            return true
        }
    }

    /// Key, fill and ambient lights and a shadow-catching floor under the object.
    static func addLights(to scene: SCNScene, floorY: Float, radius: Float) {
        let key = SCNLight()
        key.type = .directional
        key.intensity = 1150
        key.color = NSColor(white: 1, alpha: 1)
        key.castsShadow = true
        key.shadowMode = .deferred
        key.shadowSampleCount = 16
        key.shadowRadius = 6
        key.shadowColor = NSColor(white: 0, alpha: 0.32)
        key.orthographicScale = CGFloat(max(radius, 0.5) * 2.4)
        key.automaticallyAdjustsShadowProjection = true
        let keyNode = SCNNode()
        keyNode.name = "light.key"
        keyNode.light = key
        keyNode.eulerAngles = SCNVector3(-1.05, 0.6, 0)
        scene.rootNode.addChildNode(keyNode)

        let fill = SCNLight()
        fill.type = .directional
        fill.intensity = 420
        fill.color = NSColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)
        let fillNode = SCNNode()
        fillNode.name = "light.fill"
        fillNode.light = fill
        fillNode.eulerAngles = SCNVector3(-0.35, -2.3, 0)
        scene.rootNode.addChildNode(fillNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.intensity = 380
        ambient.color = NSColor(red: 1, green: 0.97, blue: 0.92, alpha: 1)
        let ambientNode = SCNNode()
        ambientNode.name = "light.ambient"
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)

        // Invisible except for the shadow the object casts on it: grounds it without a visible floor.
        let floor = SCNFloor()
        floor.reflectivity = 0
        let floorMaterial = SCNMaterial()
        floorMaterial.lightingModel = .shadowOnly
        floor.materials = [floorMaterial]
        let floorNode = SCNNode(geometry: floor)
        floorNode.name = "floor"
        floorNode.position = SCNVector3(0, CGFloat(floorY), 0)
        scene.rootNode.addChildNode(floorNode)
    }

    /// Soft ambient occlusion and gentle anti-aliasing on the camera.
    static func configure(_ camera: SCNCamera) {
        camera.fieldOfView = 32
        camera.zNear = 0.05
        camera.zFar = 100
        camera.wantsHDR = true
        camera.screenSpaceAmbientOcclusionIntensity = 0.9
        camera.screenSpaceAmbientOcclusionRadius = 0.25
        camera.screenSpaceAmbientOcclusionNormalThreshold = 0.3
        camera.screenSpaceAmbientOcclusionDepthThreshold = 0.2
        camera.exposureOffset = -0.15
        camera.minimumExposure = -1
        camera.maximumExposure = 1
        camera.wantsExposureAdaptation = false
    }

    // MARK: Cutaway

    /// Opens a wedge (`cutAngle` radians, growing to 90°) of a part about its local y axis,
    /// facing the camera. Inside faces show because the materials are double sided.
    static let cutawayShader = """
    #pragma arguments
    float cutAngle;
    float cutCentre;
    #pragma body
    float4 lunoLocal = scn_node.inverseModelViewTransform * float4(_surface.position, 1.0);
    float lunoAngle = atan2(lunoLocal.z, lunoLocal.x);
    float lunoDelta = abs(atan2(sin(lunoAngle - cutCentre), cos(lunoAngle - cutCentre)));
    if (cutAngle > 0.001 && lunoDelta < cutAngle * 0.5) { discard_fragment(); }
    """

    static func enableCutaway(on node: SCNNode) {
        node.enumerateHierarchy { child, _ in
            for material in child.geometry?.materials ?? [] {
                guard material.shaderModifiers?[.surface] == nil else { continue }
                material.shaderModifiers = [.surface: cutawayShader]
                material.setValue(0.0 as Float, forKey: "cutAngle")
                material.setValue(Float(ExplainMeshes.cutCentreDegrees * .pi / 180), forKey: "cutCentre")
            }
        }
    }

    static func setCutAngle(_ radians: Float, on node: SCNNode) {
        node.enumerateHierarchy { child, _ in
            for material in child.geometry?.materials ?? [] where material.shaderModifiers?[.surface] != nil {
                material.setValue(radians, forKey: "cutAngle")
            }
        }
    }
}
