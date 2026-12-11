//
//  TaskScheduler.swift
//  Luno
//
//  Up to three computer tasks at once (1–5 in Settings), anywhere, while the
//  user keeps working. Each task gets the least intrusive engine that can do
//  it (direct, browser tab, background window, and only after a yes the
//  borrowed cursor), its own ghost colour, and a lock on its window or tab;
//  tasks for a busy window wait in line. Real mouse and keyboard input no
//  longer stops anything: a task's Stop button, "stop the WhatsApp task",
//  Escape twice or "stop everything" do.
//
//  For the notch and voice it looks like one runner: the first card, picker
//  or question waiting, and answers go to the task that asked.
//

import AppKit
import Combine
import SwiftUI

/// Which engine, app and helper colour a task gets.
nonisolated struct EnginePlan: Equatable, Sendable {
    var engine: TaskEngine
    /// "WhatsApp", "Finder", "Chrome".
    var appName: String
    var kind: SubagentKind
    var onThisPage = false
    /// "On this page" because of a session rule: searches and links load in the user's tab.
    var navigatesUserTab = false
    /// The request asked to play something; otherwise agent tabs are muted with autoplay blocked.
    var allowsMedia = false
    /// Direct tasks: what to do without any GUI.
    var direct: DirectTask?
}

nonisolated enum DirectTask: Equatable, Sendable {
    /// "create a folder called OJT on the Desktop"
    case createFolder(name: String, parent: String)

    static func parse(_ goal: String) -> DirectTask? {
        let pattern = #"(?i)\b(?:create|make|new)\s+(?:a\s+)?(?:new\s+)?folder\s+(?:called|named|titled)?\s*["“']?([^"”'\n]+?)["”']?\s*(?:(?:on|in|inside)\s+(?:the\s+|my\s+)?(desktop|documents|downloads))?\s*$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: goal, range: NSRange(goal.startIndex..., in: goal)),
              let nameRange = Range(match.range(at: 1), in: goal) else { return nil }
        var name = String(goal[nameRange]).trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        for suffix in [" on the desktop", " in documents", " in downloads", " in finder", " on desktop"] where name.lowercased().hasSuffix(suffix) {
            name = String(name.dropLast(suffix.count))
        }
        guard !name.isEmpty, name.count <= 80, !name.contains("/") else { return nil }
        let parent = Range(match.range(at: 2), in: goal).map { String(goal[$0]).capitalized } ?? "Desktop"
        return .createFolder(name: name, parent: parent)
    }
}

nonisolated enum EnginePlanner {
    static let knownApps = ["WhatsApp", "Finder", "Notes", "Mail", "Messages", "Spotify", "Slack", "Visual Studio Code", "VS Code", "Safari", "Calendar",
                            "Reminders", "Music", "Photos", "System Settings", "Terminal", "TextEdit", "Preview", "Keynote", "Pages", "Numbers", "Telegram",
                            "Discord", "Zoom", "Microsoft Word", "Microsoft Excel", "Microsoft PowerPoint", "Notion", "Figma", "Xcode"]

    /// The app a goal names, longest name first ("Visual Studio Code" before "Code").
    static func appName(in goal: String, runningApps: [String] = []) -> String? {
        let lowered = " " + goal.lowercased() + " "
        let candidates = Set(knownApps + runningApps).sorted { $0.count > $1.count }
        return candidates.first { lowered.contains(" " + $0.lowercased() + " ") || lowered.contains(" " + $0.lowercased() + ",") || lowered.contains(" " + $0.lowercased() + ".") }
            .map { $0 == "VS Code" ? "Visual Studio Code" : $0 }
    }

    /// `whatsAppPrefersWeb`: Settings → Apps puts WhatsApp Web before the app.
    static func plan(goal: String, browserConnected: Bool, whatsAppInstalled: Bool, runningApps: [String] = [],
                     whatsAppPrefersWeb: Bool = false) -> EnginePlan? {
        if let direct = DirectTask.parse(goal) { return EnginePlan(engine: .direct, appName: "Finder", kind: .operator, direct: direct) }
        let lowered = goal.lowercased()
        if WhatsAppRequest.parse(goal) != nil || lowered.contains("whatsapp") {
            // The installed app first (the user named WhatsApp, not a website), unless they chose web first.
            let app = whatsAppInstalled ? EnginePlan(engine: .background, appName: "WhatsApp", kind: .operator) : nil
            let web = browserConnected ? EnginePlan(engine: .browser, appName: "WhatsApp Web", kind: .operator) : nil
            return whatsAppPrefersWeb ? (web ?? app) : (app ?? web)
        }
        let onThisPage = lowered.contains("on this page") || lowered.contains("this tab") || lowered.contains("is page pe") || lowered.contains("isi page")
        if onThisPage, browserConnected { return EnginePlan(engine: .browser, appName: "Chrome", kind: .browser, onThisPage: true) }
        let named = appName(in: goal, runningApps: runningApps)
        if let named, !["Safari", "Google Chrome", "Chrome"].contains(named) {
            return EnginePlan(engine: .background, appName: named, kind: .operator)
        }
        if IntentRouter.classify(goal) == .browserTask || named != nil {
            guard browserConnected else { return nil }
            let searching = ["search", "google", "look up", "find", "research", "dhundo"].contains { lowered.contains($0) }
            return EnginePlan(engine: .browser, appName: "Chrome", kind: searching ? .research : .browser)
        }
        return EnginePlan(engine: .background, appName: ComputerController.frontApplication()?.localizedName ?? "the app in front", kind: .operator)
    }
}

