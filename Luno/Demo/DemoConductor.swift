//
//  DemoConductor.swift
//  Luno
//
//  Plays one beat like a performer: phrase by phrase with the rhythm's gaps,
//  cues fired at their time or on their word, speech that waits until the
//  visual it talks about has landed (settle_ms, and the default pause after a
//  reveal), holds for the room, and a presenter key that ends a hold or skips
//  a pause. When a beat runs long only its pauses shrink: a line is never cut.
//  Everything it does is written to a timeline for the rehearsal report.
//

import Foundation

/// What the conductor needs from the director (fakes in tests).
@MainActor
protocol DemoConductorHost: AnyObject {
    /// How long this phrase's audio is, when it's voiced; nil: not voiced yet.
    func phraseSeconds(_ text: String, language: String) -> Double?
    /// Says the phrase and returns when it has been heard (or shown as a caption, at reading pace).
    func speak(_ text: String, language: String) async
    /// Stops speech now (only for an explicit skip or a failure with a recording, never for a deadline).
    func stopSpeaking()
    /// Runs a cue's step and sound.
    func perform(_ cue: DemoCue) async throws
    /// A step that reveals something big (a card lands, a window opens): the next line waits after it.
    func isReveal(_ step: String) -> Bool
}

/// Time for the conductor; tests use a fake one.
@MainActor
protocol DemoClock: AnyObject {
    func now() -> Double
    func sleep(seconds: Double) async
}

@MainActor
final class DemoSystemClock: DemoClock {
    func now() -> Double { ProcessInfo.processInfo.systemUptime }
    func sleep(seconds: Double) async {
        guard seconds > 0 else { return }
        try? await Task.sleep(for: .seconds(seconds))
    }
}

@MainActor
final class DemoConductor {
    struct Event: Equatable, Sendable {
        enum Kind: String, Sendable { case phraseStart, phraseEnd, pause, hold, gateWait, overlap, cueStart, cueEnd, cueFailed, cutOff, compressed }
        var at: Double
        var kind: Kind
        var label: String
    }

    /// A visual the speech waits for.
    private final class Gate {
        enum Scope { case phrase, line }
        let scope: Scope
        let label: String
        var readyAt: Double?
        init(scope: Scope, label: String) { self.scope = scope; self.label = label }
    }

    let host: DemoConductorHost
    let clock: DemoClock
    let rhythm: DemoRhythm
    private(set) var events: [Event] = []
    private(set) var failures: [String] = []
    /// The first cue failure, for the director (a beat with a recording then plays it).
    var firstFailure: String? { failures.first }
    private var gates: [Gate] = []
    private var cueTasks: [Task<Void, Never>] = []
    private var start: Double = 0
    private var budget: Double = .infinity
    private var advanceRequested = false
    private(set) var isCancelled = false
    private(set) var isSpeaking = false
    private(set) var speechDone = false

    init(host: DemoConductorHost, clock: DemoClock, rhythm: DemoRhythm) {
        self.host = host
        self.clock = clock
        self.rhythm = rhythm
    }

    var elapsed: Double { clock.now() - start }
    private var isOverBudget: Bool { elapsed > budget }

    private func log(_ kind: Event.Kind, _ label: String) { events.append(Event(at: elapsed, kind: kind, label: label)) }

    /// Speech a cue says itself (the closing inside `await_merge`) still belongs on this beat's timeline.
    func note(_ kind: Event.Kind, _ label: String) { log(kind, label) }

    /// The presenter's key: ends the current hold (after its minimum) or the current pause.
    func advance() { advanceRequested = true }

    /// Stops everything, speech included (an explicit skip, or a failure that plays a recording).
    func cancel() {
        guard !isCancelled else { return }
        isCancelled = true
        if isSpeaking {
            log(.cutOff, "speech stopped")
            host.stopSpeaking()
        }
        for task in cueTasks { task.cancel() }
    }

