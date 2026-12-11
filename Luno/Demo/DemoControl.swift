//
//  DemoControl.swift
//  Luno
//
//  Demo Day's controls: the right-click menu on the menu bar icon and the
//  Demo Day window (setup checklist, Stage Mode, sound check and output
//  device, prewarm checklist, rehearse, record fallbacks, offline run,
//  reset). Plus the director's setup helpers behind them.
//

import AppKit
import Combine
import SwiftUI

// MARK: - Menu

@MainActor
enum DemoMenu {
    private static var window: NSWindow?
    private static var target: DemoMenuTarget?

    static func show(from button: NSStatusBarButton, demo: DemoDirector) {
        let menu = NSMenu(title: "Demo Day")
        let handler = DemoMenuTarget(demo: demo)
        target = handler
        func item(_ title: String, _ action: Selector, state: Bool? = nil, key: String = "") -> NSMenuItem {
            let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
            entry.target = handler
            if let state { entry.state = state ? .on : .off }
            return entry
        }
        menu.addItem(item("Demo Mode", #selector(DemoMenuTarget.toggleMode), state: demo.isDemoMode))
        menu.addItem(.separator())
        menu.addItem(item("Demo Day…", #selector(DemoMenuTarget.openWindow)))
        menu.addItem(item("Stage Mode On", #selector(DemoMenuTarget.stageOn)))
        menu.addItem(item("Stage Mode Off", #selector(DemoMenuTarget.stageOff)))
        menu.addItem(item("Sound Check", #selector(DemoMenuTarget.soundCheck)))
        let devices = NSMenuItem(title: "Output Device", action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        let chosen = UserDefaults.standard.string(forKey: DemoAudio.outputDeviceDefaultsKey) ?? ""
        let systemDefault = item("System default", #selector(DemoMenuTarget.chooseDevice(_:)), state: chosen.isEmpty)
        systemDefault.representedObject = ""
        submenu.addItem(systemDefault)
        for device in DemoAudio.outputDevices() {
            let entry = item(device.name, #selector(DemoMenuTarget.chooseDevice(_:)), state: device.uid == chosen)
            entry.representedObject = device.uid
            submenu.addItem(entry)
        }
        devices.submenu = submenu
        menu.addItem(devices)
        menu.addItem(.separator())
        menu.addItem(item("Prewarm Demo", #selector(DemoMenuTarget.prewarm)))
        menu.addItem(item("Rehearse", #selector(DemoMenuTarget.rehearse)))
        menu.addItem(item("Record Fallbacks", #selector(DemoMenuTarget.recordFallbacks)))
        menu.addItem(item("Offline Run", #selector(DemoMenuTarget.offlineRun)))
        menu.addItem(item("Timer Overlay", #selector(DemoMenuTarget.toggleTimer), state: demo.showsTimerOverlay))
        menu.addItem(.separator())
        menu.addItem(item(demo.isRunning ? "Abort Run" : "Run Now", demo.isRunning ? #selector(DemoMenuTarget.abort) : #selector(DemoMenuTarget.runNow)))
        menu.popUp(positioning: nil, at: CGPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    static func openWindow(_ demo: DemoDirector) {
        if window == nil {
            let created = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 560, height: 760), styleMask: [.titled, .closable, .resizable],
                                   backing: .buffered, defer: false)
            created.title = "Demo Day"
            created.isReleasedWhenClosed = false
            created.contentView = NSHostingView(rootView: DemoControlView(demo: demo, audio: demo.audio))
            created.center()
            window = created
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

@MainActor
final class DemoMenuTarget: NSObject {
    let demo: DemoDirector
    init(demo: DemoDirector) { self.demo = demo }

    @objc func toggleMode() { demo.isDemoMode.toggle() }
    @objc func openWindow() { DemoMenu.openWindow(demo) }
    @objc func stageOn() { demo.stageModeOn() }
    @objc func stageOff() { DemoStageMode.turnOff() }
    @objc func soundCheck() { Task { await demo.soundCheck() } }
    @objc func chooseDevice(_ sender: NSMenuItem) { demo.audio.useOutputDevice(uid: sender.representedObject as? String ?? "") }
    @objc func prewarm() { DemoMenu.openWindow(demo); Task { await demo.prewarm() } }
    @objc func rehearse() { demo.start(mode: .rehearse) }
    @objc func recordFallbacks() { Task { await demo.recordFallbacks() } }
    @objc func offlineRun() { demo.start(mode: .offline) }
    @objc func toggleTimer() { demo.showsTimerOverlay.toggle() }
    @objc func runNow() { demo.requestLiveStart() }
    @objc func abort() { demo.abort() }
}

// MARK: - Director: setup helpers

extension DemoDirector {
    func stageModeOn() {
        if config == nil { try? reload() }
        let wallpaper = config.map { DemoPaths.file($0.string("stage.wallpaper")) } ?? nil
        let problems = DemoStageMode.turnOn(wallpaper: wallpaper ?? nil)
        DemoStageMode.closeOtherApps(keeping: config?.strings("stage.keep_apps") ?? ["Luno"])
        if !problems.isEmpty {
            let alert = NSAlert()
            alert.messageText = "Stage Mode is on, except:"
            alert.informativeText = problems.joined(separator: "\n")
            alert.runModal()
        }
    }

    func soundCheck() async {
        if config == nil { try? reload() }
        guard let folder = DemoPaths.folder else { return }
        audio.preload(folder: folder)
        try? audio.start()
        // Every demo line, in the one Sarvam voice, then the effects and the music.
        voice?.voice = sarvamVoice
        voice?.pace = script?.pace ?? 0.9
        soundCheckReport = []
        // Each line as the show says it: phrase by phrase, with its pauses.
        for (text, language) in soundCheckLines() {
            guard let voice else { break }
            var made: [DemoVoice.Rendered] = []
            for phrase in DemoPacing.phrases(of: text, rhythm: script?.rhythm ?? DemoRhythm()) {
                if let line = await voice.render(phrase.text, language: language) { made.append(line) }
            }
            if let first = made.first, made.allSatisfy({ $0.provenance.provider == DemoVoiceProvenance.sarvam }) {
                soundCheckReport.append("✓ \(first.provenance.provider) \(first.provenance.model) · \(first.provenance.speaker) · pace \(first.provenance.pace ?? 1) · \(language): \(text.prefix(48))")
            } else {
                soundCheckReport.append("✗ Sarvam couldn't say all of it (caption for the rest): \(text.prefix(48))")
            }
            await say(text)
        }
        audio.play("card_slap")
        try? await Task.sleep(for: .milliseconds(500))
        audio.play("merge_hit")
        try? await Task.sleep(for: .seconds(2.5))
        audio.startMusic(fadeSeconds: 0.5)
        try? await Task.sleep(for: .seconds(5))
        audio.fadeOutMusic(seconds: 1)
    }

    /// Records every live beat on its own to demo/fallbacks/<beat>.mp4, trimmed of silence.
    func recordFallbacks() async {
        guard #available(macOS 15.0, *) else {
            let alert = NSAlert()
            alert.messageText = "Recording fallbacks needs macOS 15 or later."
            alert.runModal()
            return
        }
        if script == nil { try? reload() }
        guard let script, let folder = DemoPaths.folder?.appendingPathComponent("fallbacks", isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if checklist.isEmpty { await prewarm() }
        for beat in script.beats where beat.isLive {
            let raw = folder.appendingPathComponent("\(beat.id).raw.mp4")
            let recorder = DemoScreenRecorder()
            do { try await recorder.start(to: raw) } catch { continue }
            start(mode: .record, onlyBeat: beat.id)
            while isRunning { try? await Task.sleep(for: .milliseconds(200)) }
            try? await Task.sleep(for: .milliseconds(600))
            await recorder.stop()
            try? await DemoRecorder.trimSilence(raw, to: folder.appendingPathComponent("\(beat.id).mp4"))
            try? FileManager.default.removeItem(at: raw)
            try? await Task.sleep(for: .seconds(1.5))
        }
    }

    /// Ticks each seeded email off as it arrives (checked every 30 s while the window is open).
    func checkSeededEmails() async -> [String: Bool] {
        guard let config, let composio else { return [:] }
        var found: [String: Bool] = [:]
        for key in ["deck", "hackathon", "mom"] {
            let query = "from:\(config.string("senders.\(key).email")) subject:\(config.string("senders.\(key).subject_contains")) newer_than:14d"
            let result = try? await composio.call(config.string("composio.fetch_emails", default: "GMAIL_FETCH_EMAILS"), ["query": query, "max_results": 1])
            found[key] = result.map { !DemoJSON.messages(in: $0).isEmpty } ?? false
        }
        return found
    }

    /// The "Luno Demo" page under the configured Notion parent (once).
    func makeDemoPage() async -> String {
        guard let config, let composio else { return "Load the config first." }
        do {
            let result = try await composio.call(config.string("composio.create_page", default: "NOTION_CREATE_NOTION_PAGE"),
                                                 ["parent_id": config.string("notion.parent_page_id"), "title": config.string("notion.demo_page_title", default: "Luno Demo")])
            guard let id = DemoJSON.firstString("id", in: result) else { return "Notion didn't return a page id." }
            setLedger("demo_page_id", id)
            return "Made \"\(config.string("notion.demo_page_title", default: "Luno Demo"))\"."
        } catch { return error.localizedDescription }
    }
}

// MARK: - Window

struct DemoControlView: View {
    @ObservedObject var demo: DemoDirector
    @ObservedObject var audio: DemoAudio
    @State private var emails: [String: Bool] = [:]
    @State private var notionMessage = ""
    @State private var permissions = DemoStageMode.permissions()
    @State private var automationAnswers: [String: Bool] = [:]
    @State private var askingAutomation = false
    private let poll = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.lg) {
                HStack {
                    Toggle("Demo Mode", isOn: $demo.isDemoMode).toggleStyle(.switch)
                    Spacer()
                    Toggle("Timer overlay", isOn: $demo.showsTimerOverlay).toggleStyle(.switch)
                }
                section("Setup") {
                    let unfilled = demo.config?.unfilled ?? []
                    row(unfilled.isEmpty, "demo/config.json filled", unfilled.joined(separator: ", "))
                    row(emails["deck"] == true, "Deck request email", "")
                    row(emails["hackathon"] == true, "Hackathon deadline email", "")
                    row(emails["mom"] == true, "Mom's email", "")
                    row(FileManager.default.fileExists(atPath: DemoPaths.folder?.appendingPathComponent("fixtures/deck.pdf").path ?? ""), "demo/fixtures/deck.pdf", "")
                    HStack {
                        Button("Check inbox now") { Task { emails = await demo.checkSeededEmails() } }
                        Button("Make Notion demo page") { Task { notionMessage = await demo.makeDemoPage() } }
                        Text(notionMessage).lunoText(.caption)
                    }
                    ForEach(permissions, id: \.0) { permission in
                        HStack {
                            row(permission.2, permission.1, permission.0 == "automation" ? automationDetail : "")
                            if !permission.2 && permission.0 == "automation" {
                                Button(askingAutomation ? "Asking…" : "Ask macOS") {
                                    askingAutomation = true
                                    Task {
                                        automationAnswers = await DemoStageMode.requestAutomation()
                                        permissions = DemoStageMode.permissions()
                                        askingAutomation = false
                                    }
                                }
                                .disabled(askingAutomation)
                            }
                            if !permission.2 { Button("Open Settings") { DemoStageMode.openSettings(for: permission.0) } }
                        }
                    }
                    Button("Check permissions again") { permissions = DemoStageMode.permissions() }
                }
                section("Stage") {
                    HStack {
                        Button("Stage Mode On") { demo.stageModeOn() }
                        Button("Stage Mode Off") { DemoStageMode.turnOff() }
                        Button("Sound Check") { Task { await demo.soundCheck() } }
                    }
                    ForEach(Array(demo.soundCheckReport.enumerated()), id: \.offset) { _, line in
                        Text(line).lunoText(.caption).lineLimit(1)
                    }
                    ProgressView(value: Double(min(1, audio.displayMeter))).tint(audio.displayMeter > 0.9 ? LunoDS.Colors.errorRed : LunoDS.Colors.researchGreen)
                    HStack {
                        Text("Master").lunoText(.caption)
                        Slider(value: Binding(get: { Double(audio.levels.master) }, set: { audio.levels.master = Float($0) }), in: 0...1)
                        Text("Music").lunoText(.caption)
                        Slider(value: Binding(get: { Double(audio.levels.music) }, set: { audio.levels.music = Float($0) }), in: 0...1)
                    }
                }
                section("Prewarm (10 minutes before)") {
                    Button("Prewarm Demo") { Task { await demo.prewarm() } }
                    if demo.heldStart != nil {
                        Text("Not started: fix the red rows below, or start anyway.").lunoText(.callout)
                        Button("Start anyway") { demo.startAnyway() }
                    }
                    ForEach(demo.checklist) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            row(item.state == .ok, item.title + (item.isRequired ? "" : " (optional)"), item.detail, pending: item.state == .pending)
                            if item.state == .failed && !item.fix.isEmpty {
                                Text("Fix: " + item.fix).lunoText(.caption).textSelection(.enabled).padding(.leading, 18)
                            }
                        }
                    }
                }
                section("Runs") {
                    HStack {
                        Button("Rehearse") { demo.start(mode: .rehearse) }
                        Button("Record Fallbacks") { Task { await demo.recordFallbacks() } }
                        Button("Offline Run") { demo.start(mode: .offline) }
                        Button(demo.isRunning ? "Abort" : "Run Now") { demo.isRunning ? demo.abort() : demo.requestLiveStart() }
                    }
                    if !demo.currentBeat.isEmpty && demo.isRunning { Text("Now: \(demo.currentBeat)").lunoText(.callout) }
                    if !demo.lastReport.isEmpty { Text(demo.lastReport).lunoText(.callout).textSelection(.enabled) }
                    if let path = demo.lastReportPath { Text("Rehearsal report: " + path).lunoText(.caption).textSelection(.enabled) }
                    Text("Hidden keys while running: ⌃⌥⌘ → next beat · F fallback · P pause · Esc abort · ↑↓ volume").lunoText(.caption)
                }
                section("Reset") {
                    Button("Remove what the demo made (event, draft, PR comment, label)") { Task { _ = await demo.resetCreated() } }
                    Text("Branches, PRs and the planted bug: run demo/reset.sh.").lunoText(.caption)
                }
            }
            .padding(LunoDS.Spacing.lg)
        }
        .frame(minWidth: 520, minHeight: 600)
        .onReceive(poll) { _ in Task { emails = await demo.checkSeededEmails() } }
        .task { emails = await demo.checkSeededEmails() }
    }

    /// Which apps said no, after asking.
    private var automationDetail: String {
        let refused = automationAnswers.filter { !$0.value }.map(\.key).sorted()
        return refused.isEmpty ? "" : "not allowed yet: " + refused.joined(separator: ", ")
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            Text(title).lunoText(.title)
            content()
        }
    }

    private func row(_ ok: Bool, _ title: String, _ detail: String, pending: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: LunoDS.Spacing.xs) {
            Circle().fill(pending ? LunoDS.Colors.mutedGray : ok ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                .frame(width: 10, height: 10)
            Text(title).lunoText(.callout)
            if !detail.isEmpty { Text(detail).lunoText(.caption).lineLimit(2) }
        }
    }
}
