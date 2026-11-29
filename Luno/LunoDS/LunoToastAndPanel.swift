//
//  LunoToastAndPanel.swift
//  Luno
//
//  Toasts (pop in from the top right with a bounce, coloured by kind) and
//  LunoPanel, the floating NSPanel wrapper that gives any window the cream
//  ground, 3 pt outline, big hard shadow and 24 pt corners.
//

import AppKit
import Combine
import QuartzCore
import SwiftUI

// MARK: - Toasts

struct LunoToastMessage: Identifiable, Equatable {
    enum Kind { case success, error, info }
    let id = UUID()
    let kind: Kind
    let title: String
    var detail: String?

    var fill: Color {
        switch kind {
        case .success: LunoDS.Colors.researchGreen
        case .error: LunoDS.Colors.errorRed
        case .info: LunoDS.Colors.lunoYellow
        }
    }

    var systemImage: String {
        switch kind {
        case .success: "checkmark"
        case .error: "exclamationmark"
        case .info: "sparkle"
        }
    }
}

/// Holds the toasts on screen; each one leaves after a few seconds unless
/// the pointer is resting on it.
@MainActor
final class LunoToastCenter: ObservableObject {
    @Published private(set) var toasts: [LunoToastMessage] = []
    var visibleSeconds: Double = 4
    private var hovered: Set<UUID> = []

    func show(_ toast: LunoToastMessage) {
        toasts.insert(toast, at: 0)
        if toasts.count > 3 { toasts.removeLast(toasts.count - 3) }
        scheduleDismiss(toast.id)
    }

    func dismiss(_ id: UUID) { toasts.removeAll { $0.id == id } }

    func setHovered(_ id: UUID, _ isHovered: Bool) {
        if isHovered { hovered.insert(id) } else { hovered.remove(id); scheduleDismiss(id) }
    }

    private func scheduleDismiss(_ id: UUID) {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(self?.visibleSeconds ?? 4))
            guard let self, !self.hovered.contains(id) else { return }
            self.dismiss(id)
        }
    }
}

struct LunoToastView: View {
    @Environment(\.lunoPalette) private var palette
    let toast: LunoToastMessage
    var onDismiss: () -> Void = {}

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
            Image(systemName: toast.systemImage)
                .font(LunoDS.bodyFont(size: 13, weight: .bold))
                .foregroundStyle(LunoDS.Colors.onAccent)
                .frame(width: 28, height: 28)
                .background(Circle().fill(toast.fill))
                .overlay(Circle().strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title).lunoText(.headline).foregroundStyle(palette.text)
                if let detail = toast.detail {
                    Text(detail).lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            Button(action: onDismiss) { Image(systemName: "xmark").font(LunoDS.bodyFont(size: 11, weight: .bold)) }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryText)
                .lunoPointerCursor()
                .accessibilityLabel("Dismiss")
        }
        .padding(LunoDS.Spacing.sm)
        .frame(width: 300, alignment: .leading)
        .lunoSurface(radius: LunoDS.Radius.card, border: LunoDS.Border.large, shadow: LunoDS.Shadow.small)
    }
}

/// Lays the center's toasts in the top right corner of whatever it overlays.
struct LunoToastStack: View {
    @ObservedObject var center: LunoToastCenter
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: LunoDS.Spacing.sm) {
            ForEach(center.toasts) { toast in
                LunoToastView(toast: toast) { withAnimation(LunoDS.Motion.popOut) { center.dismiss(toast.id) } }
                    .onHover { center.setHovered(toast.id, $0) }
                    .transition(reduceMotion ? .opacity
                                : .asymmetric(insertion: .move(edge: .top).combined(with: .lunoPop(anchor: .topTrailing)),
                                              removal: .lunoPop(anchor: .topTrailing)))
            }
        }
        .animation(LunoDS.Motion.popIn, value: center.toasts)
        .padding(LunoDS.Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}

// MARK: - LunoPanel

/// A borderless floating panel whose content is drawn as a neo brutal panel:
/// cream ground, 3 pt outline, 6/7 hard shadow and 24 pt corners. The window
/// itself is clear and has no system shadow, so the hard shadow is the only one.
@MainActor
final class LunoPanel: NSPanel {
    static let shadowInset = LunoDS.Shadow.large

    init<Content: View>(size: CGSize, palette: LunoPalette = .light, activates: Bool = false, @ViewBuilder content: () -> Content) {
        let contentSize = CGSize(width: size.width + Self.shadowInset.width, height: size.height + Self.shadowInset.height)
        super.init(contentRect: CGRect(origin: .zero, size: contentSize),
                   styleMask: activates ? [.borderless] : [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = .floating
        isMovableByWindowBackground = true
        hidesOnDeactivate = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let root = LunoPanelChrome(size: size) { content() }.lunoPalette(palette)
        contentView = NSHostingView(rootView: root)
    }

    override var canBecomeKey: Bool { true }

    /// Closes the way LunoDS popups close: a 160 ms fade (no fade with Reduce Motion).
    func closeAnimated(then completion: (() -> Void)? = nil) {
        guard isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            orderOut(nil); completion?(); return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeOut)
            animator().alphaValue = 0
        }
        // Finish on the main actor once the fade is done.
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(170))
            self?.orderOut(nil)
            self?.alphaValue = 1
            completion?()
        }
    }
}

/// The panel's look, usable inside any window.
struct LunoPanelChrome<Content: View>: View {
    @Environment(\.lunoPalette) private var palette
    let size: CGSize?
    @ViewBuilder let content: Content

    var body: some View {
        content
            .frame(width: size?.width, height: size?.height, alignment: .topLeading)
            .background(palette.background)
            .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.panel, style: .continuous))
            .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
            .padding(.trailing, LunoDS.Shadow.large.width)
            .padding(.bottom, LunoDS.Shadow.large.height)
            .lunoPopInOnAppear(anchor: .top)
    }
}

// MARK: - Toasts on screen

/// A click-through window in the top-right corner that shows the center's
/// toasts. Toasts themselves take clicks (dismiss, hover to keep).
@MainActor
final class LunoToastPresenter {
    let center = LunoToastCenter()
    private var panel: NSPanel?
    private var cancellable: AnyCancellable?

    init() {
        cancellable = center.$toasts.sink { [weak self] toasts in self?.update(visible: !toasts.isEmpty) }
    }

    func show(_ kind: LunoToastMessage.Kind, _ title: String, detail: String? = nil) {
        center.show(LunoToastMessage(kind: kind, title: title, detail: detail))
    }

    private func update(visible: Bool) {
        if visible {
            let panel = self.panel ?? makePanel()
            self.panel = panel
            if let screen = NSScreen.main {
                let area = screen.visibleFrame
                panel.setFrame(CGRect(x: area.maxX - 360, y: area.maxY - 420, width: 360, height: 420), display: true)
            }
            panel.orderFrontRegardless()
        } else {
            // Let the last toast's exit play first.
            Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, self.center.toasts.isEmpty else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = NSHostingView(rootView: LunoToastStack(center: center).lunoPalette(.light))
        return panel
    }
}
