//
//  DemoDirector.swift
//  Luno
//
//  Runs Demo Day from demo/config.json and demo/demo_day.json. Each beat
//  speaks its pregenerated lines while its cues fire (stage moves, sounds,
//  live steps), all timed from the beat's start or from a spoken word. A
//  beat that overruns, or whose live step fails or whose service doesn't
//  answer in 2 s, ends cleanly: the fallback card plays its recording and
//  Luno says so. Hidden hotkeys (Control-Option-Command +): → next beat,
//  F fallback, P pause, Esc abort, ↑/↓ volume. Every run is logged to
//  demo/logs. In demo mode Luno never sends, merges, approves or deletes.
//

import AppKit
import Carbon.HIToolbox
import Combine
import Foundation
import os
import SwiftUI

@MainActor
final class DemoDirector: ObservableObject {
    enum Mode: String { case live, rehearse, offline, record }

    struct CheckItem: Identifiable, Equatable {
        enum State: Equatable { case pending, ok, failed }
        let id: String
        var title: String
        var state: State = .pending
        var detail = ""
    }

    struct BeatRecord: Codable {
        var id: String
        var start: Double
        var end: Double
        var live: Bool
        var fallback: Bool
        var errors: [String]
    }

    static let modeDefaultsKey = "demoModeEnabled"
    /// On unless switched off in Settings → General → Demo Day (or the menu bar icon's right-click menu).
    @Published var isDemoMode = UserDefaults.standard.object(forKey: DemoDirector.modeDefaultsKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isDemoMode, forKey: Self.modeDefaultsKey)
            applySpeechLanguage()
            warmVoiceCache()
        }
    }
    static let pinsEnglishDefaultsKey = "demoPinsEnglish"
    /// While Demo Mode is on, hear speech as English so the trigger always matches.
    @Published var pinsEnglish = UserDefaults.standard.object(forKey: DemoDirector.pinsEnglishDefaultsKey) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pinsEnglish, forKey: Self.pinsEnglishDefaultsKey)
            applySpeechLanguage()
        }
    }
    private static let savedLanguageKey = "demoSavedSpokenLanguage"
    @Published private(set) var isRunning = false
    @Published private(set) var checklist: [CheckItem] = []
    @Published private(set) var lastReport = ""
    @Published private(set) var currentBeat = ""
    /// What Sound Check played: each line with the provider, model and speaker that made it.
    @Published var soundCheckReport: [String] = []
    @Published var showsTimerOverlay = false { didSet { stage.model.showsTimer = showsTimerOverlay } }

    let audio = DemoAudio()
    let stage = DemoStageWindowController()
    let diagram = DemoDiagram()
    private(set) var voice: DemoVoice?
    private(set) var composio: DemoComposio?
    private(set) var coder: DemoCoder?
    private weak var manager: CompanionManager?

    private(set) var config: DemoConfig?
    private(set) var script: DemoScript?
    /// {{name}} values, filled at prewarm (and ojas_words at the trigger).
    private(set) var variables: [String: String] = [:]
    private var rendered: [String: DemoVoice.Rendered] = [:]
    private var emails: [DemoEmailCard] = []
    private var quiz: DemoQuiz?
    private var fixText = DemoText.nilCheckFix()
    private var notesURL: String?
    private var notesPageID: String?
    private var writerJobID: String?
    private var lastFound: CGRect?
    /// What the demo made, so reset removes only that.
    private var ledger: [String: String] = [:]

    private var runTask: Task<Void, Never>?
    private var beatTask: Task<Void, Never>?
    private var beatChildren: [Task<Void, Never>] = []
    private var beatFallbackRequested = false
    private var skipRequested = false
    private var pausedContinuation: CheckedContinuation<Void, Never>?
    private var isPaused = false
    private var records: [BeatRecord] = []
    private var runStarted = Date()
    private var mode: Mode = .live
    private var hitches = 0
    private let hotkeys = DemoHotkeys()

    init() {}

    func attach(_ manager: CompanionManager) {
        self.manager = manager
        voice = DemoVoice(backendClient: manager.backendClient) { [weak manager] in
            if case .signedIn = manager?.authManager.state { return true }
            return false
        }
        composio = DemoComposio(backend: manager.backendClient)
        hotkeys.onKey = { [weak self] key in self?.hotkey(key) }
        applySpeechLanguage()
        warmVoiceCache()
    }

    private var voiceCacheTask: Task<Void, Never>?
    /// True once a prewarm (full or quick) has filled the variables and voiced the lines this session.
    private(set) var isPrewarmed = false

    /// With Demo Mode on, every line that needs no live data is made with Sarvam in the background and kept
    /// on disk, so saying the line starts a show that speaks at once, prewarm or not.
    func warmVoiceCache() {
        guard isDemoMode, voiceCacheTask == nil else { return }
        voiceCacheTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            // The stage switches Terminal and Chrome: ask macOS now, so its dialogs never appear on stage.
            if !(DemoStageMode.permissions().first { $0.0 == "automation" }?.2 ?? true) {
                _ = await DemoStageMode.requestAutomation()
            }
            guard let self, let voice = self.voice else { return }
            if self.script == nil { try? self.reload() }
            voice.voice = self.sarvamVoice
            DemoVoice.purgeCache(keeping: self.sarvamVoice)
            var made = 0
            for (text, language) in self.soundCheckLines() where self.rendered[text] == nil {
                guard !self.isRunning else { break }
                if let line = await voice.render(text, language: language) {
                    self.rendered[text] = line
                    made += 1
                }
            }
            LunoLog.note(LunoLog.tasks, "demo", "voice cache ready: \(made) lines in Sarvam (\(self.sarvamVoice.model.rawValue) · \(self.sarvamVoice.speaker))")
            self.voiceCacheTask = nil
        }
    }

    /// In Demo Mode speech is heard as English: "auto" sometimes writes English in another script
    /// (it came back in Gujarati letters once), and then the trigger can't match. The user's own
    /// choice is kept aside and comes back when Demo Mode or this pin is switched off.
    private func applySpeechLanguage() {
        let settings = LunoSettings.shared
        let defaults = UserDefaults.standard
        let wantsPin = isDemoMode && pinsEnglish
        let isPinned = defaults.string(forKey: Self.savedLanguageKey) != nil
        guard wantsPin != isPinned else { return }
        if wantsPin {
            defaults.set(settings.spokenLanguage, forKey: Self.savedLanguageKey)
            settings.spokenLanguage = "en-IN"
        } else {
            settings.spokenLanguage = defaults.string(forKey: Self.savedLanguageKey) ?? "auto"
            defaults.removeObject(forKey: Self.savedLanguageKey)
        }
        manager?.speechTranscriptionProvider.speechInputModeDidChange()
    }

    // MARK: Loading

    @discardableResult
    func reload() throws -> (DemoConfig, DemoScript) {
        guard let folder = DemoPaths.folder else { throw DemoError("No demo/ folder found next to the source. Set LunoDemoFolder in defaults.") }
        let configURL = folder.appendingPathComponent("config.json")
        let config = try DemoConfig.load(from: FileManager.default.fileExists(atPath: configURL.path) ? configURL : folder.appendingPathComponent("config.example.json"))
        let script = try DemoScript.load(from: folder.appendingPathComponent("demo_day.json"))
        self.config = config
        self.script = script
        fillDefaultValues(config)
        composio?.multiExecuteTool = config.string("composio.multi_execute_tool", default: "COMPOSIO_MULTI_EXECUTE_TOOL")
        audio.levels = .init(master: Float(config.number("audio.master", default: 0.9)), voice: Float(config.number("audio.voice", default: 1)),
                             music: Float(config.number("audio.music", default: 0.32)), sfx: Float(config.number("audio.sfx", default: 0.75)),
                             duckDecibels: config.number("audio.duck_db", default: -12),
                             duckAttack: config.number("audio.duck_attack_ms", default: 150) / 1000,
                             duckRelease: config.number("audio.duck_release_ms", default: 400) / 1000)
        let device = UserDefaults.standard.string(forKey: DemoAudio.outputDeviceDefaultsKey) ?? config.string("audio.output_device_uid")
        if !device.isEmpty { audio.useOutputDevice(uid: device) }
        coder = DemoCoder(settings: .init(repoRoot: folder.deletingLastPathComponent(),
                                          repo: config.string("github.owner") + "/" + config.string("github.luno_repo", default: "Luno"),
                                          bugBranch: config.string("github.bug_branch", default: "demo/notch_stutter"),
                                          backupBranch: config.string("github.backup_branch", default: "demo/coder-backup"),
                                          branchPrefix: config.string("github.coder_branch_prefix", default: "demo/coder-live"),
                                          title: config.string("github.pr_title", default: "Fix notch stutter when 3+ agents launch")))
        return (config, script)
    }

    /// Details a line needs before live data arrives (or when it never does): the crash's line from the real
    /// Go file, and the config's "fallback_values" (vague words, never made-up numbers), so no line is dropped.
    private func fillDefaultValues(_ config: DemoConfig) {
        if variables["error_line"] == nil, let source = DemoPaths.folder?.appendingPathComponent("fixtures/crashy_api/main.go"),
           let text = try? String(contentsOf: source, encoding: .utf8),
           let index = text.components(separatedBy: "\n").firstIndex(where: { $0.contains("user.Name") }) {
            variables["error_line"] = String(index + 1)
        }
        if case .object(let defaults)? = config.value("fallback_values") {
            for (key, value) in defaults where variables[key] == nil {
                if case .string(let text) = value { variables[key] = text }
            }
        }
    }

    var demoRepo: String { (config?.string("github.owner") ?? "") + "/" + (config?.string("github.demo_repo") ?? "") }

    /// Every line the run can say (variables filled where known), with its language, for Sound Check.
    func soundCheckLines() -> [(String, String)] {
        if script == nil { try? reload() }
        guard let script else { return [] }
        var lines: [(String, String)] = []
        for beat in script.beats {
            for line in beat.lines {
                let text = DemoText.fill(line.text, variables)
                if DemoText.unfilledVariables(in: text).isEmpty { lines.append((text, language(of: line))) }
            }
        }
        lines.append((script.fallbackLine, config?.string("voice.language", default: "en-IN") ?? "en-IN"))
        return lines
    }

    /// The one Sarvam voice: config "voice.model" and "voice.speaker" (Bulbul v3 speaks every language).
    var sarvamVoice: DemoSarvamVoice {
        let model = SarvamTTSModel(rawValue: config?.string("voice.model", default: "bulbul:v3") ?? "") ?? .bulbulV3
        let speaker = config?.string("voice.speaker").nilIfEmpty ?? DemoSarvamVoice.fallback.speaker
        return DemoSarvamVoice(model: model, speaker: speaker)
    }

    /// The line's language, else the config's ("en-IN"). The speaker is the same for every language.
    private func language(of line: DemoLine) -> String {
        line.language.nilIfEmpty ?? config?.string("voice.language", default: "en-IN") ?? "en-IN"
    }

    // MARK: Prewarm

    private func check(_ id: String, _ title: String, _ state: CheckItem.State, _ detail: String = "") {
        if let index = checklist.firstIndex(where: { $0.id == id }) {
            checklist[index].state = state
            checklist[index].detail = detail
        } else {
            checklist.append(CheckItem(id: id, title: title, state: state, detail: detail))
        }
    }

    /// Everything the run needs, fetched and made now. Never sends, merges or deletes.
    func prewarm(renderVoice: Bool = true) async {
        checklist = []
        do { try reload() } catch {
            check("config", "Config and beats load", .failed, error.localizedDescription)
            return
        }
        guard let config, let script, let folder = DemoPaths.folder else { return }
        check("config", "Config and beats load", config.unfilled.isEmpty ? .ok : .failed,
              config.unfilled.isEmpty ? "\(script.beats.count) beats" : "still FILL_ME: " + config.unfilled.joined(separator: ", "))

        // Sound.
        let failed = audio.preload(folder: folder)
        do { try audio.start() } catch { check("audio", "Audio engine", .failed, error.localizedDescription) }
        let needed = Set(script.beats.flatMap { $0.cues.compactMap(\.sound) } + script.mergeMoment.compactMap(\.sound) + script.finale.compactMap(\.sound) + ["bed", "drumroll"])
        let missing = needed.subtracting(audio.buffers.keys)
        check("sounds", "Sounds in memory", missing.isEmpty && failed.isEmpty ? .ok : .failed,
              missing.isEmpty ? "\(audio.buffers.count) loaded" : "missing: " + missing.sorted().joined(separator: ", "))

        // Network latency.
        async let githubUp = timed { await DemoGitHub.ping() }
        async let composioUp = timed { [composio] in await composio?.ping(timeout: 6) ?? false }
        let (github, composioResult) = await (githubUp, composioUp)
        check("github", "GitHub (gh) answers", github.0 ? .ok : .failed, String(format: "%.0f ms", github.1 * 1000))
        check("composio", "Composio answers", composioResult.0 ? .ok : .failed, String(format: "%.0f ms", composioResult.1 * 1000))

        // Gmail: the three emails and the unread count.
        await prewarmInbox(config)
        // GitHub: PR A and PR B open, the history.
        await prewarmGitHub(config)
        // The screen: the panic line.
        await prewarmScreen()
        // Notion notes page.
        await prewarmNotes(config)
        // Quiz from the lecture.
        await prewarmQuiz(folder)
        // Diagram.
        let nodes = diagramNodes()
        check("diagram", "3D diagram built", diagram.prepare(nodes: nodes, title: diagramTitle()) && !nodes.isEmpty ? .ok : .failed, "\(nodes.count) nodes")
        // Backup PR for the ending.
        if let coder {
            do {
                let request = try await coder.ensureBackupPR { folder in try Self.applyKnownFix(in: folder) }
                check("backup", "Backup Coder PR open", .ok, "#\(request.number)")
            } catch { check("backup", "Backup Coder PR open", .failed, error.localizedDescription) }
            do {
                try await coder.prepareWorktree(build: true)
                check("coder", "Coder worktree built", .ok, coder.worktree.lastPathComponent)
            } catch { check("coder", "Coder worktree built", .failed, error.localizedDescription) }
        }
        // Fallback videos.
        let videos = script.beats.filter(\.isLive).map(\.id).filter { !FileManager.default.fileExists(atPath: folder.appendingPathComponent("fallbacks/\($0).mp4").path) }
        check("fallbacks", "Fallback recordings", videos.isEmpty ? .ok : .failed, videos.isEmpty ? "all there" : "missing: " + videos.joined(separator: ", "))
        // Permissions.
        for (id, title, granted) in DemoStageMode.permissions() { check("perm-\(id)", title, granted ? .ok : .failed) }
        // Every line, rendered.
        if renderVoice { await renderAllLines() }
        isPrewarmed = true
    }

    private func timed(_ work: @escaping () async -> Bool) async -> (Bool, Double) {
        let start = Date()
        let result = await work()
        return (result, Date().timeIntervalSince(start))
    }

    private func prewarmInbox(_ config: DemoConfig) async {
        guard let composio else { return }
        do {
            let unread = try await composio.call(config.string("composio.fetch_emails", default: "GMAIL_FETCH_EMAILS"),
                                                 ["query": "is:unread in:inbox", "max_results": 500, "include_payload": false])
            let count = DemoJSON.firstNumber("resultSizeEstimate", in: unread).map { Int($0) } ?? DemoJSON.messages(in: unread).count
            variables["unread_count"] = String(count)
            check("unread", "Unread count", .ok, "\(count)")
        } catch { check("unread", "Unread count", .failed, error.localizedDescription) }
        emails = []
        for key in ["deck", "hackathon", "mom"] {
            let sender = config.string("senders.\(key).email"), subject = config.string("senders.\(key).subject_contains")
            do {
                let found = try await composio.call(config.string("composio.fetch_emails", default: "GMAIL_FETCH_EMAILS"),
                                                    ["query": "from:\(sender) subject:\(subject) newer_than:14d", "max_results": 1])
                guard let message = DemoJSON.messages(in: found).first else { throw DemoError("not in the inbox yet") }
                let card = DemoEmailCard(sender: config.string("senders.\(key).name"),
                                         subject: Self.string(message, ["subject", "messageSubject"]) ?? subject,
                                         summary: Self.string(message, ["preview", "snippet", "messageText"]).map { String($0.prefix(110)) } ?? "",
                                         rotation: [-2.5, 1.8, -1.2][emails.count % 3])
                emails.append(card)
                if key == "deck" { ledger["deck_thread"] = Self.string(message, ["threadId", "thread_id"]) ?? "" }
                check("email-\(key)", "Email from \(card.sender)", .ok, card.subject)
            } catch { check("email-\(key)", "Email: \(key)", .failed, error.localizedDescription) }
        }
        let spoken = config.string("senders.deck.spoken_line")
        if !spoken.isEmpty && !spoken.hasPrefix("FILL_ME") { variables["deck_sender_line"] = spoken }
        // The reply draft: saved, never sent.
        if let deck = emails.first, ledger["draft_id"] == nil {
            do {
                let body = await draftReply(to: deck)
                let result = try await composio.call(config.string("composio.create_draft", default: "GMAIL_CREATE_EMAIL_DRAFT"), [
                    "recipient_email": config.string("senders.deck.email"), "subject": "Re: " + deck.subject, "body": body,
                    "thread_id": ledger["deck_thread"] ?? "",
                ])
                ledger["draft_id"] = DemoJSON.firstString("id", in: result) ?? ""
                saveLedger()
                check("draft", "Reply draft saved (not sent)", .ok, "attach deck.pdf to it in Gmail, then tick it off")
            } catch { check("draft", "Reply draft saved (not sent)", .failed, error.localizedDescription) }
        }
    }

    nonisolated static func string(_ object: [String: JSONValue], _ keys: [String]) -> String? {
        for key in keys { if case .string(let text)? = object[key], !text.isEmpty { return text } }
        return nil
    }

    /// A short reply in the presenter's voice, from the brain; a plain one if it's slow.
    private func draftReply(to email: DemoEmailCard) async -> String {
        let name = config?.string("presenter.name") ?? ""
        let fallback = "Hi \(email.sender.split(separator: " ").first ?? ""),\n\nHere's the deck, attached. Happy to walk you through it whenever suits you.\n\nThanks,\n\(name)"
        guard let manager else { return fallback }
        var request = LunoBrainRequest(userTranscript: "Write a three sentence reply from \(name) to \(email.sender), who asked: \"\(email.subject)\". The deck is attached. Warm, direct, no fluff. Sign off with \(name). Reply with only the email body.",
                                       screenCaptures: [], conversationHistory: [])
        request.effort = "low"
        request.maxOutputTokens = 300
        let reply = try? await withDeadline(12, "the draft") { @MainActor in try await manager.brainRouter.complete(request) }
        return reply?.text.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty ?? fallback
    }

    private func prewarmGitHub(_ config: DemoConfig) async {
        for key in ["pr_a_number", "pr_b_number"] {
            guard let number = Int(config.string("github.\(key)")) else { check(key, key, .failed, "run demo/setup.sh github"); continue }
            do {
                let request = try await DemoGitHub.pullRequest(repo: demoRepo, number: number)
                check(key, key == "pr_a_number" ? "PR A open" : "PR B open", request.state == "OPEN" ? .ok : .failed, "#\(number) \(request.state)")
            } catch { check(key, key, .failed, error.localizedDescription) }
        }
        do {
            let commits = try await DemoGitHub.recentCommits(repo: demoRepo)
            check("commits", "Commit history read", commits.isEmpty ? .failed : .ok, commits.prefix(5).map(\.message).joined(separator: " · "))
        } catch { check("commits", "Commit history read", .failed, error.localizedDescription) }
    }

    private func prewarmScreen() async {
        DemoStageApps.showTerminal()
        try? await Task.sleep(for: .milliseconds(600))
        if let rect = await DemoScreenText.find(#"\.go:[0-9]+"#), let line = await lineNumber(near: rect) {
            variables["error_line"] = line
            check("panic", "Panic on screen", .ok, "line \(line)")
        } else {
            check("panic", "Panic on screen", .failed, "run demo/setup.sh terminal, keep the Terminal window visible")
        }
    }

    /// The number after ".go:" in the OCR'd text near `rect`.
    private func lineNumber(near rect: CGRect) async -> String? {
        guard let text = await DemoScreenText.text(around: rect),
              let match = text.range(of: #"\.go:([0-9]+)"#, options: .regularExpression) else { return nil }
        return String(text[match].dropFirst(4))
    }

    private func prewarmNotes(_ config: DemoConfig) async {
        guard let composio else { return }
        if let id = ledger["notes_page_id"], !id.isEmpty {
            notesPageID = id
            notesURL = ledger["notes_page_url"]
            check("notion", "Notion notes page", .ok, "ready")
            return
        }
        let parent = ledger["demo_page_id"].flatMap { $0.isEmpty ? nil : $0 } ?? config.string("notion.parent_page_id")
        do {
            let result = try await composio.call(config.string("composio.create_page", default: "NOTION_CREATE_NOTION_PAGE"),
                                                 ["parent_id": parent, "title": config.string("notion.notes_page_title", default: "Market Notes")])
            notesPageID = DemoJSON.firstString("id", in: result)
            notesURL = DemoJSON.firstString("url", in: result)
            ledger["notes_page_id"] = notesPageID ?? ""
            ledger["notes_page_url"] = notesURL ?? ""
            saveLedger()
            check("notion", "Notion notes page", notesPageID == nil ? .failed : .ok, notesURL ?? "")
        } catch { check("notion", "Notion notes page", .failed, error.localizedDescription) }
    }

    private func prewarmQuiz(_ folder: URL) async {
        let lecture = folder.appendingPathComponent("fixtures/lecture.pdf")
        let text = DemoLecture.text(of: lecture)
        var made = DemoLecture.fallbackQuiz
        if let manager, !text.isEmpty {
            var request = LunoBrainRequest(userTranscript: DemoLecture.quizPrompt(text), screenCaptures: [], conversationHistory: [])
            request.effort = "low"
            request.maxOutputTokens = 600
            if let reply = try? await withDeadline(15, "the quiz", { @MainActor in try await manager.brainRouter.complete(request) }),
               let parsed = DemoLecture.parseQuiz(reply.text) { made = parsed }
        }
        quiz = made
        check("quiz", "Quiz from the lecture", text.isEmpty ? .failed : .ok, made.questions.first?.prompt ?? "")
    }

    private func diagramNodes() -> [DemoDiagramNode] {
        guard let folder = DemoPaths.folder, let data = try? String(contentsOf: folder.appendingPathComponent("demo_day.json"), encoding: .utf8),
              case .object(let root)? = JSONValue.parse(data), case .object(let diagram)? = root["diagram"], case .array(let nodes)? = diagram["nodes"] else { return [] }
        return nodes.compactMap { node in
            guard case .object(let object) = node, let id = Self.string(object, ["id"]) else { return nil }
            return DemoDiagramNode(id: id, label: Self.string(object, ["label"]) ?? id, color: Self.string(object, ["color"]) ?? "#FFD22E")
        }
    }

    private func diagramTitle() -> String {
        guard let folder = DemoPaths.folder, let data = try? String(contentsOf: folder.appendingPathComponent("demo_day.json"), encoding: .utf8),
              case .object(let root)? = JSONValue.parse(data), case .object(let diagram)? = root["diagram"] else { return "how I work" }
        return Self.string(diagram, ["title"]) ?? "how I work"
    }

    /// Renders every line the run can say (and its variants), with the variables filled.
    func renderAllLines() async {
        guard let script, let voice else { return }
        voice.voice = sarvamVoice
        voice.warmUp()
        // Only Sarvam, only this speaker: anything else in the cache goes, then every line is made again.
        let purged = DemoVoice.purgeCache(keeping: sarvamVoice, all: true)
        rendered = [:]
        var failures: [String] = []
        var made = 0
        var lines: [(beat: String, text: String, language: String)] = []
        for beat in script.beats {
            for line in beat.lines {
                let text = DemoText.fill(line.text, variables)
                if !DemoText.unfilledVariables(in: text).filter({ !["source_count", "ojas_words"].contains($0) }).isEmpty { failures.append("\(beat.id): unfilled"); continue }
                if !DemoText.unfilledVariables(in: text).isEmpty { continue }
                lines.append((beat.id, text, language(of: line)))
            }
        }
        lines.append(("fallback", script.fallbackLine, config?.string("voice.language", default: "en-IN") ?? "en-IN"))
        for line in lines {
            if let result = await voice.render(line.text, language: line.language, allowNetwork: mode != .offline, fresh: true),
               result.provenance.provider == DemoVoiceProvenance.sarvam, result.provenance.speaker == sarvamVoice.speaker {
                rendered[line.text] = result
                made += 1
            } else { failures.append(line.beat) }
        }
        check("voice", "Every line in Sarvam (\(sarvamVoice.model.rawValue) · \(sarvamVoice.speaker))", failures.isEmpty ? .ok : .failed,
              failures.isEmpty ? "\(made) lines, all Sarvam; \(purged) old cached lines removed" : "Sarvam couldn't make: " + failures.joined(separator: ", ") + " (they'll be captions)")
    }

    // MARK: Running

    func startIfTriggered(_ transcript: String) -> Bool {
        guard isDemoMode, !isRunning else { return false }
        let phrases = config?.strings("trigger_phrases") ?? []
        guard DemoText.isTrigger(transcript, phrases: phrases.isEmpty ? ["what can you do"] : phrases) else { return false }
        start(mode: .live, transcript: transcript)
        return true
    }

    func start(mode: Mode, transcript: String = "what can you do", onlyBeat: String? = nil) {
        guard !isRunning else { return }
        self.mode = mode
        if script == nil { try? reload() }
        variables["ojas_words"] = String(DemoText.wordCount(transcript))
        isRunning = true
        records = []
        hitches = 0
        runStarted = Date()
        try? audio.start()
        stage.show()
        stage.model.showsTimer = showsTimerOverlay || mode == .rehearse
        hotkeys.start()
        runTask = Task { [weak self] in
            await self?.run(onlyBeat: onlyBeat)
        }
        Task { [weak self] in await self?.watchFrames() }
    }

    /// What a run needs when nobody pressed Prewarm: sounds in memory, the live numbers, every line voiced.
    /// Runs while the first beat plays.
    private func quickPrewarm() async {
        guard let config, let folder = DemoPaths.folder else { return }
        if audio.buffers.isEmpty { audio.preload(folder: folder) }
        await prewarmScreen()
        await prewarmInbox(config)
        if quiz == nil { await prewarmQuiz(folder) }
        let nodes = diagramNodes()
        if diagram.scene == nil { diagram.prepare(nodes: nodes, title: diagramTitle()) }
        if coder?.backupRequest == nil, let coder {
            _ = try? await coder.ensureBackupPR { folder in try Self.applyKnownFix(in: folder) }
        }
        voice?.voice = sarvamVoice
        for (text, language) in soundCheckLines() where rendered[text] == nil {
            if let line = await voice?.render(text, language: language) { rendered[text] = line }
        }
        isPrewarmed = true
    }

    private func run(onlyBeat: String?) async {
        guard let script, let config else { finishRun(); return }
        voiceCacheTask?.cancel()
        voiceCacheTask = nil
        if !isPrewarmed && mode != .offline { Task { [weak self] in await self?.quickPrewarm() } }
        // The closing line needs {{ojas_words}}: render it while the show runs.
        if let closing = script.beats.first(where: { $0.closing != nil })?.closing {
            let text = DemoText.fill(closing, variables)
            Task { [weak self] in
                guard let self, let voice = self.voice else { return }
                voice.voice = self.sarvamVoice
                let language = self.config?.string("voice.language", default: "en-IN") ?? "en-IN"
                if let line = await voice.render(text, language: language, allowNetwork: self.mode != .offline) {
                    self.rendered[text] = line
                }
            }
        }
        var first = true
        for beat in script.beats where config.isBeatEnabled(beat.id) && (onlyBeat == nil || beat.id == onlyBeat) {
            guard isRunning, !Task.isCancelled else { break }
            if !first { try? await Task.sleep(for: .milliseconds(Int(script.gapBetweenBeatsMilliseconds))) }
            // The quick prewarm runs alongside; no beat waits for it (lines are voiced ahead, details have defaults).
            first = false
            await play(beat)
        }
        finishRun()
    }

    private func finishRun() {
        isRunning = false
        hotkeys.stop()
        audio.stopLoop()
        audio.stopDrumroll()
        audio.fadeOutMusic(seconds: 1.2)
        let total = Date().timeIntervalSince(runStarted)
        let over = records.filter { record in
            let budget = script?.beats.first(where: { $0.id == record.id })?.maxDuration ?? 0
            return record.end - record.start > budget
        }
        lastReport = String(format: "Total %@ (target 3:50 to 4:10). Over budget: %@. Fallbacks: %@. Frame hitches over 25 ms: %d.",
                            DemoTimerBadge.clock(total), over.isEmpty ? "none" : over.map(\.id).joined(separator: ", "),
                            records.filter(\.fallback).map(\.id).joined(separator: ", ").nilIfEmpty ?? "none", hitches)
        writeLog(total: total)
        // The final card stays up a while: it's the last thing the room sees.
        let linger: Double = stage.model.finalCard ? 8 : 2
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(linger))
            guard let self, !self.isRunning else { return }
            self.stage.hide()
            self.diagram.hide()
        }
    }

    func abort() {
        runTask?.cancel()
        cancelBeat()
        coder?.cancel()
        audio.stopVoice()
        audio.play("notch_return")
        Task { [weak self] in
            await self?.stage.model.returnToNotch()
            self?.finishRun()
        }
    }

    /// One beat: lines and cues together, with a deadline and a fallback.
    private func play(_ beat: DemoBeat) async {
        currentBeat = beat.id
        let started = Date()
        var errors: [String] = []
        var usedFallback = false
        beatFallbackRequested = false
        skipRequested = false
        stage.model.timer = DemoTimerInfo(beat: beat.id, target: beat.start, actual: started.timeIntervalSince(runStarted))
        if isPaused { await waitWhilePaused() }

        var offline = mode == .offline
        // With a recording, a failure plays it ("the one I made earlier"). Without one, Luno keeps talking:
        // the beat's lines are said and only the live steps that failed are left out, so the show never goes quiet.
        let hasRecording = fallbackURL(beat.id) != nil
        if beat.isLive && !offline, let problem = await networkProblem(for: beat) {
            errors.append(problem)
            if hasRecording {
                await playFallback(beat, sayFallbackLine: true)
                records.append(BeatRecord(id: beat.id, start: started.timeIntervalSince(runStarted), end: Date().timeIntervalSince(runStarted),
                                          live: false, fallback: true, errors: errors))
                return
            }
            offline = true
        }
        if beat.isLive && offline {
            // Offline: the recording plays, Luno talks over it as if live.
            if let video = fallbackURL(beat.id) { stage.model.fallbackVideo = video }
            usedFallback = true
        }

        let lines = chooseLines(beat)
        // Lines prewarm didn't render (or a run started without a prewarm) are made now, before the beat starts.
        await renderMissing(lines)
        let timeline = lineTimeline(lines)
        let failure = DemoBeatFailure()
        // The voice and each cue run side by side; cancelling the beat cancels every one of them.
        var children: [Task<Void, Never>] = [Task { [weak self] in await self?.speak(lines, timeline: timeline) }]
        for cue in beat.cues {
            guard let at = cueTime(cue, lines: lines, timeline: timeline) else { continue }
            children.append(Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int(max(0, at))))
                guard let self, !Task.isCancelled, failure.message == nil || !hasRecording else { return }
                do { try await self.perform(cue, beat: beat, offline: offline) } catch {
                    let message = "\(cue.step ?? cue.sound ?? "cue"): \(error.localizedDescription)"
                    failure.message = message
                    failure.all.append(message)
                }
            })
        }
        beatChildren = children
        let completion = DemoBeatFailure()
        beatTask = Task {
            for child in children { await child.value }
            completion.message = "done"
        }
        // Wait for the beat, its deadline, a failure, or a hotkey.
        let deadline = Date().addingTimeInterval(beat.maxDuration)
        // Checked every 50 ms, so a stuck step can't hold the run past the beat's deadline.
        while let task = beatTask, !task.isCancelled {
            if (failure.message != nil && hasRecording) || beatFallbackRequested || skipRequested || Date() > deadline || completion.message != nil { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        let overran = Date() > deadline
        errors += failure.all
        if overran { errors.append("over \(Int(beat.maxDuration)) s") }
        if hasRecording && (failure.message != nil || (overran && beat.isLive)) || beatFallbackRequested {
            cancelBeat()
            audio.stopVoice()
            await playFallback(beat, sayFallbackLine: true)
            usedFallback = true
        } else if skipRequested || overran {
            cancelBeat()
            audio.stopVoice()
        }
        beatTask = nil
        stage.model.fallbackVideo = nil
        records.append(BeatRecord(id: beat.id, start: started.timeIntervalSince(runStarted), end: Date().timeIntervalSince(runStarted),
                                  live: beat.isLive && !usedFallback, fallback: usedFallback, errors: errors))
        // Written after every beat, so a run that's stopped part way still leaves its log.
        writeLog(total: Date().timeIntervalSince(runStarted))
        Self.stepLog.notice("beat \(beat.id, privacy: .public) done · \(errors.isEmpty ? "no errors" : errors.joined(separator: " | "), privacy: .public)")
    }

    private func cancelBeat() {
        for child in beatChildren { child.cancel() }
        beatChildren = []
        beatTask?.cancel()
    }

    private func networkProblem(for beat: DemoBeat) async -> String? {
        let timeout = config?.number("timeouts.network_check_seconds", default: 2) ?? 2
        let needsGitHub = ["calendar_github", "roast", "ending"].contains(beat.id)
        let needsComposio = ["inbox", "calendar_github"].contains(beat.id)
        if needsGitHub, !(await DemoGitHub.ping(timeout: timeout)) { return "GitHub didn't answer in \(Int(timeout)) s" }
        if needsComposio, !(await composio?.ping(timeout: timeout) ?? false) { return "Composio didn't answer in \(Int(timeout)) s" }
        return nil
    }

    private func fallbackURL(_ id: String) -> URL? {
        guard let url = DemoPaths.folder?.appendingPathComponent("fallbacks/\(id).mp4"), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func playFallback(_ beat: DemoBeat, sayFallbackLine: Bool) async {
        if let video = fallbackURL(beat.id) { stage.model.fallbackVideo = video }
        if sayFallbackLine, let script {
            await say(script.fallbackLine)
        }
        if let video = fallbackURL(beat.id) {
            let length = await DemoRecorder.duration(of: video)
            try? await Task.sleep(for: .seconds(min(length, max(beat.maxDuration - 3, 4))))
        }
        stage.model.fallbackVideo = nil
    }

    // MARK: Lines and timing

    private func chooseLines(_ beat: DemoBeat) -> [DemoLine] {
        beat.lines.filter { line in
            guard let when = line.when else { return true }
            switch when {
            case "writer_done": return writerDone
            case "writer_running": return !writerDone
            case "coder_live": if case .live = coder?.outcome { return true } else { return false }
            case "coder_backup": if case .live = coder?.outcome { return false } else { return true }
            default: return true
            }
        }.map { line in
            var filled = line
            filled.text = DemoText.fill(line.text, variables)
            return filled
        }.filter { line in
            let missing = DemoText.unfilledVariables(in: line.text)
            if !missing.isEmpty { LunoLog.note(LunoLog.tasks, "demo", "skipping a line with no \(missing.joined(separator: ", "))", detail: line.text) }
            return missing.isEmpty
        }
    }

    private func renderMissing(_ lines: [DemoLine]) async {
        guard let voice else { return }
        voice.voice = sarvamVoice
        for line in lines where rendered[line.text] == nil && DemoText.unfilledVariables(in: line.text).isEmpty {
            let text = line.text, language = language(of: line)
            // The prewarm's Sarvam audio first (cache), then Sarvam twice more; nothing else ever speaks.
            let made = try? await withDeadline(12, "a line") { @MainActor in
                await voice.render(text, language: language, allowNetwork: self.mode != .offline)
            }
            if let made = made ?? nil { rendered[text] = made }
        }
    }

    /// One line outside a beat's timeline: its Sarvam audio, or its words as a caption in silence.
    private func say(_ text: String) async {
        if let line = rendered[text] {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in audio.speak(line.samples) { continuation.resume() } }
        } else {
            stage.model.caption = text
            try? await Task.sleep(for: .seconds(SilentReadingClock.seconds(for: text, pace: 1)))
            if stage.model.caption == text { stage.model.caption = nil }
        }
    }

    private var writerDone: Bool {
        guard let writerJobID, let job = manager?.agents.jobs.first(where: { $0.id == writerJobID }) else { return false }
        return job.status == .finished
    }

    /// When each line starts (seconds after the beat starts) and how long it lasts.
    private func lineTimeline(_ lines: [DemoLine]) -> [(start: Double, duration: Double)] {
        var clock = 0.0
        return lines.map { line in
            clock += line.pauseBeforeMilliseconds / 1000
            let duration = rendered[line.text]?.seconds ?? Double(line.text.split(separator: " ").count) / 2.6
            defer { clock += duration + 0.15 }
            return (clock, duration)
        }
    }

    /// Milliseconds after the beat starts, or nil when the cue's word isn't in its line.
    private func cueTime(_ cue: DemoCue, lines: [DemoLine], timeline: [(start: Double, duration: Double)]) -> Double? {
        if let word = cue.word {
            guard lines.indices.contains(cue.line), let at = DemoText.wordTime(word, in: lines[cue.line].text, duration: timeline[cue.line].duration) else { return nil }
            return (timeline[cue.line].start + at) * 1000 + cue.offsetMilliseconds
        }
        let base = cue.line > 0 && timeline.indices.contains(cue.line) ? timeline[cue.line].start * 1000 : 0
        return base + (cue.atMilliseconds ?? 0) + cue.offsetMilliseconds
    }

    private func speak(_ lines: [DemoLine], timeline: [(start: Double, duration: Double)]) async {
        let started = Date()
        for (index, line) in lines.enumerated() {
            let wait = timeline[index].start - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled else { return }
            guard let audioLine = rendered[line.text] else {
                // No Sarvam audio for this line: its words on screen, and silence. Never another voice.
                stage.model.caption = line.text
                try? await Task.sleep(for: .seconds(SilentReadingClock.seconds(for: line.text, pace: 1)))
                if stage.model.caption == line.text { stage.model.caption = nil }
                continue
            }
            let talk = Task { [weak self] in
                while !Task.isCancelled {
                    guard let self else { return }
                    self.stage.model.talkLevel = CGFloat(min(1, self.audio.meter * 2.5))
                    try? await Task.sleep(for: .milliseconds(33))
                }
            }
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                audio.speak(audioLine.samples) { continuation.resume() }
            }
            talk.cancel()
            stage.model.talkLevel = 0
        }
    }

    // MARK: Cues

    /// Kept by macOS (notice level), unlike LunoLog's debug notes, so a run can be read back afterwards.
    static let stepLog = Logger(subsystem: "in.luno.app", category: "demo")

    private func perform(_ cue: DemoCue, beat: DemoBeat, offline: Bool) async throws {
        do {
            try await performStep(cue, beat: beat, offline: offline)
            if let step = cue.step { Self.stepLog.notice("\(beat.id, privacy: .public) · \(step, privacy: .public) ok") }
        } catch {
            Self.stepLog.error("\(beat.id, privacy: .public) · \(cue.step ?? "-", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            throw error
        }
    }

    private func performStep(_ cue: DemoCue, beat: DemoBeat, offline: Bool) async throws {
        if let sound = cue.sound { audio.play(sound, pitchSteps: (cue.number("pitch") ?? 0) * 1.5) }
        guard let step = cue.step else { return }
        let model = stage.model
        let liveSteps: Set<String> = ["open_space", "find_text", "circle_found", "underline_found", "copy_fix", "create_event", "pr_comment",
                                      "pr_label", "commit_drift", "agents_start", "coder_start_silently", "scroll_slowly"]
        if offline && liveSteps.contains(step) { return }
        switch step {
        case "music_fade_in": audio.startMusic(fadeSeconds: cue.number("seconds") ?? 2)
        case "music_fade_out": audio.fadeOutMusic(seconds: cue.number("seconds") ?? 1)
        case "music_duck": audio.duckMusic(decibels: (cue.number("db") ?? -18) - audio.levels.duckDecibels)
        case "music_restore": audio.duckMusic(decibels: nil)
        case "loop_start": if let name = cue.sound { audio.startLoop(name, gain: 0.3) }
        case "loop_stop": audio.stopLoop()
        case "drumroll_stop": audio.stopDrumroll()
        case "coder_start_silently":
            if mode != .record { coder?.startLive(deadline: config?.number("timeouts.coder_deadline_seconds", default: 205) ?? 205) }
        case "blob_drop": await model.dropFromNotch()
        case "blob_blink": model.blink()
        case "blob_look":
            switch cue.string("target") {
            case "presenter": model.lookToward(CGPoint(x: -0.7, y: 0.8))
            case "right_edge": model.lookToward(CGPoint(x: 1, y: 0.1))
            case "cursor": model.lookAt(model.cursorTo)
            default: model.lookToward(CGPoint(x: 0, y: 0.25))
            }
        case "blob_shake": await model.shakeHead()
        case "blob_split":
            await model.split([.research, .writer, .coder]) { [audio] index in
                if index > 0 { audio.play("blink", pitchSteps: Double(index) * 2) }
            }
        case "blob_wave": model.wave()
        case "blob_return": await model.returnToNotch()
        case "open_space": try openSpace(cue.string("space") ?? "")
        case "find_text":
            guard let rect = await DemoScreenText.find(cue.string("pattern") ?? "", excludingWindowNumbers: stage.windowNumber.map { [$0] } ?? []) else {
                throw DemoError("\"\(cue.string("pattern") ?? "")\" isn't on screen")
            }
            let local = model.local(rect, screen: stage.screenFrame)
            lastFound = local
            await model.glide(to: CGPoint(x: local.minX - 6, y: local.midY))
        case "circle_found": if let lastFound { model.drawCircle(around: lastFound) }
        case "underline_found": if let lastFound { model.drawUnderline(below: CGRect(x: lastFound.minX, y: lastFound.minY, width: max(lastFound.width, 420), height: lastFound.height)) }
        case "copy_fix":
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(fixText, forType: .string)
        case "email_card":
            let index = Int(cue.number("index") ?? 0)
            guard emails.indices.contains(index) else { throw DemoError("email \(index + 1) wasn't found at prewarm") }
            model.slapCard(emails[index])
        case "clear_cards": model.clearCards(); model.clearMarks()
        case "create_event": try await createEvent()
        case "pr_comment":
            guard let config, let number = Int(config.string("github.pr_a_number")) else { throw DemoError("no PR A number") }
            let id = try await DemoGitHub.comment(repo: demoRepo, number: number, path: config.string("github.pr_a_comment_path", default: "auth.go"),
                                                  line: Int(config.string("github.pr_a_comment_line", default: "41")) ?? 41,
                                                  body: config.string("github.comment_body"))
            ledger["pr_comment_id"] = id
            saveLedger()
        case "pr_label":
            guard let config, let number = Int(config.string("github.pr_b_number")) else { throw DemoError("no PR B number") }
            try await DemoGitHub.addLabel(repo: demoRepo, number: number, label: config.string("github.ready_label", default: "ready for review"))
            ledger["pr_label"] = "\(number)"
            saveLedger()
        case "commit_drift":
            if let first = await DemoScreenText.find(#"^fix$|^fix\b"#) {
                let start = model.local(first, screen: stage.screenFrame)
                await model.glide(to: CGPoint(x: start.minX - 6, y: start.midY))
                if let last = await DemoScreenText.find(#"^why$"#) {
                    let end = model.local(last, screen: stage.screenFrame)
                    withAnimation(.easeInOut(duration: 4.5)) { model.cursorTo = CGPoint(x: end.minX - 6, y: end.midY) }
                }
            }
        case "agents_start": startAgents()
        case "coder_exit": await model.sneakOff(.coder)
        case "diagram_show": diagram.show()
        case "diagram_node": if let node = cue.string("node") { await diagram.drop(node) }
        case "diagram_arrows": await diagram.drawArrows()
        case "diagram_spin":
            if let point = diagram.grabPoint {
                let local = model.local(CGRect(origin: point, size: .zero), screen: stage.screenFrame).origin
                await model.glide(to: local)
                model.cursorGrabbing = true
                await diagram.spin()
                model.cursorGrabbing = false
            } else { await diagram.spin() }
        case "diagram_hide": diagram.hide(); model.cursorVisible = false
        case "quiz_show": if let quiz { await model.showQuiz(quiz) }
        case "quiz_hide": withAnimation(DemoStageModel.softSpring) { model.quiz = nil }; model.clearMarks()
        case "writer_return": await model.bounceHome(.writer); model.setWorking(.research, false)
        case "scroll_slowly": await DemoStageApps.scrollSlowly()
        case "coder_return":
            let number: Int? = switch coder?.outcome {
            case .live(let request)?, .backup(let request)?: request.number
            default: nil
            }
            await model.walkBack(.coder, badge: number.map { "PR #\($0)" } ?? "PR")
        case "coder_badge": break
        case "await_merge": await awaitMerge(beat)
        case "confetti": model.burstConfetti()
        case "agents_line_up": await model.lineUp()
        case "bow": await model.bowTogether()
        case "final_card": withAnimation(DemoStageModel.softSpring) { model.finalCard = true }
        default: LunoLog.note(LunoLog.tasks, "demo", "unknown step \(step)")
        }
    }

    private func openSpace(_ space: String) throws {
        guard let config else { return }
        let owner = config.string("github.owner")
        var ok = true
        switch space {
        case "terminal": ok = DemoStageApps.showTerminal()
        case "gmail": ok = DemoStageApps.showChromeTab(url: config.string("stage.urls.gmail", default: "https://mail.google.com/mail/u/0/#inbox"), matching: "https://mail.google.com")
        case "gmail_drafts": ok = DemoStageApps.showChromeTab(url: config.string("stage.urls.gmail_drafts", default: "https://mail.google.com/mail/u/0/#drafts"), matching: "https://mail.google.com/mail/u/0/#drafts")
        case "calendar": ok = DemoStageApps.showChromeTab(url: config.string("stage.urls.calendar", default: "https://calendar.google.com/calendar/r/week"), matching: "https://calendar.google.com")
        case "github_pr_a": ok = DemoStageApps.showChromeTab(url: "https://github.com/\(demoRepo)/pull/\(config.string("github.pr_a_number"))/files")
        case "github_pr_b": ok = DemoStageApps.showChromeTab(url: "https://github.com/\(demoRepo)/pull/\(config.string("github.pr_b_number"))")
        case "github_commits": ok = DemoStageApps.showChromeTab(url: "https://github.com/\(demoRepo)/commits/main")
        case "lecture": if let file = DemoPaths.folder?.appendingPathComponent("fixtures/lecture.pdf") { ok = DemoStageApps.showInPreview(file) }
        case "notion_notes": ok = DemoStageApps.showChromeTab(url: notesURL ?? config.string("stage.urls.notion", default: "https://www.notion.so/"))
        case "coder_pr":
            switch coder?.outcome {
            case .live(let request)?, .backup(let request)?: ok = DemoStageApps.showChromeTab(url: request.url)
            default: ok = DemoStageApps.showChromeTab(url: "https://github.com/\(owner)/\(config.string("github.luno_repo", default: "Luno"))/pulls")
            }
        default: ok = false
        }
        if !ok { throw DemoError("couldn't show \(space)") }
    }

    private func createEvent() async throws {
        guard let config, let composio else { return }
        let start = Self.nextWeekday(Int(config.number("calendar.weekday", default: 7)), time: config.string("calendar.start", default: "10:00"))
        let hours = Self.hours(from: config.string("calendar.start", default: "10:00"), to: config.string("calendar.end", default: "14:00"))
        let result = try await composio.call(config.string("composio.create_event", default: "GOOGLECALENDAR_CREATE_EVENT"), [
            "calendar_id": config.string("calendar.calendar_id", default: "primary"), "summary": config.string("calendar.event_title", default: "Hackathon build"),
            "start_datetime": start, "timezone": config.string("calendar.timezone", default: "Asia/Kolkata"),
            "event_duration_hour": hours, "event_duration_minutes": 0,
        ])
        ledger["event_id"] = DemoJSON.firstString("id", in: result) ?? ""
        saveLedger()
    }

    /// "YYYY-MM-DDTHH:MM:00" for the next `weekday` (1 Sunday … 7 Saturday).
    nonisolated static func nextWeekday(_ weekday: Int, time: String, from now: Date = Date(), calendar: Calendar = .current) -> String {
        var date = calendar.startOfDay(for: now)
        for _ in 0..<8 {
            if calendar.component(.weekday, from: date) == weekday && date > calendar.startOfDay(for: now).addingTimeInterval(-1) { break }
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date) + "T" + time + ":00"
    }

    nonisolated static func hours(from start: String, to end: String) -> Int {
        func minutes(_ text: String) -> Int { let parts = text.split(separator: ":").compactMap { Int($0) }; return (parts.first ?? 0) * 60 + (parts.dropFirst().first ?? 0) }
        return max(1, (minutes(end) - minutes(start)) / 60)
    }

    private func startAgents() {
        guard let manager, let config else { return }
        stage.model.setWorking(.research, true)
        stage.model.setWorking(.writer, true)
        let topic = config.string("research_topic", default: "the market")
        let page = notesPageID ?? ""
        let task = """
        Research \(topic). Read recent market reports and news on the web. As you go, write structured notes (market size, growth, key players, \
        what hospitals buy, gaps) into the Notion page with id \(page), each fact followed by its source link. Writing to that one page is approved already; \
        don't ask. Don't create other pages, send anything or delete anything. Finish with a Sources list.
        """
        let id = manager.agents.start(task: task, quiet: false)
        writerJobID = id
        manager.agents.preApproved = { jobID, question in
            jobID == id && (question.localizedCaseInsensitiveContains("notion") || (!page.isEmpty && question.contains(page)))
        }
    }

    /// Drumroll, everyone looks at the presenter, GitHub polled every 500 ms until the PR is merged or time runs out.
    private func awaitMerge(_ beat: DemoBeat) async {
        guard let script else { return }
        let model = stage.model
        audio.startDrumroll()
        model.lookToward(CGPoint(x: -0.7, y: 0.8))
        if let index = model.agents.firstIndex(where: { $0.kind == .coder }) { model.agents[index].look = -1 }
        let repo = (config?.string("github.owner") ?? "") + "/" + (config?.string("github.luno_repo", default: "Luno") ?? "Luno")
        let number: Int? = switch coder?.outcome {
        case .live(let request)?, .backup(let request)?: request.number
        default: nil
        }
        let wait = config?.number("timeouts.merge_wait_seconds", default: 20) ?? 20
        let poll = (config?.number("timeouts.merge_poll_ms", default: 500) ?? 500) / 1000
        var merged = false
        let until = Date().addingTimeInterval(wait)
        while let number, Date() < until, !Task.isCancelled, mode != .offline {
            if let request = try? await DemoGitHub.pullRequest(repo: repo, number: number), request.merged { merged = true; break }
            try? await Task.sleep(for: .seconds(poll))
        }
        audio.stopDrumroll()
        if merged {
            ledger["merged_pr"] = number.map(String.init) ?? ""
            await runCues(script.mergeMoment, beat: beat)
        }
        if let closing = beat.closing { await say(DemoText.fill(closing, variables)) }
        audio.playHit()
        await runCues(script.finale, beat: beat)
    }

    private func runCues(_ cues: [DemoCue], beat: DemoBeat) async {
        let started = Date()
        for cue in cues.sorted(by: { ($0.atMilliseconds ?? 0) < ($1.atMilliseconds ?? 0) }) {
            let wait = (cue.atMilliseconds ?? 0) / 1000 - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            try? await perform(cue, beat: beat, offline: false)
        }
    }

    // MARK: Hotkeys

    private func hotkey(_ key: DemoHotkeys.Key) {
        switch key {
        case .next: skipRequested = true
        case .fallback: beatFallbackRequested = true
        case .pause:
            if isPaused {
                isPaused = false
                pausedContinuation?.resume()
                pausedContinuation = nil
            } else {
                isPaused = true
                audio.stopVoice()
                skipRequested = true
            }
        case .abort: abort()
        case .volumeUp: audio.levels.master = min(1, audio.levels.master + 0.1)
        case .volumeDown: audio.levels.master = max(0, audio.levels.master - 0.1)
        }
    }

    private func waitWhilePaused() async {
        guard isPaused else { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in pausedContinuation = continuation }
    }

    // MARK: Frames

    /// Counts main-thread hitches over 25 ms while the run is on, as a stand-in for dropped frames.
    private func watchFrames() async {
        var last = Date()
        while isRunning {
            try? await Task.sleep(for: .milliseconds(16))
            let now = Date()
            if now.timeIntervalSince(last) > 0.025 + 0.016 { hitches += 1 }
            last = now
        }
    }

    // MARK: Ledger and log

    private var ledgerURL: URL? { DemoPaths.cache?.appendingPathComponent("created.json") }

    func loadLedger() {
        guard let url = ledgerURL, let data = try? Data(contentsOf: url),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: String] else { return }
        ledger = object
        notesPageID = object["notes_page_id"].flatMap { $0.isEmpty ? nil : $0 }
        notesURL = object["notes_page_url"].flatMap { $0.isEmpty ? nil : $0 }
    }

    func setLedger(_ key: String, _ value: String) {
        ledger[key] = value
        saveLedger()
    }

    private func saveLedger() {
        guard let url = ledgerURL, let data = try? JSONSerialization.data(withJSONObject: ledger, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    private func writeLog(total: Double) {
        guard let folder = DemoPaths.folder?.appendingPathComponent("logs", isDirectory: true) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let log: [String: Any] = [
            "mode": mode.rawValue, "started": ISO8601DateFormatter().string(from: runStarted), "total_seconds": total,
            "frame_hitches": hitches, "coder": coder?.status ?? "",
            "beats": records.map { ["id": $0.id, "start": $0.start, "end": $0.end, "live": $0.live, "fallback": $0.fallback, "errors": $0.errors] },
        ]
        if let data = try? JSONSerialization.data(withJSONObject: log, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: folder.appendingPathComponent("\(formatter.string(from: runStarted)).json"))
        }
    }

    // MARK: Reset (what the demo made in Gmail, Calendar and GitHub)

    /// Removes only what the demo created: the calendar event, the draft, the PR comment and label.
    /// The git side (branches, PRs, the bug) is demo/reset.sh.
    func resetCreated() async -> [String] {
        guard let config, let composio else { return ["load the config first"] }
        var done: [String] = []
        if let event = ledger["event_id"], !event.isEmpty,
           (try? await composio.call(config.string("composio.delete_event", default: "GOOGLECALENDAR_DELETE_EVENT"),
                                     ["calendar_id": config.string("calendar.calendar_id", default: "primary"), "event_id": event])) != nil {
            done.append("calendar event"); ledger["event_id"] = nil
        }
        if let draft = ledger["draft_id"], !draft.isEmpty,
           (try? await composio.call(config.string("composio.delete_draft", default: "GMAIL_DELETE_DRAFT"), ["draft_id": draft])) != nil {
            done.append("reply draft"); ledger["draft_id"] = nil
        }
        if let comment = ledger["pr_comment_id"], !comment.isEmpty,
           await DemoShell.run("gh", ["api", "-X", "DELETE", "repos/\(demoRepo)/pulls/comments/\(comment)"]).succeeded {
            done.append("PR A comment"); ledger["pr_comment_id"] = nil
        }
        if let pr = ledger["pr_label"], !pr.isEmpty,
           await DemoShell.run("gh", ["pr", "edit", pr, "-R", demoRepo, "--remove-label", config.string("github.ready_label", default: "ready for review")]).succeeded {
            done.append("PR B label"); ledger["pr_label"] = nil
        }
        saveLedger()
        rendered = [:]
        return done
    }

    // MARK: The known fix (for the backup PR only)

    nonisolated static let plantedLine = "        if !running.subtracting(knownRunningJobIDs).isEmpty || running.count >= 3 { model.helperLaunchCount += 1 }"
    nonisolated static let fixedLine = "        if !running.subtracting(knownRunningJobIDs).isEmpty { model.helperLaunchCount += 1 }"

    nonisolated static func applyKnownFix(in folder: URL) throws {
        let file = folder.appendingPathComponent("Luno/NotchHub/NotchHubController.swift")
        var text = try String(contentsOf: file, encoding: .utf8)
        guard text.contains(plantedLine) else { throw DemoError("the planted line isn't in the bug branch") }
        text = text.replacingOccurrences(of: "        // A big launch gets an extra squish so the mascot feels busy.\n", with: "")
        text = text.replacingOccurrences(of: plantedLine, with: fixedLine)
        try text.write(to: file, atomically: true, encoding: .utf8)
    }
}