/// "stop everything", "stop the WhatsApp task", "sab band karo".
nonisolated enum TaskStopCommand: Equatable {
    case all
    case matching(String)

    static func parse(_ transcript: String) -> TaskStopCommand? {
        let words = IntentRouter.content(transcript)
        let text = words.joined(separator: " ")
        let everything = ["stop everything", "stop all", "cancel everything", "cancel all", "stop all tasks", "sab band karo", "sab rok do", "sab ruko", "stop it all"]
        if everything.contains(where: { text.hasPrefix($0) }) { return .all }
        guard let first = words.first, ["stop", "cancel", "abort", "rok", "band"].contains(first), words.count <= 6 else { return nil }
        let rest = words.dropFirst().filter { !["the", "that", "task", "job", "one", "please", "karo", "do"].contains($0) }
        guard !rest.isEmpty else { return nil }
        return .matching(rest.joined(separator: " "))
    }
}

@MainActor
final class TaskScheduler: ObservableObject {
    struct TaskItem: Identifiable, Equatable {
        enum State: Equatable {
            case queued(String)
            case running(step: Int, activity: String)
            case waiting(String)
        }
        let id: String
        let goal: String
        var plan: EnginePlan
        let shade: Int
        var state: State
        /// The ghost on the user's screen (global, top-left origin); nil when out of sight.
        var ghostPoint: CGPoint?
        var lastAction: ComputerAction?
        /// The window or tab is out of sight: the preview shows it instead.
        var isHidden = false
        let startedAt: Date

        var color: (color: Color, css: String) { plan.kind.shade(shade) }
        var label: String { "\(plan.kind.title): \(plan.appName)" }
    }

    @Published private(set) var tasks: [TaskItem] = []
    /// The first card waiting: a task's risky step, or a borrow request.
    @Published private(set) var pendingCard: ConfirmationCard?
    @Published private(set) var pendingPicker: PickerCard?
    /// The task holding the real cursor (borrow mode), for the red take-over frame.
    @Published private(set) var borrowing: String?
    /// The task the notch shows (waiting ones first).
    @Published private(set) var status: ComputerTaskRunner.Status = .idle
    /// The driving task's contract in 2–4 lines (goal, done when, assuming), for the notch.
    @Published private(set) var planLines: [String] = []
    /// Plan lines of custom jobs (compare), which have no runner.
    private var jobPlanLines: [String: [String]] = [:]

    func setPlanLines(_ id: String, _ lines: [String]) {
        jobPlanLines[id] = lines
        refreshAggregates()
    }

