//
//  LunoTests.swift
//  LunoTests
//

import Foundation
import Testing
@testable import Luno

@MainActor
struct LunoTests {

    @Test func firstPermissionRequestUsesSystemPromptOnly() async throws {
        let presentationDestination = WindowPositionManager.permissionRequestPresentationDestination(
            hasPermissionNow: false,
            hasAttemptedSystemPrompt: false
        )

        #expect(presentationDestination == .systemPrompt)
    }

    @Test func repeatedPermissionRequestOpensSystemSettings() async throws {
        let presentationDestination = WindowPositionManager.permissionRequestPresentationDestination(
            hasPermissionNow: false,
            hasAttemptedSystemPrompt: true
        )

        #expect(presentationDestination == .systemSettings)
    }

    @Test func knownGrantedScreenRecordingPermissionSkipsTheGate() async throws {
        let shouldTreatPermissionAsGranted = WindowPositionManager.shouldTreatScreenRecordingPermissionAsGrantedForSessionLaunch(
            hasScreenRecordingPermissionNow: false,
            hasPreviouslyConfirmedScreenRecordingPermission: true
        )

        #expect(shouldTreatPermissionAsGranted)
    }

    // MARK: - Point tag parsing

    @Test func pointTagWithScreenNumberIsParsedAndStrippedFromSpeech() {
        let parseResult = CompanionManager.parsePointingCoordinates(
            from: "that's on your other monitor. [POINT:400,300:terminal:screen2]"
        )

        #expect(parseResult.spokenText == "that's on your other monitor.")
        #expect(parseResult.coordinate == CGPoint(x: 400, y: 300))
        #expect(parseResult.elementLabel == "terminal")
        #expect(parseResult.screenNumber == 2)
    }

    @Test func pointNoneTagMeansNoPointing() {
        let parseResult = CompanionManager.parsePointingCoordinates(from: "html is the skeleton of a page. [POINT:none]")

        #expect(parseResult.spokenText == "html is the skeleton of a page.")
        #expect(parseResult.coordinate == nil)
    }

    // MARK: - Brain fallback order

    @Test func routerFallsThroughToNextProviderWhenFirstFailsBeforeReplying() async throws {
        let brainRouter = LunoBrainRouter(providersInPriorityOrder: [
            AlwaysFailingBrainProvider(),
            StubBrainProvider(),
        ])
        let brainRequest = LunoBrainRequest(userTranscript: "hello", screenCaptures: [], conversationHistory: [])

        let (fullReplyText, answeringProviderName) = try await brainRouter.streamReply(for: brainRequest, onTextChunk: { _ in })

        #expect(answeringProviderName == StubBrainProvider().displayName)
        #expect(fullReplyText.contains("hello"))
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
private struct AlwaysFailingBrainProvider: LunoBrainProvider {
    let displayName = "Always fails"

    func streamReply(for request: LunoBrainRequest) -> AsyncThrowingStream<String, Error> {
        AsyncThrowingStream { continuation in
            continuation.finish(throwing: URLError(.notConnectedToInternet))
        }
    }
}
