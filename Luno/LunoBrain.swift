//
//  LunoBrain.swift
//  Luno
//
//  The "brain" is whichever language model answers the user. Luno tries
//  providers in a fixed priority order and falls through to the next one
//  only when a provider fails before it has produced any text:
//
//    1. The user's ChatGPT plan via the Codex app-server   (primary)
//    2. Claude on AWS Bedrock, through our Cloudflare Worker (backup)
//    3. Gemini free tier, through our Cloudflare Worker      (last resort)
//
//  None of those are wired up yet. Until they are, the router holds a
//  single StubBrainProvider that streams a canned reply, so the whole
//  hotkey → transcript → brain → speech pipeline can be exercised offline.
//

import Foundation

struct LunoBrainRequest {
    let userTranscript: String
    let screenCaptures: [CompanionScreenCapture]
    let conversationHistory: [(userTranscript: String, assistantResponse: String)]
    /// The language the user spoke (e.g. "hi-IN"), so the reply comes back in
    /// it even when the transcript was translated to English. nil = unknown.
    var replyLanguageCode: String? = nil
}

protocol LunoBrainProvider {
    var displayName: String { get }

    /// Streams the reply as text chunks. Providers must stream rather than
    /// return a whole reply, because speech can start on the first sentence.
    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error>
}

enum LunoBrainError: LocalizedError {
    case noProviderAvailable

    var errorDescription: String? {
        switch self {
        case .noProviderAvailable:
            return "No brain provider could answer."
        }
    }
}

@MainActor
final class LunoBrainRouter {
    private let providersInPriorityOrder: [any LunoBrainProvider]

    init(providersInPriorityOrder: [any LunoBrainProvider]) {
        self.providersInPriorityOrder = providersInPriorityOrder
    }

    var primaryProviderDisplayName: String {
        providersInPriorityOrder.first?.displayName ?? "None"
    }

    /// Streams a reply from the first provider that works. Once a provider
    /// has produced text we stay with it even if it later fails, because
    /// splicing two models' half-answers together would be worse than an error.
    func streamReply(
        for request: LunoBrainRequest,
        onTextChunk: (String) -> Void
    ) async throws -> (fullReplyText: String, answeringProviderName: String) {
        var lastProviderError: Error?

        for provider in providersInPriorityOrder {
            var accumulatedReplyText = ""
            do {
                for try await textChunk in provider.streamReply(for: request) {
                    try Task.checkCancellation()
                    accumulatedReplyText += textChunk
                    onTextChunk(textChunk)
                }
                return (accumulatedReplyText, provider.displayName)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                if !accumulatedReplyText.isEmpty {
                    throw error
                }
                print("⚠️ Brain: \(provider.displayName) failed before replying, trying the next provider: \(error.localizedDescription)")
                lastProviderError = error
            }
        }

        throw lastProviderError ?? LunoBrainError.noProviderAvailable
    }
}

/// Stand-in brain used until the real providers are connected. It echoes
/// the transcript back word by word with a short delay per word, which is
/// roughly how a real streaming model feels.
struct StubBrainProvider: LunoBrainProvider {
    let displayName = "Stub (offline)"

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        let languageNote = request.replyLanguageCode.map { " (you spoke \($0))" } ?? ""
        let cannedReplyText = "i heard you say: \(request.userTranscript)\(languageNote). my brain is still a stub, so that's all i can do for now. [POINT:none]"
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