/// Set by the first cue of a beat that fails; the beat then ends with its fallback.
@MainActor
final class DemoBeatFailure {
    var message: String?
    var all: [String] = []
}

// MARK: - Hotkeys

/// Control-Option-Command + →, F, P, Esc, ↑, ↓ while a run is on.
final class DemoHotkeys {
    enum Key: UInt32, CaseIterable {
        case next = 1, fallback, pause, abort, volumeUp, volumeDown
        var keyCode: Int {
            switch self {
            case .next: kVK_RightArrow
            case .fallback: kVK_ANSI_F
            case .pause: kVK_ANSI_P
            case .abort: kVK_Escape
            case .volumeUp: kVK_UpArrow
            case .volumeDown: kVK_DownArrow
            }
        }
    }

    var onKey: ((Key) -> Void)?
    nonisolated(unsafe) private var registrations: [EventHotKeyRef] = []
    nonisolated(unsafe) private var handler: EventHandlerRef?
    private static let signature: OSType = 0x4c44_4d4f // "LDMO"

    func start() {
        guard handler == nil else { return }
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))]
        InstallEventHandler(GetApplicationEventTarget(), { _, event, context in
            guard let event, let context else { return OSStatus(eventNotHandledErr) }
            var identifier = EventHotKeyID()
            guard GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                    nil, MemoryLayout<EventHotKeyID>.size, nil, &identifier) == noErr,
                  identifier.signature == 0x4c44_4d4f, let key = DemoHotkeys.Key(rawValue: identifier.id) else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<DemoHotkeys>.fromOpaque(context).takeUnretainedValue().onKey?(key)
            }
            return noErr
        }, 1, &types, Unmanaged.passUnretained(self).toOpaque(), &handler)
        let modifiers = UInt32(controlKey | optionKey | cmdKey)
        for key in Key.allCases {
            var reference: EventHotKeyRef?
            if RegisterEventHotKey(UInt32(key.keyCode), modifiers, EventHotKeyID(signature: Self.signature, id: key.rawValue),
                                   GetApplicationEventTarget(), 0, &reference) == noErr, let reference {
                registrations.append(reference)
            }
        }
    }

    func stop() {
        for registration in registrations { UnregisterEventHotKey(registration) }
        registrations = []
        if let handler { RemoveEventHandler(handler); self.handler = nil }
    }
}
