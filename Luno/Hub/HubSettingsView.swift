//
//  HubSettingsView.swift
//  Luno
//
//  Settings inside the notch hub: a sidebar (Account, Luno, Work) and one
//  page per section, all in LunoDS, with Luno's version in the footer.
//

import AVFoundation
import AppKit
import Combine
import ServiceManagement
import SwiftUI

enum HubSettingsSection: String, CaseIterable, Identifiable {
    case account, usage, general, language, invite
    case voice, microphone, dictation, shortcuts, cursor, apps, computer, brain, memory, privacy
    case integrations, browser, routines, lessons

    var id: String { rawValue }

    var title: String {
        switch self {
        case .account: "Account"
        case .usage: "Usage"
        case .general: "General"
        case .language: "Language"
        case .invite: "Invite friends"
        case .voice: "Voice"
        case .microphone: "Microphone"
        case .dictation: "Dictation"
        case .shortcuts: "Shortcuts"
        case .cursor: "Cursor"
        case .apps: "Apps"
        case .computer: "Computer Control"
        case .brain: "Brain"
        case .memory: "Memory"
        case .privacy: "Privacy"
        case .integrations: "Integrations"
        case .browser: "Browser"
        case .routines: "Routines"
        case .lessons: "Lessons"
        }
    }

    var icon: String {
        switch self {
        case .account: "person.crop.circle"
        case .usage: "chart.bar"
        case .general: "gearshape"
        case .language: "character.bubble"
        case .invite: "gift"
        case .voice: "speaker.wave.2"
        case .microphone: "mic"
        case .dictation: "text.cursor"
        case .shortcuts: "command"
        case .cursor: "cursorarrow"
        case .apps: "square.grid.2x2"
        case .computer: "cursorarrow.motionlines"
        case .brain: "brain"
        case .memory: "brain.head.profile"
        case .privacy: "eye.slash"
        case .integrations: "link"
        case .browser: "globe"
        case .routines: "alarm"
        case .lessons: "graduationcap"
        }
    }

    static let groups: [(String, [HubSettingsSection])] = [
        ("Account", [.account, .usage, .general, .language, .invite]),
        ("Luno", [.voice, .microphone, .dictation, .shortcuts, .cursor, .apps, .computer, .brain, .memory, .privacy]),
        ("Work", [.integrations, .browser, .routines, .lessons]),
    ]

    /// SettingsTab (old window, luno:// links) → hub section.
    init(_ tab: SettingsTab) {
        switch tab {
        case .connections: self = .integrations
        case .routines: self = .routines
        case .memory: self = .memory
        }
    }
}

struct HubSettingsView: View {
    @ObservedObject var model: NotchHubModel
    let manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(HubSettingsSection.groups, id: \.0) { group, sections in
                            Text(group).lunoText(.caption).foregroundStyle(palette.secondaryText).padding(.top, LunoDS.Spacing.sm).padding(.bottom, 2)
                            ForEach(sections) { section in sidebarRow(section) }
                        }
                    }
                    .padding(.horizontal, LunoDS.Spacing.sm)
                }
                .scrollIndicators(.never)
                footer
            }
            .frame(width: 190)
            Rectangle().fill(palette.line).frame(width: LunoDS.Border.small)
            ScrollView {
                page
                    .padding(LunoDS.Spacing.md)
                    .padding(.trailing, LunoDS.Shadow.small.width)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollIndicators(.never)
            .id(model.settingsSection)
        }
    }

    private func sidebarRow(_ section: HubSettingsSection) -> some View {
        let isSelected = model.settingsSection == section
        return Button { withAnimation(LunoDS.Motion.stateChange) { model.settingsSection = section } } label: {
            Label(section.title, systemImage: section.icon)
                .font(LunoDS.bodyFont(size: 12.5, weight: .semibold))
                .foregroundStyle(isSelected ? LunoDS.Colors.onAccent : palette.text)
                .padding(.horizontal, LunoDS.Spacing.xs)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).fill(isSelected ? LunoDS.Colors.lunoYellow : .clear))
                .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).strokeBorder(palette.line, lineWidth: isSelected ? 2 : 0))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lunoPointerCursor()
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private var footer: some View {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "1.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            Text("Luno \(version) (\(build))").lunoText(.caption).foregroundStyle(palette.secondaryText)
            LunoButton(title: "Check for updates", systemImage: "arrow.down.circle", size: .small) {
                // No auto-updater (by design): the releases page has the latest build.
                if let url = URL(string: Self.releasesURL) { NSWorkspace.shared.open(url) }
            }
        }
        .padding(LunoDS.Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: LunoDS.Border.small) }
    }

    static var shareURL: String { (Bundle.main.object(forInfoDictionaryKey: "LunoShareURL") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? "https://github.com/ojasshelke46/Luno" }
    static var releasesURL: String { shareURL.hasPrefix("https://github.com/") ? shareURL + "/releases" : shareURL }

    @ViewBuilder private var page: some View {
        switch model.settingsSection {
        case .account: AccountSettingsPage(manager: manager)
        case .usage: UsageSettingsPage(counter: manager.usageCounter)
        case .general: GeneralSettingsPage(demo: manager.demo)
        case .language: LanguageSettingsPage()
        case .invite: InviteSettingsPage()
        case .voice: VoiceSettingsPage(manager: manager)
        case .microphone: MicrophoneSettingsPage(manager: manager)
        case .dictation: DictationSettingsPage(manager: manager)
        case .shortcuts: ShortcutsSettingsPage()
        case .cursor: CursorSettingsPage(manager: manager)
        case .apps: AppsSettingsPage(manager: manager)
        case .computer: ComputerControlSettingsPage(stats: manager.computerTaskStats)
        case .brain: BrainSettingsPage(manager: manager)
        case .memory:
            if let memories = manager.memoryStore { MemorySettingsView(memories: memories, chats: manager.chatStore) }
        case .privacy: PrivacySettingsPage(manager: manager)
        case .integrations: ConnectionsSettingsView(connections: manager.connections, browser: manager.browserBridge, browserSetup: manager.browserSetup)
        case .browser: BrowserSettingsPage(bridge: manager.browserBridge, setup: manager.browserSetup, selfTest: manager.browserSelfTest)
        case .routines: RoutinesSettingsView(manager: manager, routines: manager.routines).frame(minHeight: 420)
        case .lessons: LessonsSettingsPage(manager: manager, library: manager.lessonLibrary)
        }
    }
}