    var maxParallel: () -> Int = { LunoSettings.shared.maxParallelTasks }
    var plan: (LunoBrainRequest) async throws -> (text: String, providerName: String)
    var browser: BrowserBridge?
    var makeBrowserSurface: ((TaskItem) -> any ComputerSurface)?
    var makeBackgroundSurface: ((TaskItem) -> any ComputerSurface)?
    /// Borrow mode's foreground surface (the real cursor).
    var foregroundSurface: () -> any ComputerSurface = { ComputerSession() }
    var whatsAppInstalled: () -> Bool = { WhatsAppScreen.bundleIDs.contains { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil } }
    var configureRunner: (ComputerTaskRunner, String) -> Void = { _, _ in }
    /// The current chat's session rules ("use my current tab", "no videos").
    var sessionRules: () -> Set<SessionRule> = { [] }
    /// A task with its own code instead of the planner (web search): it gets its surface and reports back.
    typealias Job = @MainActor (any ComputerSurface, TaskItem) async -> ComputerTaskRunner.Report
    private var customJobs: [String: Job] = [:]
    /// Each queued task's situation block, handed to its runner at launch.
    private var situations: [String: Task<String?, Never>] = [:]
    private var jobTasks: [String: Task<Void, Never>] = [:]
    var onSpeak: (String) -> Void = { _ in }
    var onFinish: (String, ComputerTaskRunner.Report, TaskItem) -> Void = { _, _, _ in }
    var onStep: (TaskItem, ComputerAction, ComputerActionResult) -> Void = { _, _, _ in }
    var home = FileManager.default.homeDirectoryForCurrentUser
    /// Which background method works in which app (kept on disk by the real app).
    var capabilityTable = AppCapabilityTable()

    private var runners: [String: ComputerTaskRunner] = [:]
    private(set) var surfaces: [String: any ComputerSurface] = [:]
    private var locks: [String: String] = [:]
    private var subscriptions: [String: Set<AnyCancellable>] = [:]
    private var borrowContinuation: CheckedContinuation<Bool, Never>?
    private var borrowCard: ConfirmationCard?
    private var borrowingTask: String?
    private var borrowToken = UUID()

    init(plan: @escaping (LunoBrainRequest) async throws -> (text: String, providerName: String)) {
        self.plan = plan
    }

    var isActive: Bool { !tasks.isEmpty }
    var runningCount: Int { tasks.filter { if case .queued = $0.state { false } else { true } }.count }
    var isWaitingForUser: Bool { pendingCard != nil || pendingPicker != nil || externalPicker != nil || runners.values.contains(where: \.isWaitingForUser) }
    private var externalPicker: (card: PickerCard, continuation: CheckedContinuation<Int?, Never>)?

    func surface(for id: String) -> (any ComputerSurface)? { surfaces[id] }

    // MARK: Starting

    /// Plans and queues a task; nil if no engine can do it (Luno then uses an agent job).
    @discardableResult
    func start(goal: String, situation: Task<String?, Never>? = nil) -> String? {
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.compactMap(\.localizedName)
        guard let plan = EnginePlanner.plan(goal: goal, browserConnected: browser?.isConnected == true,
                                            whatsAppInstalled: whatsAppInstalled(), runningApps: running,
                                            whatsAppPrefersWeb: MessagingPreferences.order(for: .whatsapp).first == .web) else { return nil }
        return start(goal: goal, plan: plan, situation: situation)
    }

    /// A browser plan under the chat's rules: the user's tab instead of a new
    /// one when they said so, and media only when the request asks to play.
    nonisolated static func applying(_ rules: Set<SessionRule>, to plan: EnginePlan, goal: String) -> EnginePlan {
        guard plan.engine == .browser else { return plan }
        var plan = plan
        if !plan.onThisPage, plan.appName != "WhatsApp Web", rules.contains(.useCurrentTab) || rules.contains(.noNewTabs) {
            plan.onThisPage = true
            plan.navigatesUserTab = true
        }
        plan.allowsMedia = TabTargetPolicy.allowsMedia(goal, rules: rules)
        return plan
    }

    /// What the planner is told about the rules, after the goal.
    nonisolated static func goal(_ goal: String, with rules: Set<SessionRule>) -> String {
        guard !rules.isEmpty else { return goal }
        return goal + "\n\nRules the user set for this chat:\n" + SessionRule.allCases.filter(rules.contains).map { "- " + $0.plannerNote }.joined(separator: "\n")
    }

    @discardableResult
    func start(goal: String, plan incomingPlan: EnginePlan, job: Job? = nil, situation: Task<String?, Never>? = nil) -> String {
        let plan = Self.applying(sessionRules(), to: incomingPlan, goal: goal)
        let id = "task-" + UUID().uuidString.prefix(8).lowercased()
        if let job { customJobs[id] = job }
        if let situation { situations[id] = situation }
        let shade = tasks.filter { $0.plan.kind == plan.kind }.count
        tasks.append(TaskItem(id: id, goal: goal, plan: plan, shade: shade, state: .queued("waiting to start"), startedAt: Date()))
        LunoLog.note(LunoLog.tasks, "tasks", "queued \(id) · \(plan.engine.rawValue) · \(plan.appName) · \(plan.kind.rawValue)", detail: goal)
        pump()
        return id
    }

