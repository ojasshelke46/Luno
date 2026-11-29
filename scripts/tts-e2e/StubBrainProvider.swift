import Foundation

/// Deterministic token stream for measuring the speech pipeline in isolation.
struct StubBrainProvider: LLMProvider {
    let displayName = "Stub (offline)"

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        let languageNote = request.replyLanguageCode.map { " (you spoke \($0))" } ?? ""
        let cannedReplyText = "[POINT:none] i heard you say: \(request.userTranscript)\(languageNote). my brain is still a stub, so that's all i can do for now."
        let cannedReplyWords = cannedReplyText.split(separator: " ").map(String.init)

        return AsyncThrowingStream { continuation in
            let streamingTask = Task {
                do {
                    for (wordIndex, word) in cannedReplyWords.enumerated() {
                        try await Task.sleep(for: .milliseconds(30))
                        continuation.yield(wordIndex == 0 ? word : " " + word)
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                streamingTask.cancel()
            }
        }
    }
}
