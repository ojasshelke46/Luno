//
//  DiagramCard.swift
//  Luno
//
//  The DiagramCard: a LunoDS card near the cursor with the rendered diagram,
//  the step it's on, and the details. Pin keeps it through the next
//  question, expand opens it large in its own window, export saves a PNG or
//  PDF, and save puts the picture into the chat. Dragged like answer cards.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class DiagramCardController: ObservableObject {
    @Published private(set) var spec: DiagramSpec?
    @Published private(set) var step = -1
    @Published private(set) var isPinned = false
    @Published private(set) var savedToChat = false
    @Published var showsDetails = false
    @Published private(set) var diagramHeight: CGFloat = 320
    private(set) var renderer = DiagramRenderer()
    private var panel: NSPanel?
    private var expandedWindow: NSWindow?
    private var expandedRenderer: DiagramRenderer?
    private let dragger = CardPanelDragger()
    /// Set by the manager: the picture (PNG) and the spec go into the chat.
    var onSaveToChat: ((DiagramSpec, Data?) -> Void)?
    /// For harnesses and the debug panel.
    private(set) var renderedAt: Date?

    static let width: CGFloat = 520

    var isShowing: Bool { panel?.isVisible == true }

    func show(_ spec: DiagramSpec, near mouse: CGPoint = NSEvent.mouseLocation, stepByStep: Bool = true) {
        close(force: true)
        self.spec = spec
        step = -1
        savedToChat = false
        renderer = DiagramRenderer()
        renderer.onRendered = { [weak self] size in
            guard let self else { return }
            renderedAt = Date()
            // The diagram scaled to the card's width, within the screen.
            let scale = min(1, (Self.width - 40) / max(size.width, 1))
            diagramHeight = min(max(size.height * scale, 160), (NSScreen.main?.visibleFrame.height ?? 900) * 0.62)
            resize()
        }
        renderer.render(spec, stepByStep: stepByStep)
        let panel = makePanel()
        panel.identifier = NSUserInterfaceItemIdentifier("LunoDiagramCard")
        panel.contentView = CardHostingFirstMouseView(rootView: AnyView(DiagramCardView(controller: self, dragger: dragger).lunoThemed()))
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = (screen?.visibleFrame ?? .zero).insetBy(dx: 12, dy: 12)
        let height = min(area.height, diagramHeight + 150)
        // Beside the cursor, kept on the display; the user's spot wins once they've dragged a card.
        var x = mouse.x + 24
        if x + Self.width > area.maxX { x = mouse.x - Self.width - 24 }
        let frame = CGRect(x: max(area.minX, min(x, area.maxX - Self.width)), y: max(area.minY, min(mouse.y - height / 2, area.maxY - height)),
                           width: Self.width, height: height)
        panel.setFrame(frame, display: true)
        // With its frame, so the layout manager can move it off drawings and the user's work.
        OverlayRegistry.shared.register("diagram-card", kind: .diagramCard, owner: "diagrams", window: panel) { [weak self] in self?.close(force: true) }
        panel.orderFrontRegardless()
        dragger.panel = panel
        self.panel = panel
    }

    private func resize() {
        guard let panel else { return }
        let height = min((panel.screen ?? NSScreen.main)?.visibleFrame.height ?? 900, diagramHeight + (showsDetails ? 320 : 150))
        var frame = panel.frame
        frame.origin.y += frame.height - height
        frame.size.height = height
        panel.setFrame(frame, display: true, animate: false)
    }

    func toggleDetails() {
        showsDetails.toggle()
        resize()
    }

    func reveal(step: Int) {
        self.step = step
        renderer.reveal(step: step)
        expandedRenderer?.reveal(step: step)
    }

    /// The explanation ended: everything visible, nothing pulsing.
    func finish() {
        if let spec { step = spec.steps.count - 1 }
        renderer.showAll()
        expandedRenderer?.showAll()
    }

    func togglePin() { isPinned.toggle() }

    /// A new question closes an unpinned diagram.
    func beginQuestion() {
        if !isPinned { close(force: true) }
    }

    func close(force: Bool = false) {
        guard force || !isPinned else { return }
        OverlayRegistry.shared.unregister("diagram-card")
        panel?.orderOut(nil)
        panel = nil
        expandedWindow?.orderOut(nil)
        expandedWindow = nil
        expandedRenderer = nil
        isPinned = false
    }

    /// The diagram large, in a normal resizable window.
    func expand() {
        guard let spec else { return }
        if let expandedWindow { expandedWindow.makeKeyAndOrderFront(nil); NSApp.activate(); return }
        let big = DiagramRenderer()
        big.render(spec, stepByStep: false)
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 960, height: 760), styleMask: [.titled, .closable, .resizable, .miniaturizable],
                              backing: .buffered, defer: false)
        window.title = spec.title
        window.isReleasedWhenClosed = false
        window.contentView = big.webView
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
        expandedWindow = window
        expandedRenderer = big
    }

    func export(as type: UTType) {
        guard let spec else { return }
        Task {
            let data = type == .pdf ? await renderer.pdfData() : await renderer.pngData()
            guard let data else { return }
            let save = NSSavePanel()
            save.allowedContentTypes = [type]
            save.nameFieldStringValue = DiagramCardController.fileName(for: spec.title) + (type == .pdf ? ".pdf" : ".png")
            save.directoryURL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
            NSApp.activate()
            if save.runModal() == .OK, let url = save.url { try? data.write(to: url) }
        }
    }

    func saveToChat() {
        guard let spec, !savedToChat else { return }
        Task {
            let picture = await renderer.pngData()
            onSaveToChat?(spec, picture)
            savedToChat = true
        }
    }

    nonisolated static func fileName(for title: String) -> String {
        let cleaned = title.components(separatedBy: CharacterSet(charactersIn: "/:\\\\?%*|\"<>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "Luno diagram" : String(cleaned.prefix(60))
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hidesOnDeactivate = false
        panel.level = WindowLayoutManager.level(for: .diagramCard)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }
}

private struct DiagramCardView: View {
    @ObservedObject var controller: DiagramCardController
    let dragger: CardPanelDragger
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(tab: LunoDS.Colors.lunoYellow) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                HStack(alignment: .center, spacing: LunoDS.Spacing.xs) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: controller.spec?.title ?? "Diagram").lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                        if let spec = controller.spec, spec.steps.count > 1 {
                            Text(controller.step < 0 ? "\(spec.steps.count) steps" : "Step \(min(controller.step + 1, spec.steps.count)) of \(spec.steps.count)")
                                .lunoText(.caption).foregroundStyle(palette.secondaryText)
                        }
                    }
                    .onContinuousHover { phase in if case .active = phase { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
                    Spacer(minLength: LunoDS.Spacing.xxs)
                    LunoIconButton(systemImage: controller.isPinned ? "pin.fill" : "pin", help: controller.isPinned ? "Unpin" : "Keep it through the next question",
                                   size: .small) { controller.togglePin() }
                        .accessibilityLabel(controller.isPinned ? "Unpin diagram" : "Pin diagram")
                    LunoIconButton(systemImage: "arrow.up.left.and.arrow.down.right", help: "Open it large", size: .small) { controller.expand() }
                        .accessibilityLabel("Expand diagram")
                    Menu {
                        Button("Save as PNG…") { controller.export(as: .png) }
                        Button("Save as PDF…") { controller.export(as: .pdf) }
                    } label: {
                        Image(systemName: "square.and.arrow.down").font(LunoDS.bodyFont(size: 12, weight: .bold)).foregroundStyle(palette.text)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .lunoPointerCursor()
                    .help("Export as PNG or PDF")
                    .accessibilityLabel("Export diagram")
                    LunoIconButton(systemImage: controller.savedToChat ? "checkmark.bubble.fill" : "text.bubble", help: controller.savedToChat ? "Saved in the chat" : "Save the picture into the chat",
                                   size: .small) { controller.saveToChat() }
                        .accessibilityLabel("Save diagram to chat")
                    LunoIconButton(systemImage: "xmark", help: "Close", size: .small) { controller.close(force: true) }
                        .accessibilityLabel("Close diagram")
                }
                DiagramWebView(renderer: controller.renderer)
                    .frame(height: controller.diagramHeight)
                    .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.button, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.button, style: .continuous).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                if let details = controller.spec?.details, !details.isEmpty {
                    Button { controller.toggleDetails() } label: {
                        Label(controller.showsDetails ? "Hide details" : "Details", systemImage: controller.showsDetails ? "chevron.up" : "chevron.down")
                            .lunoText(.caption).foregroundStyle(palette.text)
                    }
                    .buttonStyle(.plain)
                    .lunoPointerCursor()
                    if controller.showsDetails {
                        ScrollView { CardBlocksView(blocks: CardBlock.parse(details)) }.frame(maxHeight: 170).scrollIndicators(.never)
                    }
                }
            }
        }
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in dragger.changed(translationSoFar: value.translation) }
            .onEnded { _ in dragger.ended() })
        .padding(.trailing, LunoDS.Shadow.small.width + 2)
        .padding(.bottom, LunoDS.Shadow.small.height + 2)
    }
}

/// Takes the first click without the panel becoming key first. Not generic: Swift 6.3's optimizer
/// crashes inlining a generic NSHostingView subclass's deinit in Release builds.
private final class CardHostingFirstMouseView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
