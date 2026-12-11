//
//  NotchHubController.swift
//  Luno
//
//  Owns the Notch Hub window and decides when it opens and closes.
//
//  Opens: hovering the notch for 300 ms, clicking it, or a job needing the
//  user. Holding the talk hotkey shows the smaller peek panel with the live
//  transcript. Closes: Escape, a click outside, or 8 s without the pointer
//  on it (unless pinned or popped out). The window is only as big as the
//  current state needs, so the empty area around the pill never takes clicks.
//

import AppKit
import Combine
import SwiftUI

@MainActor
final class NotchHubController {
    let model = NotchHubModel()
    private let companionManager: CompanionManager
    private(set) var window: NotchHubWindow?
    private var cancellables: Set<AnyCancellable> = []
    private var monitors: [Any] = []
    private var hoverTask: Task<Void, Never>?
    private var idleTask: Task<Void, Never>?
    private var shrinkTask: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var noticeTask: Task<Void, Never>?
    /// How long a "done" notice stays (tests shorten it).
    var noticeDuration: Duration = .seconds(6)
    private let focus = FocusMonitor()
    private var isPointerInside = false
    private var resizeStart: (size: CGSize, pointer: CGPoint)?
    private var knownRunningJobIDs: Set<String> = []
    private var knownQuestionJobIDs: Set<String> = []
    /// The newest voice state reported, so a delayed fold-back can tell whether a new turn began.
    private var latestVoiceState: CompanionVoiceState = .idle

    static let hoverDelay: Duration = .milliseconds(300)
    /// Collapses after this long without the pointer on it (Settings → General; tests shorten it).
    var idleCollapseDelay: Duration = .seconds(LunoSettings.shared.notchAutoCollapseSeconds)
    private static let hubSizeKey = "notchHubSize"

    init(companionManager: CompanionManager) {
        self.companionManager = companionManager
        if let saved = UserDefaults.standard.array(forKey: Self.hubSizeKey) as? [Double], saved.count == 2 {
            model.hubSize = CGSize(width: saved[0], height: saved[1])
        }
        wireModel()
    }

