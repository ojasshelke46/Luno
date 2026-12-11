//
//  NotchHubModel.swift
//  Luno
//
//  Everything the Notch Hub's views show, with no AppKit window logic, so the
//  views can be previewed and snapshotted with sample state.
//

import Combine
import SwiftUI

@MainActor
final class NotchHubModel: ObservableObject {
    enum Mode: Equatable {
        /// A black pill the size of the notch, with status on its wings.
        case collapsed
        /// Hotkey held: a small cream panel with the live transcript.
        case peek
        /// The full hub.
        case expanded
        /// A small card under the notch: a helper finished.
        case notice
        /// Luno is controlling the Mac: what it's doing, and how to stop it.
        case driving
        /// A risky step waits: exactly what will happen, Cancel or approve.
        case confirm
        /// "Which Rahul?": a few choices.
        case picker
    }

    /// "Luno is driving: step 3, typing the message".
    struct Driving: Equatable {
        let step: Int
        let activity: String
        /// A risky step or a question waits for the user.
        var isWaiting = false
        /// The task contract in 2–4 short lines (Prompt 12J): goal, done when, assuming.
        var plan: [String] = []
    }

    /// "Laptop comparison is ready" (or couldn't finish).
    struct Notice: Equatable {
        let jobID: String
        let title: String
        let helper: SubagentKind
        let succeeded: Bool
    }

    enum Tab: Hashable { case home, chat, settings }

    enum VoiceStatus: Equatable { case idle, listening, thinking, answering }

    struct JobSummary: Identifiable, Equatable {
        struct Question: Equatable {
            let title: String
            let detail: String
            let isApproval: Bool
            let options: [String]
        }
        let id: String
        let title: String
        var activity: String
        var isRunning: Bool
        var stepsDone: Int
        var stepsTotal: Int
        var question: Question?
        var summary: String
        var failure: String?
        var finishedAt: Date?
        var helper: SubagentKind = .research
        var phase: SubagentPhase = .working
    }

    @Published var mode: Mode = .collapsed
    @Published var tab: Tab = .home
    @Published var settingsSection: HubSettingsSection = .account
    /// Set by the controller so Settings can reach the rest of Luno.
    weak var companionManager: CompanionManager?
    @Published var isPinned = false
    @Published var isPoppedOut = false

    @Published var voiceStatus: VoiceStatus = .idle
    /// "× Clear" under the pill while Luno's marks or ink are on screen (12L).
    @Published var showsClearChip = false
    /// Up to three suggested next questions in the language spoken (12L).
    @Published var followUps: [String] = []
    /// Measured by the controller from the chip labels; 0 when nothing shows.
    @Published var chipStripWidth: CGFloat = 0
    @Published var liveTranscript = ""
    @Published var audioLevel: CGFloat = 0

    @Published var jobs: [JobSummary] = []
    /// A job just finished: the collapsed pill flashes a green check.
    @Published var showsFinishedFlash = false
    @Published var notice: Notice?
    @Published var driving: Driving?
    @Published var confirmation: ConfirmationCard?
    @Published var picker: PickerCard?
    /// A macOS Focus is on: notices become a small dot on the pill.
    @Published var isFocusOn = false
    /// Bumped when a helper launches: the main Luno does a little split squish.
    @Published var helperLaunchCount = 0

    @Published var notchSize = CGSize(width: 185, height: 32)
    @Published var hasNotch = true
    @Published var hubSize = NotchGeometry.defaultHubSize
    /// Today's ideas on Home.
    @Published var ideas: [Idea] = []

    var firstName: String = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
    var lessons: [(id: String, title: String)] = []
    /// Chat history and the Chat tab's live state (nil store: empty state only).
    weak var chatStore: ChatStore?
    let chatActions = ChatTabActions()
    /// Freezes the Home mascot for snapshots (nil: alive).
    var mascotFrozenTime: Double?
    /// The time used for the greeting (tests fix it).
    var clock: () -> Date = Date.init

    // What the views ask for; the controller fills these in.
    var onHoverPill: (Bool) -> Void = { _ in }
    var onClickPill: () -> Void = {}
    var onHoverPanel: (Bool) -> Void = { _ in }
    var onInteraction: () -> Void = {}
    var onTogglePopOut: () -> Void = {}
    var onTogglePin: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onNewChat: () -> Void = {}
    var onSearchChats: () -> Void = {}
    var onAsk: () -> Void = {}
    var onStartLesson: (String) -> Void = { _ in }
    var onDictate: () -> Void = {}
    var onDraw: () -> Void = {}
    var onAnswer: (String, AgentCenter.Answer) -> Void = { _, _ in }
    var onOpenJob: (String) -> Void = { _ in }
    var onDoIdea: (Idea) -> Void = { _ in }
    var onDismissIdea: (Idea) -> Void = { _ in }
    var onNeverIdea: (Idea) -> Void = { _ in }
    var onOpenNotice: () -> Void = {}
    var onDismissNotice: () -> Void = {}
    var onDecideConfirmation: (Bool) -> Void = { _ in }
    var onPick: (Int?) -> Void = { _ in }
    var onClearMarks: () -> Void = {}
    var onFollowUp: (String) -> Void = { _ in }
    /// Resize drags report the pointer in screen coordinates: the window moves
    /// and grows under the pointer, so view coordinates would feed back.
    var onResizeBegan: (CGPoint) -> Void = { _ in }
    var onResize: (CGPoint) -> Void = { _ in }
    var onResizeEnded: () -> Void = {}

    var runningJobs: [JobSummary] { jobs.filter { $0.isRunning && $0.question == nil } }
    var jobsNeedingYou: [JobSummary] { jobs.filter { $0.question != nil } }
    var finishedJobs: [JobSummary] {
        jobs.filter { !$0.isRunning }.sorted { ($0.finishedAt ?? .distantPast) > ($1.finishedAt ?? .distantPast) }
    }

    /// "Morning", "Afternoon" or "Evening", from the hour.
    static func greeting(at date: Date = Date(), calendar: Calendar = .current) -> String {
        switch calendar.component(.hour, from: date) {
        case 5..<12: "Morning"
        case 12..<17: "Afternoon"
        default: "Evening"
        }
    }

    /// Wide wings with a word while a voice turn runs; narrow ones for jobs.
    var collapsedWingWidth: CGFloat {
        voiceStatus == .idle ? NotchGeometry.statusWingWidth : NotchGeometry.voiceWingWidth
    }

    var showsChipStrip: Bool { showsClearChip || !followUps.isEmpty }

    /// The collapsed pill grows status wings while something is happening.
    var showsStatusWings: Bool {
        voiceStatus != .idle || !runningJobs.isEmpty || !jobsNeedingYou.isEmpty || showsFinishedFlash
    }
}

extension AgentCenter.Job {
    var notchSummary: NotchHubModel.JobSummary {
        NotchHubModel.JobSummary(
            id: id, title: title, activity: activity, isRunning: isRunning,
            stepsDone: plan.filter { $0.status == .completed }.count, stepsTotal: plan.count,
            question: needsYou.map { .init(title: $0.title, detail: $0.detail, isApproval: $0.kind == .approval, options: $0.options) },
            summary: summary, failure: failure, finishedAt: finishedAt, helper: helper, phase: helperPhase)
    }
}