// MARK: - Shared bits

/// A page title and its cards.
struct SettingsPage<Content: View>: View {
    let title: String
    var subtitle: String?
    @ViewBuilder let content: Content
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            Text(title).lunoText(.title).foregroundStyle(palette.text)
            if let subtitle { Text(subtitle).lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true) }
            content
        }
    }
}

struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: LunoDS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).lunoText(.callout).foregroundStyle(palette.text)
                if let detail { Text(detail).lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: LunoDS.Spacing.sm)
            control
        }
    }
}

// MARK: - Account

private struct AccountSettingsPage: View {
    let manager: CompanionManager
    var body: some View {
        SettingsPage(title: "Account", subtitle: "Sign in for Sarvam's voice, app connections and routines. Your ChatGPT plan powers answers.") {
            AccountSectionView(authManager: manager.authManager, backendClient: manager.backendClient)
            ChatGPTCard(codex: manager.codexProvider)
        }
    }
}

private struct ChatGPTCard: View {
    @ObservedObject var codex: CodexProvider
    @Environment(\.lunoPalette) private var palette
    var body: some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            HStack {
                LunoIconTile(systemImage: "sparkles", fill: LunoDS.Colors.researchGreen, size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("ChatGPT plan").lunoText(.headline).foregroundStyle(palette.text)
                    Text(codex.accountStatus).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(2)
                }
                Spacer()
                LunoButton(title: "Connect ChatGPT", kind: .primary, size: .small, isWorking: codex.connecting) { Task { await codex.connectChatGPT() } }
            }
        }
    }
}

// MARK: - Usage

private struct UsageSettingsPage: View {
    @ObservedObject var counter: UsageCounter
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        let month = counter.monthTotals()
        let days = counter.dailyQuestions()
        let peak = max(1, days.map(\.count).max() ?? 1)
        SettingsPage(title: "Usage", subtitle: "Counted on this Mac. Luno is free; your own ChatGPT plan answers, and Sarvam handles speech.") {
            HStack(spacing: LunoDS.Spacing.md) {
                stat(Double(counter.questionsToday), "questions today")
                stat(Double(month.questions), "this month")
                stat(Double(month.jobs), "helper jobs this month")
            }
            LunoCard(tab: LunoDS.Colors.lunoYellow) {
                Text("Questions, last 14 days").lunoText(.headline).foregroundStyle(palette.text)
                HStack(alignment: .bottom, spacing: 6) {
                    ForEach(days, id: \.day) { day in
                        VStack(spacing: 3) {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(Calendar.current.isDateInToday(day.day) ? LunoDS.Colors.lunoYellow : LunoDS.Colors.coderCyan)
                                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(palette.line, lineWidth: 2))
                                .frame(height: max(6, 90 * CGFloat(day.count) / CGFloat(peak)))
                            Text(day.day.formatted(.dateTime.day())).lunoText(.caption).foregroundStyle(palette.secondaryText)
                        }
                        .lunoTooltip("\(day.count) on \(day.day.formatted(date: .abbreviated, time: .omitted))")
                    }
                }
                .frame(height: 112, alignment: .bottom)
                .padding(.top, LunoDS.Spacing.xs)
                .animation(LunoDS.Motion.valueChange, value: days.map(\.count))
            }
            LunoCard {
                Text("Who answered this month").lunoText(.headline).foregroundStyle(palette.text)
                if month.brains.isEmpty {
                    Text("No answers yet this month.").lunoText(.callout).foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(month.brains.sorted { $0.value > $1.value }, id: \.key) { name, count in
                        HStack {
                            Text(name).lunoText(.callout).foregroundStyle(palette.text)
                            Spacer()
                            Text("\(count)").lunoText(.callout).monospacedDigit().foregroundStyle(palette.text)
                        }
                        LunoProgressBar(value: Double(count) / Double(max(1, month.questions)), fill: LunoDS.Colors.researchGreen, height: 10)
                    }
                }
            }
            LunoCard {
                SettingRow(title: "Sarvam credits", detail: "Speech uses your Sarvam key on Luno's server; the balance is on Sarvam's dashboard.") {
                    LunoButton(title: "Open dashboard", systemImage: "arrow.up.right", size: .small) {
                        if let url = URL(string: "https://dashboard.sarvam.ai") { NSWorkspace.shared.open(url) }
                    }
                }
            }
        }
    }

    private func stat(_ value: Double, _ label: String) -> some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            LunoCountingText(value: value, style: .title).foregroundStyle(palette.text)
            Text(label).lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
    }
}

