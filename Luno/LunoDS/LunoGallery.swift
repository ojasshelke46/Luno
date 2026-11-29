//
//  LunoGallery.swift
//  Luno
//
//  The Luno Gallery (Option + Shift + click the menu bar icon): every LunoDS
//  token and component with Luno's real content, in light, dark or both side
//  by side. This is where the design is reviewed.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class LunoGalleryWindowController {
    private var window: NSWindow?

    func show() {
        if window == nil {
            let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 1180, height: 860),
                                  styleMask: [.titled, .closable, .resizable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.title = "Luno Gallery"
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(LunoPalette.light.background)
            window.contentView = NSHostingView(rootView: LunoGalleryView())
            window.center()
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

enum LunoGalleryMode: Hashable { case light, dark, both }

struct LunoGalleryView: View {
    @State private var mode: LunoGalleryMode = .light
    @StateObject private var toasts = LunoToastCenter()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: LunoDS.Spacing.md) {
                LunoSparkle().fill(LunoDS.Colors.lunoYellow)
                    .overlay(LunoSparkle().stroke(LunoDS.Colors.ink, lineWidth: 2))
                    .frame(width: 26, height: 26)
                Text("Luno Gallery").lunoText(.title).foregroundStyle(LunoPalette.light.text)
                Spacer()
                LunoTabs(options: [(LunoGalleryMode.light, "Light"), (.dark, "Dark"), (.both, "Side by side")], selection: $mode)
            }
            .padding(.horizontal, LunoDS.Spacing.lg)
            .padding(.vertical, LunoDS.Spacing.md)
            .background(LunoPalette.light.background)
            .overlay(alignment: .bottom) { Rectangle().fill(LunoDS.Colors.ink).frame(height: LunoDS.Border.large) }
            .lunoPalette(.light)

            ScrollView {
                HStack(alignment: .top, spacing: 0) {
                    if mode != .dark { LunoGalleryContent(toasts: toasts).lunoPalette(.light) }
                    if mode != .light { LunoGalleryContent(toasts: toasts).lunoPalette(.dark) }
                }
            }
            .background(mode == .dark ? LunoPalette.dark.background : LunoPalette.light.background)
        }
        .overlay { LunoToastStack(center: toasts).padding(.top, 64).lunoPalette(mode == .dark ? .dark : .light) }
        .frame(minWidth: 640, minHeight: 520)
    }
}

/// Every section, for one palette.
struct LunoGalleryContent: View {
    /// Extra sections registered by the app (e.g. every Notch Hub state).
    static var extraSections: [(title: String, view: () -> AnyView)] = []
    @Environment(\.lunoPalette) private var palette
    @ObservedObject var toasts: LunoToastCenter
    var includesInteractiveDemos = true

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xl + LunoDS.Spacing.md) {
            LunoGallerySection(title: "Luno") { LunoGalleryMascot(frozen: !includesInteractiveDemos) }
            LunoGallerySection(title: "Helpers") { LunoGallerySubagents(frozen: !includesInteractiveDemos) }
            LunoGallerySection(title: "Colour") { LunoGalleryColours() }
            LunoGallerySection(title: "Type") { LunoGalleryType() }
            LunoGallerySection(title: "Buttons") { LunoGalleryButtons() }
            LunoGallerySection(title: "Cards") { LunoGalleryCards() }
            LunoGallerySection(title: "Chips, tiles and avatars") { LunoGalleryChipsAndTiles() }
            LunoGallerySection(title: "Fields and switches") { LunoGalleryFields() }
            // Above later sections so the open menu draws over them.
            LunoGallerySection(title: "Tabs and menus") { LunoGalleryTabsAndMenus() }.zIndex(1)
            LunoGallerySection(title: "Progress") { LunoGalleryProgress() }
            if includesInteractiveDemos {
                LunoGallerySection(title: "Toasts and panels") { LunoGalleryPopups(toasts: toasts) }
                // Screens from outside LunoDS (the notch hub registers its states at launch).
                ForEach(Array(Self.extraSections.enumerated()), id: \.offset) { _, section in
                    LunoGallerySection(title: section.title) { section.view() }
                }
            }
        }
        .padding(LunoDS.Spacing.xl)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(palette.background)
    }
}

