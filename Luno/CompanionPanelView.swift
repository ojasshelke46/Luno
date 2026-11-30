//
//  CompanionPanelView.swift
//  Luno
//
//  The menu bar panel, in LunoDS: the mascot and Luno's status, the big
//  heading, onboarding and permissions, today's counts, quick toggles,
//  running helpers, voice settings, lessons, the brain order, the account,
//  and the footer. It sits in a borderless panel; this view draws the cream
//  ground, the 3 pt outline and the hard shadow itself.
//

import AVFoundation
import SwiftUI

struct CompanionPanelView: View {
    @ObservedObject var companionManager: CompanionManager
    @ObservedObject private var agents: AgentCenter
    @ObservedObject private var layout: MenuPanelLayout
    @Environment(\.lunoPalette) private var palette

    /// Content width; the panel adds room on the right and bottom for the shadow.
    static let contentWidth: CGFloat = 360
    static let panelWidth: CGFloat = contentWidth + LunoDS.Shadow.large.width + 2

    init(companionManager: CompanionManager, layout: MenuPanelLayout? = nil) {
        self.companionManager = companionManager
        _layout = ObservedObject(wrappedValue: layout ?? MenuPanelLayout())
        _agents = ObservedObject(wrappedValue: companionManager.agents)
    }

    private var isReady: Bool { companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted }

    var body: some View {
        // Taller than the screen allows, the content scrolls inside the outline.
        CappedHeight(maximum: layout.maximumHeight - LunoDS.Shadow.large.height - 2) {
            ScrollView(.vertical) {
                content
                    .padding(LunoDS.Spacing.lg)
                    .frame(width: Self.contentWidth, alignment: .leading)
            }
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
            .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.panel, style: .continuous))
        }
        .frame(width: Self.contentWidth)
        .lunoSurface(fill: palette.background, radius: LunoDS.Radius.panel, border: LunoDS.Border.large, shadow: LunoDS.Shadow.large)
        .padding(.trailing, LunoDS.Shadow.large.width + 2)
        .padding(.bottom, LunoDS.Shadow.large.height + 2)
        .background(
            // Report height changes (permissions granted, backend check
            // results) so the panel can re-anchor under the menu bar icon.
            GeometryReader { geometry in
                Color.clear.onChange(of: geometry.size.height) {
                    NotificationCenter.default.post(name: .lunoPanelContentSizeChanged, object: nil)
                }
            }
        )
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            header
            Text("Ask anything.\nSee it done.").lunoText(.display).foregroundStyle(palette.text)
                .fixedSize(horizontal: false, vertical: true)
            introCopy
            if isReady {
                shortcutChips
                PanelTodayCard(counter: companionManager.usageCounter, runningHelpers: agents.jobs.filter(\.isRunning))
                quickToggles
                statusCard
                LessonsSectionView(companionManager: companionManager, library: companionManager.lessonLibrary,
                                   session: companionManager.walkthroughSession)
            }
            if !companionManager.allPermissionsGranted { permissionsCard }
            if !companionManager.hasCompletedOnboarding && companionManager.allPermissionsGranted {
                LunoButton(title: "Start", systemImage: "sparkle", kind: .primary) { companionManager.triggerOnboarding() }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !companionManager.dictationMessage.isEmpty {
                Text(companionManager.dictationMessage).lunoText(.callout).foregroundStyle(palette.secondaryText)
            }
            HStack(spacing: LunoDS.Spacing.sm) {
                LunoButton(title: "What Luno sent", systemImage: "doc.text.magnifyingglass", size: .small) { companionManager.sentRequests.show() }
                LunoButton(title: "Settings", systemImage: "gearshape", size: .small) { companionManager.showSettings(tab: .connections) }
            }
            BrainSettingsView(manager: companionManager, codex: companionManager.codexProvider)
            AccountSectionView(authManager: companionManager.authManager, backendClient: companionManager.backendClient)
            footer
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            LunoMascotView(state: mascotState, size: 40, audioLevel: companionManager.currentAudioPowerLevel)
            Text("Luno").lunoText(.title).foregroundStyle(palette.text)
            LunoChip(title: statusText, fill: statusFill)
            Spacer()
            LunoIconButton(systemImage: "xmark", help: "Close", size: .small) {
                NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
            }
        }
    }

    private var mascotState: MascotState {
        if !companionManager.allPermissionsGranted { return .needsYou }
        switch companionManager.voiceState {
        case .idle: return agents.jobs.contains(where: { $0.needsYou != nil }) ? .needsYou : .idle
        case .listening: return .listening
        case .processing: return .thinking
        case .responding: return .speaking
        }
    }

    private var statusText: String {
        if !isReady { return "Setup" }
        if !companionManager.isOverlayVisible { return "Ready" }
        switch companionManager.voiceState {
        case .idle: return "Active"
        case .listening: return "Listening"
        case .processing: return "Thinking"
        case .responding: return "Answering"
        }
    }

    private var statusFill: Color? {
        if !isReady { return LunoDS.Colors.errorRed }
        switch companionManager.voiceState {
        case .idle: return companionManager.isOverlayVisible ? LunoDS.Colors.researchGreen : nil
        case .listening: return LunoDS.Colors.lunoYellow
        case .processing, .responding: return LunoDS.Colors.lime
        }
    }

    // MARK: - Intro and onboarding copy

    @ViewBuilder private var introCopy: some View {
        if isReady {
            EmptyView()
        } else if companionManager.allPermissionsGranted {
            Text("You're all set. Hit Start to meet Luno.").lunoText(.body).foregroundStyle(palette.text)
        } else if companionManager.hasCompletedOnboarding {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xxs) {
                Text("Permissions needed").lunoText(.headline).foregroundStyle(palette.text)
                Text("Some permissions were turned off. Grant them below to keep using Luno.")
                    .lunoText(.body).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                Text("Hi, I'm Luno. I sit next to your cursor. Hold a key, ask out loud, and I'll answer and point at things on your screen.")
                    .lunoText(.body).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                Text("The question shortcut shares a protected view of your screens. The dictation shortcut uses your voice only.")
                    .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // Two rows: four chips are wider than the panel.
    private var shortcutChips: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoChip(title: "⌃⌥ talk", systemImage: "mic.fill", fill: LunoDS.Colors.lunoYellow)
                LunoChip(title: "⌃⇧Space dictate")
            }
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoChip(title: "⌃⇧D draw")
                LunoChip(title: "Esc clear")
            }
        }
    }

    // MARK: - Quick toggles

    private var quickToggles: some View {
        LunoCard {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Toggle("Show Luno by the cursor", isOn: Binding(
                    get: { companionManager.isLunoCursorEnabled },
                    set: { companionManager.setLunoCursorEnabled($0) }
                )).toggleStyle(.luno)
                Toggle("Clean up dictation", isOn: $companionManager.cleanupDictation).toggleStyle(.luno)
            }
        }
    }

    // MARK: - Status and voice

    private var statusCard: some View {
        LunoCard {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                statusRow("brain", "Brain", companionManager.brainProviderDisplayName)
                statusRow("speaker.wave.2", "Voice", companionManager.speechOutputDisplayName)
                statusRow("mic.badge.waveform", "Listening", companionManager.listeningEngineDescription)
                HStack(spacing: LunoDS.Spacing.sm) {
                    LunoMenu(title: "Speech", systemImage: "character.bubble",
                             options: SpeechInputMode.allCases.map { ($0, $0.displayName, nil) },
                             selection: Binding(get: { companionManager.speechInputMode }, set: { companionManager.setSpeechInputMode($0) }))
                        .lunoTooltip("As spoken keeps mixed-language speech; Translate turns it into English for Luno")
                    LunoMenu(title: "Voice", systemImage: "speaker.wave.2",
                             options: companionManager.voiceSettings.availableVoiceNames.map { ($0, SarvamVoiceCatalog.displayName(forSpeaker: $0), nil) },
                             selection: Binding(get: { companionManager.voiceSettings.selectedVoiceName }, set: { speaker in
                                 var settings = companionManager.voiceSettings
                                 settings.selectedVoiceName = speaker
                                 companionManager.setVoiceSettings(settings)
                             }))
                }
                .zIndex(5)
            }
        }
        .zIndex(5)
    }

    private func statusRow(_ icon: String, _ label: String, _ value: String) -> some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            Image(systemName: icon).font(LunoDS.bodyFont(size: 12, weight: .semibold)).foregroundStyle(palette.text).frame(width: 18)
            Text(label).lunoText(.callout).foregroundStyle(palette.text)
            Spacer()
            Text(value).lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(1)
        }
    }

    // MARK: - Permissions

    private var permissionsCard: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            Text("Permissions").lunoText(.title).foregroundStyle(palette.text)
            PermissionCard(icon: "mic", title: "Microphone", detail: "Hears you while you hold the talk key",
                           isGranted: companionManager.hasMicrophonePermission) {
                if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                    // @Sendable: called on a background queue (Swift 6 would trap otherwise).
                    AVCaptureDevice.requestAccess(for: .audio) { @Sendable _ in }
                } else if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone") {
                    NSWorkspace.shared.open(url)
                }
            }
            PermissionCard(icon: "hand.raised", title: "Accessibility", detail: "Hears the hotkey, finds the exact button to point at, and lets Luno click and type for you",
                           isGranted: companionManager.hasAccessibilityPermission,
                           secondaryTitle: "Find app", secondaryAction: {
                               // Unsigned dev builds sometimes don't appear in the list on their own.
                               WindowPositionManager.revealAppInFinder()
                               WindowPositionManager.openAccessibilitySettings()
                           }) {
                WindowPositionManager.explainAndRequestAccessibilityPermission()
            }
            PermissionCard(icon: "rectangle.dashed.badge.record", title: "Screen Recording",
                           detail: companionManager.hasScreenRecordingPermission ? "Sees your screens when you ask" : "Quit and reopen Luno after granting",
                           isGranted: companionManager.hasScreenRecordingPermission) {
                WindowPositionManager.requestScreenRecordingPermission()
            }
            if companionManager.hasScreenRecordingPermission {
                PermissionCard(icon: "eye", title: "Screen Content", detail: "Reads window contents to answer about them",
                               isGranted: companionManager.hasScreenContentPermission) {
                    companionManager.requestScreenContentPermission()
                }
            }
        }
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            LunoButton(title: "Quit Luno", systemImage: "power", size: .small) { NSApp.terminate(nil) }
            Spacer()
            if companionManager.hasCompletedOnboarding {
                LunoButton(title: "Replay welcome", systemImage: "play", size: .small) { companionManager.replayOnboarding() }
            }
        }
    }
}