// MARK: - General

private struct GeneralSettingsPage: View {
    @ObservedObject var demo: DemoDirector
    @ObservedObject private var settings = LunoSettings.shared
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled
    @State private var loginMessage = ""

    var body: some View {
        SettingsPage(title: "General") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Toggle("Open Luno when you log in", isOn: Binding(get: { launchAtLogin }, set: { setLaunchAtLogin($0) })).toggleStyle(.luno)
                    if !loginMessage.isEmpty { Text(loginMessage).lunoText(.caption) }
                    Toggle("Show Luno in the menu bar", isOn: $settings.showInMenuBar).toggleStyle(.luno)
                    Toggle("Play sounds", isOn: $settings.soundsOn).toggleStyle(.luno)
                }
            }
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Notch").lunoText(.headline)
                    Toggle("Open the hub when I hover the notch", isOn: $settings.hoverToExpandNotch).toggleStyle(.luno)
                    SettingRow(title: "Close the hub after", detail: "Unless it's pinned or popped out") {
                        LunoMenu(title: "Close after", options: [(5.0, "5 seconds", nil), (8.0, "8 seconds", nil), (15.0, "15 seconds", nil), (30.0, "30 seconds", nil), (3600.0, "Never", nil)],
                                 selection: $settings.notchAutoCollapseSeconds)
                    }
                    .zIndex(3)
                }
            }
            .zIndex(3)
            LunoCard {
                SettingRow(title: "Theme", detail: "Cream is Luno's look; Dark and System are here too") {
                    LunoTabs(options: LunoTheme.allCases.map { ($0, $0.title) }, selection: $settings.theme)
                }
            }
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Demo Day").lunoText(.headline)
                    Toggle("Demo Day mode", isOn: $demo.isDemoMode).toggleStyle(.luno)
                    Text("Hold Control + Option and say \"Hey Luno, what can you do?\" to start the four-minute demo.").lunoText(.caption)
                    Toggle("Hear me in English while it's on", isOn: $demo.pinsEnglish).toggleStyle(.luno)
                        .disabled(!demo.isDemoMode)
                    Text("Makes the start line match every time. Hindi and Marathi still work, written in English letters.").lunoText(.caption)
                    LunoButton(title: "Open Demo Day controls", systemImage: "slider.horizontal.3", size: .small) { DemoMenu.openWindow(demo) }
                }
            }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            launchAtLogin = on
            loginMessage = ""
        } catch {
            loginMessage = "macOS didn't allow it: \(error.localizedDescription)"
        }
    }
}

// MARK: - Language

private struct LanguageSettingsPage: View {
    @ObservedObject private var settings = LunoSettings.shared
    @Environment(\.lunoPalette) private var palette
    var body: some View {
        SettingsPage(title: "Language") {
            LunoCard {
                SettingRow(title: "Language you speak in", detail: "Detect automatically handles English, Hindi and mixes; pick one to make it stricter") {
                    LunoMenu(title: "Spoken language", options: LunoSettings.spokenLanguages.map { ($0.code, $0.name, nil) }, selection: $settings.spokenLanguage)
                }
                .zIndex(3)
            }
            .zIndex(3)
            LunoCard {
                SettingRow(title: "Luno's menus", detail: "Menus and settings are in English for now. Luno understands you and answers in your language.") {
                    LunoChip(title: "English", fill: LunoDS.Colors.lunoYellow)
                }
            }
        }
    }
}

// MARK: - Invite

private struct InviteSettingsPage: View {
    @State private var copied = false
    @Environment(\.lunoPalette) private var palette
    var body: some View {
        SettingsPage(title: "Invite friends", subtitle: "Luno is free. Share it with friends who'd like a helper by their cursor.") {
            LunoCard(tab: LunoDS.Colors.writerPink) {
                HStack(spacing: LunoDS.Spacing.sm) {
                    HStack(spacing: -10) {
                        ForEach([SubagentKind.research, .writer, .browser]) { kind in SubagentMascotView(kind: kind, phase: .working, size: 40) }
                    }
                    Text(HubSettingsView.shareURL).lunoText(.callout).foregroundStyle(palette.text).textSelection(.enabled).lineLimit(1)
                    Spacer()
                    LunoButton(title: copied ? "Copied" : "Copy link", systemImage: copied ? "checkmark" : "doc.on.doc", kind: .primary, size: .small) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(HubSettingsView.shareURL, forType: .string)
                        copied = true
                    }
                    if let url = URL(string: HubSettingsView.shareURL) {
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                            .buttonStyle(.luno(.icon, size: .small))
                    }
                }
            }
        }
    }
}