private struct LunoGallerySection<Content: View>: View {
    @Environment(\.lunoPalette) private var palette
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Text(title).lunoText(.title).foregroundStyle(palette.text)
            content
        }
    }
}

// MARK: - Sections

/// Every mascot state, live (pick one to watch it) and as a still row.
struct LunoGalleryMascot: View {
    @Environment(\.lunoPalette) private var palette
    var frozen = false
    @State private var state: MascotState = .idle
    @State private var level: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            if !frozen {
                HStack(alignment: .center, spacing: LunoDS.Spacing.xl) {
                    LunoMascotView(state: state, size: 160, audioLevel: level, direction: -0.4)
                    VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: LunoDS.Spacing.sm)], alignment: .leading, spacing: LunoDS.Spacing.sm) {
                            ForEach(MascotState.allCases) { option in
                                LunoButton(title: option.title, kind: option == state ? .primary : .secondary, size: .small) { state = option }
                            }
                        }
                        .frame(maxWidth: 480)
                        HStack(spacing: LunoDS.Spacing.md) {
                            ForEach([16, 28, 64], id: \.self) { size in LunoMascotView(state: state, size: CGFloat(size), audioLevel: level) }
                        }
                    }
                }
                .onReceive(Timer.publish(every: 0.08, on: .main, in: .common).autoconnect()) { _ in
                    // A fake voice level so listening and speaking move.
                    level = (state == .listening || state == .speaking) ? CGFloat(abs(sin(Date().timeIntervalSinceReferenceDate * 3.1)) * 0.9) : 0
                }
            }
            HStack(alignment: .bottom, spacing: LunoDS.Spacing.md) {
                ForEach(MascotState.allCases) { option in
                    VStack(spacing: 6) {
                        LunoMascotView(state: option, size: 72, audioLevel: 0.6, direction: -0.3, frozenTime: frozen ? 0.42 : nil)
                        Text(option.title).lunoText(.caption).foregroundStyle(palette.secondaryText)
                    }
                }
            }
        }
    }
}

/// Luno and the helpers, with their phases.
struct LunoGallerySubagents: View {
    @Environment(\.lunoPalette) private var palette
    var frozen = false
    @State private var phase: SubagentPhase = .working

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            if !frozen {
                LunoTabs(options: SubagentPhase.allCases.map { ($0, $0.rawValue.capitalized.replacingOccurrences(of: "Needsyou", with: "Needs you")) }, selection: $phase)
            }
            HStack(alignment: .bottom, spacing: LunoDS.Spacing.lg) {
                VStack(spacing: 6) {
                    LunoMascotView(state: .idle, size: 76, frozenTime: frozen ? 0.42 : nil)
                    Text("Luno").lunoText(.headline).foregroundStyle(palette.text)
                }
                ForEach(SubagentKind.allCases) { kind in
                    VStack(spacing: 6) {
                        SubagentMascotView(kind: kind, phase: phase, size: 76, frozenTime: frozen ? 0.42 : nil).id("\(kind.rawValue)-\(phase.rawValue)")
                        Text(kind.title).lunoText(.headline).foregroundStyle(palette.text)
                    }
                }
            }
        }
    }
}

