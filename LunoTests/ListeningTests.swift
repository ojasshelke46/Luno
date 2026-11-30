//
//  ListeningTests.swift
//  LunoTests
//
//  Prompt 12G part 1: which transcripts Luno acts on, the wake phrase for
//  always-on listening, the watchdog that closes the microphone when a
//  key-up is lost, and the speaker-check sensitivity.
//

import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct ListeningTests {
    @Test func dropsJunkTranscripts() {
        let quiet = VoiceGateReport(heardSeconds: 2, speechSeconds: 0.2)
        let spoken = VoiceGateReport(heardSeconds: 3, speechSeconds: 2.4, forwardedSeconds: 2.4)
        #expect(TranscriptFilter.verdict("", report: spoken) == .reject(.empty))
        #expect(TranscriptFilter.verdict("  ♪ ♪ ", report: spoken) == .reject(.empty))
        #expect(TranscriptFilter.verdict("yes", report: quiet) == .reject(.tooShort))
        #expect(TranscriptFilter.verdict("Thanks for watching!", report: spoken) == .reject(.noise))
        #expect(TranscriptFilter.verdict("Hmm.", report: spoken) == .reject(.noise))
        #expect(TranscriptFilter.verdict("What's the weather in Pune?", report: spoken) == .accept)
        #expect(TranscriptFilter.verdict("open spotify", report: spoken) == .accept)
        // Short but clearly spoken ("next", "stop") still counts.
        #expect(TranscriptFilter.verdict("next", report: VoiceGateReport(heardSeconds: 1, speechSeconds: 0.6, forwardedSeconds: 0.6)) == .accept)
        // Typed or ungated: only the text rules apply.
        #expect(TranscriptFilter.verdict("what time is it", report: nil) == .accept)
    }

    @Test func dropsSongsButNotQuestionsOverMusic() {
        var song = VoiceGateReport(heardSeconds: 6, speechSeconds: 5, forwardedSeconds: 5)
        song.musicShare = 0.8
        song.speechShare = 0.3
        #expect(TranscriptFilter.verdict("dancing all night under the city lights", report: song) == .reject(.music))
        // The real one from 30 Nov: a lyric of the song playing on Spotify, transcribed as a question.
        #expect(TranscriptFilter.verdict("Rock and Roll सोड़िए रवि तू भी तू मेरे संग डो", report: song) == .reject(.music))
        #expect(TranscriptFilter.verdict("what's the weather today", report: song) == .accept)
        #expect(TranscriptFilter.verdict("hey luno turn the volume down", report: song) == .accept)
        // With a voiceprint that confirmed the user, even lyric-like words are theirs.
        song.speakerCheckActive = true
        song.forwardedSeconds = 2
        #expect(TranscriptFilter.verdict("dancing all night under the city lights", report: song) == .accept)
    }

    @Test func dropsOtherSpeakers() {
        var report = VoiceGateReport(heardSeconds: 4, speechSeconds: 3.2, forwardedSeconds: 0, otherSpeakerSeconds: 3.2)
        report.speakerCheckActive = true
        #expect(TranscriptFilter.verdict("did you see the match yesterday", report: report) == .reject(.otherSpeaker))
        report.forwardedSeconds = 1.6
        #expect(TranscriptFilter.verdict("what's the weather", report: report) == .accept)
    }

    @Test func wakePhraseAndSpeakerCheckGateAlwaysOn() {
        #expect(WakePhrase.request(in: "Hey Luno, what's the weather?", speakerVerified: true) == "what's the weather")
        #expect(WakePhrase.request(in: "hey luna open notes", speakerVerified: true) == "open notes")
        #expect(WakePhrase.request(in: "Hey Luno, what's the weather?", speakerVerified: false) == nil)
        #expect(WakePhrase.request(in: "what's the weather, hey luno", speakerVerified: true) == nil)
        #expect(WakePhrase.request(in: "Hey Luno", speakerVerified: true) == nil)
    }

    @Test func watchdogKnowsWhatHeldMeans() {
        let watchdog = HeldKeysWatchdog()
        let talk = HeldKeysWatchdog.keys(for: .controlOption)
        watchdog.readModifiers = { [.maskControl, .maskAlternate] }
        #expect(watchdog.isHeld(talk))
        watchdog.readModifiers = { [.maskControl] }
        #expect(!watchdog.isHeld(talk))
        let space = HeldKeysWatchdog.keys(for: .controlOptionSpace)
        watchdog.readModifiers = { [.maskControl, .maskAlternate] }
        watchdog.isKeyDown = { _ in false }
        #expect(space.keyCode == 49 && !watchdog.isHeld(space))
        watchdog.isKeyDown = { $0 == 49 }
        #expect(watchdog.isHeld(space))
        let dictate = HeldKeysWatchdog.keys(for: ShortcutBinding(keyCode: 49, control: true, shift: true))
        #expect(dictate.modifiers == [.maskControl, .maskShift] && dictate.keyCode == 49)
    }

    @Test func watchdogEndsAPressWhoseKeyUpWasLost() async {
        let watchdog = HeldKeysWatchdog()
        watchdog.interval = .milliseconds(20)
        var held = true
        watchdog.readModifiers = { held ? [.maskControl, .maskAlternate] : [] }
        var reasons: [String] = []
        watchdog.watch(HeldKeysWatchdog.keys(for: .controlOption)) { reasons.append($0) }
        try? await Task.sleep(for: .milliseconds(120))
        #expect(reasons.isEmpty)
        held = false
        try? await Task.sleep(for: .milliseconds(120))
        #expect(reasons.count == 1)
        // And a press held far too long.
        held = true
        watchdog.maximumHold = .milliseconds(60)
        watchdog.watch(HeldKeysWatchdog.keys(for: .controlOption)) { reasons.append($0) }
        try? await Task.sleep(for: .milliseconds(200))
        #expect(reasons.count == 2 && reasons[1].contains("held longer"))
        watchdog.stop()
    }

    @Test func sensitivityMapsToAThreshold() {
        #expect(SpeakerVerifier.threshold(sensitivity: 0) < SpeakerVerifier.threshold(sensitivity: 0.5))
        #expect(SpeakerVerifier.threshold(sensitivity: 0.5) < SpeakerVerifier.threshold(sensitivity: 1))
        #expect(SpeakerVerifier.threshold(sensitivity: 4) == SpeakerVerifier.threshold(sensitivity: 1))
        #expect(abs(SpeakerVerifier.similarity([1, 0], [0.6, 0.8]) - 0.6) < 0.0001)
        #expect(SpeakerVerifier.normalised([3, 4]) == [0.6, 0.8])
    }
}