// MARK: - Voice

private struct VoiceSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Voice", subtitle: "Sarvam's Bulbul voices. Replies in Hindi and English use v4 Flash; other Indian languages use v3.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Voice").lunoText(.headline).foregroundStyle(palette.text)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: LunoDS.Spacing.sm)], spacing: LunoDS.Spacing.sm) {
                        ForEach(manager.voiceSettings.availableVoiceNames, id: \.self) { speaker in
                            let selected = speaker == manager.voiceSettings.selectedVoiceName
                            HStack(spacing: LunoDS.Spacing.xs) {
                                LunoIconButton(systemImage: "play.fill", help: "Hear \(SarvamVoiceCatalog.displayName(forSpeaker: speaker))", size: .small) {
                                    select(speaker)
                                    manager.previewVoice()
                                }
                                Text(SarvamVoiceCatalog.displayName(forSpeaker: speaker)).lunoText(.callout).foregroundStyle(selected ? LunoDS.Colors.onAccent : palette.text).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(6)
                            .lunoSurface(fill: selected ? LunoDS.Colors.lunoYellow : nil, radius: LunoDS.Radius.button, border: 2, shadow: CGSize(width: 2, height: 3))
                            .onTapGesture { select(speaker) }
                            .lunoPointerCursor()
                        }
                    }
                }
            }
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Speed", detail: String(format: "%.2g×", settings.voicePace)) {
                        Slider(value: $settings.voicePace, in: 0.75...1.5, step: 0.05).frame(width: 200).tint(LunoDS.Colors.ink)
                    }
                    SettingRow(title: "Model", detail: "v4 Flash sounds most natural") {
                        LunoTabs(options: [(SarvamTTSModel.bulbulV4Flash, "v4 Flash"), (.bulbulV3, "v3")], selection: Binding(
                            get: { manager.voiceSettings.model },
                            set: { model in var settings = manager.voiceSettings; settings.model = model; manager.setVoiceSettings(settings) }))
                    }
                    Toggle("Speak answers to typed questions", isOn: $settings.speakTypedAnswers).toggleStyle(.luno)
                }
            }
        }
    }

    private func select(_ speaker: String) {
        var voice = manager.voiceSettings
        voice.selectedVoiceName = speaker
        manager.setVoiceSettings(voice)
    }
}

// MARK: - Microphone

@MainActor
private final class MicrophoneTester: ObservableObject {
    @Published var level: CGFloat = 0
    @Published var isRecording = false
    @Published var hasRecording = false
    private var engine: AVAudioEngine?
    @Published private(set) var isMetering = false
    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("luno-mic-test.m4a")

    func startMeter() {
        guard engine == nil else { return }
        let engine = AVAudioEngine()
        MicrophoneDevices.configure(engine, uid: LunoSettings.shared.microphoneDeviceUID, noiseSuppression: LunoSettings.shared.noiseSuppression)
        let format = engine.inputNode.outputFormat(forBus: 0)
        guard format.channelCount > 0 else { return }
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            guard let samples = buffer.floatChannelData?[0] else { return }
            var sum: Float = 0
            for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
            let rms = sqrt(sum / Float(max(1, buffer.frameLength)))
            let level = CGFloat(min(1, rms * 12))
            Task { @MainActor [weak self] in self?.level = level }
        }
        try? engine.start()
        self.engine = engine
        isMetering = true
    }

    func stopMeter() {
        engine?.inputNode.removeTap(onBus: 0)
        engine?.stop()
        engine = nil
        isMetering = false
        level = 0
    }

    func recordTest() {
        stopMeter()
        let settings: [String: Any] = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 1]
        guard let recorder = try? AVAudioRecorder(url: file, settings: settings) else { return }
        self.recorder = recorder
        recorder.record(forDuration: 3)
        isRecording = true
        Task {
            try? await Task.sleep(for: .seconds(3.2))
            isRecording = false
            hasRecording = true
        }
    }

    func playTest() {
        player = try? AVAudioPlayer(contentsOf: file)
        player?.play()
    }
}

