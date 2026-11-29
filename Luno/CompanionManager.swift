//
//  CompanionManager.swift
//  Luno
//
//  Central state manager for the companion voice mode. Owns the push-to-talk
//  pipeline (dictation manager + global shortcut monitor + overlay) and
//  exposes observable voice state for the panel UI.
//
//  The question shortcut captures and shields displays while the user speaks.
//  The dictation shortcut sends the final transcript to the focused editor.
//  Every stage is timed by a LunoTurnTimer.
//

import AVFoundation
import Combine
import Foundation
import ScreenCaptureKit
import SwiftUI

enum CompanionVoiceState {
    case idle
    case listening
    case processing
    case responding
}

@MainActor
final class CompanionManager: ObservableObject {
    @Published private(set) var voiceState: CompanionVoiceState = .idle
    @Published private(set) var lastTranscript: String?
    @Published private(set) var currentAudioPowerLevel: CGFloat = 0
    @Published private(set) var hasAccessibilityPermission = false
    @Published private(set) var hasScreenRecordingPermission = false
    @Published private(set) var hasMicrophonePermission = false
    @Published private(set) var hasScreenContentPermission = false

    /// Screen location (global AppKit coords) of a detected UI element the
    /// buddy should fly to and point at. Parsed from the brain's response;
    /// observed by BlueCursorView to trigger the flight animation.
    @Published var detectedElementScreenLocation: CGPoint?
    /// The display frame (global AppKit coords) of the screen the detected
    /// element is on, so BlueCursorView knows which screen overlay should animate.
    @Published var detectedElementDisplayFrame: CGRect?
    /// Custom speech bubble text for the pointing animation. When set,
    /// BlueCursorView uses this instead of a random pointer phrase.
    @Published var detectedElementBubbleText: String?

    // MARK: - Onboarding Prompt Bubble

    /// Text streamed character-by-character next to the cursor after the
    /// welcome message, telling the user how to start talking.
    @Published var onboardingPromptText: String = ""
    @Published var onboardingPromptOpacity: Double = 0.0
    @Published var showOnboardingPrompt: Bool = false

    let globalPushToTalkShortcutMonitor = GlobalPushToTalkShortcutMonitor()
    let overlayWindowManager = OverlayWindowManager()
    let screenDrawings = ScreenDrawingController()
    let responseCards = ResponseCardController()
    let sentRequests: SentRequestLog
    private let dictationHotkey = DictationHotkey()
    @Published var cleanupDictation = UserDefaults.standard.bool(forKey: "cleanupDictation") {
        didSet { UserDefaults.standard.set(cleanupDictation, forKey: "cleanupDictation") }
    }
    @Published private(set) var dictationMessage = ""
    private var activeShortcutIsDictation: Bool?
    private var pasteQueue: Task<Void, Never>?
    private var insertionGeneration = UUID()

    /// Every network call goes through this client to Luno's Worker.
    let backendClient: BackendClient
    /// Google sign-in and the Keychain-stored session; supplies tokens to `backendClient`.
    let authManager: AuthManager
    /// Sarvam realtime STT with automatic Apple Speech fallback.
    let speechTranscriptionProvider: FallbackTranscriptionProvider
    let buddyDictationManager: BuddyDictationManager

    /// Which listening engine is active and why; drives the indicators.
    var listeningStatus: ListeningStatus { speechTranscriptionProvider.listeningStatus }

    // MARK: - Live transcript

    /// What the user is saying, updated with every partial transcript while
    /// the hotkey is held, then the final text. Shown in the cursor bubble.
    @Published private(set) var liveTranscriptText = ""
    /// True while the Apple Speech fallback is listening instead of Sarvam.
    @Published private(set) var isUsingSpeechFallback = false
    /// One-line description of the listening engine for the panel.
    @Published private(set) var listeningEngineDescription = ""

    /// As spoken (codemix) or translated to English for the brain.
    @Published private(set) var speechInputMode: SpeechInputMode = .savedPreference
    /// The language the user last spoke (from Sarvam), so replies can use it.
    private(set) var lastSpokenLanguageCode: String?
    private var hasMarkedFirstPartialForCurrentTurn = false

    @Published private(set) var voiceSettings = SarvamVoiceSettings.saved
    private let speechOutput: LunoSpeechOutput

    func setVoiceSettings(_ settings: SarvamVoiceSettings) {
        settings.save()
        voiceSettings = settings
        speechOutput.sarvam.voiceSettingsDidChange(settings)
    }