private struct LunoGalleryColours: View {
    @Environment(\.lunoPalette) private var palette
    private let accents: [(String, Color, String)] = [
        ("Luno yellow", LunoDS.Colors.lunoYellow, "#FFD22E"), ("Research green", LunoDS.Colors.researchGreen, "#5BF29B"),
        ("Browser purple", LunoDS.Colors.browserPurple, "#9B5CF6"), ("Writer pink", LunoDS.Colors.writerPink, "#FF4FA3"),
        ("Coder cyan", LunoDS.Colors.coderCyan, "#19DAF5"), ("Workflow orange", LunoDS.Colors.workflowOrange, "#FF7A1A"),
        ("Lime", LunoDS.Colors.lime, "#D4F53C"), ("Error red", LunoDS.Colors.errorRed, "#FF5A5F"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: LunoDS.Spacing.md)], alignment: .leading, spacing: LunoDS.Spacing.md) {
                ForEach(accents, id: \.0) { name, color, hex in swatch(name, color, hex) }
            }
            HStack(spacing: LunoDS.Spacing.md) {
                swatch("Background", palette.background, palette.isDark ? "#151515" : "#FBF6EE")
                swatch("Surface", palette.surface, palette.isDark ? "#232323" : "#FFFFFF")
                swatch("Text", palette.text, palette.isDark ? "#FBF6EE" : "#121212")
                swatch("Muted", LunoDS.Colors.mutedGray, "#9A968F")
            }
        }
    }

    private func swatch(_ name: String, _ color: Color, _ hex: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous)
                .fill(color)
                .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                .frame(width: 104, height: 52)
            Text(name).lunoText(.callout).foregroundStyle(palette.text)
            Text(hex).font(LunoDS.bodyFont(size: 11.5)).monospacedDigit().foregroundStyle(palette.secondaryText)
        }
    }
}

private struct LunoGalleryType: View {
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            Text("Ask anything.\nSee it done.").lunoText(.display)
            Text("Summarise my unread Gmail").lunoText(.title)
            Text("Three laptops under ₹80,000").lunoText(.headline)
            Text("Hold Control and Option, ask out loud, and Luno answers next to your cursor. It can point at buttons, draw on screen and hand longer jobs to its helpers.")
                .lunoText(.body).frame(maxWidth: 520, alignment: .leading)
            Text("Speaks with Bulbul v4 Flash · Ishita").lunoText(.callout).foregroundStyle(palette.secondaryText)
            Text("Next run 9:00 AM").lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
        .foregroundStyle(palette.text)
    }
}

private struct LunoGalleryButtons: View {
    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            HStack(spacing: LunoDS.Spacing.md) {
                LunoButton(title: "Ask Luno", systemImage: "sparkle", kind: .primary) {}
                LunoButton(title: "Not now") {}
                LunoButton(title: "Delete routine", systemImage: "trash", kind: .danger) {}
                LunoButton(title: "Run in Chrome", systemImage: "globe", kind: .tinted(LunoDS.Colors.browserPurple)) {}
            }
            HStack(spacing: LunoDS.Spacing.md) {
                LunoIconButton(systemImage: "gearshape", help: "Settings") {}
                LunoIconButton(systemImage: "magnifyingglass", help: "Search chats") {}
                LunoIconButton(systemImage: "folder.badge.gearshape", help: "Job folders") {}
                LunoButton(title: "Run now", kind: .primary) {}.disabled(true)
                LunoButton(title: "Connecting", kind: .secondary, isWorking: true) {}
                LunoButton(title: "Approve", kind: .primary, size: .small) {}
                LunoButton(title: "Decline", size: .small) {}
            }
        }
    }
}

private struct LunoGalleryCards: View {
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.lg) {
            LunoCard(tab: LunoDS.Colors.lunoYellow) {
                HStack(alignment: .top) {
                    LunoIconTile(systemImage: "envelope", fill: LunoDS.Colors.lunoYellow)
                    Spacer()
                    LunoChip(title: "Next 9:00", fill: nil)
                }
                Spacer(minLength: LunoDS.Spacing.lg)
                Text("Summarise my unread Gmail").lunoText(.headline).foregroundStyle(palette.text).lineLimit(2)
                Text("Every day at 9:00 AM").lunoText(.callout).foregroundStyle(palette.secondaryText)
            }
            .frame(width: 250, height: 168)

            LunoCard(tab: LunoDS.Colors.researchGreen) {
                HStack(alignment: .top) {
                    LunoIconTile(systemImage: "magnifyingglass", fill: LunoDS.Colors.researchGreen)
                    Spacer()
                    LunoChip(title: "Done", systemImage: "checkmark", fill: LunoDS.Colors.researchGreen)
                }
                Spacer(minLength: LunoDS.Spacing.lg)
                Text("Three laptops under ₹80,000").lunoText(.headline).foregroundStyle(palette.text)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text("1 PDF · finished in 1 min 42 s").lunoText(.callout).foregroundStyle(palette.secondaryText)
            }
            .frame(width: 250, height: 168)

            LunoCardButton(action: {}) {
                LunoIconTile(systemImage: "plus", fill: LunoDS.Colors.lime)
                Spacer(minLength: LunoDS.Spacing.lg)
                Text("New routine").lunoText(.headline).foregroundStyle(palette.text)
                Text("Say when, and what Luno should do").lunoText(.callout).foregroundStyle(palette.secondaryText)
            }
            .frame(width: 230, height: 157)
            .padding(.top, 11)
        }
    }
}

