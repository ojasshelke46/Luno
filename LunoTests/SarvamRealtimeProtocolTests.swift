//
//  SarvamRealtimeProtocolTests.swift
//  LunoTests
//
//  The Sarvam realtime protocol logic, independent of networking.
//

import Foundation
import Testing
@testable import Luno

struct SarvamRealtimeProtocolTests {

    private func event(_ json: String) -> SarvamRealtimeServerEvent? {
        SarvamRealtimeServerEvent.decode(Data(json.utf8))
    }

    // MARK: Decoding

    @Test func decodesPartialTranscriptWithLanguage() {
        let decoded = event(#"{"event":"transcript.partial","utterance_idx":0,"text":"Settings में जाके","language":"hi-IN"}"#)
        #expect(decoded == .partialTranscript(utteranceIndex: 0, text: "Settings में जाके", languageCode: "hi-IN"))
    }

    @Test func decodesFinalTranscriptWithStringIndex() {
        let decoded = event(#"{"event":"transcript.final","utterance_idx":"2","text":"dark mode on करो"}"#)
        #expect(decoded == .finalTranscript(utteranceIndex: 2, text: "dark mode on करो", languageCode: nil))
    }

    @Test func decodesFatalError() {
        let decoded = event(#"{"event":"error","code":"invalid_subscription_key","is_fatal":true,"message":"bad key","status_code":401}"#)
        #expect(decoded == .error(code: "invalid_subscription_key", message: "bad key", isFatal: true))
    }

    @Test func decodesSessionBeginAndUnknownEvents() {
        #expect(event(#"{"event":"session.begin","request_id":"r1","config":{}}"#) == .sessionBegan)
        #expect(event(#"{"event":"something.new"}"#) == .unrecognized(eventName: "something.new"))
        #expect(event("not json") == nil)
    }

    // MARK: Client messages

    @Test func audioMessageCarriesBase64PCM() throws {
        let pcm16AudioData = Data([0x01, 0x02, 0xFF, 0x7F])
        let messageText = SarvamRealtimeClientMessage.audioInput(pcm16AudioData: pcm16AudioData)
        let messageObject = try #require(try JSONSerialization.jsonObject(with: Data(messageText.utf8)) as? [String: String])
        #expect(messageObject["event"] == "audio_input")
        #expect(Data(base64Encoded: messageObject["audio"] ?? "") == pcm16AudioData)
    }

    @Test func connectionParametersMatchPushToTalkSetup() {
        let queryItems = Dictionary(uniqueKeysWithValues: SarvamRealtimeConnectionParameters.queryItems(for: .translate).map { ($0.name, $0.value ?? "") })
        #expect(queryItems["mode"] == "translate")
        #expect(queryItems["language_code"] == "auto")
        #expect(queryItems["endpointing"] == "manual")
        #expect(queryItems["encoding"] == "linear16")
        #expect(queryItems["sample_rate"] == "16000")
    }

    // MARK: Assembly

    @Test func partialsUpdateThenFinalIsDeliveredAfterKeyUp() {
        var assembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: -1)
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 0, text: "Settings में", languageCode: "hi-IN")) == .textUpdated("Settings में"))
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 0, text: "Settings में जाके dark mode", languageCode: "hi-IN")) == .textUpdated("Settings में जाके dark mode"))
        assembler.requestFinal()
        #expect(assembler.ingest(.finalTranscript(utteranceIndex: 0, text: "Settings में जाके dark mode on करो", languageCode: "hi-IN")) == .finalTextReady("Settings में जाके dark mode on करो"))
        #expect(assembler.detectedLanguageCode == "hi-IN")
    }

    @Test func earlierFinalsArePrefixedToTheDeliveredText() {
        var assembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: -1)
        #expect(assembler.ingest(.finalTranscript(utteranceIndex: 0, text: "open settings", languageCode: nil)) == .textUpdated("open settings"))
        _ = assembler.ingest(.partialTranscript(utteranceIndex: 1, text: "turn on", languageCode: nil))
        #expect(assembler.assembledText == "open settings turn on")
        assembler.requestFinal()
        #expect(assembler.ingest(.finalTranscript(utteranceIndex: 1, text: "turn on dark mode", languageCode: nil)) == .finalTextReady("open settings turn on dark mode"))
    }

    @Test func eventsFromAnEarlierPressAreIgnored() {
        var assembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: 3)
        #expect(assembler.ingest(.finalTranscript(utteranceIndex: 3, text: "previous press", languageCode: nil)) == .ignored)
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 4, text: "this press", languageCode: nil)) == .textUpdated("this press"))
    }

    @Test func nothingIsAcceptedAfterTheFinalIsDelivered() {
        var assembler = SarvamTranscriptAssembler(ignoreUtterancesUpToIndex: -1)
        assembler.requestFinal()
        _ = assembler.ingest(.finalTranscript(utteranceIndex: 0, text: "done", languageCode: nil))
        #expect(assembler.ingest(.partialTranscript(utteranceIndex: 1, text: "late", languageCode: nil)) == .ignored)
    }

    // MARK: Backoff

    @Test func backoffGrowsExponentiallyWithJitterAndCaps() {
        func isClose(_ actual: Double, _ expected: Double) -> Bool { abs(actual - expected) < 1e-9 }
        #expect(isClose(SarvamReconnectBackoff.delaySeconds(forAttempt: 0, randomUnit: 0), 0.4))
        #expect(isClose(SarvamReconnectBackoff.delaySeconds(forAttempt: 0, randomUnit: 1), 0.6))
        #expect(isClose(SarvamReconnectBackoff.delaySeconds(forAttempt: 3, randomUnit: 0.5), 4.0))
        let cappedDelay = SarvamReconnectBackoff.delaySeconds(forAttempt: 20, randomUnit: 0.5)
        #expect(isClose(cappedDelay, SarvamReconnectBackoff.maximumDelaySeconds))
    }
}
