//
//  LunoTurnTimer.swift
//  Luno
//
//  Latency is Luno's most important number, so every push-to-talk turn
//  gets one timer that logs each pipeline stage as it happens. Each line
//  shows the time since the previous stage and since the hotkey went down,
//  which makes the slow stage obvious at a glance in the Xcode console:
//
//    ⏱️ turn 3 · transcript_final      +412ms  (total 1530ms)
//

import Foundation
import os

@MainActor
final class LunoTurnTimer {
    enum Stage: String, CaseIterable {
        case hotkeyPressed = "hotkey_pressed"
        case recordingStarted = "recording_started"
        case firstPartial = "first_partial"
        case hotkeyReleased = "hotkey_released"
        case releaseChime = "release_chime"
        case transcriptFinal = "transcript_final"
        case responsePlanned = "response_planned"
        /// The user's own Chrome tab was read through the extension.
        case browserTabRead = "browser_tab_read"
        /// Luno's own tabs closed in the background.
        case browserTabsClosed = "browser_tabs_closed"
        /// The brain returned a diagram spec (or failed to).
        case diagramPlanned = "diagram_planned"
        /// The diagram card finished drawing.
        case diagramRendered = "diagram_rendered"
        case privacyShieldComplete = "privacy_shield_complete"
        case screenWithheld = "screen_withheld"
        case dictationPasted = "dictation_pasted"
        case screenshotsCaptured = "screenshots_captured"
        case brainWarmUp = "brain_warmup"
        case brainReady = "brain_ready"
        case pointReceived = "point_received"
        case pointSnapped = "point_snapped"
        case pointingStarted = "pointing_started"
        case brainFirstToken = "brain_first_token"
        case firstDrawing = "first_drawing"
        case drawingGrounded = "drawing_grounded"
        case responseCardShown = "response_card_shown"
        case brainComplete = "brain_complete"
        case firstSentence = "first_sentence"
        case firstAudio = "first_audio"
        case walkthroughCommand = "walkthrough_command"
        case walkthroughStep = "walkthrough_step"
        case walkthroughCheck = "walkthrough_check"
        case agentLaunched = "agent_launched"
        case systemCommand = "system_command"
        case systemCommandDone = "system_command_done"
        case computerTaskStarted = "computer_task_started"
        case computerStepPlanned = "computer_step_planned"
        case computerStepActed = "computer_step_acted"
        case computerSafety = "computer_safety"
        case computerTaskFinished = "computer_task_finished"
        /// Explain Mode (12L): the window is up, and the first beat is heard.
        case explainWindowShown = "explain_window_shown"
        case explainFirstBeat = "explain_first_beat"
        case turnCancelled = "turn_cancelled"
        case turnFailed = "turn_failed"
    }

    private static let latencyLogger = Logger(subsystem: "in.luno.app", category: "latency")
    private static var nextTurnNumber = 1

    let turnNumber: Int
    private let turnStartedAt: ContinuousClock.Instant
    private let turnStartedAtDate = Date()
    private var previousStageAt: ContinuousClock.Instant

    init() {
        turnNumber = Self.nextTurnNumber
        Self.nextTurnNumber += 1
        turnStartedAt = .now
        previousStageAt = turnStartedAt
    }

    func mark(_ stage: Stage, detail: String? = nil) {
        let now = ContinuousClock.Instant.now
        let millisecondsSincePreviousStage = Self.milliseconds(previousStageAt.duration(to: now))
        let millisecondsSinceTurnStarted = Self.milliseconds(turnStartedAt.duration(to: now))
        previousStageAt = now

        let paddedStageName = stage.rawValue.padding(toLength: 22, withPad: " ", startingAt: 0)
        let detailSuffix = detail.map { " · \($0)" } ?? ""
        LatencyLog.shared.record(
            turnNumber: turnNumber,
            startedAt: turnStartedAtDate,
            stage: stage,
            offsetMilliseconds: millisecondsSinceTurnStarted,
            detail: detail
        )
        Self.latencyLogger.info(
            "⏱️ turn \(self.turnNumber) · \(paddedStageName, privacy: .public) +\(millisecondsSincePreviousStage)ms  (total \(millisecondsSinceTurnStarted)ms)\(detailSuffix, privacy: .public)"
        )
    }

    private static func milliseconds(_ duration: Duration) -> Int {
        let components = duration.components
        return Int(components.seconds) * 1000 + Int(components.attoseconds / 1_000_000_000_000_000)
    }
}