    /// Starts queued tasks while there's a free slot and their window is free.
    private func pump() {
        for item in tasks {
            guard case .queued = item.state else { continue }
            guard runningCount < max(1, maxParallel()) else {
                update(item.id) { $0.state = .queued("waiting for a free slot (\(self.maxParallel()) at a time)") }
                continue
            }
            let key = lockKey(for: item)
            if let key, let owner = locks[key], owner != item.id {
                update(item.id) { $0.state = .queued("waiting for \(item.plan.appName)") }
                continue
            }
            if let key { locks[key] = item.id }
            launch(item)
        }
        refreshAggregates()
    }

    /// Native tasks lock their app (one task per window); each browser task has its own tab.
    private func lockKey(for item: TaskItem) -> String? {
        switch item.plan.engine {
        case .background: "app:" + item.plan.appName.lowercased()
        case .browser: item.plan.onThisPage ? "tab:users" : nil
        case .borrow: "borrow"
        case .direct, .code: nil
        }
    }

    private func launch(_ item: TaskItem) {
        update(item.id) { $0.state = .running(step: 1, activity: "starting") }
        if case .createFolder(let name, let parent)? = item.plan.direct {
            runDirectFolder(item, name: name, parent: parent)
            return
        }
        let surface: any ComputerSurface
        switch item.plan.engine {
        case .browser:
            surface = makeBrowserSurface?(item) ?? {
                let tab = BrowserTabSurface(bridge: browser ?? BrowserBridge(), taskID: item.id, kind: item.plan.kind, shade: item.shade,
                                            title: String(item.goal.prefix(28)), onThisPage: item.plan.onThisPage)
                tab.navigatesUserTab = item.plan.navigatesUserTab
                tab.allowsMedia = item.plan.allowsMedia
                tab.usesWorkspaceWindow = LunoSettings.shared.agentTabsInWorkspaceWindow
                return tab
            }()
        default:
            surface = makeBackgroundSurface?(item) ?? {
                let background = BackgroundAppSurface()
                background.capabilities = capabilityTable
                return background
            }()
        }
        surfaces[item.id] = surface
        if let job = customJobs.removeValue(forKey: item.id) {
            jobTasks[item.id] = Task { [weak self] in
                let report = await job(surface, item)
                guard let self else { return }
                self.jobTasks[item.id] = nil
                self.finished(item.id, report: report)
            }
            return
        }
        let runner = ComputerTaskRunner(session: surface, plan: plan)
        runner.situation = situations.removeValue(forKey: item.id)
        runner.onSpeak = onSpeak
        let isWebWhatsApp = item.plan.engine == .browser && item.plan.appName == "WhatsApp Web"
        runner.whatsAppTarget = { ComputerTaskRunner.WhatsAppTarget(appName: isWebWhatsApp ? nil : "WhatsApp") }
        runner.borrow = { [weak self] activity in await self?.requestBorrow(item.id, activity: activity) }
        runner.borrowEnded = { [weak self] in self?.endBorrow(item.id) }
        configureRunner(runner, item.id)
        runners[item.id] = runner
        observe(runner, id: item.id)
        runner.onFinish = { [weak self] report in self?.finished(item.id, report: report) }
        runner.start(goal: Self.goal(item.goal, with: sessionRules()))
    }

    private func observe(_ runner: ComputerTaskRunner, id: String) {
        var bag: Set<AnyCancellable> = []
        runner.$status.sink { [weak self] status in
            self?.update(id) { item in
                switch status {
                case .idle: break
                case .running(let step, let activity): item.state = .running(step: step, activity: activity)
                case .confirming(let activity): item.state = .waiting("Waiting for your OK: \(activity)")
                case .waitingForAnswer(let question): item.state = .waiting(question)
                }
            }
            self?.refreshAggregates()
        }.store(in: &bag)
        runner.$cursorPoint.sink { [weak self] point in self?.update(id) { $0.ghostPoint = point } }.store(in: &bag)
        runner.$lastAction.sink { [weak self] action in self?.update(id) { $0.lastAction = action } }.store(in: &bag)
        runner.$pendingCard.sink { [weak self] _ in self?.refreshAggregates() }.store(in: &bag)
        runner.$pendingPicker.sink { [weak self] _ in self?.refreshAggregates() }.store(in: &bag)
        runner.$planLines.sink { [weak self] _ in Task { @MainActor in self?.refreshAggregates() } }.store(in: &bag)
        subscriptions[id] = bag
    }