/// One permission: what it's for, a live status chip and a button.
struct PermissionCard: View {
    @Environment(\.lunoPalette) private var palette
    let icon: String
    let title: String
    let detail: String
    let isGranted: Bool
    var secondaryTitle: String?
    var secondaryAction: (() -> Void)?
    let grant: () -> Void

    var body: some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            HStack(alignment: .top, spacing: LunoDS.Spacing.sm) {
                LunoIconTile(systemImage: icon, fill: isGranted ? LunoDS.Colors.researchGreen : LunoDS.Colors.lunoYellow, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(title).lunoText(.headline).foregroundStyle(palette.text)
                        Spacer()
                        LunoChip(title: isGranted ? "Granted" : "Needed", systemImage: isGranted ? "checkmark" : nil,
                                 fill: isGranted ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                    }
                    Text(detail).lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                    if !isGranted {
                        HStack(spacing: LunoDS.Spacing.xs) {
                            LunoButton(title: "Grant", kind: .primary, size: .small, action: grant)
                            if let secondaryTitle, let secondaryAction {
                                LunoButton(title: secondaryTitle, size: .small, action: secondaryAction)
                            }
                        }
                        .padding(.top, LunoDS.Spacing.xxs)
                    }
                }
            }
        }
    }
}

/// Today's questions and jobs, and the helpers running now.
private struct PanelTodayCard: View {
    @ObservedObject var counter: UsageCounter
    let runningHelpers: [AgentCenter.Job]
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(tab: LunoDS.Colors.lunoYellow) {
            HStack(alignment: .firstTextBaseline, spacing: LunoDS.Spacing.lg) {
                stat(counter.questionsToday, "questions today")
                stat(counter.jobsToday, "jobs today")
                Spacer()
            }
            if !runningHelpers.isEmpty {
                HStack(spacing: LunoDS.Spacing.xs) {
                    ForEach(runningHelpers.prefix(5)) { job in
                        SubagentMascotView(kind: job.helper, phase: job.helperPhase, size: 30).lunoTooltip(job.title)
                    }
                    Text("\(runningHelpers.count) working").lunoText(.callout).foregroundStyle(palette.secondaryText)
                }
                .padding(.top, LunoDS.Spacing.sm)
            }
        }
    }

    private func stat(_ value: Int, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LunoCountingText(value: Double(value), style: .title).foregroundStyle(palette.text)
            Text(label).lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
    }
}

