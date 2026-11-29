import CoreGraphics
import Foundation
import Testing
@testable import Luno

@MainActor
struct BrainTests {
    // MARK: - Point tag parsing

    @Test func everyTokenBoundaryPreservesTargetAndSpeech() throws {
        let reply = "[POINT:400,300:Export:screen2] Tap Export."
        for boundary in reply.indices {
            var parser = PointingStreamParser()
            let left = try parser.append(String(reply[..<boundary]))
            let right = try parser.append(String(reply[boundary...]))
            #expect([left.point, right.point].compactMap { $0 } == [ScreenPoint(x: 400, y: 300, label: "Export", screenNumber: 2)])
            #expect(left.speech + right.speech == " Tap Export.")
        }
    }

    @Test func completedHeaderTriggersPointBeforeAnySpeech() throws {
        var parser = PointingStreamParser()
        let header = try parser.append("  [POINT:6,7:Share:screen1]")
        #expect(header.point?.label == "Share")
        #expect(header.speech.isEmpty)
        #expect(try parser.append(" Open Share.").point == nil)
    }

    @Test func pointNoneIsSilent() throws {
        var parser = PointingStreamParser()
        #expect(try parser.append("[PO").speech.isEmpty)
        let update = try parser.append("INT:none] Hello.")
        #expect(update.point == nil)
        #expect(update.speech == " Hello.")
    }

    @Test(arguments: ["[POINT:-2,1:A:screen1]", "[POINT:1,2::screen1]", "[POINT:1,2:A:screen0]", "answer first", "[POINT:" + String(repeating: "a", count: 260)])
    func rejectsMalformedHeaders(_ input: String) {
        var parser = PointingStreamParser()
        #expect(throws: BrainFailure.self) { try parser.append(input) }
    }

    // MARK: - Brain fallback order

    @Test func routerFallsThroughToNextProviderWhenFirstFailsBeforeReplying() async throws {
        let brainRouter = LunoBrainRouter(providersInPriorityOrder: [
            AlwaysFailingBrainProvider(),
            TestVoiceProvider(),
        ])
        let brainRequest = LunoBrainRequest(userTranscript: "hello", screenCaptures: [], conversationHistory: [])

        let (fullReplyText, answeringProviderName) = try await brainRouter.streamReply(for: brainRequest, onTextChunk: { _ in })

        #expect(answeringProviderName == TestVoiceProvider().displayName)
        #expect(fullReplyText.contains("hello"))
    }