    init(codexProvider: CodexProvider = CodexProvider(), sentRequests: SentRequestLog = SentRequestLog()) {
        self.sentRequests = sentRequests
        self.codexProvider = codexProvider
        codexProvider.onSend = sentRequests.record
        let backendClient = BackendClient()
        let authManager = AuthManager(backendClient: backendClient)
        let speechTranscriptionProvider = FallbackTranscriptionProvider(
            primaryProvider: SarvamRealtimeTranscriptionProvider(backendClient: backendClient, authManager: authManager)
        )
        let player = SarvamTTSPlayer(backendClient: backendClient, audioOutput: AVAudioEngineSpeechAudioOutput())
        player.canAuthenticate = { [weak authManager] in
            if case .signedIn = authManager?.state { return true }
            return false
        }
        self.speechOutput = LunoSpeechOutput(sarvam: player)
        self.backendClient = backendClient
        self.authManager = authManager
        self.speechTranscriptionProvider = speechTranscriptionProvider
        self.buddyDictationManager = BuddyDictationManager(transcriptionProvider: speechTranscriptionProvider)
        dictationHotkey.changed = { [weak self] pressed in
            self?.handleShortcutTransition(pressed ? .pressed : .released, dictating: true)
        }
        globalPushToTalkShortcutMonitor.onToggleInk = { [weak self] in self?.screenDrawings.toggleInk() }
        globalPushToTalkShortcutMonitor.onEscape = { [weak self] in self?.screenDrawings.clear() }
        player.onConnectionStateChange = { [weak self] _ in self?.objectWillChange.send() }
    }

    func setSpeechInputMode(_ newSpeechInputMode: SpeechInputMode) {
        guard newSpeechInputMode != speechInputMode else { return }
        speechInputMode = newSpeechInputMode
        UserDefaults.standard.set(newSpeechInputMode.rawValue, forKey: SpeechInputMode.userDefaultsKey)
        speechTranscriptionProvider.speechInputModeDidChange()
    }

    let codexProvider: CodexProvider
    @Published private(set) var providerOrder = BrainProviderID.savedOrder
    private lazy var brainRouter = LunoBrainRouter(providersInPriorityOrder: orderedProviders)
    private var orderedProviders: [any LLMProvider] {
        providerOrder.map { provider in
            switch provider {
            case .codex: return codexProvider
            case .bedrock: return BedrockClaudeProvider(client: backendClient, onSend: sentRequests.record)
            case .gemini: return GeminiProvider(client: backendClient, onSend: sentRequests.record)
            }
        }
    }

    func moveProvider(_ provider: BrainProviderID, by offset: Int) {
        guard let index = providerOrder.firstIndex(of: provider), providerOrder.indices.contains(index + offset) else { return }
        providerOrder.swapAt(index, index + offset)
        UserDefaults.standard.set(providerOrder.map(\.rawValue), forKey: "brainProviderOrder")
        brainRouter.providersInPriorityOrder = orderedProviders
    }

    private var captureTask: Task<[CompanionScreenCapture], Error>?
    private var brainWarmUpTask: Task<Void, Never>?
    var brainProviderDisplayName: String { providerOrder[0].rawValue }

    var speechOutputDisplayName: String { speechOutput.displayName }

    /// Conversation history so the brain remembers prior exchanges within a session.
    private var conversationHistory: [(userTranscript: String, assistantResponse: String)] = []

    /// The currently running AI response task, if any. Cancelled when the user
    /// speaks again so a new response can begin immediately.
    private var currentResponseTask: Task<Void, Never>?

    /// Times the stages of the current push-to-talk turn. A new timer starts
    /// every time the hotkey goes down.
    private var currentTurnTimer: LunoTurnTimer?

    private var shortcutTransitionCancellable: AnyCancellable?
    private var listeningStatusCancellable: AnyCancellable?
    private var authStateCancellable: AnyCancellable?
    private var voiceStateCancellable: AnyCancellable?
    private var audioPowerCancellable: AnyCancellable?
    private var accessibilityCheckTimer: Timer?
    private var pendingKeyboardShortcutStartTask: Task<Void, Never>?
    /// Scheduled hide for transient cursor mode — cancelled if the user
    /// speaks again before the delay elapses.
    private var transientHideTask: Task<Void, Never>?

