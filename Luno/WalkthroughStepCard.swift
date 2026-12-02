//
//  WalkthroughStepCard.swift
//  Luno
//
//  While a lesson runs: a floating card with "Step 2 of 5", a progress bar,
//  the step's instruction in large type, and Back / Next / Stop. Buttons
//  send the same commands as saying "next", "go back" or "stop".
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class WalkthroughStepCardController {
    private let session: WalkthroughSession
    private var panel: LunoPanel?
    private var cancellable: AnyCancellable?
    static let size = CGSize(width: 380, height: 236)

    init(session: WalkthroughSession) {
        self.session = session
        cancellable = session.$pack.combineLatest(session.$phase)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pack, phase in self?.update(isRunning: pack != nil && phase != .idle) }
    }

    private func update(isRunning: Bool) {
        if isRunning {
            if panel == nil {
                let panel = LunoPanel(size: Self.size) { WalkthroughStepCardView(session: self.session) }
                panel.level = WindowLayoutManager.level(for: .walkthroughCard)
                self.panel = panel
            }
            guard let panel, !panel.isVisible, let screen = NSScreen.main else { return }
            let area = screen.visibleFrame
            panel.setFrameOrigin(CGPoint(x: area.maxX - panel.frame.width - 16, y: area.maxY - panel.frame.height - 16))
            // Escape twice hides the card; the lesson goes on ("stop" ends it), and the next step shows it again.
            OverlayRegistry.shared.register("walkthrough-card", kind: .walkthroughCard, owner: "walkthrough", window: panel) { [weak self] in
                self?.panel?.orderOut(nil)
            }
            panel.orderFrontRegardless()
        } else {
            panel?.closeAnimated()
            panel = nil
            OverlayRegistry.shared.unregister("walkthrough-card")
        }
    }
}

struct WalkthroughStepCardView: View {
    @ObservedObject var session: WalkthroughSession
    @Environment(\.lunoPalette) private var palette

    private var instruction: String {
        guard let pack = session.pack, pack.steps.indices.contains(session.currentStepIndex) else { return "Planning the steps…" }
        return pack.steps[session.currentStepIndex].instruction
    }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoMascotView(state: session.phase == .checking ? .thinking : .drawing, size: 34)
                LunoChip(title: session.stepCount > 0 ? "Step \(session.currentStepNumber) of \(session.stepCount)" : "Planning",
                         fill: LunoDS.Colors.lunoYellow)
                Text(session.title ?? "").lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                Spacer()
            }
            LunoProgressBar(value: session.stepCount > 0 ? Double(session.currentStepNumber) / Double(session.stepCount) : 0.05,
                            fill: LunoDS.Colors.researchGreen, height: 12)
            Text(instruction)
                .font(LunoDS.headingFont(size: 19))
                .tracking(-0.3)
                .foregroundStyle(palette.text)
                .lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
                .id(session.currentStepIndex)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoButton(title: "Back", systemImage: "chevron.left", size: .small) { _ = session.handle(.back) }
                    .disabled(session.currentStepIndex == 0)
                LunoButton(title: "Next", systemImage: "chevron.right", kind: .primary, size: .small) { _ = session.handle(.next) }
                Spacer()
                LunoButton(title: "Stop", systemImage: "stop.fill", kind: .danger, size: .small) { session.stop() }
            }
        }
        .padding(LunoDS.Spacing.md)
        .animation(LunoDS.Motion.stateChange, value: session.currentStepIndex)
    }
}
