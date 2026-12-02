//
//  DictationPill.swift
//  Luno
//
//  While the dictation shortcut is held: a small bordered pill by the text
//  field being dictated into, with a mic and chunky level bars.
//

import AppKit
import ApplicationServices
import Combine
import SwiftUI

@MainActor
final class DictationPillController {
    private weak var companionManager: CompanionManager?
    private var panel: NSPanel?
    private var cancellables: Set<AnyCancellable> = []
    private let level = DictationPillLevel()

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        companionManager.$isDictating
            .removeDuplicates()
            .sink { [weak self] dictating in self?.setVisible(dictating) }
            .store(in: &cancellables)
        companionManager.$currentAudioPowerLevel
            .sink { [weak self] value in self?.level.value = value }
            .store(in: &cancellables)
    }

    private func setVisible(_ visible: Bool) {
        guard visible else { panel?.orderOut(nil); return }
        let panel = self.panel ?? makePanel()
        self.panel = panel
        panel.setFrameOrigin(Self.origin(for: panel.frame.size))
        panel.orderFrontRegardless()
    }

    private func makePanel() -> NSPanel {
        let view = DictationPillView(level: level).lunoThemed()
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.level = WindowLayoutManager.level(for: .dictationPill)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.contentView = host
        return panel
    }

    /// Just under the focused text field's top-left corner; else by the pointer.
    static func origin(for size: CGSize) -> CGPoint {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        if let app = NSWorkspace.shared.frontmostApplication, AXIsProcessTrusted() {
            let application = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(application, 0.15)
            if let focused = ComputerController.element(application, "AXFocusedUIElement"),
               let frame = ComputerController.frame(focused), frame.width > 20 {
                // Core Graphics (top-left origin) → AppKit (bottom-left origin).
                let top = mainHeight - frame.minY
                let below = top - frame.height - 6 - size.height
                return CGPoint(x: frame.minX, y: below > 0 ? below : top + 6)
            }
        }
        let mouse = NSEvent.mouseLocation
        return CGPoint(x: mouse.x + 16, y: mouse.y - size.height - 16)
    }
}

@MainActor
final class DictationPillLevel: ObservableObject {
    @Published var value: CGFloat = 0
}

struct DictationPillView: View {
    @ObservedObject var level: DictationPillLevel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            Image(systemName: "mic.fill").font(LunoDS.bodyFont(size: 12, weight: .bold)).foregroundStyle(LunoDS.Colors.onAccent)
                .frame(width: 24, height: 24)
                .background(Circle().fill(LunoDS.Colors.lunoYellow))
                .overlay(Circle().strokeBorder(palette.line, lineWidth: 2))
            Text("Dictating").font(LunoDS.bodyFont(size: 12, weight: .semibold)).foregroundStyle(palette.text)
            NotchMicLevel(level: level.value).scaleEffect(0.7)
        }
        .padding(.horizontal, LunoDS.Spacing.sm)
        .padding(.vertical, 6)
        .background(Capsule(style: .circular).fill(palette.shadow).offset(LunoDS.Shadow.small))
        .background(Capsule(style: .circular).fill(palette.surface))
        .overlay(Capsule(style: .circular).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
        .padding(.trailing, LunoDS.Shadow.small.width)
        .padding(.bottom, LunoDS.Shadow.small.height)
        .fixedSize()
    }
}