    private func finished(_ id: String, report: ComputerTaskRunner.Report) {
        guard let item = tasks.first(where: { $0.id == id }) else { return }
        // WhatsApp Web needs a login: the desktop app, in the background, instead.
        if item.plan.engine == .browser, item.plan.appName == "WhatsApp Web", report.spoken.contains("log in to WhatsApp Web"), whatsAppInstalled() {
            LunoLog.note(LunoLog.tasks, "tasks", "\(id): WhatsApp Web isn't logged in; falling back to the WhatsApp app")
            cleanUp(id)
            update(id) {
                $0.plan = EnginePlan(engine: .background, appName: "WhatsApp", kind: .operator)
                $0.state = .queued("switching to the WhatsApp app")
            }
            pump()
            return
        }
        LunoLog.note(LunoLog.tasks, "tasks", "finished \(id) · \(report.outcome) · \(report.steps.count) steps")
        cleanUp(id)
        tasks.removeAll { $0.id == id }
        onFinish(id, report, item)
        pump()
    }

    private func cleanUp(_ id: String) {
        if let surface = surfaces.removeValue(forKey: id) { Task { await surface.finish() } }
        runners.removeValue(forKey: id)
        jobPlanLines.removeValue(forKey: id)
        situations.removeValue(forKey: id)
        subscriptions.removeValue(forKey: id)
        locks = locks.filter { $0.value != id }
        if borrowingTask == id { endBorrow(id) }
        refreshAggregates()
    }

    // MARK: Direct tasks