private struct LunoGalleryChipsAndTiles: View {
    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.lg) {
            HStack(spacing: LunoDS.Spacing.sm) {
                LunoChip(title: "Listening", systemImage: "mic.fill", fill: LunoDS.Colors.lunoYellow)
                LunoChip(title: "Thinking", fill: LunoDS.Colors.lime)
                LunoChip(title: "Needs you", systemImage: "exclamationmark", fill: LunoDS.Colors.errorRed)
                LunoChip(title: "Done", systemImage: "checkmark", fill: LunoDS.Colors.researchGreen)
                LunoChip(title: "NEW", fill: LunoDS.Colors.writerPink)
                LunoChip(title: "Paused")
            }
            HStack(spacing: LunoDS.Spacing.md) {
                LunoIconTile(systemImage: "envelope", fill: LunoDS.Colors.errorRed)
                LunoIconTile(systemImage: "calendar", fill: LunoDS.Colors.coderCyan)
                LunoIconTile(systemImage: "doc.text", fill: LunoDS.Colors.white)
                LunoIconTile(systemImage: "chevron.left.forwardslash.chevron.right", fill: LunoDS.Colors.browserPurple)
                LunoIconTile(systemImage: "checklist", fill: LunoDS.Colors.lime)
                Spacer().frame(width: LunoDS.Spacing.lg)
                LunoAvatarStack(items: [("R", LunoDS.Colors.researchGreen), ("B", LunoDS.Colors.browserPurple), ("W", LunoDS.Colors.writerPink),
                                        ("C", LunoDS.Colors.coderCyan), ("F", LunoDS.Colors.workflowOrange), ("R", LunoDS.Colors.researchGreen)])
            }
        }
    }
}

private struct LunoGalleryFields: View {
    @State private var question = ""
    @State private var search = "laptop"
    @State private var speakAnswers = true
    @State private var cleanUpDictation = false
    @State private var rememberChat = true
    @State private var showSteps = false

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.xl) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
                LunoInput(placeholder: "Ask Luno anything…", text: $question, systemImage: "sparkle", trailingSystemImage: "mic")
                LunoInput(placeholder: "Search chats", text: $search, systemImage: "magnifyingglass")
            }
            .frame(width: 320)
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Toggle("Speak answers out loud", isOn: $speakAnswers).toggleStyle(.luno)
                Toggle("Clean up dictation", isOn: $cleanUpDictation).toggleStyle(.luno)
                Toggle("Sync memory to Supabase", isOn: .constant(false)).toggleStyle(.luno).disabled(true)
                Toggle("Remember this chat", isOn: $rememberChat).toggleStyle(.lunoCheckbox)
                Toggle("Show me every step", isOn: $showSteps).toggleStyle(.lunoCheckbox)
            }
            .frame(width: 280)
        }
    }
}

private struct LunoGalleryTabsAndMenus: View {
    enum HubTab: Hashable { case home, chats, memory, settings }
    @State private var tab: HubTab = .home
    @State private var voice = "simran_enhi_companion"

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.xl) {
            LunoTabs(options: [(HubTab.home, "Home"), (.chats, "Chats"), (.memory, "Memory"), (.settings, "Settings")], selection: $tab)
            LunoMenu(title: "Voice", systemImage: "speaker.wave.2",
                     options: [("ishita_enhi_companion", "Ishita", nil), ("simran_enhi_companion", "Simran", nil),
                               ("shalini_enhi_companion", "Shalini", nil), ("sanchita_enhi_companion", "Sanchita", nil)],
                     selection: $voice)
        }
    }
}