    private func workerClient(host: String) -> BackendClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [BrainResponseFixture.self]
        let client = BackendClient(baseURL: URL(string: "https://\(host).invalid"), configuration: config)
        client.accessTokenProvider = { forceRefresh in forceRefresh ? "refreshed" : "initial" }
        return client
    }

    @Test func streamedRequestRefreshesOnceAndReadsBedrockText() async throws {
        let client = workerClient(host: "refresh")
        var dispatched: [String] = []
        let router = LunoBrainRouter(providersInPriorityOrder: [BedrockClaudeProvider(client: client, onSend: { provider, request in
            dispatched.append(provider + " " + request.question)
        })])
        let answer = try await router.streamReply(for: .init(userTranscript: "hello", screenCaptures: [], conversationHistory: [])) { _ in }
        #expect(answer.fullReplyText == "Use Share.")
        #expect(dispatched == Array(repeating: "Claude on Bedrock hello", count: 2))
    }

    @Test(arguments: ["quota", "partial", "truncated", "output-limit"])
    func retriesStreamThroughGeminiAfterBedrockFailure(_ failure: String) async throws {
        let client = workerClient(host: failure)
        let router = LunoBrainRouter(providersInPriorityOrder: [BedrockClaudeProvider(client: client), GeminiProvider(client: client)])
        var resets = 0
        var speech = ""
        var tokens = 0
        let answer = try await router.streamReply(for: .init(userTranscript: "export?", screenCaptures: [], conversationHistory: []),
            onFirstToken: { _ in tokens += 1 }, onRestart: { resets += 1; speech = "" }, onTextChunk: { speech += $0 })
        #expect(answer.answeringProviderName == "Gemini")
        #expect(answer.fullReplyText == "Open Share." && !speech.contains("discard"))
        #expect(resets == (failure == "quota" ? 0 : 1))
        #expect(tokens == 1)
    }

    @Test func providersSendLabeledImagesAndQuestion() throws {
        let client = workerClient(host: "images")
        let screen = CompanionScreenCapture(protectedImage: try privacyFixtureImage(), label: "screen2 · 1280×720 pixels", isCursorScreen: false,
            displayWidthInPoints: 1920, displayHeightInPoints: 1080, displayFrame: .zero, screenshotWidthInPixels: 1280, screenshotHeightInPixels: 720)
        let request = LunoBrainRequest(userTranscript: "export?", screenCaptures: [screen], conversationHistory: [("Hi","Hello.")], replyLanguageCode: "hi-IN")
        let claude = BedrockClaudeProvider(client: client).body(for: request)
        let gemini = GeminiProvider(client: client).body(for: request)
        for payload in [claude, gemini] {
            let json = String(decoding: try JSONSerialization.data(withJSONObject: payload, options: .withoutEscapingSlashes), as: UTF8.self)
            for field in ["screen2", screen.imageData.base64EncodedString().prefix(8).description, "hi-IN", "export?", "Hello."] { #expect(json.contains(field)) }
        }
    }

    @Test func cancellingVoiceStopsRouting() async throws {
        let (started, signal) = AsyncStream<Void>.makeStream()
        let router = LunoBrainRouter(providersInPriorityOrder: [PendingVoiceProvider(), TestVoiceProvider()])
        let pending = Task {
            try await router.streamReply(for: .init(userTranscript: "hello", screenCaptures: [], conversationHistory: [])) { _ in
                signal.yield(())
            }
        }
        var iterator = started.makeAsyncIterator()
        _ = await iterator.next()
        pending.cancel()
        await #expect(throws: CancellationError.self) { _ = try await pending.value }
        signal.finish()
    }

    @Test func agentLaneIsReserved() async {
        let router = LunoBrainRouter(providersInPriorityOrder: [TestVoiceProvider()])
        await #expect(throws: BrainFailure.self) {
            _ = try await router.streamReply(for: .init(userTranscript: "hello", screenCaptures: [], conversationHistory: []), lane: .agent) { _ in }
        }
    }

    @Test func routerThrowsWhenEveryProviderFails() async {
        let brainRouter = LunoBrainRouter(providersInPriorityOrder: [AlwaysFailingBrainProvider()])
        let brainRequest = LunoBrainRequest(userTranscript: "hello", screenCaptures: [], conversationHistory: [])

        await #expect(throws: (any Error).self) {
            _ = try await brainRouter.streamReply(for: brainRequest, onTextChunk: { _ in })
        }
    }
}

/// A brain provider that fails immediately, before producing any text.
@MainActor
private struct AlwaysFailingBrainProvider: LLMProvider {
    let displayName = "Always fails"

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: URLError(.notConnectedToInternet))
        }
    }
}


private struct TestVoiceProvider: LLMProvider {
    let displayName = "Test voice"
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { stream in
            stream.yield("[POINT:none] " + request.userTranscript)
            stream.finish()
        }
    }
}


// Exercise the production HTTP request, 401 retry and SSE decoder without cloud accounts.
nonisolated private final class BrainResponseFixture: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { request.url?.host?.hasSuffix(".invalid") == true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        var status = 200
        var body = ""
        if url.path == "/gemini/chat" {
            body = #"data: {"candidates":[{"content":{"parts":[{"thought":true,"text":"hidden"},{"text":"[POINT:none] Open Share."}]},"finishReason":"STOP"}]}"# + "\n\n"
        } else if url.host == "quota.invalid" {
            status = 429
        } else if url.host == "refresh.invalid" && request.value(forHTTPHeaderField: "Authorization") != "Bearer refreshed" {
            status = 401
        } else {
            let text = url.host == "refresh.invalid" ? "Use Share." : "discard me"
            body = "event: content_block_delta\r\ndata: {\"type\":\"content_block_delta\",\r\ndata: \"delta\":{\"type\":\"text_delta\",\"text\":\"[POINT:none] \(text)\"}}\r\n\r\n"
            if url.host == "partial.invalid" { body += "event: error\ndata: {\"error\":{}}\n\n" }
            if url.host == "output-limit.invalid" { body += "data: {\"type\":\"message_delta\",\"delta\":{\"stop_reason\":\"max_tokens\"}}\n\ndata: {\"type\":\"message_stop\"}\n\n" }
            if url.host == "refresh.invalid" { body += "data: {\"type\":\"message_stop\"}\n\n" }
        }
        let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type":"text/event-stream"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

private struct PendingVoiceProvider: LLMProvider {
    let displayName = "Pending voice"
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { $0.yield("[POINT:none] Here") }
    }
}