    func start() {
        NotchHubGallery.register()
        let window = NotchHubWindow()
        let hostingView = NSHostingView(rootView: NotchHubRootView(model: model).lunoThemed())
        // The controller sizes the window. Left alone, the hosting view also
        // constrains it to the content's size and fights a shrinking resize.
        hostingView.sizingOptions = []
        window.contentView = hostingView
        self.window = window
        updateGeometry()
        window.orderFrontRegardless()
        observeCompanion()
        installMonitors()
        NotificationCenter.default.publisher(for: .lunoOpenHub)
            .sink { [weak self] _ in
                guard let self else { return }
                if self.model.mode == .expanded { self.collapse() } else { self.expand(.request) }
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .lunoCollapseHub)
            .sink { [weak self] _ in self?.collapse() }
            .store(in: &cancellables)
        // The hub and the menu bar panel hang from the same place: one at a time.
        // Only the open hub folds; a driving chip or a confirm card stays.
        NotificationCenter.default.publisher(for: .lunoMenuPanelDidOpen)
            .sink { [weak self] _ in
                guard let self, self.model.mode == .expanded else { return }
                self.collapse()
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .lunoOpenSettings)
            .sink { [weak self] notification in
                guard let self else { return }
                if let section = (notification.object as? String).flatMap(HubSettingsSection.init(rawValue:)) { self.model.settingsSection = section }
                self.model.tab = .settings
                self.expand(.request)
            }
            .store(in: &cancellables)
        // Only changes apply: the starting value is already in idleCollapseDelay.
        LunoSettings.shared.$notchAutoCollapseSeconds
            .dropFirst()
            .sink { [weak self] seconds in self?.idleCollapseDelay = .seconds(seconds) }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: .lunoOpenChat)
            .sink { [weak self] notification in
                guard let self, let chatID = notification.object as? String else { return }
                self.model.chatStore?.select(chatID)
                self.model.tab = .chat
                self.expand(.request)
            }
            .store(in: &cancellables)
        NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .sink { [weak self] _ in self?.updateGeometry() }
            .store(in: &cancellables)
    }

    func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        cancellables.removeAll()
        window?.orderOut(nil)
        window = nil
    }

    // MARK: Opening and closing

    enum ExpandReason { case hover, click, needsYou, request }

    func expand(_ reason: ExpandReason) {
        hoverTask?.cancel()
        shrinkTask?.cancel()
        if model.mode != .expanded {
            setWindowFrame(for: .expanded)
            model.mode = .expanded
            NotificationCenter.default.post(name: .lunoHubDidOpen, object: nil)
        }
        if reason == .click || reason == .request { window?.makeKey() }
        scheduleIdleCollapse()
    }

    func collapse() {
        guard !model.isPoppedOut, model.mode != .collapsed else { return }
        noticeTask?.cancel()
        idleTask?.cancel()
        model.mode = .collapsed
        shrinkWindowAfterAnimation()
    }

    // MARK: Notices

    /// "<job> is ready" for a few seconds under the notch (a dot in Focus).
    private func showNotice(for job: AgentCenter.Job) {
        guard !model.isFocusOn, !model.isPoppedOut, model.mode == .collapsed || model.mode == .notice else { return }
        shrinkTask?.cancel()
        model.notice = .init(jobID: job.id, title: job.title, helper: job.helper, succeeded: job.status == .finished)
        setWindowFrame(for: .notice)
        model.mode = .notice
        noticeTask?.cancel()
        noticeTask = Task { [weak self] in
            try? await Task.sleep(for: self?.noticeDuration ?? .seconds(6))
            guard let self, !Task.isCancelled, self.model.mode == .notice, !self.isPointerInside else { return }
            self.dismissNotice()
        }
    }

    func dismissNotice() {
        guard model.mode == .notice else { return }
        noticeTask?.cancel()
        model.mode = .collapsed
        shrinkWindowAfterAnimation()
    }

    private func peek() {
        if model.mode == .notice { noticeTask?.cancel(); model.mode = .collapsed }
        // Answering Luno's question mid-task: the transcript takes the chip's place.
        if model.mode == .driving { model.mode = .collapsed }
        guard model.mode == .collapsed, !model.isPoppedOut else { return }
        shrinkTask?.cancel()
        setWindowFrame(for: .peek)
        model.mode = .peek
    }

    private func endPeek() {
        guard model.mode == .peek else { return }
        model.mode = .collapsed
        if let driving = model.driving {
            setDriving(driving)
            return
        }
        shrinkWindowAfterAnimation()
    }

    private func shrinkWindowAfterAnimation() {
        shrinkTask?.cancel()
        shrinkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard let self, !Task.isCancelled, self.model.mode == .collapsed, !self.model.isPoppedOut else { return }
            self.setWindowFrame(for: .collapsed)
        }
    }

    private func scheduleIdleCollapse() {
        idleTask?.cancel()
        guard model.mode == .expanded, !model.isPinned, !model.isPoppedOut, !isPointerInside, resizeStart == nil else { return }
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: self?.idleCollapseDelay ?? .seconds(8))
            guard let self, !Task.isCancelled, !self.isPointerInside, self.model.jobsNeedingYou.isEmpty else { return }
            self.collapse()
        }
    }

    private func togglePopOut() {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.78)) { model.isPoppedOut.toggle() }
        window?.isMovableByWindowBackground = model.isPoppedOut
        if model.isPoppedOut {
            idleTask?.cancel()
            model.mode = .expanded
            NotificationCenter.default.post(name: .lunoHubDidOpen, object: nil)
            guard let screen = currentScreen else { return }
            let size = CGSize(width: model.hubSize.width + 2 * NotchGeometry.windowMargin, height: model.hubSize.height + 2 * NotchGeometry.windowMargin)
            let visible = screen.visibleFrame
            window?.setFrame(CGRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height),
                             display: true, animate: false)
            window?.makeKey()
        } else {
            setWindowFrame(for: .expanded)
            scheduleIdleCollapse()
        }
    }

    // MARK: Geometry

    private var currentScreen: NSScreen? {
        let screens = NSScreen.screens
        let infos = screens.map(NotchScreenInfo.init)
        guard let index = NotchGeometry.preferredScreenIndex(infos, pointer: NSEvent.mouseLocation) else { return nil }
        return screens[index]
    }

    private func updateGeometry() {
        guard let screen = currentScreen else { return }
        let info = NotchScreenInfo(screen)
        let notch = NotchGeometry.notchRect(on: info)
        model.notchSize = notch.size
        model.hasNotch = info.hasNotch
        model.hubSize = NotchGeometry.clampedHubSize(model.hubSize, on: info)
        if !model.isPoppedOut { setWindowFrame(for: model.mode) }
    }

    private func setWindowFrame(for mode: NotchHubModel.Mode) {
        guard let window, let screen = currentScreen, !model.isPoppedOut else { return }
        let info = NotchScreenInfo(screen)
        let notch = NotchGeometry.notchRect(on: info)
        let frame: CGRect
        switch mode {
        case .collapsed:
            // Wide enough for whichever wings the pill may still be animating out of.
            frame = NotchGeometry.collapsedWindowFrame(notch: notch, screen: info, wingWidth: model.collapsedWingWidth,
                                                       chipStripWidth: model.chipStripWidth)
        case .peek: frame = NotchGeometry.hangingWindowFrame(contentSize: NotchGeometry.peekSize, notch: notch, screen: info)
        case .notice: frame = NotchGeometry.hangingWindowFrame(contentSize: NotchGeometry.noticeSize, notch: notch, screen: info)
        case .driving: frame = NotchGeometry.hangingWindowFrame(contentSize: NotchGeometry.drivingSize(planLines: model.driving?.plan.count ?? 0), notch: notch, screen: info)
        case .confirm: frame = NotchGeometry.hangingWindowFrame(contentSize: NotchGeometry.confirmSize, notch: notch, screen: info)
        case .picker: frame = NotchGeometry.hangingWindowFrame(contentSize: NotchGeometry.pickerSize(options: model.picker?.options.count ?? 2), notch: notch, screen: info)
        case .expanded: frame = NotchGeometry.hangingWindowFrame(contentSize: model.hubSize, notch: notch, screen: info)
        }
        window.setFrame(frame, display: true, animate: false)
    }

    // MARK: Wiring

    private func wireModel() {
        model.onHoverPill = { [weak self] hovering in
            guard let self else { return }
            self.hoverTask?.cancel()
            guard hovering, LunoSettings.shared.hoverToExpandNotch else { return }
            self.hoverTask = Task { [weak self] in
                try? await Task.sleep(for: Self.hoverDelay)
                guard let self, !Task.isCancelled, self.model.mode == .collapsed else { return }
                self.expand(.hover)
            }
        }
        model.onClickPill = { [weak self] in self?.expand(.click) }
        model.onHoverPanel = { [weak self] inside in
            guard let self else { return }
            self.isPointerInside = inside
            if inside { self.idleTask?.cancel() } else { self.scheduleIdleCollapse() }
        }
        model.onInteraction = { [weak self] in self?.scheduleIdleCollapse() }
        model.onOpenNotice = { [weak self] in
            guard let self, let jobID = self.model.notice?.jobID else { return }
            self.model.onOpenJob(jobID)
            self.dismissNotice()
        }
        model.onDismissNotice = { [weak self] in self?.dismissNotice() }
        model.onTogglePin = { [weak self] in
            guard let self else { return }
            self.model.isPinned.toggle()
            self.scheduleIdleCollapse()
        }
        model.onTogglePopOut = { [weak self] in self?.togglePopOut() }
        model.onClearMarks = { [weak self] in self?.companionManager.clearScreenMarks() }
        model.onFollowUp = { [weak self] question in self?.companionManager.askFollowUp(question) }
        model.onOpenSettings = { [weak self] in
            guard let self else { return }
            self.model.tab = self.model.tab == .settings ? .home : .settings
            self.window?.makeKey()
        }
        model.onNewChat = { [weak self] in
            self?.model.chatStore?.newChat()
            self?.model.tab = .chat
        }
        model.onSearchChats = { [weak self] in
            self?.model.tab = .chat
            self?.model.chatActions.focusSearchRequest += 1
        }
        model.chatStore = companionManager.chatStore
        model.companionManager = companionManager
        model.onDoIdea = { [weak self] idea in
            self?.collapse()
            self?.companionManager.doIdea(idea)
        }
        model.onDismissIdea = { [weak self] idea in self?.companionManager.ideaStore?.dismiss(idea.id) }
        model.onNeverIdea = { [weak self] idea in self?.companionManager.ideaStore?.neverSuggest(kindOf: idea.id) }
        model.chatActions.ask = { [weak self] text, speak, attachment, chatID in
            self?.companionManager.askTyped(text, speak: speak, attachment: attachment, chatID: chatID)
        }
        model.chatActions.beginTalking = { [weak self] in self?.companionManager.beginHoldToTalk() }
        model.chatActions.liftRule = { [weak self] rule in self?.companionManager.liftSessionRule(rule) }
        model.chatActions.playExplanation = { [weak self] record in self?.companionManager.playExplanation(record) }
        // Rule chips follow the rules and the selected chat.
        companionManager.$sessionRulesByChat.combineLatest(companionManager.chatStore?.$currentChatID.eraseToAnyPublisher() ?? Just(nil).eraseToAnyPublisher())
            .receive(on: DispatchQueue.main)
            .sink { [weak self] rules, chatID in
                self?.model.chatActions.sessionRules = SessionRule.allCases.filter((rules[chatID ?? ""] ?? rules[""] ?? []).contains)
            }
            .store(in: &cancellables)
        model.chatActions.endTalking = { [weak self] in self?.companionManager.endHoldToTalk() }
        model.onAsk = { [weak self] in
            self?.collapse()
            self?.companionManager.showAskHint()
        }
        model.onStartLesson = { [weak self] id in
            guard let self, let pack = self.companionManager.lessonLibrary.packs.first(where: { $0.id == id }) else { return }
            self.collapse()
            self.companionManager.startLesson(pack)
        }
        model.onDictate = { [weak self] in
            self?.collapse()
            self?.companionManager.showDictationHint()
        }
        model.onDraw = { [weak self] in
            self?.collapse()
            self?.companionManager.screenDrawings.toggleInk()
        }
        model.onAnswer = { [weak self] jobID, answer in self?.companionManager.agents.answer(jobID, answer) }
        model.onOpenJob = { [weak self] jobID in
            guard let job = self?.companionManager.agents.jobs.first(where: { $0.id == jobID }) else { return }
            let output = job.outputs.first ?? job.report
            NSWorkspace.shared.open(output)
        }
        model.onResizeBegan = { [weak self] pointer in self?.beginResize(at: pointer) }
        model.onResize = { [weak self] pointer in self?.resize(to: pointer) }
        model.onResizeEnded = { [weak self] in self?.endResize() }
    }

    // MARK: Resizing

    private func beginResize(at pointer: CGPoint) {
        resizeStart = (model.hubSize, pointer)
        idleTask?.cancel()
        guard !model.isPoppedOut, let window, let screen = currentScreen else { return }
        // Docked: make the window as large as the hub can get, once. While
        // dragging only SwiftUI changes, so window and content never disagree.
        let info = NotchScreenInfo(screen)
        let largest = NotchGeometry.clampedHubSize(CGSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude), on: info)
        window.setFrame(NotchGeometry.hangingWindowFrame(contentSize: largest, notch: NotchGeometry.notchRect(on: info), screen: info),
                        display: true, animate: false)
    }

    private func resize(to pointer: CGPoint) {
        guard let start = resizeStart, let screen = currentScreen else { return }
        // Docked, the hub grows from its centre, so a drag of x widens it by 2x.
        // Screen y goes up: dragging down makes the hub taller.
        let widthChange = (pointer.x - start.pointer.x) * (model.isPoppedOut ? 1 : 2)
        let proposed = CGSize(width: start.size.width + widthChange, height: start.size.height + start.pointer.y - pointer.y)
        model.hubSize = NotchGeometry.clampedHubSize(proposed, on: NotchScreenInfo(screen))
        guard model.isPoppedOut, let window else { return }
        // Popped out: the top-left corner stays where it is.
        let size = CGSize(width: model.hubSize.width + 2 * NotchGeometry.windowMargin, height: model.hubSize.height + 2 * NotchGeometry.windowMargin)
        window.setFrame(CGRect(x: window.frame.minX, y: window.frame.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    private func endResize() {
        guard resizeStart != nil else { return }
        resizeStart = nil
        UserDefaults.standard.set([model.hubSize.width, model.hubSize.height], forKey: Self.hubSizeKey)
        // A hub that collapsed mid-drag shrinks through its own path.
        if model.mode == .expanded, !model.isPoppedOut { setWindowFrame(for: .expanded) }
        scheduleIdleCollapse()
    }

    /// Shows or clears the driving chip (the expanded or popped-out hub keeps its place).
    func setDriving(_ driving: NotchHubModel.Driving?) {
        let planChanged = model.driving?.plan.count != driving?.plan.count
        model.driving = driving
        if driving != nil {
            // Already driving: only the height can change (plan lines came or went).
            if model.mode == .driving {
                if planChanged, !model.isPoppedOut { setWindowFrame(for: .driving) }
                return
            }
            if model.mode == .notice { noticeTask?.cancel() }
            guard model.mode == .collapsed || model.mode == .notice || model.mode == .peek, !model.isPoppedOut else { return }
            shrinkTask?.cancel()
            setWindowFrame(for: .driving)
            model.mode = .driving
        } else if model.mode == .driving {
            model.mode = .collapsed
            shrinkWindowAfterAnimation()
        }
    }

    /// Shows the confirm card over everything but the open hub.
    func setConfirmation(_ card: ConfirmationCard?) {
        model.confirmation = card
        if card != nil {
            guard !model.isPoppedOut, model.mode != .expanded else { return }
            noticeTask?.cancel()
            shrinkTask?.cancel()
            setWindowFrame(for: .confirm)
            model.mode = .confirm
        } else if model.mode == .confirm {
            model.mode = .collapsed
            if let driving = model.driving { setDriving(driving) } else { shrinkWindowAfterAnimation() }
        }
    }

    func setPicker(_ picker: PickerCard?) {
        model.picker = picker
        if picker != nil {
            guard !model.isPoppedOut, model.mode != .expanded else { return }
            shrinkTask?.cancel()
            setWindowFrame(for: .picker)
            model.mode = .picker
        } else if model.mode == .picker {
            model.mode = .collapsed
            if let driving = model.driving { setDriving(driving) } else { shrinkWindowAfterAnimation() }
        }
    }

    private func observeCompanion() {
        model.onPick = { [weak self] index in self?.companionManager.computerTasks.choose(index) }
        companionManager.computerTasks.$pendingPicker
            .removeDuplicates()
            .sink { [weak self] picker in self?.setPicker(picker) }
            .store(in: &cancellables)
        // One confirm card at a time: a computer task's step or an agent's approval.
        model.onDecideConfirmation = { [weak self] approved in
            guard let self else { return }
            if self.companionManager.computerTasks.pendingCard != nil {
                self.companionManager.computerTasks.decide(approved)
            } else {
                self.companionManager.agents.decideApproval(approved)
            }
        }
        Publishers.CombineLatest(companionManager.computerTasks.$pendingCard, companionManager.agents.$approvalPrompt.map { $0?.card })
            .map { task, agent in task ?? agent }
            .removeDuplicates()
            .sink { [weak self] card in self?.setConfirmation(card) }
            .store(in: &cancellables)
        Publishers.CombineLatest(companionManager.computerTasks.$status.removeDuplicates(), companionManager.computerTasks.$planLines.removeDuplicates())
            .sink { [weak self] status, plan in
                switch status {
                case .idle: self?.setDriving(nil)
                case .running(let step, let activity): self?.setDriving(.init(step: step, activity: activity, plan: plan))
                case .confirming(let activity): self?.setDriving(.init(step: 0, activity: "Waiting for your OK: \(activity)", isWaiting: true))
                case .waitingForAnswer(let question): self?.setDriving(.init(step: 0, activity: question, isWaiting: true))
                }
            }
            .store(in: &cancellables)
        focus.$isFocused
            .removeDuplicates()
            .sink { [weak self] focused in self?.model.isFocusOn = focused }
            .store(in: &cancellables)
        focus.start()
        companionManager.$voiceState
            .removeDuplicates()
            .sink { [weak self] state in self?.voiceStateChanged(state) }
            .store(in: &cancellables)
        companionManager.ideaStore?.$ideas
            .sink { [weak self] ideas in self?.model.ideas = ideas }
            .store(in: &cancellables)
        companionManager.$streamingAnswer
            .sink { [weak self] text in self?.model.chatActions.streamingAnswer = text }
            .store(in: &cancellables)
        companionManager.$liveTranscriptText
            .sink { [weak self] text in self?.model.liveTranscript = text }
            .store(in: &cancellables)
        companionManager.$currentAudioPowerLevel
            .throttle(for: .milliseconds(50), scheduler: RunLoop.main, latest: true)
            .sink { [weak self] level in
                guard let self else { return }
                if self.model.mode == .peek || self.model.voiceStatus == .listening { self.model.audioLevel = level }
                if self.model.chatActions.isListening { self.model.chatActions.audioLevel = level }
            }
            .store(in: &cancellables)
        companionManager.agents.$jobs
            .sink { [weak self] jobs in self?.jobsChanged(jobs) }
            .store(in: &cancellables)
        companionManager.lessonLibrary.$packs
            .sink { [weak self] packs in self?.model.lessons = packs.map { ($0.id, $0.title) } }
            .store(in: &cancellables)
        // 12L: "× Clear" while marks are on screen; follow-up questions after an answer.
        companionManager.screenDrawings.hasMarksOnScreen
            .removeDuplicates()
            .sink { [weak self] present in self?.chipsChanged(showsClear: present, followUps: nil) }
            .store(in: &cancellables)
        companionManager.$followUpSuggestions
            .removeDuplicates()
            .sink { [weak self] questions in self?.chipsChanged(showsClear: nil, followUps: questions) }
            .store(in: &cancellables)
    }

    /// The chip strip under the pill changed: measure it and size the window to fit.
    private func chipsChanged(showsClear: Bool?, followUps: [String]?) {
        if let showsClear { model.showsClearChip = showsClear }
        if let followUps { model.followUps = Array(followUps.prefix(3)) }
        let width = model.showsChipStrip ? NotchChipStrip.width(followUps: model.followUps, showsClear: model.showsClearChip) : 0
        let grows = width > model.chipStripWidth
        model.chipStripWidth = width
        resizeCollapsedWindow(grows: grows)
    }

    /// Grow now so nothing is clipped; shrink once the spring has settled.
    private func resizeCollapsedWindow(grows: Bool) {
        guard model.mode == .collapsed, !model.isPoppedOut else { return }
        if grows {
            shrinkTask?.cancel()
            setWindowFrame(for: .collapsed)
        } else {
            shrinkWindowAfterAnimation()
        }
    }

    func voiceStateChanged(_ state: CompanionVoiceState) {
        model.chatActions.isAnswering = state == .processing || state == .responding
        model.chatActions.isListening = state == .listening
        let wasIdle = model.voiceStatus == .idle
        latestVoiceState = state
        switch state {
        case .listening:
            model.voiceStatus = .listening
            // Answering Luno's question mid-task keeps the transcript panel in the chip's place;
            // otherwise the pill itself says "Listening" (12L).
            if model.mode == .driving {
                peek()
            } else {
                if model.mode == .notice { noticeTask?.cancel(); model.mode = .collapsed }
                resizeCollapsedWindow(grows: wasIdle)
            }
        case .processing:
            model.voiceStatus = .thinking
            resizeCollapsedWindow(grows: wasIdle)
        case .responding:
            model.voiceStatus = .answering
            resizeCollapsedWindow(grows: wasIdle)
        case .idle:
            Task { [weak self] in
                // A short pause so Thinking → Speaking → idle doesn't flicker between turns.
                try? await Task.sleep(for: .milliseconds(900))
                guard let self, self.latestVoiceState == .idle else { return }
                self.model.voiceStatus = .idle
                self.endPeek()
                self.resizeCollapsedWindow(grows: false)
            }
        }
    }

    func jobsChanged(_ allJobs: [AgentCenter.Job]) {
        let jobs = allJobs.filter { !$0.isQuiet }
        model.jobs = jobs.map(\.notchSummary)
        // Flash only for jobs seen running, not ones that were already done.
        let finished = Set(jobs.filter { !$0.isRunning }.map(\.id))
        let justFinished = finished.intersection(knownRunningJobIDs)
        if !justFinished.isEmpty {
            flashFinished()
            if let job = jobs.first(where: { justFinished.contains($0.id) }) { showNotice(for: job) }
        }
        let running = Set(jobs.filter(\.isRunning).map(\.id))
        // A big launch gets an extra squish so the mascot feels busy.
        if !running.subtracting(knownRunningJobIDs).isEmpty || running.count >= 3 { model.helperLaunchCount += 1 }
        knownRunningJobIDs = Set(jobs.filter(\.isRunning).map(\.id))
        let asking = Set(jobs.filter { $0.needsYou != nil }.map(\.id))
        if !asking.subtracting(knownQuestionJobIDs).isEmpty {
            // The pill pulses red and the helper shakes; a click opens Home at the question.
            model.tab = .home
        }
        knownQuestionJobIDs = asking
    }

    private func flashFinished() {
        flashTask?.cancel()
        withAnimation(LunoDS.Motion.stateChange) { model.showsFinishedFlash = true }
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard let self, !Task.isCancelled else { return }
            withAnimation(LunoDS.Motion.stateChange) { self.model.showsFinishedFlash = false }
        }
    }

    private func installMonitors() {
        // A click anywhere else closes the hub (global monitors only see other apps' events).
        if let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.model.mode == .expanded, !self.model.isPinned, !self.model.isPoppedOut else { return }
                self.collapse()
            }
        }) { monitors.append(outside) }
        let escapeHandler: @Sendable (NSEvent) -> Void = { [weak self] event in
            guard event.keyCode == 53 else { return }
            MainActor.assumeIsolated {
                guard let self, self.model.mode == .expanded, !self.model.isPoppedOut else { return }
                self.collapse()
            }
        }
        if let globalEscape = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: escapeHandler) { monitors.append(globalEscape) }
        if let localEscape = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { event in
            escapeHandler(event)
            return event
        }) { monitors.append(localEscape) }
    }
}

/// Borderless, clear, above the menu bar, on every Space and over full-screen apps.
final class NotchHubWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        level = NSWindow.Level(rawValue: NSWindow.Level.mainMenu.rawValue + 3)
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}
