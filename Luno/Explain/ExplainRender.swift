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
