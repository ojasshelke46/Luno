//
//  ExplainRender.swift
//  Luno
//
//  Explain Mode (12L): the explainer drawn off screen, labels included.
//  Used for Save as PNG, the GIF and MP4 frames, and the snapshot harness.
//

import AppKit
import Metal
import SceneKit
import os

@MainActor
enum ExplainRender {
    private static var sharedRenderer: SCNRenderer?

    private static func renderer() -> SCNRenderer? {
        if let sharedRenderer { return sharedRenderer }
        guard let device = MTLCreateSystemDefaultDevice() else { return nil }
        let renderer = SCNRenderer(device: device, options: nil)
        sharedRenderer = renderer
        return renderer
    }

    /// Where each visible label's anchor lands in an image of `size` (top-left origin).
    /// Projects world points to view points (bottom-left origin, z in 0...1 when in front) with the camera's
    /// own matrices. `SCNView.projectPoint` takes the scene lock, which the render thread holds for a whole
    /// multisampled frame: thirty calls a second from the label timer queued the main thread behind it and
    /// dropped every frame on screen to ~80 ms while a scene was open.
    /// `cameraWorldTransform` is the camera as last drawn (`ExplainCameraSampler`); reading the presentation
    /// node here would take the same lock.
    static func projector(camera cameraNode: SCNNode, cameraWorldTransform: simd_float4x4? = nil, size: CGSize) -> ((SCNVector3) -> SCNVector3)? {
        guard let camera = cameraNode.camera, size.width > 0, size.height > 0 else { return nil }
        let worldToView = (cameraWorldTransform ?? cameraNode.simdWorldTransform).inverse
        let viewToClip = simd_float4x4(camera.projectionTransform(withViewportSize: size))
        let worldToClip = viewToClip * worldToView
        return { world in
            let clip = worldToClip * SIMD4<Float>(Float(world.x), Float(world.y), Float(world.z), 1)
            // Behind the camera: outside the 0...1 range callers already skip.
            guard clip.w > 0 else { return SCNVector3(0, 0, -1) }
            let normalizedX = clip.x / clip.w
            let normalizedY = clip.y / clip.w
            return SCNVector3(CGFloat((normalizedX + 1) / 2) * size.width, CGFloat((normalizedY + 1) / 2) * size.height, 0.5)
        }
    }

    static func projectedLabels(of explainScene: ExplainScene, size: CGSize, project: (SCNVector3) -> SCNVector3) -> [LabelLayout.Placed] {
        let visible = explainScene.visibleLabels()
        var inputs: [LabelLayout.Input] = []
        for (index, label) in visible.enumerated() {
            guard let world = explainScene.anchor(for: label) else { continue }
            let projected = project(world)
            // Behind the camera.
            guard projected.z > 0, projected.z < 1 else { continue }
            inputs.append(.init(id: "\(index)|\(label.text)", anchor: CGPoint(x: CGFloat(projected.x), y: size.height - CGFloat(projected.y)),
                                size: ExplainLabelFont.size(of: label.text), side: label.side))
        }
        let centre: CGPoint = {
            let origin = project(SCNVector3(0, 0, 0))
            return CGPoint(x: CGFloat(origin.x), y: size.height - CGFloat(origin.y))
        }()
        return LabelLayout.solve(inputs, centre: centre, bounds: CGRect(origin: .zero, size: size))
    }

    /// The scene at `time` seconds of its animations, with labels, as an image.
    static func image(of explainScene: ExplainScene, size: CGSize, time: TimeInterval = 0, scale: CGFloat = 2, drawsLabels: Bool = true) -> (image: NSImage, labels: [LabelLayout.Placed])? {
        guard let renderer = renderer() else { return nil }
        renderer.scene = explainScene.scene
        renderer.pointOfView = explainScene.cameraNode
        let pixelSize = CGSize(width: size.width * scale, height: size.height * scale)
        let base = renderer.snapshot(atTime: time, with: pixelSize, antialiasingMode: .multisampling4X)
        let labels = projectedLabels(of: explainScene, size: size) { world in
            let projected = renderer.projectPoint(world)
            // The renderer projects in pixels; labels are laid out in points.
            return SCNVector3(projected.x / scale, projected.y / scale, projected.z)
        }
        let composed = NSImage(size: pixelSize, flipped: true) { rect in
            base.draw(in: rect, from: .zero, operation: .copy, fraction: 1, respectFlipped: true, hints: nil)
            let context = NSGraphicsContext.current?.cgContext
            context?.scaleBy(x: scale, y: scale)
            let ink = LunoDS.Explain.labelInk
            for label in labels where drawsLabels {
                let line = NSBezierPath()
                line.lineWidth = 1.4
                line.lineCapStyle = .round
                line.move(to: label.anchor)
                line.line(to: label.attach)
                ink.withAlphaComponent(0.8).setStroke()
                line.stroke()
                ink.setFill()
                NSBezierPath(ovalIn: CGRect(x: label.anchor.x - 2.5, y: label.anchor.y - 2.5, width: 5, height: 5)).fill()
                let text = label.id.split(separator: "|", maxSplits: 1).last.map(String.init) ?? ""
                (text as NSString).draw(in: label.frame, withAttributes: [.font: ExplainLabelFont.nsFont, .foregroundColor: ink])
            }
            return true
        }
        return (composed, labels)
    }

    static func pngData(_ image: NSImage) -> Data? {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return NSBitmapImageRep(cgImage: cgImage).representation(using: .png, properties: [:])
    }
}

/// Records the camera's on-screen transform on the render thread, which already holds the scene lock, so
/// the main thread can project labels without waiting for a frame to finish drawing.
nonisolated final class ExplainCameraSampler: NSObject, SCNSceneRendererDelegate, Sendable {
    private let latest = OSAllocatedUnfairLock<simd_float4x4?>(initialState: nil)

    var cameraWorldTransform: simd_float4x4? { latest.withLock { $0 } }

    func reset() { latest.withLock { $0 = nil } }

    func renderer(_ renderer: any SCNSceneRenderer, willRenderScene scene: SCNScene, atTime time: TimeInterval) {
        guard let pointOfView = renderer.pointOfView else { return }
        let transform = pointOfView.presentation.simdWorldTransform
        latest.withLock { $0 = transform }
    }
}