    /// Plays the lines and fires the cues. Returns when the speech is done and the cues have finished
    /// (cues still running `cueGraceSeconds` after the budget are cancelled; speech never is).
    func run(lines: [DemoLine], cues: [DemoCue], budgetSeconds: Double, cueGraceSeconds: Double = 3) async {
        start = clock.now()
        budget = budgetSeconds
        let phrases = lines.map { DemoPacing.phrases(of: $0.text, rhythm: rhythm) }

        // Cues timed from the beat's start fire on their own clock.
        for cue in cues where cue.word == nil && cue.line == 0 {
            schedule(cue, after: (cue.atMilliseconds ?? 0) / 1000 + cue.offsetMilliseconds / 1000)
        }

        isSpeaking = true
        for (lineIndex, line) in lines.enumerated() {
            if isCancelled { break }
            // Cues timed from this line's start (they may lead it, inside its opening pause).
            for cue in cues where cue.word == nil && cue.line == lineIndex && lineIndex > 0 {
                schedule(cue, after: max(0, (line.pauseBeforeMilliseconds + (cue.atMilliseconds ?? 0) + cue.offsetMilliseconds) / 1000))
            }
            await pause(line.pauseBeforeMilliseconds, "before line \(lineIndex)")
            await waitForGates(scopes: [.line, .phrase], before: "line \(lineIndex)")
            let linePhrases = phrases[lineIndex]
            let durations = linePhrases.map { host.phraseSeconds($0.text, language: line.language) ?? DemoPacing.estimatedSeconds($0.text, pace: 1) }
            // Word cues, by the phrase that says the word.
            var wordCues: [Int: [(cue: DemoCue, seconds: Double)]] = [:]
            for cue in cues where cue.word != nil && cue.line == lineIndex {
                guard let word = cue.word, let spot = DemoPacing.locate(word, in: linePhrases, durations: durations) else { continue }
                wordCues[spot.phrase, default: []].append((cue, spot.seconds))
            }
            for (phraseIndex, phrase) in linePhrases.enumerated() {
                if isCancelled { break }
                if phraseIndex > 0 { await waitForGates(scopes: [.phrase], before: "“\(phrase.text.prefix(24))”") }
                for item in wordCues[phraseIndex] ?? [] {
                    schedule(item.cue, after: item.seconds + item.cue.offsetMilliseconds / 1000)
                }
                log(.phraseStart, phrase.text)
                await host.speak(phrase.text, language: line.language)
                if isCancelled { break }
                log(.phraseEnd, phrase.text)
                if phraseIndex < linePhrases.count - 1 { await pause(phrase.gapAfterMilliseconds, "after “\(phrase.text.suffix(18))”") }
                else if phrase.gapAfterMilliseconds > 0 { await pause(phrase.gapAfterMilliseconds, "after line \(lineIndex)") }
            }
            if isCancelled { break }
            await pause(line.pauseAfterMilliseconds, "after line \(lineIndex)")
            if let hold = line.hold { await holdForRoom(hold) }
            if lineIndex < lines.count - 1 { await pause(rhythm.betweenLinesMilliseconds, "between lines") }
        }
        isSpeaking = false
        speechDone = true

        // The cues finish (a merge wait can run long); a cue stuck past the budget is let go.
        let deadline = max(budget, elapsed) + cueGraceSeconds
        while !isCancelled, cueTasks.contains(where: { !$0.isCancelled }) {
            if await allCuesDone() { break }
            if elapsed > deadline {
                for task in cueTasks { task.cancel() }
                log(.cueFailed, "cues still running at the deadline were stopped")
                break
            }
            await clock.sleep(seconds: 0.05)
        }
    }

    private var finishedCues = 0
    private func allCuesDone() async -> Bool { finishedCues >= cueTasks.count }