private struct MicrophoneSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @StateObject private var tester = MicrophoneTester()
    @Environment(\.lunoPalette) private var palette
    private let devices = MicrophoneDevices.inputs()

    var body: some View {
        SettingsPage(title: "Microphone") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Microphone", detail: "Used for talking and dictation") {
                        LunoMenu(title: "Input", options: [("", "System default", nil)] + devices.map { ($0.uid, $0.name, nil) },
                                 selection: Binding(get: { settings.microphoneDeviceUID ?? "" }, set: { uid in
                                     settings.microphoneDeviceUID = uid.isEmpty ? nil : uid
                                     if tester.isMetering { tester.stopMeter(); tester.startMeter() }
                                 }))
                    }
                    .zIndex(3)
                    // The mic opens only while testing (or while the talk keys are held).
                    SettingRow(title: "Level", detail: tester.isMetering ? "Say something" : "The microphone is off until you test it") {
                        HStack(spacing: LunoDS.Spacing.xs) {
                            LunoProgressBar(value: Double(tester.level), fill: LunoDS.Colors.researchGreen, height: 14).frame(width: 140)
                            LunoButton(title: tester.isMetering ? "Stop" : "Test", systemImage: tester.isMetering ? "stop.fill" : "mic", size: .small) {
                                tester.isMetering ? tester.stopMeter() : tester.startMeter()
                            }
                        }
                    }
                    Toggle("Noise suppression and echo cancellation", isOn: Binding(get: { settings.noiseSuppression }, set: { on in
                        settings.noiseSuppression = on
                        if tester.isMetering { tester.stopMeter(); tester.startMeter() }
                    })).toggleStyle(.luno)
                    Toggle("Lower other sounds while I talk", isOn: $settings.lowerSoundsWhileTalking).toggleStyle(.luno)
                    Toggle("Also pause music and videos", isOn: $settings.pauseMediaWhileTalking).toggleStyle(.luno)
                        .disabled(!settings.lowerSoundsWhileTalking)
                }
            }
            .zIndex(3)
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    VoiceEnrollmentView(manager: manager)
                    Toggle("Only listen to my voice", isOn: $settings.onlyMyVoice).toggleStyle(.luno).disabled(manager.voiceprint == nil)
                    SettingRow(title: "Sensitivity", detail: "Higher ignores more of other voices, but may miss you in a noisy room") {
                        Slider(value: $settings.speakerSensitivity, in: 0...1, step: 0.1).frame(width: 200).tint(LunoDS.Colors.ink)
                    }
                    .disabled(manager.voiceprint == nil || !settings.onlyMyVoice)
                }
            }
            .zIndex(3)
            LunoCard {
                SettingRow(title: "Test recording", detail: tester.isRecording ? "Recording 3 seconds…" : "Record yourself and play it back") {
                    HStack(spacing: LunoDS.Spacing.xs) {
                        LunoButton(title: "Record", systemImage: "record.circle", kind: .danger, size: .small, isWorking: tester.isRecording) { tester.recordTest() }
                        LunoButton(title: "Play", systemImage: "play.fill", size: .small) { tester.playTest() }.disabled(!tester.hasRecording)
                    }
                }
            }
        }
        .onDisappear { tester.stopMeter() }
    }
}

// MARK: - Dictation

private struct DictationSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Dictation", subtitle: "Hold the shortcut, speak, and Luno types into the app you're in.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Shortcut") { ShortcutRecorder(name: "Dictate", binding: $settings.dictateShortcut) }
                    Toggle("Clean up grammar (keeps your words, fixes punctuation)", isOn: $manager.cleanupDictation).toggleStyle(.luno)
                }
            }
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Off in these apps").lunoText(.headline).foregroundStyle(palette.text)
                    if settings.dictationBlockedApps.isEmpty {
                        Text("Dictation works everywhere.").lunoText(.callout).foregroundStyle(palette.secondaryText)
                    }
                    ForEach(settings.dictationBlockedApps, id: \.self) { bundleID in
                        HStack {
                            Text(Self.appName(bundleID)).lunoText(.callout).foregroundStyle(palette.text)
                            Spacer()
                            LunoIconButton(systemImage: "xmark", help: "Allow dictation again", size: .small) {
                                settings.dictationBlockedApps.removeAll { $0 == bundleID }
                            }
                        }
                    }
                    if let front = NSWorkspace.shared.frontmostApplication, let bundleID = front.bundleIdentifier,
                       bundleID != Bundle.main.bundleIdentifier, !settings.dictationBlockedApps.contains(bundleID) {
                        LunoButton(title: "Turn off in \(front.localizedName ?? bundleID)", systemImage: "minus.circle", size: .small) {
                            settings.dictationBlockedApps.append(bundleID)
                        }
                    }
                }
            }
        }
    }

    static func appName(_ bundleID: String) -> String {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "")
        } ?? bundleID
    }
}

// MARK: - Shortcuts

/// Click, press a combination, done. Warns about clashes.
struct ShortcutRecorder: View {
    let name: String
    @Binding var binding: ShortcutBinding
    @State private var recording = false
    @State private var warning: String?
    @State private var monitor: Any?
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .trailing, spacing: 2) {
            LunoButton(title: recording ? "Press keys…" : binding.display, systemImage: recording ? "keyboard" : nil,
                       kind: recording ? .primary : .secondary, size: .small) { recording ? stop() : start() }
            if let warning { Text(warning).lunoText(.caption).foregroundStyle(LunoDS.Colors.errorRed).multilineTextAlignment(.trailing) }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        warning = nil
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 { stop(); return nil }  // Escape cancels
            let candidate = ShortcutBinding(event: event)
            if let problem = LunoSettings.shared.conflict(for: candidate, replacing: name) {
                warning = problem
                // Clashes with Luno's own shortcuts are refused; system ones only warn.
                if !candidate.hasModifier || problem.hasPrefix("Already used") { return nil }
            }
            binding = candidate
            stop()
            return nil
        }
    }

    private func stop() {
        recording = false
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}

