import Foundation

@MainActor
protocol WorkerBrainProvider: LLMProvider {
    var client: BackendClient { get }
    var route: String { get }
    var onSend: (String, LunoBrainRequest) -> Void { get }
    func body(for request: LunoBrainRequest) -> [String: Any]
    func decode(_ event: [String: Any]) throws -> (text: String, finished: Bool)
}

extension WorkerBrainProvider {
    func warmUp() async throws {
        // Authenticated ping opens the same TLS connection and refreshes the
        // user's session if needed, without starting billable generation.
        let result = await client.pingRoute(route)
        guard result.succeeded, result.providerConfigured == true else { throw BrainFailure(result.detail) }
    }

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let data = try JSONSerialization.data(withJSONObject: body(for: request))
                    for try await event in client.streamServerSentEvents(path: route, jsonBody: data, onSend: { onSend(displayName, request) }) {
                        try Task.checkCancellation()
                        guard let json = try JSONSerialization.jsonObject(with: Data(event.data.utf8)) as? [String: Any],
                              json["error"] == nil, event.eventName != "error" else { throw BrainFailure("Provider stream error") }
                        let update = try decode(json)
                        if !update.text.isEmpty { continuation.yield(update.text) }
                        if update.finished { continuation.finish(); return }
                    }
                    throw BrainFailure("Provider disconnected before the answer finished")
                } catch { continuation.finish(throwing: error) }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}

struct BedrockClaudeProvider: WorkerBrainProvider {
    let client: BackendClient
    var onSend: (String, LunoBrainRequest) -> Void = { _, _ in }
    let displayName = BrainProviderID.bedrock.rawValue
    let route = "/bedrock/chat"

    func body(for request: LunoBrainRequest) -> [String: Any] {
        var messages: [[String: Any]] = []
        for exchange in request.conversationHistory {
            messages.append(["role": "user", "content": exchange.userTranscript])
            messages.append(["role": "assistant", "content": exchange.assistantResponse])
        }
        var content: [[String: Any]] = []
        for capture in request.screenCaptures {
            content.append(["type": "text", "text": capture.label])
            content.append(["type": "image", "source": ["type": "base64", "media_type": "image/jpeg", "data": capture.imageData.base64EncodedString()]])
        }
        content.append(["type": "text", "text": request.question])
        messages.append(["role": "user", "content": content])
        var body: [String: Any] = ["system": request.instructions, "messages": messages, "max_tokens": request.maxOutputTokens, "effort": request.effort]
        if let lane = request.workerLane { body["lane"] = lane }
        LunoLog.note(LunoLog.lane, "lane", "bedrock turn · \(request.limitsSummary(model: request.workerLane == "voice" ? "voice lane" : "strongest (BEDROCK_MODEL)"))")
        return body
    }

    func decode(_ event: [String: Any]) throws -> (text: String, finished: Bool) {
        let type = event["type"] as? String
        if type == "content_block_delta", let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta" {
            return (delta["text"] as? String ?? "", false)
        }
        if type == "message_delta", let delta = event["delta"] as? [String: Any],
           let reason = delta["stop_reason"] as? String, ["max_tokens", "model_context_window_exceeded"].contains(reason) {
            throw BrainFailure("Claude reached its output limit")
        }
        return ("", type == "message_stop")
    }
}

struct GeminiProvider: WorkerBrainProvider {
    let client: BackendClient
    var onSend: (String, LunoBrainRequest) -> Void = { _, _ in }
    let displayName = BrainProviderID.gemini.rawValue
    let route = "/gemini/chat"

    func body(for request: LunoBrainRequest) -> [String: Any] {
        var contents: [[String: Any]] = []
        for exchange in request.conversationHistory {
            contents.append(["role": "user", "parts": [["text": exchange.userTranscript]]])
            contents.append(["role": "model", "parts": [["text": exchange.assistantResponse]]])
        }
        var parts: [[String: Any]] = []
        for capture in request.screenCaptures {
            parts.append(["text": capture.label])
            parts.append(["inlineData": ["mimeType": "image/jpeg", "data": capture.imageData.base64EncodedString()]])
        }
        parts.append(["text": request.question])
        contents.append(["role": "user", "parts": parts])
        return ["systemInstruction": ["parts": [["text": request.instructions]]], "contents": contents,
                "generationConfig": ["maxOutputTokens": request.maxOutputTokens, "thinkingConfig": ["thinkingLevel": request.wantsStrongestModel ? "MEDIUM" : "LOW"]]]
    }

    func decode(_ event: [String: Any]) throws -> (text: String, finished: Bool) {
        if (event["promptFeedback"] as? [String: Any])?["blockReason"] != nil { throw BrainFailure("Gemini declined the request") }
        guard let candidate = (event["candidates"] as? [[String: Any]])?.first else { return ("", false) }
        let reason = candidate["finishReason"] as? String
        if let reason, reason != "STOP" { throw BrainFailure("Gemini stopped before completing the answer") }
        let content = candidate["content"] as? [String: Any]
        let parts = content?["parts"] as? [[String: Any]] ?? []
        return (parts.filter { $0["thought"] as? Bool != true }.compactMap { $0["text"] as? String }.joined(), reason == "STOP")
    }
}
