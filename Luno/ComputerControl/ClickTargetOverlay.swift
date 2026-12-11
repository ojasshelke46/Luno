//
//  ClickTargetOverlay.swift
//  Luno
//
//  Prompt 12K debug aid: with "Show click targets" on (Option-click the menu
//  bar icon), every computer-task click flashes a ring and its label where
//  Luno is about to act, so a wrong target is visible at once. Off by default.
//

import AppKit

@MainActor
enum ClickTargetOverlay {
    static let enabledKey = "debugShowClickTargets"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: enabledKey) }
    private static var panels: [NSPanel] = []

    /// `point` is global, top-left origin (Core Graphics), like every action target.
    static func flash(at point: CGPoint, label: String) {
        guard isEnabled, let primary = NSScreen.screens.first else { return }
        let appKitPoint = CGPoint(x: point.x, y: primary.frame.maxY - point.y)
        let size = CGSize(width: 220, height: 56)
        let panel = NSPanel(contentRect: CGRect(x: appKitPoint.x - 22, y: appKitPoint.y - 22, width: size.width, height: size.height),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.level = .screenSaver
        panel.ignoresMouseEvents = true
        panel.collectionBehavior = [.canJoinAllSpaces, .transient]
        let view = NSView(frame: CGRect(origin: .zero, size: size))
        view.wantsLayer = true
        let ring = CAShapeLayer()
        ring.path = CGPath(ellipseIn: CGRect(x: 6, y: 6, width: 32, height: 32), transform: nil)
        ring.strokeColor = NSColor.systemRed.cgColor
        ring.fillColor = NSColor.systemRed.withAlphaComponent(0.15).cgColor
        ring.lineWidth = 3
        view.layer?.addSublayer(ring)
        let text = NSTextField(labelWithString: String(label.prefix(28)))
        text.font = .monospacedSystemFont(ofSize: 11, weight: .semibold)
        text.textColor = .white
        text.drawsBackground = true
        text.backgroundColor = NSColor.systemRed
        text.frame = CGRect(x: 44, y: 14, width: 170, height: 16)
        view.addSubview(text)
        panel.contentView = view
        panel.orderFrontRegardless()
        panels.append(panel)
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            panel.orderOut(nil)
            panels.removeAll { $0 === panel }
        }
    }
}