private struct ShortcutsSettingsPage: View {
    @ObservedObject private var settings = LunoSettings.shared
    var body: some View {
        SettingsPage(title: "Shortcuts", subtitle: "Click a shortcut, then press the new keys. Esc cancels.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Talk and circle", detail: "Hold to ask; circle something while holding to ask about it") {
                        LunoMenu(title: "Talk", options: LunoSettings.TalkShortcut.allCases.map { ($0, $0.display, nil) }, selection: $settings.talkShortcut)
                    }
                    .zIndex(3)
                    Toggle("Circle to Search: circle something while holding the talk shortcut", isOn: $settings.circleToSearch)
                        .toggleStyle(.luno)
                    if NSWorkspace.shared.isVoiceOverEnabled && settings.talkShortcut == .controlOption {
                        Text("VoiceOver also uses Control + Option. Pick another talk shortcut so they don't clash.")
                            .lunoText(.caption).foregroundStyle(LunoDS.Colors.errorRed).fixedSize(horizontal: false, vertical: true)
                    }
                    SettingRow(title: "Dictate", detail: "Hold to type with your voice") { ShortcutRecorder(name: "Dictate", binding: $settings.dictateShortcut) }
                    SettingRow(title: "Draw on screen") { ShortcutRecorder(name: "Draw", binding: $settings.drawShortcut) }
                    SettingRow(title: "Open the hub") { ShortcutRecorder(name: "Open hub", binding: $settings.openHubShortcut) }
                    SettingRow(title: "New chat", detail: "Inside the hub") { ShortcutRecorder(name: "New chat", binding: $settings.newChatShortcut) }
                    SettingRow(title: "Clear drawings") { LunoChip(title: "Esc") }
                }
            }
        }
    }
}

// MARK: - Cursor

private struct CursorSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @State private var resetOverlaysDone = false
    var body: some View {
        SettingsPage(title: "Cursor") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Toggle("Show Luno by the cursor", isOn: Binding(get: { manager.isLunoCursorEnabled }, set: { manager.setLunoCursorEnabled($0) })).toggleStyle(.luno)
                    SettingRow(title: "Size") {
                        LunoTabs(options: [(22.0, "Small"), (28.0, "Medium"), (36.0, "Large")], selection: $settings.mascotSize)
                    }
                    SettingRow(title: "Which side of the pointer") {
                        LunoTabs(options: CursorSide.allCases.map { ($0, $0.title) }, selection: $settings.cursorSide)
                    }
                    SettingRow(title: "Flight speed", detail: "How fast Luno flies to what it points at") {
                        Slider(value: $settings.flightSpeed, in: 0.6...1.6, step: 0.1).frame(width: 200).tint(LunoDS.Colors.ink)
                    }
                    SettingRow(title: "Hide when idle", detail: "Luno tucks away when the mouse rests, and pops back when it moves. Never while it's listening, talking, drawing or working.") {
                        LunoMenu(title: "Hide after", options: BuddyAutoHide.choices.map { ($0, $0 == 0 ? "Never" : "\(Int($0)) seconds", nil) },
                                 selection: $settings.buddyHideAfter)
                    }
                    .zIndex(2)
                    Toggle("Hide while I type", isOn: $settings.buddyHideWhileTyping).toggleStyle(.luno)
                    // Prompt 12I bug 4: every card, the Helpers card and previews can be dragged; this puts them all back.
                    SettingRow(title: "Cards and helpers", detail: "Drag any card, the Helpers card or a task preview where you like; Luno remembers. Escape twice clears them all (tasks keep running).") {
                        LunoButton(title: resetOverlaysDone ? "Positions reset" : "Reset overlay positions", systemImage: "arrow.counterclockwise", size: .small) {
                            OverlayPositions.resetAll()
                            resetOverlaysDone = true
                        }
                    }
                }
            }
            HStack {
                Spacer()
                LunoMascotView(state: .idle, size: CGFloat(settings.mascotSize) * 2)
                Spacer()
            }
        }
    }
}

// MARK: - Computer control

