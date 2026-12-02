//
//  FileCard.swift
//  Luno
//
//  "Made Black holes.pdf on your Desktop" with Open and Show in Finder,
//  next to the cursor. It goes away by itself after a while.
//

import AppKit
import SwiftUI

@MainActor
final class FileCardController {
    private var panel: NSPanel?
    private var hideTask: Task<Void, Never>?
    /// How long the card stays (tests shorten it).
    var visibleFor: Duration = .seconds(15)

    func show(_ url: URL, near point: CGPoint = NSEvent.mouseLocation) {
        hide()
        let card = FileCardView(url: url, open: { [weak self] in
            NSWorkspace.shared.open(url)
            self?.hide()
        }, reveal: { [weak self] in
            NSWorkspace.shared.activateFileViewerSelecting([url])
            self?.hide()
        }, close: { [weak self] in self?.hide() })
        let dragger = CardPanelDragger()
        let host = NSHostingView(rootView: card.overlayDraggable(dragger).lunoThemed())
        let size = host.fittingSize
        let panel = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.level = WindowLayoutManager.level(for: .fileCard)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = host
        let screen = NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
        var origin = CGPoint(x: point.x + 24, y: point.y - size.height - 24)
        if let visible = screen?.visibleFrame {
            origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
            origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        }
        panel.setFrameOrigin(origin)
        dragger.panel = panel
        panel.orderFrontRegardless()
        self.panel = panel
        OverlayRegistry.shared.register("file-card", kind: .fileCard, owner: "files", window: panel) { [weak self] in self?.hide() }
        let duration = visibleFor
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.hide()
        }
    }

    func hide() {
        hideTask?.cancel()
        OverlayRegistry.shared.unregister("file-card")
        panel?.orderOut(nil)
        panel = nil
    }

    var isVisible: Bool { panel?.isVisible == true }
}

struct FileCardView: View {
    let url: URL
    let open: () -> Void
    let reveal: () -> Void
    let close: () -> Void
    @Environment(\.lunoPalette) private var palette

    private var place: String {
        let folder = url.deletingLastPathComponent()
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return folder.path == home + "/Desktop" ? "on your Desktop" : "in " + folder.path.replacingOccurrences(of: home, with: "~")
    }

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.md) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path))
                .resizable().frame(width: 44, height: 44)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                Text(url.lastPathComponent).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                Text("Saved \(place)").lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(1)
                HStack(spacing: LunoDS.Spacing.sm) {
                    LunoButton(title: "Open", systemImage: "arrow.up.forward.app", kind: .primary, size: .small, action: open)
                    LunoButton(title: "Show in Finder", systemImage: "folder", size: .small, action: reveal)
                }
                .padding(.top, LunoDS.Spacing.xs)
            }
            LunoIconButton(systemImage: "xmark", help: "Close", size: .small, action: close)
        }
        .padding(LunoDS.Spacing.lg)
        .frame(width: 380, alignment: .leading)
        .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
        .padding(.trailing, LunoDS.Shadow.large.width + 2)
        .padding(.bottom, LunoDS.Shadow.large.height + 2)
    }
}