private struct LunoGalleryProgress: View {
    @Environment(\.lunoPalette) private var palette
    @State private var creditsUsed = 0.62
    @State private var step = 2.0

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.xl) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                HStack(alignment: .firstTextBaseline) {
                    Text("Sarvam credits today").lunoText(.callout).foregroundStyle(palette.secondaryText)
                    Spacer()
                    LunoCountingText(value: creditsUsed * 100, suffix: "%", style: .headline).foregroundStyle(palette.text)
                }
                LunoProgressBar(value: creditsUsed)
                HStack(spacing: LunoDS.Spacing.sm) {
                    LunoButton(title: "Use 10% more", size: .small) { creditsUsed = min(1, creditsUsed + 0.1) }
                    LunoButton(title: "Reset", size: .small) { creditsUsed = 0.12 }
                }
            }
            .frame(width: 320)
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                HStack {
                    LunoChip(title: "Step \(Int(step)) of 5", fill: LunoDS.Colors.lunoYellow)
                    Spacer()
                }
                LunoProgressBar(value: step / 5, fill: LunoDS.Colors.researchGreen)
                HStack(spacing: LunoDS.Spacing.sm) {
                    LunoButton(title: "Back", systemImage: "chevron.left", size: .small) { step = max(1, step - 1) }
                    LunoButton(title: "Next", systemImage: "chevron.right", kind: .primary, size: .small) { step = min(5, step + 1) }
                }
            }
            .frame(width: 280)
        }
    }
}

private struct LunoGalleryPopups: View {
    @ObservedObject var toasts: LunoToastCenter
    @State private var panel: LunoPanel?

    var body: some View {
        HStack(spacing: LunoDS.Spacing.md) {
            LunoButton(title: "Job finished", kind: .tinted(LunoDS.Colors.researchGreen)) {
                toasts.show(.init(kind: .success, title: "Laptop comparison is ready", detail: "1 PDF in your job folder."))
            }
            LunoButton(title: "Sarvam failed", kind: .danger) {
                toasts.show(.init(kind: .error, title: "Couldn't reach Sarvam", detail: "Luno will use the Mac voice until it's back."))
            }
            LunoButton(title: "Routine added", kind: .primary) {
                toasts.show(.init(kind: .info, title: "Routine added", detail: "Every morning at 9: summarise my unread Gmail."))
            }
            LunoButton(title: "Open a LunoPanel", systemImage: "macwindow") { openPanel() }
        }
    }

    private func openPanel() {
        panel?.close()
        let panel = LunoPanel(size: CGSize(width: 380, height: 230), activates: true) {
            LunoGallerySamplePanel { [weak panelReference = self.panelBox] in panelReference?.panel?.close() }
        }
        panelBox.panel = panel
        panel.center()
        panel.makeKeyAndOrderFront(nil)
        self.panel = panel
    }

    private let panelBox = PanelBox()
    private final class PanelBox { var panel: LunoPanel? }
}

private struct LunoGallerySamplePanel: View {
    @Environment(\.lunoPalette) private var palette
    let close: () -> Void
    @State private var question = ""

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            HStack(alignment: .top) {
                Text("Ask anything.\nSee it done.").lunoText(.title).foregroundStyle(palette.text)
                Spacer()
                LunoIconButton(systemImage: "xmark", help: "Close", size: .small, action: close)
            }
            LunoInput(placeholder: "Ask Luno anything…", text: $question, systemImage: "sparkle", trailingSystemImage: "mic")
            HStack {
                LunoChip(title: "Listening", systemImage: "mic.fill", fill: LunoDS.Colors.lunoYellow)
                Spacer()
                LunoButton(title: "Ask", kind: .primary, size: .small) {}
            }
        }
        .padding(LunoDS.Spacing.lg)
    }
}