private struct ComputerControlSettingsPage: View {
    @ObservedObject var stats: ComputerTaskStats
    @ObservedObject private var settings = LunoSettings.shared
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Computer Control",
                     subtitle: "Ask Luno to do things on your Mac (\u{201C}open WhatsApp and send Rahul I'm on my way\u{201D}). It works in the background with its own ghost cursor while you keep working. Its Stop button or \u{201C}stop everything\u{201D} stops it.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Most steps per task", detail: "Luno stops and tells you how far it got.") {
                        Stepper("\(settings.computerMaxSteps) steps", value: $settings.computerMaxSteps, in: 5...100, step: 5)
                            .lunoText(.callout).foregroundStyle(palette.text)
                    }
                    SettingRow(title: "Longest a task may run") {
                        Stepper("\(Int(settings.computerTimeLimitMinutes)) min", value: $settings.computerTimeLimitMinutes, in: 1...15, step: 1)
                            .lunoText(.callout).foregroundStyle(palette.text)
                    }
                    SettingRow(title: "Tasks at the same time", detail: "More wait in line. Each gets its own ghost cursor.") {
                        Stepper("\(settings.maxParallelTasks) at once", value: $settings.maxParallelTasks, in: 1...5, step: 1)
                            .lunoText(.callout).foregroundStyle(palette.text)
                    }
                    Toggle("Keep agent tabs in a separate \u{201C}Luno workspace\u{201D} Chrome window", isOn: $settings.agentTabsInWorkspaceWindow)
                        .toggleStyle(.luno)
                }
            }
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                    HStack(spacing: LunoDS.Spacing.sm) {
                        SubagentMascotView(kind: .operator, size: 40, frozenTime: 0.5)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("You're always in charge").lunoText(.headline).foregroundStyle(palette.text)
                            Text("Luno works in the background with its own ghost cursor: your cursor, typing and clipboard stay yours. Stop a task with its Stop button, or say \u{201C}stop everything\u{201D}. Escape twice clears Luno's cards and bubbles; tasks keep running. If Luno ever needs your real cursor it asks first; while it borrows it a red border shows, and moving your mouse stops it at once.")
                                .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Text("Luno asks before it sends, submits, deletes, buys, shares or runs commands. It never types passwords or codes and never uses banking or payment apps.")
                        .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
            }
            let summary = stats.summary
            if summary.tasks > 0 {
                LunoCard {
                    HStack(spacing: LunoDS.Spacing.lg) {
                        StatTile(value: "\(summary.tasks)", label: "tasks on this Mac")
                        StatTile(value: summary.successRate.map { "\(Int(($0 * 100).rounded()))%" } ?? "–", label: "finished")
                        StatTile(value: summary.averageSteps.map { String(format: "%.1f", $0) } ?? "–", label: "steps on average")
                        StatTile(value: summary.averageSeconds.map { "\(Int($0.rounded())) s" } ?? "–", label: "per task")
                    }
                }
            }
            TaskDetailsCard(store: TraceStore.shared)
            TrustedContactsCard()
            BlocklistCard()
        }
    }
}

private struct StatTile: View {
    let value: String
    let label: String
    @Environment(\.lunoPalette) private var palette
    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).lunoText(.title).foregroundStyle(palette.text)
            Text(label).lunoText(.caption).foregroundStyle(palette.secondaryText)
        }
    }
}

/// People whose plain text messages may skip the confirm card (off by default).
private struct TrustedContactsCard: View {
    @ObservedObject private var settings = LunoSettings.shared
    @State private var name = ""
    @State private var handle = ""
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Text("Trusted contacts").lunoText(.headline).foregroundStyle(palette.text)
                Toggle("Send plain text messages to these people without asking", isOn: $settings.skipConfirmForTrustedTexts).toggleStyle(.luno)
                Text("Only when both the name and the number on screen match. Files, payments and everything else still ask.")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                ForEach(settings.trustedContacts) { contact in
                    HStack {
                        Text(contact.name).lunoText(.callout).foregroundStyle(palette.text)
                        Text(contact.handle).lunoText(.caption).foregroundStyle(palette.secondaryText)
                        Spacer()
                        LunoIconButton(systemImage: "trash", help: "Remove \(contact.name)", size: .small) {
                            settings.trustedContacts.removeAll { $0 == contact }
                        }
                    }
                }
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoInput(placeholder: "Name", text: $name)
                    LunoInput(placeholder: "Phone or handle", text: $handle)
                    LunoButton(title: "Add", size: .small) {
                        let contact = TrustedContact(name: name.trimmingCharacters(in: .whitespaces), handle: handle.trimmingCharacters(in: .whitespaces))
                        guard !contact.name.isEmpty, !contact.handle.isEmpty, !settings.trustedContacts.contains(contact) else { return }
                        settings.trustedContacts.append(contact)
                        name = ""
                        handle = ""
                    }
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || handle.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}

/// Apps and sites Luno never uses. The built-in list can't be edited; you can only add.
private struct BlocklistCard: View {
    @ObservedObject private var settings = LunoSettings.shared
    @State private var entry = ""
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Text("Never used by Luno").lunoText(.headline).foregroundStyle(palette.text)
                Text("Banking, UPI, payment and trading apps and \(SafetyBlocklist.domains.count) sites are built in and can't be removed. You can add more, but not take any away.")
                    .lunoText(.caption).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
                if !(settings.extraBlockedApps + settings.extraBlockedDomains).isEmpty {
                    FlowChips(items: settings.extraBlockedApps + settings.extraBlockedDomains)
                }
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoInput(placeholder: "App name or website", text: $entry) { add() }
                    LunoButton(title: "Block", systemImage: "hand.raised", size: .small) { add() }
                        .disabled(entry.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }

    private func add() {
        let text = entry.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return }
        // Something with a dot and no spaces is a site; anything else an app.
        if text.contains("."), !text.contains(" "), !text.lowercased().hasPrefix("com.") { settings.blockDomain(text) } else { settings.blockApp(text) }
        entry = ""
    }
}

private struct FlowChips: View {
    let items: [String]
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .leading)], alignment: .leading, spacing: LunoDS.Spacing.xxs) {
            ForEach(items, id: \.self) { item in LunoChip(title: item, systemImage: "lock.fill", fill: LunoDS.Colors.errorRed) }
        }
    }
}

// MARK: - Brain