    private func runDirectFolder(_ item: TaskItem, name: String, parent: String) {
        let started = ContinuousClock.now
        let folder = home.appendingPathComponent(parent).appendingPathComponent(name)
        let outcome: ComputerTaskRunner.Report.Outcome
        let spoken: String
        do {
            if FileManager.default.fileExists(atPath: folder.path) {
                outcome = .done
                spoken = "There's already a folder called \(name) in \(parent)."
            } else {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
                outcome = .done
                spoken = "Made the folder \(name) in \(parent)."
            }
        } catch {
            outcome = .failed
            spoken = "I couldn't make that folder: \(error.localizedDescription)"
        }
        // The ghost points at the new folder when a Finder window shows it.
        update(item.id) {
            $0.ghostPoint = Self.finderIconCenter(named: name)
            $0.lastAction = .click(.element("folder"))
            $0.state = .running(step: 1, activity: "making the folder \(name)")
        }
        let record = ComputerStepRecord(number: 1, action: "create_folder", summary: outcome == .done ? "made \(name) in \(parent)" : "couldn't make \(name)",
                                        succeeded: outcome == .done, detail: folder.path)
        let report = ComputerTaskRunner.Report(goal: item.goal, outcome: outcome, spoken: spoken, steps: [record], thumbnails: [:], lane: .fast,
                                               providers: [], elapsed: ContinuousClock.now - started)
        // Long enough for the ghost to be seen.
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            self?.finished(item.id, report: report)
        }
    }

    /// A Finder icon's centre (global, top-left origin), found by Accessibility.
    static func finderIconCenter(named name: String) -> CGPoint? {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return nil }
        let application = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(application, 0.3)
        var stack = ComputerController.elements(application, "AXWindows").map { ($0, 0) }
        var visited = 0
        while let (element, depth) = stack.popLast(), visited < 1500 {
            visited += 1
            let title = ComputerController.string(element, "AXTitle") ?? ComputerController.string(element, "AXValue") ?? ""
            if title == name, let frame = ComputerController.frame(element) { return CGPoint(x: frame.midX, y: frame.midY) }
            if depth < 12 { stack += ComputerController.elements(element, "AXChildren").map { ($0, depth + 1) } }
        }
        return nil
    }

    // MARK: Stopping

    /// Custom jobs report their steps here (the HUD line, the ghost, the preview).
    func progress(_ id: String, step: Int, activity: String, action: ComputerAction? = nil, ghost: CGPoint? = nil) {
        update(id) {
            $0.state = .running(step: step, activity: activity)
            if let action { $0.lastAction = action }
            if let ghost { $0.ghostPoint = ghost }
        }
        refreshAggregates()
    }

    func stop(_ id: String) {
        if let job = jobTasks.removeValue(forKey: id), let item = tasks.first(where: { $0.id == id }) {
            job.cancel()
            finished(id, report: ComputerTaskRunner.Report(goal: item.goal, outcome: .stopped(KillSwitchMonitor.Reason.userStop.spoken),
                                                           spoken: "Stopped.", steps: [], thumbnails: [:], lane: .fast, providers: [], elapsed: .zero))
        } else if let runner = runners[id] {
            runner.stop(.userStop)
        } else if let index = tasks.firstIndex(where: { $0.id == id }) {
            // Queued: nothing ran yet.
            let item = tasks.remove(at: index)
            onFinish(id, ComputerTaskRunner.Report(goal: item.goal, outcome: .stopped(KillSwitchMonitor.Reason.userStop.spoken),
                                                   spoken: "Okay, I won't do that.", steps: [], thumbnails: [:], lane: .fast, providers: [], elapsed: .zero), item)
            refreshAggregates()
        }
    }

    func stopAll() {
        LunoLog.note(LunoLog.tasks, "tasks", "stop everything (\(tasks.count) tasks)")
        for item in tasks { stop(item.id) }
        // A contact picker belongs to no task: it would keep every later press waiting.
        if externalPicker != nil { choose(nil) }
    }

    /// "stop the WhatsApp task": the task whose app, helper or goal matches.
    @discardableResult
    func stop(matching text: String) -> Bool {
        let query = text.lowercased()
        guard let item = tasks.first(where: {
            $0.plan.appName.lowercased().contains(query) || query.contains($0.plan.appName.lowercased())
                || $0.plan.kind.title.lowercased() == query || $0.goal.lowercased().contains(query)
        }) else { return false }
        stop(item.id)
        return true
    }

    /// The talk hotkey only interrupts a borrowed cursor.
    func stopBorrowed() {
        if let borrowingTask { stop(borrowingTask) }
    }

    // MARK: Borrow mode

    private func requestBorrow(_ id: String, activity: String) async -> (any ComputerSurface)? {
        guard borrowingTask == nil else { return nil }
        borrowingTask = id
        borrowCard = ConfirmationCard(kind: .borrow, appName: tasks.first { $0.id == id }?.plan.appName ?? "the Mac", recipientName: nil, recipientHandle: nil,
                                      text: "Can I borrow your cursor for about 5 seconds?",
                                      detail: "To \(activity). Moving your mouse stops it straight away.")
        refreshAggregates()
        onSpeak("Can I borrow your cursor for about 5 seconds?")
        let token = UUID()
        borrowToken = token
        let approved = await withCheckedContinuation { continuation in
            borrowContinuation = continuation
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(60))
                guard let self, self.borrowToken == token else { return }
                self.resolveBorrow(false)
            }
        }
        borrowCard = nil
        refreshAggregates()
        guard approved else {
            borrowingTask = nil
            return nil
        }
        LunoLog.note(LunoLog.tasks, "tasks", "\(id) borrows the cursor")
        borrowing = id
        return foregroundSurface()
    }

    private func resolveBorrow(_ approved: Bool) {
        let continuation = borrowContinuation
        borrowContinuation = nil
        continuation?.resume(returning: approved)
    }

    private func endBorrow(_ id: String) {
        if borrowingTask == id { borrowingTask = nil }
        if borrowing == id { borrowing = nil }
    }

    // MARK: The notch and voice

    func decide(_ approved: Bool) {
        if borrowCard != nil, pendingCard == borrowCard {
            resolveBorrow(approved)
            return
        }
        runners.values.first { $0.pendingCard != nil }?.decide(approved)
    }

    func choose(_ index: Int?) {
        if let external = externalPicker {
            externalPicker = nil
            refreshAggregates()
            external.continuation.resume(returning: index)
            return
        }
        runners.values.first { $0.pendingPicker != nil }?.choose(index)
    }

    /// A picker before any task has started ("Which Rahul?" from Contacts). nil: cancelled.
    func pickOutsideTask(_ question: String, options: [String]) async -> Int? {
        externalPicker?.continuation.resume(returning: nil)
        return await withCheckedContinuation { continuation in
            externalPicker = (PickerCard(question: question, options: options), continuation)
            refreshAggregates()
        }
    }

    /// A spoken or typed answer for the task that asked.
    @discardableResult
    func answer(_ text: String) -> Bool {
        if let external = externalPicker {
            let match = PickerCard.match(text, in: external.card.options)
            choose(match)
            // "Which Rahul?" answered with a new request: the picker closes and the request still runs.
            return match != nil || !WaitingReply.isNewRequest(text, confirming: false)
        }
        if borrowCard != nil, pendingCard == borrowCard {
            resolveBorrow(ComputerTaskRunner.isYes(text))
            return true
        }
        guard let waiting = runners.values.first(where: \.isWaitingForUser) else { return false }
        // 12K: "tell me today's mail" said while a WhatsApp task waited became that task's answer, and
        // the mail question was never asked. A plain new request goes to the router; the task keeps waiting.
        if WaitingReply.isNewRequest(text, confirming: waiting.pendingCard != nil) {
            LunoLog.note(LunoLog.tasks, "tasks", "a new request while a task waits: not taken as its answer", detail: text)
            return false
        }
        return waiting.answer(text)
    }

    private func refreshAggregates() {
        let ordered = tasks.compactMap { runners[$0.id] }
        let card = borrowCard ?? ordered.lazy.compactMap(\.pendingCard).first
        if pendingCard != card { pendingCard = card }
        let picker = externalPicker?.card ?? ordered.lazy.compactMap(\.pendingPicker).first
        if pendingPicker != picker { pendingPicker = picker }
        let waiting = ordered.first { $0.isWaitingForUser }
        var newStatus = waiting?.status ?? ordered.first { $0.status != .idle }?.status ?? .idle
        if newStatus == .idle, let direct = tasks.first, case .running(let step, let activity) = direct.state { newStatus = .running(step: step, activity: activity) }
        if case .running(let step, let activity) = newStatus, tasks.count > 1 {
            newStatus = .running(step: step, activity: "\(tasks.count) tasks · \(activity)")
        }
        if status != newStatus { status = newStatus }
        let lines = ordered.first { $0.status != .idle && !$0.planLines.isEmpty }?.planLines
            ?? tasks.lazy.compactMap { self.jobPlanLines[$0.id] }.first ?? []
        if planLines != lines { planLines = lines }
    }

    private func update(_ id: String, _ change: (inout TaskItem) -> Void) {
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return }
        var item = tasks[index]
        change(&item)
        if item != tasks[index] { tasks[index] = item }
    }

    /// Hidden windows and tabs (refreshed by the ghost overlay's timer).
    func refreshVisibility() {
        for item in tasks {
            guard let surface = surfaces[item.id] else { continue }
            let hidden = surface.isHidden
            if hidden != item.isHidden { update(item.id) { $0.isHidden = hidden } }
        }
    }
}