    private func schedule(_ cue: DemoCue, after seconds: Double) {
        let label = cue.step ?? cue.sound ?? "cue"
        // A cue the speech must wait for: settle_ms gates the next phrase, a reveal gates the next line.
        let scope: Gate.Scope? = cue.settleMilliseconds != nil ? .phrase : (cue.step.map(host.isReveal) == true ? .line : nil)
        let settleSeconds = (cue.settleMilliseconds ?? (scope == .line ? rhythm.afterRevealMilliseconds : 0)) / 1000
        // The gate holds back only speech after the cue fires; one that fires at once is registered now,
        // so the very next phrase can't slip past it.
        var gate: Gate?
        if let scope, seconds <= 0.05 {
            gate = Gate(scope: scope, label: label)
            gates.append(gate!)
        }
        cueTasks.append(Task { [weak self] in
            guard let self else { return }
            defer { self.finishedCues += 1 }
            await self.clock.sleep(seconds: max(0, seconds))
            guard !Task.isCancelled, !self.isCancelled else { gate?.readyAt = 0; return }
            if gate == nil, let scope {
                gate = Gate(scope: scope, label: label)
                self.gates.append(gate!)
            }
            self.log(.cueStart, label)
            do { try await self.host.perform(cue) } catch {
                self.failures.append("\(label): \(error.localizedDescription)")
                self.log(.cueFailed, "\(label): \(error.localizedDescription)")
            }
            self.log(.cueEnd, label)
            gate?.readyAt = self.clock.now() + settleSeconds
        })
    }

    /// Waits until every gate registered so far (in these scopes) has landed and settled, at most the rhythm's maximum.
    private func waitForGates(scopes: Set<Gate.Scope>, before label: String) async {
        let pending = gates.filter { scopes.contains($0.scope) }
        guard !pending.isEmpty else { return }
        let started = clock.now()
        var waited = false
        while !isCancelled {
            let now = clock.now()
            let open = pending.allSatisfy { gate in gate.readyAt.map { now >= $0 } ?? false }
            if open { break }
            if (now - started) * 1000 > rhythm.maximumGateWaitMilliseconds {
                let late = pending.filter { $0.readyAt.map { now < $0 } ?? true }.map(\.label)
                log(.overlap, "spoke before \(late.joined(separator: ", ")) settled (\(label))")
                break
            }
            waited = true
            await clock.sleep(seconds: 0.02)
        }
        if waited { log(.gateWait, String(format: "%.0f ms for %@ (%@)", (clock.now() - started) * 1000, pending.map(\.label).joined(separator: ", "), label)) }
        gates.removeAll { gate in pending.contains { $0 === gate } && (gate.readyAt.map { clock.now() >= $0 } ?? false) }
    }

    /// A silence that shrinks when the beat is over budget and that the presenter's key can end.
    private func pause(_ milliseconds: Double, _ label: String) async {
        guard milliseconds > 0, !isCancelled else { return }
        var length = milliseconds / 1000
        if isOverBudget {
            length = min(length, 0.15)
            log(.compressed, "\(label): \(Int(milliseconds)) → \(Int(length * 1000)) ms")
        }
        log(.pause, "\(Int(length * 1000)) ms \(label)")
        advanceRequested = false
        let until = clock.now() + length
        while clock.now() < until, !isCancelled {
            if advanceRequested { advanceRequested = false; break }
            await clock.sleep(seconds: min(0.05, until - clock.now()))
        }
    }

    /// At least the minimum; then until the presenter's key or the maximum. Never forever.
    private func holdForRoom(_ hold: DemoHold) async {
        guard !isCancelled else { return }
        let started = clock.now()
        let minimum = (isOverBudget ? min(hold.minimumMilliseconds, 300) : hold.minimumMilliseconds) / 1000
        let maximum = (isOverBudget ? minimum * 1000 : hold.maximumMilliseconds) / 1000
        advanceRequested = false
        while !isCancelled {
            let waited = clock.now() - started
            if waited >= maximum { break }
            if waited >= minimum && advanceRequested { advanceRequested = false; break }
            await clock.sleep(seconds: 0.02)
        }
        log(.hold, String(format: "%.0f ms (min %.0f, max %.0f)", (clock.now() - started) * 1000, minimum * 1000, maximum * 1000))
    }
}