private struct BrainSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @State private var pings: [RoutePingResult] = []
    @State private var checking = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Brain", subtitle: "Luno tries these in order. Voice answers use the fastest model on your ChatGPT plan that can see screenshots, picked automatically.") {
            BrainSettingsView(manager: manager, codex: manager.codexProvider)
            // Prompt 12I bug 3: how hard the brain thinks, per role.
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Reasoning").lunoText(.headline).foregroundStyle(palette.text)
                    Text("Higher is smarter and slower. Spoken answers stay fast; planning and helpers think harder.")
                        .lunoText(.caption).foregroundStyle(palette.secondaryText)
                    ForEach(BrainRole.allCases, id: \.self) { role in BrainEffortRow(role: role) }
                }
            }
            LunoCard {
                HStack {
                    Text("Connection").lunoText(.headline).foregroundStyle(palette.text)
                    Spacer()
                    LunoButton(title: "Check", size: .small, isWorking: checking) {
                        checking = true
                        Task { pings = await manager.backendClient.pingAllProtectedRoutes(); checking = false }
                    }
                }
                ForEach(pings.filter { $0.route.contains("chat") }) { ping in
                    HStack {
                        Text(ping.route.contains("bedrock") ? "Claude on Bedrock" : "Gemini").lunoText(.callout).foregroundStyle(palette.text)
                        Spacer()
                        LunoChip(title: ping.succeeded ? (ping.providerConfigured == false ? "No key yet" : "Ready") : "Unreachable",
                                 fill: ping.succeeded && ping.providerConfigured != false ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                    }
                }
                HStack {
                    Text("ChatGPT plan").lunoText(.callout).foregroundStyle(palette.text)
                    Spacer()
                    Text(manager.codexProvider.accountStatus).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Privacy

private struct PrivacySettingsPage: View {
    let manager: CompanionManager
    @ObservedObject private var settings = LunoSettings.shared
    @State private var confirmingClear = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Privacy", subtitle: "Screenshots are blurred on your Mac before anything leaves it.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    SettingRow(title: "Blur password fields", detail: "Always on") { LunoChip(title: "On", systemImage: "lock.fill", fill: LunoDS.Colors.researchGreen) }
                    Toggle("Blur codes, card and account numbers it reads on screen", isOn: $settings.blurCodesAndNumbers).toggleStyle(.luno)
                }
            }
            LunoCard {
                SettingRow(title: "What Luno sent", detail: "The last 20 requests, with the exact screenshots") {
                    LunoButton(title: "Open", systemImage: "doc.text.magnifyingglass", size: .small) { manager.sentRequests.show() }
                }
            }
            LunoCard {
                SettingRow(title: "Clear history", detail: "Deletes all chats and the What Luno sent log from this Mac. Memories stay (Settings → Memory).") {
                    LunoButton(title: "Clear", systemImage: "trash", kind: .danger, size: .small) { confirmingClear = true }
                }
            }
        }
        .alert("Clear all chats and sent requests?", isPresented: $confirmingClear) {
            Button("Clear history", role: .destructive) {
                if let chats = manager.chatStore {
                    for chat in chats.search("") { chats.delete(chat.id) }
                    try? chats.database.run("DELETE FROM chats")
                    chats.reload()
                }
                manager.sentRequests.deleteAll()
            }
            Button("Cancel", role: .cancel) {}
        }
    }
}

// MARK: - Lessons

private struct LessonsSettingsPage: View {
    let manager: CompanionManager
    @ObservedObject var library: LessonPackLibrary
    @State private var message = ""
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Lessons", subtitle: "Lesson packs are small files of steps Luno walks you through.") {
            ForEach(Array(library.packs.enumerated()), id: \.element.id) { index, pack in
                LunoCard(tab: LessonsSectionView.packColors[index % LessonsSectionView.packColors.count], padding: LunoDS.Spacing.sm) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(pack.title).lunoText(.headline).foregroundStyle(palette.text)
                            Text("\(pack.steps.count) steps · \(pack.goal)").lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                        }
                        Spacer()
                        LunoButton(title: "Start", kind: .primary, size: .small) { manager.startLesson(pack) }
                    }
                }
            }
            HStack {
                LunoButton(title: "Import pack…", systemImage: "square.and.arrow.down", kind: .primary, size: .small, action: importPack)
                LunoButton(title: "Open folder", systemImage: "folder", size: .small) { NSWorkspace.shared.open(library.directory) }
                if !message.isEmpty { Text(message).lunoText(.caption).foregroundStyle(palette.secondaryText) }
            }
        }
        .onAppear { library.reload() }
    }

    private func importPack() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        try? FileManager.default.createDirectory(at: library.directory, withIntermediateDirectories: true)
        var imported = 0
        for url in panel.urls {
            let destination = library.directory.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: destination)
            if (try? FileManager.default.copyItem(at: url, to: destination)) != nil { imported += 1 }
        }
        library.reload()
        message = imported == 0 ? "Nothing imported." : "Imported \(imported) pack\(imported == 1 ? "" : "s")."
    }
}

/// One role's reasoning setting (Settings → Brain).
private struct BrainEffortRow: View {
    let role: BrainRole
    @AppStorage private var effort: String

    init(role: BrainRole) {
        self.role = role
        _effort = AppStorage(wrappedValue: role.defaultEffort, role.key)
    }

    var body: some View {
        SettingRow(title: role.title) {
            LunoTabs(options: BrainRole.efforts.map { ($0, $0.capitalized) }, selection: $effort)
        }
    }
}