struct BrainSettingsView: View {
    @ObservedObject var manager: CompanionManager
    @ObservedObject var codex: CodexProvider
    @State private var expanded = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            Button { withAnimation(LunoDS.Motion.stateChange) { expanded.toggle() } } label: {
                HStack {
                    Image(systemName: "brain").font(LunoDS.bodyFont(size: 12, weight: .semibold))
                    Text("Brain").lunoText(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").font(LunoDS.bodyFont(size: 11, weight: .bold)).rotationEffect(.degrees(expanded ? 180 : 0))
                }
                .foregroundStyle(palette.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lunoPointerCursor()
            if expanded {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    HStack(spacing: LunoDS.Spacing.xs) {
                        LunoButton(title: "Connect ChatGPT", kind: .primary, size: .small, isWorking: codex.connecting) {
                            Task { await codex.connectChatGPT() }
                        }
                        if codex.loginID != nil {
                            LunoButton(title: "Cancel sign-in", size: .small) { Task { await codex.cancelLogin() } }
                        }
                    }
                    if codex.accountStatus != "Connect ChatGPT" {
                        Text(codex.accountStatus).lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(Array(manager.providerOrder.enumerated()), id: \.element) { index, provider in
                        HStack(spacing: LunoDS.Spacing.xs) {
                            Text("\(index + 1). \(provider.rawValue)").lunoText(.callout).foregroundStyle(palette.text)
                            Spacer()
                            LunoIconButton(systemImage: "chevron.up", help: "Move \(provider.rawValue) up", size: .small) { manager.moveProvider(provider, by: -1) }
                                .disabled(index == 0)
                            LunoIconButton(systemImage: "chevron.down", help: "Move \(provider.rawValue) down", size: .small) { manager.moveProvider(provider, by: 1) }
                                .disabled(index + 1 == manager.providerOrder.count)
                        }
                    }
                }
                .padding(.top, LunoDS.Spacing.sm)
                .transition(.opacity)
            }
        }
    }
}

/// As tall as its content, up to `maximum`.
private struct CappedHeight: Layout {
    let maximum: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // No proposed height: a scroll view then answers with its content's.
        let natural = subviews.first?.sizeThatFits(ProposedViewSize(width: proposal.width, height: nil)) ?? .zero
        return CGSize(width: natural.width, height: min(natural.height, maximum))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}
