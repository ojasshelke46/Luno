//
//  LatencyLog.swift
//  Luno
//
//  Recent push-to-talk turns with the time of every stage, for the latency
//  debug panel (Option-click the menu bar icon). LunoTurnTimer writes here
//  as well as to the unified log.
//
//  All offsets are milliseconds since the hotkey went down.
//

import Combine
import Foundation

@MainActor
final class LatencyLog: ObservableObject {
    static let shared = LatencyLog()

    /// The release-to-final-transcript target from the product spec.
    static let releaseToFinalTargetMilliseconds = 300

    struct TurnRecord: Identifiable {
        let turnNumber: Int
        let startedAt: Date
        var stageOffsetsMilliseconds: [LunoTurnTimer.Stage: Int] = [:]
        var stageDetails: [LunoTurnTimer.Stage: String] = [:]

        var id: Int { turnNumber }

        func offset(_ stage: LunoTurnTimer.Stage) -> Int? {
            stageOffsetsMilliseconds[stage]
        }

        var keyDownToFirstPartialMilliseconds: Int? { offset(.firstPartial) }

        var keyUpToFinalTranscriptMilliseconds: Int? {
            guard let keyUp = offset(.hotkeyReleased), let final = offset(.transcriptFinal) else { return nil }
            return final - keyUp
        }

        var keyUpToFirstTokenMilliseconds: Int? {
            guard let release = offset(.hotkeyReleased), let token = offset(.brainFirstToken) else { return nil }
            return token - release
        }

        var keyUpToFirstAudioMilliseconds: Int? {
            guard let keyUp = offset(.hotkeyReleased), let speech = offset(.firstAudio) else { return nil }
            return speech - keyUp
        }
    }

    @Published private(set) var turns: [TurnRecord] = []
    private let maximumTurnCount = 30

    func record(turnNumber: Int, startedAt: Date, stage: LunoTurnTimer.Stage, offsetMilliseconds: Int, detail: String?) {
        if let existingIndex = turns.firstIndex(where: { $0.turnNumber == turnNumber }) {
            turns[existingIndex].stageOffsetsMilliseconds[stage] = offsetMilliseconds
            if let detail { turns[existingIndex].stageDetails[stage] = detail }
            return
        }
        var newTurn = TurnRecord(turnNumber: turnNumber, startedAt: startedAt)
        newTurn.stageOffsetsMilliseconds[stage] = offsetMilliseconds
        if let detail { newTurn.stageDetails[stage] = detail }
        turns.insert(newTurn, at: 0)
        if turns.count > maximumTurnCount {
            turns.removeLast(turns.count - maximumTurnCount)
        }
    }

    func clear() {
        turns = []
    }
}