/// Whether a reply said while a task waits is an answer or a new request (Prompt 12K).
nonisolated enum WaitingReply {
    static let leadFillers: Set<String> = ["and", "also", "ok", "okay", "acha", "accha", "haan", "so", "now", "luno", "hey"]

    static func isNewRequest(_ text: String, confirming: Bool) -> Bool {
        var words = IntentRouter.words(text)
        while let first = words.first, leadFillers.contains(first) { words.removeFirst() }
        guard words.count >= 2 else { return false }
        // Addressed to Luno: "tell me…", "show me…", "can you…". Answers to a task's question don't start this way.
        if ["tell", "show", "give", "read", "batao", "bata", "dikhao"].contains(words[0]),
           ["me", "us", "mujhe", "hume", "humein", "मुझे"].contains(words[1]) { return true }
        if ["can", "could", "will", "would"].contains(words[0]), words[1] == "you", words.count >= 4 { return true }
        // A card waits for yes or no: a full request for a tool is something else.
        // ("turn on do not disturb…" holds "not": that alone isn't a no.) A reply that starts with a no stays a no.
        if confirming, words.count >= 4, SpokenApproval.decide(text) != .approve,
           !["no", "nope", "nah", "nahi", "nahin", "cancel", "stop", "don't", "dont", "wait", "mat", "ruko"].contains(words[0]) {
            let intent = IntentRouter.classify(text)
            return intent.needsTools && intent != .answer && intent != .message
        }
        return false
    }
}