    /// True when all required permissions are granted. Used by the panel to
    /// show a single "all good" state.
    var allPermissionsGranted: Bool {
        hasAccessibilityPermission && hasScreenRecordingPermission && hasMicrophonePermission && hasScreenContentPermission
    }

    /// Whether the cursor overlay is currently visible on screen.
    /// Used by the panel to show accurate status text ("Active" vs "Ready").
    @Published private(set) var isOverlayVisible: Bool = false

    /// User preference for whether the Luno cursor should always be shown.
    /// When off, the overlay appears only for the duration of a hotkey turn.
    /// Persisted to UserDefaults so the choice survives app restarts.
    @Published var isLunoCursorEnabled: Bool = UserDefaults.standard.object(forKey: "isLunoCursorEnabled") == nil
        ? true
        : UserDefaults.standard.bool(forKey: "isLunoCursorEnabled")

    func setLunoCursorEnabled(_ enabled: Bool) {
        isLunoCursorEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "isLunoCursorEnabled")
        transientHideTask?.cancel()
        transientHideTask = nil

        if enabled {
            overlayWindowManager.hasShownOverlayBefore = true
            overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
            isOverlayVisible = true
        } else {
            overlayWindowManager.hideOverlay()
            isOverlayVisible = false
        }
    }

    /// Whether the user has completed onboarding at least once. Persisted
    /// to UserDefaults so the Start button only appears on first launch.
    var hasCompletedOnboarding: Bool {
        get { UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") }
        set { UserDefaults.standard.set(newValue, forKey: "hasCompletedOnboarding") }
    }

    func start() {
        refreshAllPermissions()
        print("🔑 Luno start — accessibility: \(hasAccessibilityPermission), screen: \(hasScreenRecordingPermission), mic: \(hasMicrophonePermission), screenContent: \(hasScreenContentPermission), onboarded: \(hasCompletedOnboarding)")
        print("🧠 Brain: \(brainProviderDisplayName) · 🔊 Voice: \(speechOutputDisplayName) · 🎙️ Listening: \(buddyDictationManager.transcriptionProviderDisplayName)")
        // Open the TLS connection to the Worker now, so the first real request is fast.
        backendClient.warmUpConnection()
        bindListeningStatus()
        bindAuthStateToSpeechWarmUp()
        startPermissionPolling()
        bindVoiceStateObservation()
        bindAudioPowerLevel()
        bindShortcutTransitions()

        // If the user already completed onboarding AND all permissions are
        // still granted, show the cursor overlay immediately. If permissions
        // were revoked (e.g. signing change), don't show the cursor — the
        // panel will show the permissions UI instead.
        if hasCompletedOnboarding && allPermissionsGranted && isLunoCursorEnabled {
            overlayWindowManager.hasShownOverlayBefore = true
            overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
            isOverlayVisible = true
        }
    }

    /// Starts onboarding from the panel's Start button — dismisses the panel
    /// and shows the overlay so the welcome animation plays.
    func triggerOnboarding() {
        NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)

        // Mark onboarding as completed so the Start button won't appear
        // again on future launches — the cursor will auto-show instead
        hasCompletedOnboarding = true

        // Show the overlay for the first time — isFirstAppearance triggers
        // the welcome animation
        overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
        isOverlayVisible = true
    }

    /// Replays the welcome animation from the panel footer link.
    func replayOnboarding() {
        NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
        // Tear down any existing overlays and recreate with isFirstAppearance = true
        overlayWindowManager.hasShownOverlayBefore = false
        overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
        isOverlayVisible = true
    }

    func clearDetectedElementLocation() {
        detectedElementScreenLocation = nil
        detectedElementDisplayFrame = nil
        detectedElementBubbleText = nil
    }

    func stop() {
        dictationHotkey.stop()
        insertionGeneration = UUID()
        pasteQueue?.cancel()
        activeShortcutIsDictation = nil
        globalPushToTalkShortcutMonitor.stop()
        screenDrawings.clear()
        responseCards.closeAll()
        captureTask?.cancel()
        captureTask = nil
        brainWarmUpTask?.cancel()
        codexProvider.close()
        buddyDictationManager.cancelCurrentDictation()
        overlayWindowManager.hideOverlay()
        transientHideTask?.cancel()
        speechOutput.stopSpeaking()
        authStateCancellable?.cancel()
        speechOutput.sarvam.disconnect()

        currentResponseTask?.cancel()
        currentResponseTask = nil
        shortcutTransitionCancellable?.cancel()
        voiceStateCancellable?.cancel()
        audioPowerCancellable?.cancel()
        accessibilityCheckTimer?.invalidate()
        accessibilityCheckTimer = nil
    }

    func refreshAllPermissions() {
        let previouslyHadAccessibility = hasAccessibilityPermission
        let previouslyHadScreenRecording = hasScreenRecordingPermission
        let previouslyHadMicrophone = hasMicrophonePermission

        let currentlyHasAccessibility = WindowPositionManager.hasAccessibilityPermission()
        hasAccessibilityPermission = currentlyHasAccessibility

        if currentlyHasAccessibility {
            globalPushToTalkShortcutMonitor.start()
            if !dictationHotkey.start() { dictationMessage = "Control + Shift + Space is in use by another app." }
        } else {
            globalPushToTalkShortcutMonitor.stop()
            dictationHotkey.stop()
            if let dictating = activeShortcutIsDictation { handleShortcutTransition(.released, dictating: dictating) }
        }

        hasScreenRecordingPermission = WindowPositionManager.hasScreenRecordingPermission()

        let micAuthStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        hasMicrophonePermission = micAuthStatus == .authorized

        if previouslyHadAccessibility != hasAccessibilityPermission
            || previouslyHadScreenRecording != hasScreenRecordingPermission
            || previouslyHadMicrophone != hasMicrophonePermission {
            print("🔑 Permissions — accessibility: \(hasAccessibilityPermission), screen: \(hasScreenRecordingPermission), mic: \(hasMicrophonePermission), screenContent: \(hasScreenContentPermission)")
        }

        // Screen content permission is persisted — once the user has approved the
        // SCShareableContent picker, we don't need to re-check it.
        if !hasScreenContentPermission {
            hasScreenContentPermission = UserDefaults.standard.bool(forKey: "hasScreenContentPermission")
        }
    }

    /// Triggers the macOS screen content picker by performing a dummy
    /// screenshot capture. Once the user approves, we persist the grant
    /// so they're never asked again during onboarding.
    @Published private(set) var isRequestingScreenContent = false

    func requestScreenContentPermission() {
        guard !isRequestingScreenContent else { return }
        isRequestingScreenContent = true
        Task {
            do {
                let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
                guard let display = content.displays.first else {
                    isRequestingScreenContent = false
                    return
                }
                let filter = SCContentFilter(display: display, excludingWindows: [])
                let config = SCStreamConfiguration()
                config.width = 320
                config.height = 240
                let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
                // Verify the capture actually returned real content — a 0x0 or
                // fully-empty image means the user denied the prompt.
                let didCapture = image.width > 0 && image.height > 0
                print("🔑 Screen content capture result — width: \(image.width), height: \(image.height), didCapture: \(didCapture)")
                isRequestingScreenContent = false
                guard didCapture else { return }
                hasScreenContentPermission = true
                UserDefaults.standard.set(true, forKey: "hasScreenContentPermission")

                // If onboarding was already completed, show the cursor overlay now
                if hasCompletedOnboarding && allPermissionsGranted && !isOverlayVisible && isLunoCursorEnabled {
                    overlayWindowManager.hasShownOverlayBefore = true
                    overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
                    isOverlayVisible = true
                }
            } catch {
                print("⚠️ Screen content permission request failed: \(error)")
                isRequestingScreenContent = false
            }
        }
    }

    // MARK: - Private

    /// Polls all permissions frequently so the UI updates live after the
    /// user grants them in System Settings. Screen Recording is the exception —
    /// macOS requires an app restart for that one to take effect.
    private func startPermissionPolling() {
        accessibilityCheckTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.refreshAllPermissions()
            }
        }
    }

    private func bindAudioPowerLevel() {
        audioPowerCancellable = buddyDictationManager.$currentAudioPowerLevel
            .receive(on: DispatchQueue.main)
            .sink { [weak self] powerLevel in
                self?.currentAudioPowerLevel = powerLevel
            }
    }

    private func bindVoiceStateObservation() {
        voiceStateCancellable = buddyDictationManager.$isRecordingFromKeyboardShortcut
            .combineLatest(
                buddyDictationManager.$isFinalizingTranscript,
                buddyDictationManager.$isPreparingToRecord
            )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRecording, isFinalizing, isPreparing in
                guard let self else { return }
                // Don't override .responding — the AI response pipeline
                // manages that state directly until streaming finishes.
                guard self.voiceState != .responding else { return }

                if isFinalizing {
                    self.voiceState = .processing
                } else if isRecording {
                    if self.voiceState != .listening {
                        self.currentTurnTimer?.mark(.recordingStarted)
                    }
                    self.voiceState = .listening
                } else if isPreparing {
                    self.voiceState = .processing
                } else {
                    self.voiceState = .idle
                    // If the user pressed and released the hotkey without
                    // saying anything, no response task runs — schedule the
                    // transient hide here so the overlay doesn't get stuck.
                    // Only do this when no response is in flight, otherwise
                    // the brief idle gap between recording and processing
                    // would prematurely hide the overlay.
                    if self.currentResponseTask == nil {
                        self.scheduleTransientHideIfNeeded()
                    }
                }
            }
    }

    /// Mirrors the listening engine into published properties the overlay and
    /// panel already observe.
    private func bindListeningStatus() {
        listeningStatusCancellable = listeningStatus.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.isUsingSpeechFallback = self.listeningStatus.isUsingFallback
                self.listeningEngineDescription = self.listeningStatus.summary
            }
        listeningEngineDescription = listeningStatus.summary
    }

    /// Keeps a Sarvam connection warm whenever the user is signed in, so the
    /// first press after launch or sign-in doesn't wait for a handshake.
    private func bindAuthStateToSpeechWarmUp() {
        authStateCancellable = authManager.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] authState in
                if case .signedIn = authState {
                    self?.speechTranscriptionProvider.warmUpPrimary()
                    self?.speechOutput.sarvam.warmUp()
                } else {
                    self?.speechOutput.sarvam.disconnect()
                }
            }
    }

    private func handleLiveTranscriptUpdate(_ transcriptText: String) {
        let trimmedTranscriptText = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedTranscriptText.isEmpty && !hasMarkedFirstPartialForCurrentTurn {
            hasMarkedFirstPartialForCurrentTurn = true
            currentTurnTimer?.mark(.firstPartial, detail: listeningStatus.activeEngine.displayName)
        }
        liveTranscriptText = trimmedTranscriptText
    }

    private func bindShortcutTransitions() {
        shortcutTransitionCancellable = globalPushToTalkShortcutMonitor
            .shortcutTransitionPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] transition in
                self?.handleShortcutTransition(transition)
            }
    }

    private func handleShortcutTransition(_ transition: BuddyPushToTalkShortcut.ShortcutTransition, dictating: Bool = false) {
        switch transition {
        case .pressed:
            guard activeShortcutIsDictation == nil, !buddyDictationManager.isDictationInProgress else { return }
            activeShortcutIsDictation = dictating
            let destination = dictating ? DictationDestination() : nil
            let shouldClean = dictating && cleanupDictation
            currentResponseTask?.cancel()
            currentResponseTask = nil
            speechOutput.stopSpeaking()
            speechOutput.sarvam.stopGotItSound()
            voiceState = .idle

            let turnTimer: LunoTurnTimer
            let screens: Task<[CompanionScreenCapture], Error>?
            if dictating {
                turnTimer = LunoTurnTimer()
                currentTurnTimer = turnTimer
                turnTimer.mark(.hotkeyPressed, detail: "dictation")
                screens = nil
                dictationMessage = ""
            } else {
                (turnTimer, screens) = prepareBrainTurn()
            }
            hasMarkedFirstPartialForCurrentTurn = false
            liveTranscriptText = ""

            // Cancel any pending transient hide so the overlay stays visible
            transientHideTask?.cancel()
            transientHideTask = nil

            // If the cursor is hidden, bring it back transiently for this interaction
            if !isLunoCursorEnabled && !isOverlayVisible {
                overlayWindowManager.hasShownOverlayBefore = true
                overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
                isOverlayVisible = true
            }

            // Dismiss the menu bar panel so it doesn't cover the screen
            NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)

            if !dictating { speechOutput.sarvam.warmUp() }
            clearDetectedElementLocation()

            dismissOnboardingPromptIfShowing()

            pendingKeyboardShortcutStartTask?.cancel()
            pendingKeyboardShortcutStartTask = Task {
                await buddyDictationManager.startPushToTalkFromKeyboardShortcut(
                    currentDraftText: "",
                    updateDraftText: { [weak self] partialTranscript in
                        self?.handleLiveTranscriptUpdate(partialTranscript)
                    },
                    submitDraftText: { [weak self] finalTranscript in
                        guard let self, currentTurnTimer === turnTimer else { return }
                        self.lastTranscript = finalTranscript
                        self.liveTranscriptText = finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
                        if self.listeningStatus.activeEngine == .sarvam {
                            self.lastSpokenLanguageCode = self.listeningStatus.lastDetectedLanguageCode
                        }
                        let finalDetail = [
                            self.listeningStatus.activeEngine.displayName,
                            self.speechInputMode.rawValue,
                            self.lastSpokenLanguageCode,
                            "\(finalTranscript.count) chars",
                        ].compactMap { $0 }.joined(separator: " · ")
                        self.currentTurnTimer?.mark(.transcriptFinal, detail: finalDetail)
                        if let screens {
                            self.sendTranscriptToBrainWithScreenshot(transcript: finalTranscript, screens: screens)
                        } else if let destination {
                            queueDictation(finalTranscript, destination: destination, clean: shouldClean, timer: turnTimer)
                        } else {
                            dictationMessage = "No focused app was available for dictation."
                        }
                    }
                )
            }
        case .released:
            guard activeShortcutIsDictation == dictating else { return }
            activeShortcutIsDictation = nil
            // Cancel the pending start task in case the user released the shortcut
            // before the async startPushToTalk had a chance to begin recording.
            // Without this, a quick press-and-release drops the release event and
            // leaves the waveform overlay stuck on screen indefinitely.
            guard pendingKeyboardShortcutStartTask != nil else { return }
            currentTurnTimer?.mark(.hotkeyReleased)
            pendingKeyboardShortcutStartTask?.cancel()
            pendingKeyboardShortcutStartTask = nil
            // The transcript callback retains this press’s capture task. Drop
            // the manager’s reference so an empty press leaves no stored image.
            captureTask = nil
            buddyDictationManager.stopPushToTalkFromKeyboardShortcut()
            if !dictating {
                speechOutput.sarvam.playGotItSound()
                currentTurnTimer?.mark(.releaseChime)
            }
        case .none:
            break
        }
    }

    func queueDictation(_ text: String, destination: DictationDestination, clean: Bool, timer: LunoTurnTimer) {
        let previous = pasteQueue
        let generation = insertionGeneration
        pasteQueue = Task {
            await previous?.value
            guard generation == insertionGeneration, !Task.isCancelled else { return }
            do {
                guard destination.stillFocused else { throw BrainFailure("The focused app or field changed before pasting.") }
                var final = text
                if clean {
                    let transcript = CleanupTranscript(text)
                    let request = LunoBrainRequest(userTranscript: transcript.masked, screenCaptures: [], conversationHistory: [],
                                                   isDictationCleanup: true)
                    do {
                        let answer = try await brainRouter.streamReply(for: request,
                            onFirstToken: { timer.mark(.brainFirstToken, detail: $0) }, onTextChunk: { _ in })
                        final = transcript.restore(answer.fullReplyText)
                        timer.mark(.brainComplete, detail: answer.answeringProviderName)
                    } catch {
                        try Task.checkCancellation()
                        dictationMessage = "Cleanup was unavailable. Using the original words."
                    }
                }
                guard generation == insertionGeneration else { return }
                try await DictationInsertion.insert(final, paste: destination.paste)
                timer.mark(.dictationPasted)
            } catch {
                dictationMessage = error.localizedDescription
                timer.mark(.turnFailed, detail: dictationMessage)
            }
        }
    }

    // MARK: - AI Response Pipeline

    /// Capture and provider setup run concurrently with dictation. The task
    /// captured by the transcript callback belongs to this particular press.
    func prepareBrainTurn(capture: @escaping @MainActor () async throws -> [CompanionScreenCapture] = CompanionScreenCaptureUtility.captureAllScreensAsJPEG)
        -> (LunoTurnTimer, Task<[CompanionScreenCapture], Error>) {
        let turnTimer = LunoTurnTimer()
        currentTurnTimer = turnTimer
        turnTimer.mark(.hotkeyPressed)
        screenDrawings.beginQuestion()
        responseCards.beginQuestion()
        captureTask?.cancel()
        let screens = Task<[CompanionScreenCapture], Error> {
            let captures: [CompanionScreenCapture]
            do { captures = try await capture() }
            catch {
                try Task.checkCancellation()
                turnTimer.mark(.screenWithheld, detail: "Screenshot inspection or capture unavailable")
                return []
            }
            turnTimer.mark(.privacyShieldComplete, detail: "\(captures.reduce(0) { $0 + $1.protectedImage.regionCount }) blurred regions")
            try Task.checkCancellation()
            turnTimer.mark(.screenshotsCaptured, detail: "\(captures.count) screen(s)")
            return captures
        }
        captureTask = screens
        brainWarmUpTask?.cancel()
        brainWarmUpTask = Task {
            turnTimer.mark(.brainWarmUp)
            if let provider = await brainRouter.warmUp(), !Task.isCancelled {
                turnTimer.mark(.brainReady, detail: provider)
            }
        }
        return (turnTimer, screens)
    }

    /// Consumes this press’s key-down images and starts pointing as soon as the header arrives.
    func sendTranscriptToBrainWithScreenshot(transcript: String, screens: Task<[CompanionScreenCapture], Error>) {
        currentResponseTask?.cancel()
        speechOutput.stopSpeaking()

        let turnTimer = currentTurnTimer ?? LunoTurnTimer()

        var firstAudioMarked = false
        func beginSpeech() {
            speechOutput.begin(languageCode: lastSpokenLanguageCode) { [weak self] engine in
                guard let self, currentTurnTimer === turnTimer else { return }
                if !firstAudioMarked {
                    firstAudioMarked = true
                    turnTimer.mark(.firstAudio, detail: engine)
                }
                if detectedElementScreenLocation == nil { voiceState = .responding }
                liveTranscriptText = ""
            } onFinished: { [weak self] in
                guard let self, currentTurnTimer === turnTimer else { return }
                voiceState = .idle
                scheduleTransientHideIfNeeded()
            }
        }

        currentResponseTask = Task {
            voiceState = .processing

            do {
                let screenCaptures = try await screens.value
                try Task.checkCancellation()
                captureTask = nil

                let brainRequest = LunoBrainRequest(
                    userTranscript: transcript,
                    screenCaptures: screenCaptures,
                    conversationHistory: conversationHistory,
                    replyLanguageCode: lastSpokenLanguageCode
                )

                beginSpeech()
                var chunker = SpeechSentenceChunker()
                var sentFirstSentence = false
                @MainActor func enqueue(_ sentences: [String]) {
                    for sentence in sentences {
                        if !sentFirstSentence {
                            sentFirstSentence = true
                            turnTimer.mark(.firstSentence)
                        }
                        speechOutput.enqueue(sentence)
                    }
                }
                var cardMarkdown: String?
                var hasDrawn = false
                let (spokenText, answeringProviderName) = try await brainRouter.streamReply(
                    for: brainRequest,
                    onFirstToken: { turnTimer.mark(.brainFirstToken, detail: $0) },
                    onPoint: { point in
                        guard screenCaptures.indices.contains(point.screenNumber - 1) else { return }
                        let capture = screenCaptures[point.screenNumber - 1]
                        guard point.x < capture.screenshotWidthInPixels, point.y < capture.screenshotHeightInPixels else { return }
                        voiceState = .idle
                        detectedElementDisplayFrame = capture.displayFrame
                        detectedElementBubbleText = point.label
                        turnTimer.mark(.pointReceived, detail: "screen\(point.screenNumber)")
                        detectedElementScreenLocation = Self.globalScreenLocation(
                            forScreenshotPixelCoordinate: CGPoint(x: point.x, y: point.y), in: capture)
                    },
                    onDrawing: { instruction in
                        if screenDrawings.draw(instruction, captures: screenCaptures), !hasDrawn {
                            hasDrawn = true
                            turnTimer.mark(.firstDrawing)
                        }
                    },
                    onCard: { cardMarkdown = $0 },
                    onRestart: {
                        screenDrawings.discardModelDrawings()
                        clearDetectedElementLocation()
                        chunker = SpeechSentenceChunker()
                        beginSpeech()
                    },
                    onTextChunk: { enqueue(chunker.append($0)) }
                )
                turnTimer.mark(.brainComplete, detail: answeringProviderName)
                try Task.checkCancellation()

                if let markdown = cardMarkdown ?? (CardBlock.needsCard(spokenText) ? spokenText : nil) {
                    responseCards.show(question: transcript, markdown: markdown)
                    turnTimer.mark(.responseCardShown)
                }

                // Save this exchange to conversation history (with the point tag
                // stripped so it doesn't confuse future context)
                conversationHistory.append((
                    userTranscript: transcript,
                    assistantResponse: cardMarkdown.map { spokenText + "\n" + $0 } ?? spokenText
                ))

                // Keep only the last 10 exchanges to avoid unbounded context growth
                if conversationHistory.count > 10 {
                    conversationHistory.removeFirst(conversationHistory.count - 10)
                }

                enqueue(chunker.finish())
                speechOutput.finishText()
            } catch is CancellationError {
                turnTimer.mark(.turnCancelled)
            } catch {
                guard !Task.isCancelled else { return }
                turnTimer.mark(.turnFailed, detail: error.localizedDescription)
                print("⚠️ Companion response error: \(error)")
                beginSpeech()
                speechOutput.enqueue("Sorry, I couldn't get an answer just now.")
                speechOutput.finishText()
            }

            // A cancelled task has already been replaced by a newer turn's
            // task, so only the task that ran to completion clears itself.
            if !Task.isCancelled {
                currentResponseTask = nil
            }
        }
    }

    /// Converts a coordinate in a screenshot's pixel space (top-left origin)
    /// into a global AppKit screen location (bottom-left origin, in points).
    private static func globalScreenLocation(
        forScreenshotPixelCoordinate pointCoordinate: CGPoint,
        in screenCapture: CompanionScreenCapture
    ) -> CGPoint {
        let screenshotWidth = CGFloat(screenCapture.screenshotWidthInPixels)
        let screenshotHeight = CGFloat(screenCapture.screenshotHeightInPixels)
        let displayWidth = CGFloat(screenCapture.displayWidthInPoints)
        let displayHeight = CGFloat(screenCapture.displayHeightInPoints)
        let displayFrame = screenCapture.displayFrame

        // Clamp to screenshot coordinate space
        let clampedX = max(0, min(pointCoordinate.x, screenshotWidth))
        let clampedY = max(0, min(pointCoordinate.y, screenshotHeight))

        // Scale from screenshot pixels to display points
        let displayLocalX = clampedX * (displayWidth / screenshotWidth)
        let displayLocalY = clampedY * (displayHeight / screenshotHeight)

        // Convert from top-left origin (screenshot) to bottom-left origin (AppKit)
        let appKitY = displayHeight - displayLocalY

        return CGPoint(
            x: displayLocalX + displayFrame.origin.x,
            y: appKitY + displayFrame.origin.y
        )
    }

    /// If the cursor is in transient mode (always-show cursor is off),
    /// waits for speech and any pointing animation to finish, then fades out
    /// the overlay after a 1-second pause. Cancelled automatically if the
    /// user starts another push-to-talk interaction.
    private func scheduleTransientHideIfNeeded() {
        guard !isLunoCursorEnabled && isOverlayVisible else { return }

        transientHideTask?.cancel()
        transientHideTask = Task {
            // Wait for speech to finish playing
            while speechOutput.isSpeaking {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }

            // Wait for pointing animation to finish (location is cleared
            // when the buddy flies back to the cursor)
            while detectedElementScreenLocation != nil {
                try? await Task.sleep(nanoseconds: 200_000_000)
                guard !Task.isCancelled else { return }
            }

            // Pause 1s after everything finishes, then fade out
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            overlayWindowManager.fadeOutAndHideOverlay()
            isOverlayVisible = false
        }
    }

    func markPointingStarted() { currentTurnTimer?.mark(.pointingStarted) }

    // MARK: - Onboarding Prompt

    /// Called by BlueCursorView once the welcome message has faded out.
    /// Streams a one-line hint next to the cursor telling the user how to talk.
    func startOnboardingPromptAfterWelcome() {
        let message = "hold control + option and say hi"
        onboardingPromptText = ""
        showOnboardingPrompt = true
        onboardingPromptOpacity = 0.0

        withAnimation(.easeIn(duration: 0.4)) {
            onboardingPromptOpacity = 1.0
        }

        Task {
            for promptCharacter in message {
                try? await Task.sleep(for: .milliseconds(30))
                onboardingPromptText.append(promptCharacter)
            }
            // Auto-dismiss after 10 seconds
            try? await Task.sleep(for: .seconds(10))
            dismissOnboardingPromptIfShowing()
        }
    }

    private func dismissOnboardingPromptIfShowing() {
        guard showOnboardingPrompt else { return }
        withAnimation(.easeOut(duration: 0.3)) {
            onboardingPromptOpacity = 0.0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            self.showOnboardingPrompt = false
            self.onboardingPromptText = ""
        }
    }
}
