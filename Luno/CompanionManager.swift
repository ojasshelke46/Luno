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
import CryptoKit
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
    @Published var voiceState: CompanionVoiceState = .idle
    @Published private(set) var lastTranscript: String?
    @Published private(set) var currentAudioPowerLevel: CGFloat = 0
    @Published private(set) var hasAccessibilityPermission = false
    @Published private(set) var hasScreenRecordingPermission = false
    @Published private(set) var hasMicrophonePermission = false
    @Published private(set) var hasScreenContentPermission = false
    /// Optional, for doing things on the Mac: the kill switch and Apple Events.
    @Published private(set) var hasInputMonitoringPermission = false
    @Published private(set) var hasAutomationPermission = false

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
    @Published private(set) var dictationMessage = "" {
        didSet { if !dictationMessage.isEmpty && dictationMessage != oldValue { toasts.show(.error, "Dictation", detail: dictationMessage) } }
    }
    private var activeShortcutIsDictation: Bool? {
        didSet { isDictating = activeShortcutIsDictation == true }
    }
    /// Short notices in the top-right corner.
    let toasts = LunoToastPresenter()
    /// True while the dictation shortcut is held (drives the dictation pill).
    @Published private(set) var isDictating = false
    private lazy var dictationPill = DictationPillController(companionManager: self)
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
    @Published private(set) var liveTranscriptText = "" {
        didSet { if liveTranscriptText.isEmpty, !liveTranscript.isEmpty { liveTranscript = LiveTranscript(utteranceID: liveTranscript.utteranceID) } }
    }
    /// The bubble's words for this press: committed (two partials agreed), the faint tail, then the final (Prompt 12I bug 1).
    @Published private(set) var liveTranscript = LiveTranscript()
    private var transcriptStabilizer = TranscriptStabilizer()
    /// True while the Apple Speech fallback is listening instead of Sarvam.
    @Published private(set) var isUsingSpeechFallback = false {
        didSet { if isUsingSpeechFallback && !oldValue { toasts.show(.info, "Using Apple Speech", detail: "Sarvam isn't reachable right now, so your Mac is listening instead.") } }
    }
    /// One-line description of the listening engine for the panel.
    @Published private(set) var listeningEngineDescription = ""

    /// As spoken (codemix) or translated to English for the brain.
    @Published private(set) var speechInputMode: SpeechInputMode = .savedPreference
    /// The language the user last spoke (from Sarvam), so replies can use it.
    private(set) var lastSpokenLanguageCode: String?
    private var hasMarkedFirstPartialForCurrentTurn = false

    @Published private(set) var voiceSettings = SarvamVoiceSettings.saved
    let speechOutput: LunoSpeechOutput

    func setVoiceSettings(_ settings: SarvamVoiceSettings) {
        settings.save()
        voiceSettings = settings
        speechOutput.sarvam.voiceSettingsDidChange(settings)
    }

    /// `brainProviders` replaces the saved provider order (tests and harnesses).
    init(codexProvider: CodexProvider = CodexProvider(), sentRequests: SentRequestLog = SentRequestLog(),
         brainProviders: [any LLMProvider]? = nil, agents: AgentCenter? = nil, routines: RoutineStore? = nil,
         browserBridge: BrowserBridge = BrowserBridge()) {
        self.browserBridge = browserBridge
        self.sentRequests = sentRequests
        self.agents = agents ?? AgentCenter()
        self.routines = routines
        self.codexProvider = codexProvider
        self.brainProvidersOverride = brainProviders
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
        globalPushToTalkShortcutMonitor.onOpenHub = { NotificationCenter.default.post(name: .lunoOpenHub, object: nil) }
        observeSettings()
        globalPushToTalkShortcutMonitor.onEscape = { [weak self] in self?.handleEscape() }
        player.onConnectionStateChange = { [weak self] _ in self?.objectWillChange.send() }
        walkthroughSession.host = self
        _ = walkthroughStepCard
        _ = dictationPill
        lessonLibrary.reload()
        self.agents.speak = { [weak self] line in self?.speakWhenFree(line) }
        self.agents.onJobStarted = { [weak self] in self?.usageCounter.countJob() }
        self.agents.recordSentRequest = { [sentRequests] provider, instructions, text, captures in
            sentRequests.record(provider: provider, instructions: instructions, text: text, captures: captures)
        }
        responseCards.onRunAsAgent = { [weak self] card in
            guard let self else { return }
            self.agents.start(task: card.question, context: card.markdown)
            self.speakWhenFree("On it. I'll work on that in the background.")
        }
        agentHUD = AgentHUDController(center: self.agents, tasks: computerTasks)
        connections = AppConnections(
            backendClient: backendClient,
            isSignedIn: { [weak authManager] in if case .signedIn = authManager?.state { return true } else { return false } },
            accessToken: { [weak authManager] in
                guard let authManager else { throw BackendError.notSignedIn }
                return try await authManager.validAccessToken()
            })
        if self.routines == nil {
            self.routines = RoutineStore(remote: WorkerRoutineRemote(
                backendClient: backendClient,
                isSignedIn: { [weak authManager] in if case .signedIn = authManager?.state { return true } else { return false } }))
        }
        self.agents.browser = browserBridge
        self.agents.appsMCPServer = { [weak self] in await self?.connections.agentMCPServer() }
        self.agents.connectedAppNames = { [weak self] in self?.connections.connectedApps.map(\.name) ?? [] }
        self.agents.onJobFinished = { [weak self] job in
            guard let self else { return }
            if job.isQuiet {
                // Morning ideas: read the helper's reply, then clear the job away.
                let report = (try? String(contentsOf: job.report, encoding: .utf8)) ?? ""
                self.ideasService?.receive(jobID: job.id, replies: [job.summary, report])
                self.agents.dismiss(job.id)
                return
            }
            self.showRoutineResult(job)
            self.chatStore?.recordJob(title: job.title, summary: job.failure ?? job.summary, files: job.outputs,
                                       report: FileManager.default.fileExists(atPath: job.report.path) ? job.report : nil)
        }
        routineScheduler = RoutineScheduler(store: self.routines) { [weak self] routine in self?.runRoutine(routine) }
        configureListening()
        buddyVisibility.isBusy = { [weak self] in self?.isBuddyNeeded ?? false }
    }

    /// Anything the buddy is part of: it never hides then.
    var isBuddyNeeded: Bool {
        voiceState != .idle || speechOutput.isSpeaking || buddyDictationManager.isDictationInProgress
            || detectedElementScreenLocation != nil || !screenDrawings.marks.isEmpty || screenDrawings.isInking
            || computerTasks.isActive || computerTasks.isWaitingForUser || agents.jobs.contains { $0.needsYou != nil }
            || notHeardChip != nil || showOnboardingPrompt || walkthroughSession.isActive || !liveTranscriptText.isEmpty
    }

    func setSpeechInputMode(_ newSpeechInputMode: SpeechInputMode) {
        guard newSpeechInputMode != speechInputMode else { return }
        speechInputMode = newSpeechInputMode
        UserDefaults.standard.set(newSpeechInputMode.rawValue, forKey: SpeechInputMode.userDefaultsKey)
        speechTranscriptionProvider.speechInputModeDidChange()
    }

    let codexProvider: CodexProvider
    @Published private(set) var providerOrder = BrainProviderID.savedOrder
    lazy var brainRouter: LunoBrainRouter = {
        let router = LunoBrainRouter(providersInPriorityOrder: orderedProviders)
        // Every lane, every turn: what Luno can do right now.
        router.capabilityBlock = { [weak self] in self?.capabilities.promptBlock() }
        return router
    }()
    private let brainProvidersOverride: [any LLMProvider]?
    private var orderedProviders: [any LLMProvider] {
        if let brainProvidersOverride { return brainProvidersOverride }
        return providerOrder.map { provider in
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

    var captureTask: Task<[CompanionScreenCapture], Error>?
    private var brainWarmUpTask: Task<Void, Never>?
    var brainProviderDisplayName: String { providerOrder[0].rawValue }

    var speechOutputDisplayName: String { speechOutput.displayName }

    /// Conversation history so the brain remembers prior exchanges within a session.
    var conversationHistory: [(userTranscript: String, assistantResponse: String)] = []

    /// The currently running AI response task, if any. Cancelled when the user
    /// speaks again so a new response can begin immediately.
    var currentResponseTask: Task<Void, Never>?

    /// Times the stages of the current push-to-talk turn. A new timer starts
    /// every time the hotkey goes down.
    var currentTurnTimer: LunoTurnTimer?

    private var shortcutTransitionCancellable: AnyCancellable?
    private var listeningStatusCancellable: AnyCancellable?
    private var authStateCancellable: AnyCancellable?
    private var voiceStateCancellable: AnyCancellable?
    private var audioPowerCancellable: AnyCancellable?
    private var accessibilityCheckTimer: Timer?
    private var pointSnapTask: Task<Void, Never>?
    /// This turn's [POINT] in JPEG pixels (snapped once snapping finishes).
    private var currentTurnPointedTarget: (screenNumber: Int, pixel: CGPoint, label: String)?
    let walkthroughSession = WalkthroughSession()
    private lazy var walkthroughStepCard = WalkthroughStepCardController(session: walkthroughSession)
    /// Background jobs on the slow lane, and their floating HUD.
    let agents: AgentCenter
    /// Demo Day mode: off unless switched on from the menu bar icon's right-click menu.
    lazy var demo: DemoDirector = {
        let director = DemoDirector()
        director.attach(self)
        director.loadLedger()
        try? director.reload()
        return director
    }()
    private var agentHUD: AgentHUDController?
    private var agentSpeechQueue: Task<Void, Never>?
    /// Composio apps for agents, Chrome control and scheduled routines.
    private(set) var connections: AppConnections!
    /// Chrome through the extension (harnesses pass one on a temporary socket).
    let browserBridge: BrowserBridge
    /// Settings → Browser → "Run self test" (12G part 6); kept so results stay while Settings is open.
    private(set) lazy var browserSelfTest = BrowserSelfTest(bridge: browserBridge)
    /// CPU, memory and browser action times against the budget (the debug panel).
    lazy var performance: PerformanceMonitor = {
        let monitor = PerformanceMonitor()
        monitor.isWorking = { [weak self] in self?.computerTasks.isActive ?? false }
        monitor.browserActionTimes = { [weak self] in self?.browserBridge.recentCommandTimes.suffix(20).map(\.milliseconds) ?? [] }
        return monitor
    }()
    /// The tabs Luno opened, for "close the video tab you opened".
    lazy var tabRegistry = TabRegistryController(bridge: browserBridge)
    /// Browser tasks started since launch: "close the video" may mean one of their tabs.
    var browserTasksStarted = 0
    let browserSetup = BrowserExtensionSetup()
    private(set) var routines: RoutineStore!
    private var routineScheduler: RoutineScheduler?
    let lessonLibrary = LessonPackLibrary()
    let usageCounter = UsageCounter()
    /// Controls the Mac: actions, system controls, the agent loop and take-over mode.
    let computerSession = ComputerSession()
    /// Brightness, volume, dark mode and the other direct controls (no brain call).
    var systemControls: SystemControls { computerSession.systemControls }
    /// Up to three computer tasks at once, each with its own engine and ghost.
    lazy var computerTasks: TaskScheduler = makeTaskScheduler()
    var ghostCursors: GhostCursorController?
    /// Escape pressed twice within this time stops every task.
    var lastEscapeAt = Date.distantPast
    let computerTaskStats = ComputerTaskStats()
    private let takeOverOverlay = TakeOverOverlay()
    /// The request that started the running computer task, for the chat.
    var computerTaskOrigins: [String: (goal: String, source: ChatMessage.Source, chatID: String?, timer: LunoTurnTimer?)] = [:]
    /// What Luno can do right now (every lane's prompt and the refusal guard).
    let capabilities = CapabilityRegistry()
    /// Who "him" is, per chat ("" = the current voice chat).
    var referentsByChat: [String: ConversationReferents] = [:]
    /// Standing instructions per chat ("use my current tab"), shown as chips in the notch chat.
    @Published var sessionRulesByChat: [String: Set<SessionRule>] = [:]
    /// The last request that used the browser, per chat, and whether it went to an agent tab: redone after a correction.
    var lastWebRequestByChat: [String: (request: String, usedAgentTab: Bool)] = [:]
    /// "Send another to him" without a message: the next thing said is the message.
    var pendingMessageRecipient: ConversationReferents.Contact?
    /// A message waiting for its contact or text (Luno asked one short question).
    var pendingMessage: MessageSlots?
    /// Installed apps, by name and alias.
    var appResolver: AppResolver { appResolverOverride ?? AppResolver.shared }
    /// Test harnesses: their own list of installed apps.
    var appResolverOverride: AppResolver?
    /// Test harnesses: see message plans and app opens instead of running them.
    var messagePlanObserver: ((MessageSlots, EnginePlan, MessagingChoice) -> Void)?
    var appOpenObserver: ((InstalledApp) -> Void)?
    /// Test hook: writes "a polite message saying…" without the brain.
    var messageComposer: ((String, String) async -> String?)?
    /// Files without any app's GUI (PDF, Word, PowerPoint, Excel, CSV, charts, Markdown).
    lazy var fileMaker = FileMaker { [weak self] request in
        guard let self else { throw CancellationError() }
        return try await self.brainRouter.complete(request)
    }
    let fileCards = FileCardController()
    /// Circle to Search: the ink while the talk shortcut is held, and the answer card.
    let circles = CircleController()
    let circleCard = CircleCardController()
    /// A circle drawn on the last press, waiting for its question (or silence).
    var pendingCircle: (path: CirclePath, screens: Task<[CompanionScreenCapture], Error>)?
    var circleTurnScreens: Task<[CompanionScreenCapture], Error>?
    /// Explain Mode (12L): the explainer window, the ghost pointer on the real screen,
    /// the explanation playing now, and this press's partial transcripts with their times
    /// (to place the ink in the question).
    let explainer = ExplainerWindowController()
    let explainPointer = ExplainScreenPointer()
    /// Explain Mode's synthesized effects (sketching, pops, chimes), on their own audio engine.
    let explainSounds = ExplainSoundPlayer()
    var explainSession: ExplainSession?
    var explainTask: Task<Void, Never>?
    var explainPartials: [(time: TimeInterval, text: String)] = []
    /// Tucks the cursor buddy away when idle or while the user types.
    let buddyVisibility = BuddyVisibilityController()
    /// Spotify, Music and Chrome media pause while the talk keys are held.
    let mediaDucker = MediaDucker()
    var mediaRestoreTask: Task<Void, Never>?
    /// Closes the microphone if a key-up never arrives.
    let heldKeysWatchdog = HeldKeysWatchdog()
    /// The hub's mic button holds without keys (mouse up is reliable).
    var holdingTalkFromHub = false
    /// "didn't catch that", next to the cursor, after a dropped transcript.
    @Published var notHeardChip: String?
    var notHeardChipTask: Task<Void, Never>?
    /// Up to three next questions shown under the notch after an answer (12L).
    @Published var followUpSuggestions: [String] = []
    var followUpExpiryTask: Task<Void, Never>?
    /// Where the voiceprint lives (harnesses use a throwaway file).
    var voiceprintURL = Voiceprint.defaultURL {
        didSet { voiceprint = Voiceprint.load(from: voiceprintURL) }
    }
    /// The user's enrolled voice, if they taught Luno it.
    @Published var voiceprint: Voiceprint? = Voiceprint.load()
    /// The last explanation drawn on screen ("again", "slower", "next", "explain this part").
    var teachingSession: TeachingSession?
    /// The diagram card and the explanation it belongs to ("next", "again", "slower").
    lazy var diagramCards: DiagramCardController = {
        let cards = DiagramCardController()
        cards.onSaveToChat = { [weak self] spec, picture in
            self?.chatStore?.recordTurn(question: "Diagram: \(spec.title)", source: .voice, answer: spec.spokenText, card: spec.details, chips: ["Diagram"],
                                        screenshots: picture.map { [$0] } ?? [])
        }
        return cards
    }()
    var diagramSession: DiagramSession?
    /// Places drawings on what they name: OCR boxes, then a zoomed precision pass.
    lazy var drawingGrounder = DrawingGrounder { [weak self] request in
        guard let self else { throw CancellationError() }
        return try await self.brainRouter.complete(request)
    }
    /// The open circle: its crop, the small whole screen and the text read in it.
    var circleSession: (captures: [CompanionScreenCapture], text: String, rect: CGRect)?
    var circleAnswerCancellable: AnyCancellable?
    var warnedAboutVoiceOver = false
    /// Web searches whose summary goes into a card other than the usual one (the circle card).
    var webSearchSummaryHandlers: [String: (String) -> Void] = [:]
    /// Prompt 12J: what Luno made or found in this chat session (drafts, answers, tables, pages, files, prices).
    var sessionArtifacts = ArtifactRegistry()
    /// The chat those artifacts belong to; a new chat (or 30 minutes idle) starts a new registry.
    var artifactChatID: String?
    lazy var textInserter = TextInserter(bridge: browserBridge)
    /// Test harnesses: receive each lane dispatch and spoken line instead of
    /// starting agents or speaking aloud.
    var toolLaneObserver: ((Intent, String) -> Void)?
    var spokenLineObserver: ((String) -> Void)?
    /// Browser tab count for the capability block, refreshed now and then.
    var cachedTabCount: Int?
    var tabCountRefreshed = Date.distantPast
    /// Chat history in luno.db; nil if the database can't open (Luno still works).
    lazy var chatStore: ChatStore? = {
        // Only the real app uses the Keychain key and Application Support.
        // Test harnesses (no in.luno.app bundle) get a throwaway database
        // with a key that lives only in memory, so they never touch the
        // user's history or create Keychain items another binary owns.
        if Bundle.main.bundleIdentifier != "in.luno.app" {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("luno-harness-\(UUID().uuidString).db")
            guard let database = try? LunoDatabase(url: url, cipher: DatabaseCipher(key: .init(size: .bits256))) else { return nil }
            return ChatStore(database: database)
        }
        guard let key = try? DatabaseCipher.keychainKey(), let database = try? LunoDatabase(cipher: DatabaseCipher(key: key)) else { return nil }
        return ChatStore(database: database)
    }()
    lazy var memoryStore: MemoryStore? = chatStore.map { MemoryStore(database: $0.database) }
    lazy var memoryService: MemoryService? = {
        guard let chatStore, let memoryStore else { return nil }
        return MemoryService(chats: chatStore, memories: memoryStore) { [weak self] prompt in
            guard let self else { return "" }
            return try await self.walkthroughAskSilently(prompt, screens: []).spoken
        }
    }()
    lazy var ideaStore: IdeaStore? = chatStore.map { IdeaStore(database: $0.database) }
    lazy var ideasService: IdeasService? = {
        guard let ideaStore else { return nil }
        let service = IdeasService(store: ideaStore)
        service.connectedApps = { [weak self] in self?.connections.apps.filter(\.connected).map(\.app) ?? [] }
        service.rememberedFacts = { [weak self] in (self?.memoryStore?.memories.prefix(12).map(\.text)) ?? [] }
        service.startQuietJob = { [weak self] prompt in self?.agents.start(task: prompt, quiet: true) }
        return service
    }()
    /// The answer as it streams, for the chat view.
    @Published private(set) var streamingAnswer = ""
    /// Where the turn in progress came from (voice by default).
    @Published private(set) var currentTurnSource: ChatMessage.Source = .voice
    /// Screens for walkthrough steps and checks; harnesses supply fixtures.
    var walkthroughScreenCapture: @MainActor () async throws -> [CompanionScreenCapture] = CompanionScreenCaptureUtility.captureAllScreensAsJPEG
    private var walkthroughStepTurnTimer: LunoTurnTimer?
    @Published var lastSavedWalkthroughGuide: SavedWalkthroughGuide?
    var walkthroughGuideDirectory = TutorialExporter.defaultDirectory
    /// Off in harnesses, which check the files instead of opening Preview.
    var opensSavedWalkthroughGuides = true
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
        // The computer controller presses keys off the main thread; the layout must be read on it.
        KeyboardLayoutCache.startObserving()
        // Prompt 12K: an older Chrome extension is updated in place and reloads itself. Only the real
        // app writes the unpacked folder; harnesses never touch it.
        if Bundle.main.bundleIdentifier == "in.luno.app" {
            browserBridge.rewriteExtensionFiles = { [weak self] in self?.browserSetup.refreshInstalledExtension() ?? false }
        }
        // No final transcript (Prompt 12I bug 1): say so, never act on a partial guess.
        buddyDictationManager.onFinalMissing = { [weak self] _ in
            guard let self else { return }
            self.voiceState = .idle
            self.liveTranscriptText = ""
            self.showNotHeardChip()
            self.speakWhenFree("Sorry, I didn't catch that. Say it again?")
        }
        configureCapabilities()
        appResolver.start()
        ContactDirectory.shared.extraNames = { [weak self] in
            (self?.referentsByChat.values.compactMap { $0.contact?.name } ?? []) + LunoSettings.shared.trustedContacts.map(\.name)
        }
        buddyVisibility.start()
        // "Redraw?" after the content under a drawing changed: ask again on a fresh screenshot.
        screenDrawings.onRedraw = { [weak self] in self?.redrawLastExplanation() }
        configureWindowLayout()
        memoryService?.start()
        ideasService?.start()
        refreshAllPermissions()
        print("🔑 Luno start — accessibility: \(hasAccessibilityPermission), screen: \(hasScreenRecordingPermission), mic: \(hasMicrophonePermission), screenContent: \(hasScreenContentPermission), onboarded: \(hasCompletedOnboarding)")
        print("🧠 Brain: \(brainProviderDisplayName) · 🔊 Voice: \(speechOutputDisplayName) · 🎙️ Listening: \(buddyDictationManager.transcriptionProviderDisplayName)")
        // Open the TLS connection to the Worker now, so the first real request is fast.
        backendClient.warmUpConnection()
        startBackgroundServices()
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
        offerVoiceEnrollmentOnce()
    }

    /// Onboarding's second step, after the welcome: teach Luno your voice (skippable, offered once).
    private func offerVoiceEnrollmentOnce() {
        guard voiceprint == nil, !UserDefaults.standard.bool(forKey: "offeredVoiceEnrollment") else { return }
        UserDefaults.standard.set(true, forKey: "offeredVoiceEnrollment")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(9))
            guard let self, self.voiceprint == nil else { return }
            self.showSettings(section: .microphone)
            self.toasts.show(.info, "Teach Luno your voice", detail: "Read three sentences (30 seconds) so Luno listens only to you. You can skip this.")
        }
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
        pointSnapTask?.cancel()
        pointSnapTask = nil
        detectedElementScreenLocation = nil
        detectedElementDisplayFrame = nil
        detectedElementBubbleText = nil
    }

    func stop() {
        memoryService?.stop()
        ideasService?.stop()
        agents.close()
        browserBridge.stop()
        routineScheduler?.stop()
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
        hasInputMonitoringPermission = ComputerPermissions.hasInputMonitoring
        // Checking Apple Events without asking is cheap but blocks briefly; do it off the main thread.
        Task.detached { [weak self] in
            let granted = ComputerPermissions.automationStatus() == noErr
            await MainActor.run { self?.hasAutomationPermission = granted }
        }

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
        if !trimmedTranscriptText.isEmpty { explainPartials.append((ProcessInfo.processInfo.systemUptime, trimmedTranscriptText)) }
        // A new press: start the agreement over. Updates only come for the current press (BuddyDictationManager checks its id).
        let utteranceID = buddyDictationManager.currentUtteranceID
        if utteranceID != liveTranscript.utteranceID || liveTranscript.isFinal {
            transcriptStabilizer.reset()
            liveTranscript = LiveTranscript(utteranceID: utteranceID)
        }
        let shown = transcriptStabilizer.ingest(trimmedTranscriptText)
        liveTranscript.committed = shown.committed
        liveTranscript.tail = shown.tail
        liveTranscriptText = liveTranscript.text
    }

    /// Key released and the real final arrived: it replaces the partials (the bubble crossfades).
    private func showFinalTranscript(_ finalTranscript: String) {
        let text = finalTranscript.trimmingCharacters(in: .whitespacesAndNewlines)
        liveTranscript = LiveTranscript(utteranceID: buddyDictationManager.currentUtteranceID, committed: text, tail: "", isFinal: true)
        liveTranscriptText = text
    }

    private func bindShortcutTransitions() {
        shortcutTransitionCancellable = globalPushToTalkShortcutMonitor
            .shortcutTransitionPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] transition in
                self?.handleShortcutTransition(transition)
            }
    }

    // MARK: - Hub chat

    enum TypedAttachment: Equatable {
        case none
        /// Shielded screenshots of every display.
        case screenshot
        /// A text file's contents (first 20 KB) go along with the question.
        case file(URL)
    }

    /// A question typed in the hub's Chat tab. It runs through the same
    /// brain, pointing and drawing as voice; Luno speaks the answer only if
    /// `speak` is on.
    func askTyped(_ text: String, speak: Bool, attachment: TypedAttachment = .none, chatID: String? = nil) {
        let question = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        let route = { (decision: String) in LunoLog.note(LunoLog.router, "router", "typed → \(decision)", detail: question) }
        // "Again", "slower", "next" typed in the chat work like spoken ones.
        if attachment == .none, routeTeachingCommand(question, screens: Task { [] }) { route("teaching command"); return }
        if attachment == .none, routeTabRequest(question, source: .typed, chatID: chatID) { route("tab policy"); return }
        if attachment == .none, ResponsePlanner.plan(question, screen: ScreenKind.current(), available: capabilities.availableIDs).modalities.contains(.diagram) {
            route("diagram maker")
            makeDiagram(for: question, source: .typed, chatID: chatID)
            return
        }
        if computerTasks.isWaitingForUser, computerTasks.answer(question) { return }
        if attachment == .none, routeSystemCommand(question, source: .typed, speaks: speak, chatID: chatID) { route("system command"); return }
        if attachment == .none, routeIntent(question, source: .typed, chatID: chatID) { route("tool lane"); return }
        route("brain, voice lane (no tools)")
        var prompt = question
        if case .file(let url) = attachment {
            let contents = (try? String(contentsOf: url, encoding: .utf8)).map { String($0.prefix(20_000)) }
            prompt += contents.map { "\n\nAttached file \(url.lastPathComponent):\n\($0)" } ?? "\n\n(Attached \(url.lastPathComponent), which isn't a text file.)"
        }
        let screens: Task<[CompanionScreenCapture], Error> = attachment == .screenshot
            ? Task { try await CompanionScreenCaptureUtility.captureAllScreensAsJPEG() }
            : Task { [] }
        currentTurnTimer = LunoTurnTimer()
        sendTranscriptToBrainWithScreenshot(transcript: question, screens: screens, brainPrompt: prompt == question ? nil : prompt,
                                            source: .typed, speaks: speak, chatID: chatID)
    }

    var settingsCancellables: Set<AnyCancellable> = []

    /// Applies settings that live outside the views.
    private func observeSettings() {
        let settings = LunoSettings.shared
        // Only a user's change applies (tests turn sounds off on their own).
        if !settings.soundsOn { agents.playsSounds = false }
        settings.$soundsOn.dropFirst().sink { [weak self] on in self?.agents.playsSounds = on }.store(in: &settingsCancellables)
        settings.$dictateShortcut.dropFirst().sink { [weak self] _ in
            guard let self else { return }
            // Re-register on the next run loop turn, once the new value is stored.
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.dictationHotkey.stop()
                    if !self.dictationHotkey.start() { self.dictationMessage = "That dictation shortcut is in use by another app." }
                }
            }
        }.store(in: &settingsCancellables)
    }

    /// "Do it" on one of today's ideas.
    func doIdea(_ idea: Idea) {
        ideaStore?.done(idea.id)
        switch idea.task {
        case "luno:connections": showSettings(tab: .connections)
        case "luno:lesson":
            if let pack = lessonLibrary.packs.first { startLesson(pack) } else { showSettings(tab: .connections) }
        default: agents.start(task: idea.task)
        }
    }

    /// The hub's big mic button: hold to talk, like Control + Option.
    func beginHoldToTalk() {
        holdingTalkFromHub = true
        handleShortcutTransition(.pressed)
    }
    func endHoldToTalk() {
        handleShortcutTransition(.released)
        holdingTalkFromHub = false
    }

    /// The watchdog found the keys up without a key-up event: end the press as if it had arrived.
    func endPressAfterMissedRelease(dictating: Bool) {
        handleShortcutTransition(.released, dictating: dictating)
    }

    private func handleShortcutTransition(_ transition: BuddyPushToTalkShortcut.ShortcutTransition, dictating: Bool = false) {
        switch transition {
        case .pressed:
            // The talk shortcut interrupts only a borrowed cursor: background tasks keep going.
            computerTasks.stopBorrowed()
            guard activeShortcutIsDictation == nil, !buddyDictationManager.isDictationInProgress else { return }
            // Settings → Dictation: apps where the dictation shortcut stays off.
            if dictating, let app = NSWorkspace.shared.frontmostApplication?.bundleIdentifier, LunoSettings.shared.dictationBlockedApps.contains(app) {
                toasts.show(.info, "Dictation is off here", detail: "You turned it off for this app in Settings → Dictation.")
                return
            }
            activeShortcutIsDictation = dictating
            // A new press replaces the suggestions from the last answer.
            if !dictating { clearFollowUps() }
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
                if let screens { beginCircleIfEnabled(screens: screens) }
            }
            hasMarkedFirstPartialForCurrentTurn = false
            liveTranscriptText = ""
            explainPartials = []
            // A new question while an explanation plays: it holds (the window stays; Play resumes).
            explainSession?.player.pause()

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
            listeningBegan(dictating: dictating)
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
                        self.showFinalTranscript(finalTranscript)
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
                        // Noise, a song, someone else, or nothing: don't act on it.
                        guard self.acceptsTranscript(finalTranscript, dictating: screens == nil) else {
                            self.captureTask = nil
                            self.voiceState = .idle
                            self.liveTranscriptText = ""
                            return
                        }
                        if let screens {
                            // Questions only: dictation never becomes a lesson command or a job.
                            // A correction ("use my current window") or the user's own tab: before a waiting task takes it as an answer.
                            if self.routeTabRequest(finalTranscript, source: .voice, chatID: nil, screens: screens) {
                                self.captureTask = nil
                                LunoLog.note(LunoLog.router, "router", "voice → tab policy", detail: finalTranscript)
                                return
                            }
                            // Luno asked something mid-task: this is the answer.
                            if self.computerTasks.isWaitingForUser, self.computerTasks.answer(finalTranscript) {
                                self.captureTask = nil
                                self.voiceState = .idle
                                return
                            }
                            let route = { (decision: String) in LunoLog.note(LunoLog.router, "router", "voice → \(decision)", detail: finalTranscript) }
                            // How to answer, before anything is routed (shown in the debug panel).
                            let plan = ResponsePlanner.plan(finalTranscript, screen: ScreenKind.current(), available: capabilities.availableIDs)
                            self.currentTurnTimer?.mark(.responsePlanned, detail: plan.summary)
                            LunoLog.note(LunoLog.router, "router", "plan \(plan.summary)", detail: finalTranscript)
                            // "Again", "slower", "next", "clear", "explain this part" after a drawn explanation.
                            if self.pendingCircle == nil, self.routeTeachingCommand(finalTranscript, screens: screens) { route("teaching command"); return }
                            self.screenDrawings.beginQuestion()
                            // "How does this work?": the explainer window (12L), ink or no ink, before the circle card.
                            // Demo Day: "what can you do?" starts the show, only while Demo Mode is on.
                            if self.demo.startIfTriggered(finalTranscript) { self.captureTask = nil; self.voiceState = .idle; route("demo day"); return }
                            // The show is on: another press doesn't start a second answer over it.
                            if self.demo.isRunning { self.captureTask = nil; self.voiceState = .idle; route("ignored, demo running"); return }
                            if self.routeExplain(finalTranscript, screens: screens) { route("explain mode"); return }
                            // Circled while asking: the question is about the circle.
                            if self.pendingCircle != nil { route("circle query"); self.runCircleQuery(question: finalTranscript); return }
                            // A diagram about a topic: made and taught, never text only.
                            if plan.modalities.contains(.diagram) { route("diagram maker"); self.makeDiagram(for: finalTranscript, source: .voice, chatID: nil); return }
                            if self.routeMemoryCommand(finalTranscript) { route("memory command"); return }
                            if self.routeSystemCommand(finalTranscript, source: .voice) { route("system command"); return }
                            if self.routeAgentTranscript(finalTranscript, screens: screens) { route("agent job (slow lane, tools)"); return }
                            if self.routeWalkthroughTranscript(finalTranscript, screens: screens, startsWalkthrough: plan.modalities.contains(.walkthrough)) { route("walkthrough"); return }
                            if self.routeIntent(finalTranscript, source: .voice, screens: screens) { route("tool lane"); return }
                            route("brain, voice lane (no tools)")
                            self.sendTranscriptToBrainWithScreenshot(transcript: finalTranscript, screens: screens, plan: plan)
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
            listeningEnded()
            if !dictating { finishCircleGesture() }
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
            if !dictating && LunoSettings.shared.soundsOn {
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
        // Drawings stay until the press is routed: "again" and "explain this part" need them.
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
    /// `brainPrompt` replaces the transcript sent to the brain (walkthrough
    /// steps and in-lesson questions); `onComplete` gets what the turn showed,
    /// or nil if it was interrupted or failed.
    func sendTranscriptToBrainWithScreenshot(
        transcript: String,
        screens: Task<[CompanionScreenCapture], Error>,
        brainPrompt: String? = nil,
        recordsHistory: Bool = true,
        fallbackSpokenText: String? = nil,
        source: ChatMessage.Source = .voice,
        speaks: Bool = true,
        chatID: String? = nil,
        showsCards: Bool = true,
        keepsDrawings: Bool = false,
        plan incomingPlan: ResponsePlan? = nil,
        onComplete: ((VoiceTurnOutcome?) -> Void)? = nil
    ) {
        usageCounter.countQuestion()
        // A new answer draws on a clean screen; walkthrough steps and "next" keep what's there.
        if keepsDrawings { screenDrawings.continueQuestion() } else { screenDrawings.beginQuestion() }
        // A new question closes an unpinned diagram card.
        if !keepsDrawings { diagramCards.beginQuestion() }
        // Harnesses observing spoken lines never play audio.
        let speaks = speaks && spokenLineObserver == nil
        currentTurnSource = source
        streamingAnswer = ""
        currentResponseTask?.cancel()
        currentTurnPointedTarget = nil
        speechOutput.stopSpeaking()

        // A turn started without a press (typed, a harness) still owns a timer:
        // late speech and grounding callbacks check it to know they're current.
        let turnTimer = currentTurnTimer ?? LunoTurnTimer()
        currentTurnTimer = turnTimer

        var firstAudioMarked = false
        func beginSpeech() {
            guard speaks else { return }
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
                // Teaching mode: any drawing whose sentence never came shows now.
                screenDrawings.finishTeaching()
                voiceState = .idle
                scheduleTransientHideIfNeeded()
            }
        }

        // The voice lane said "I can't" (tools retry) or "nothing to draw on" (drawing retry).
        enum HeldRefusal { case tools, drawing }
        var heldRefusal: HeldRefusal?
        // The ResponsePlanner's choice for this turn (computed here for typed and harness turns).
        let plan = incomingPlan ?? (brainPrompt == nil ? ResponsePlanner.plan(transcript, screen: ScreenKind.current(), available: capabilities.availableIDs) : nil)
        if incomingPlan == nil, let plan { turnTimer.mark(.responsePlanned, detail: plan.summary) }
        let wantsDrawing = plan?.modalities.contains(.draw) ?? false
        // "No drawing" / "just tell me": drawings are dropped even if the model sends some.
        let allowsDrawing = plan.map { $0.override != .noDrawing && $0.override != .justTell } ?? true
        let showsCards = showsCards && plan?.override != .justTell
        var turnCaptures: [CompanionScreenCapture] = []
        currentResponseTask = Task {
            voiceState = .processing
            var turnOutcome: VoiceTurnOutcome?

            do {
                let screenCaptures = try await screens.value
                try Task.checkCancellation()
                captureTask = nil
                turnCaptures = screenCaptures

                // Short-term memory: the current chat's recent turns (and its
                // summary); long-term: recalled facts about the user.
                let memoryContext = recordsHistory ? memoryService?.context(for: transcript, chatID: chatID) : nil
                var brainRequest = LunoBrainRequest(
                    userTranscript: brainPrompt ?? (plan?.promptLine.map { transcript + "\n\n(" + $0 + ")" } ?? transcript),
                    screenCaptures: screenCaptures,
                    conversationHistory: memoryContext.map { $0.history.isEmpty && chatStore == nil ? conversationHistory : $0.history } ?? conversationHistory,
                    replyLanguageCode: lastSpokenLanguageCode
                )
                // Prompt 12J: what Luno made this session, the front window and the selection, every turn.
                let sessionBlock = recordsHistory ? sessionContextBlock() : nil
                brainRequest.memoryContext = [memoryContext?.note, sessionBlock].compactMap { $0 }.joined(separator: "\n\n").nilIfEmpty

                beginSpeech()
                // Teaching mode: each sentence's drawings appear when that sentence starts playing.
                if speaks { screenDrawings.beginTeaching(continuing: keepsDrawings) }
                var chunker = SpeechSentenceChunker()
                var sentFirstSentence = false
                var drawings: [DrawingInstruction] = []
                /// Sentences the chunker produced: a drawing belongs to the sentence being written.
                var producedSentences = 0
                var spokenSentences: [String] = []
                var ocrBoxes: [Int: Task<[OCRBox], Never>] = [:]
                var precisionPasses = 0
                // Refusal guard: the opening is checked before it's spoken. A
                // very short opener ("Sure!") waits for the next sentence.
                let guardsRefusals = recordsHistory && brainPrompt == nil
                // "Copy this and paste it yourself": Luno has the tool, so the instruction is never said (Prompt 12J).
                let guardsDoItYourself = guardsRefusals && DoItYourselfGuard.applies(toRequest: transcript)
                var heldDoItYourself = false
                var heldOpening: [String] = []
                var checkedOpening = !guardsRefusals
                @MainActor func enqueue(_ incoming: [String], final: Bool = false) {
                    var sentences = incoming
                    if !checkedOpening {
                        heldOpening += sentences
                        let opening = heldOpening.joined(separator: " ")
                        guard final || opening.count >= 25 || heldOpening.count >= 2 else { return }
                        checkedOpening = true
                        // Drawing works on any pixel, so "there are no controls to mark" is never true.
                        if drawings.isEmpty, allowsDrawing, RefusalGuard.isDrawingRefusal(opening) || (wantsDrawing && RefusalGuard.isRefusal(opening)) {
                            heldRefusal = .drawing
                            withUnsafeCurrentTask { $0?.cancel() }
                            return
                        }
                        if RefusalGuard.isRefusal(opening), capabilities.blocker(for: IntentRouter.forcedToolIntent(transcript)) == nil || IntentRouter.classify(transcript).needsTools {
                            heldRefusal = .tools
                            withUnsafeCurrentTask { $0?.cancel() }
                            return
                        }
                        sentences = heldOpening
                        heldOpening = []
                    } else if guardsRefusals, allowsDrawing, drawings.isEmpty, sentences.contains(where: RefusalGuard.isDrawingRefusal) {
                        // Later in the reply ("…so there aren't any controls for me to mark"): stop and draw instead.
                        heldRefusal = .drawing
                        withUnsafeCurrentTask { $0?.cancel() }
                        return
                    }
                    for sentence in sentences {
                        if guardsDoItYourself, DoItYourselfGuard.matches(sentence) {
                            heldDoItYourself = true
                            LunoLog.note(LunoLog.router, "router", "held back a do-it-yourself line", detail: sentence)
                            continue
                        }
                        if !sentFirstSentence {
                            sentFirstSentence = true
                            turnTimer.mark(.firstSentence)
                        }
                        let step = spokenSentences.count
                        spokenSentences.append(sentence)
                        if speaks {
                            speechOutput.enqueue(sentence) { [weak self] in self?.screenDrawings.reveal(step: step) }
                        }
                    }
                }
                var cardMarkdown: String?
                var hasDrawn = false
                let (rawSpokenText, answeringProviderName) = try await brainRouter.streamReply(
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
                        let rawLocation = Self.globalScreenLocation(
                            forScreenshotPixelCoordinate: CGPoint(x: point.x, y: point.y), in: capture)
                        detectedElementScreenLocation = rawLocation
                        currentTurnPointedTarget = (point.screenNumber, CGPoint(x: point.x, y: point.y), point.label)
                        snapDetectedElement(rawLocation: rawLocation, label: point.label, capture: capture, turnTimer: turnTimer)
                    },
                    onDrawing: { incoming in
                        guard allowsDrawing else { return }
                        var instruction = incoming
                        instruction.step = producedSentences
                        drawings.append(instruction)
                        guard let id = screenDrawings.draw(instruction, captures: screenCaptures, revealed: !speaks) else { return }
                        if !hasDrawn {
                            hasDrawn = true
                            turnTimer.mark(.firstDrawing)
                        }
                        // Ground it on what it names: OCR text first, then a zoomed precision pass (a few per turn).
                        guard instruction.target != nil, let mark = screenDrawings.mark(id) else { return }
                        let capture = screenCaptures[instruction.screenNumber - 1]
                        let boxes = ocrBoxes[instruction.screenNumber] ?? Task { await DrawingGrounder.textBoxes(in: capture) }
                        ocrBoxes[instruction.screenNumber] = boxes
                        precisionPasses += 1
                        let precision = precisionPasses <= 6
                        Task { [weak self] in
                            guard let self else { return }
                            let found = await boxes.value
                            guard currentTurnTimer === turnTimer,
                                  let grounded = await drawingGrounder.ground(mark, on: capture, boxes: found, precision: precision),
                                  currentTurnTimer === turnTimer else { return }
                            let moved = DrawingGeometry.distance(grounded.center, mark.center)
                            screenDrawings.update(id) {
                                $0.start = grounded.start
                                $0.end = grounded.end
                                $0.points = grounded.points
                                $0.pointer = grounded.pointer
                            }
                            turnTimer.mark(.drawingGrounded, detail: "\(mark.kind.rawValue) for \(mark.target ?? "") moved \(Int(moved)) pt")
                        }
                    },
                    onCard: { cardMarkdown = $0 },
                    onAction: { [weak self] action in self?.runQuickAction(action) },
                    onRestart: {
                        heldOpening = []
                        checkedOpening = !guardsRefusals
                        drawings = []
                        producedSentences = 0
                        spokenSentences = []
                        if speaks { screenDrawings.beginTeaching(continuing: keepsDrawings) }
                        currentTurnPointedTarget = nil
                        screenDrawings.discardModelDrawings()
                        clearDetectedElementLocation()
                        chunker = SpeechSentenceChunker()
                        beginSpeech()
                    },
                    onTextChunk: { chunk in
                        streamingAnswer += chunk
                        let sentences = chunker.append(chunk)
                        producedSentences += sentences.count
                        enqueue(sentences)
                    }
                )
                turnTimer.mark(.brainComplete, detail: answeringProviderName)
                var spokenText = guardsDoItYourself ? DoItYourselfGuard.strip(rawSpokenText) : rawSpokenText
                usageCounter.countBrain(answeringProviderName)
                try Task.checkCancellation()
                // The last sentence, and the refusal check for a one-line reply,
                // before anything is shown or saved.
                enqueue(chunker.finish(), final: true)
                if heldRefusal != nil { throw CancellationError() }
                if !speaks { screenDrawings.finishTeaching() }
                // "Again", "slower", "next" and "explain this part" work on this explanation.
                if !drawings.isEmpty, recordsHistory || brainPrompt != nil {
                    teachingSession = TeachingSession(transcript: transcript, captures: screenCaptures, sentences: spokenSentences,
                                                      drawings: drawings, source: source, chatID: chatID)
                }

                if showsCards, let markdown = cardMarkdown ?? (CardBlock.needsCard(spokenText) ? spokenText : nil) {
                    responseCards.show(question: transcript, markdown: markdown)
                    turnTimer.mark(.responseCardShown)
                }

                turnOutcome = VoiceTurnOutcome(spokenText: spokenText, card: cardMarkdown, captures: screenCaptures,
                                               pointedTarget: currentTurnPointedTarget, drawings: drawings)

                // Save this exchange to conversation history (with the point tag
                // stripped so it doesn't confuse future context)
                if recordsHistory { conversationHistory.append((
                    userTranscript: transcript,
                    assistantResponse: cardMarkdown.map { spokenText + "\n" + $0 } ?? spokenText
                )) }
                // A real question (not "next" or "explain this") becomes the topic follow-ups refer to.
                if recordsHistory, let topic = ConversationReferents.topic(from: transcript) {
                    updateReferents(for: chatID) { $0.lastTopic = topic }
                }

                if recordsHistory {
                    recordAnswerArtifact(transcript: transcript, spoken: spokenText, card: cardMarkdown)
                    // The model told the user to copy and paste: Luno offers to do it instead.
                    if heldDoItYourself {
                        let offer = "Say \u{201C}paste it\u{201D} and where, and I'll put it there."
                        if speaks { speechOutput.enqueue(offer) {} }
                        spokenText += (spokenText.isEmpty ? "" : " ") + offer
                    }
                    var chips: [String] = []
                    if let pointed = currentTurnPointedTarget { chips.append("pointed at \(pointed.label)") }
                    if !drawings.isEmpty { chips.append("drew \(drawings.count) mark\(drawings.count == 1 ? "" : "s")") }
                    chatStore?.recordTurn(question: transcript, source: source, answer: spokenText, card: cardMarkdown, chips: chips,
                                          screenshots: screenCaptures.compactMap { ChatThumbnail.make(from: $0.imageData) }, into: chatID)
                    memoryService?.afterTurn(in: chatStore?.currentChatID)
                }

                // Keep only the last 10 exchanges to avoid unbounded context growth
                if conversationHistory.count > 10 {
                    conversationHistory.removeFirst(conversationHistory.count - 10)
                }

                if speaks { speechOutput.finishText() } else { voiceState = .idle }
            } catch is CancellationError {
                turnTimer.mark(.turnCancelled)
                if heldRefusal == .drawing {
                    // Not spoken, not saved: ask again with drawing forced, on the same screenshots.
                    streamingAnswer = ""
                    speechOutput.stopSpeaking()
                    screenDrawings.discardModelDrawings()
                    turnTimer.mark(.turnFailed, detail: "drawing refusal held back")
                    LunoLog.note(LunoLog.router, "router", "refusal guard: held back \"nothing to draw on\", retrying with drawing forced", detail: transcript)
                    currentResponseTask = nil
                    let captures = turnCaptures
                    sendTranscriptToBrainWithScreenshot(transcript: transcript, screens: Task { captures }, brainPrompt: DrawingRequest.forcedPrompt(transcript),
                                                        recordsHistory: recordsHistory, fallbackSpokenText: fallbackSpokenText, source: source,
                                                        speaks: speaks, chatID: chatID, showsCards: showsCards, onComplete: onComplete)
                    return
                }
                if heldRefusal == .tools {
                    // Not spoken, not saved: retry on the tool lane.
                    streamingAnswer = ""
                    speechOutput.stopSpeaking()
                    turnTimer.mark(.turnFailed, detail: "refusal held back")
                    currentResponseTask = nil
                    escalateRefusal(transcript, source: source, chatID: chatID)
                    return
                }
            } catch {
                guard !Task.isCancelled else { return }
                turnTimer.mark(.turnFailed, detail: error.localizedDescription)
                print("⚠️ Companion response error: \(error)")
                screenDrawings.finishTeaching()
                beginSpeech()
                // A walkthrough step still has its written instruction to say.
                speechOutput.enqueue(fallbackSpokenText ?? "Sorry, I couldn't get an answer just now.")
                speechOutput.finishText()
            }

            // A cancelled task has already been replaced by a newer turn's
            // task, so only the task that ran to completion clears itself.
            if !Task.isCancelled {
                currentResponseTask = nil
            }
            onComplete?(turnOutcome)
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
    func scheduleTransientHideIfNeeded() {
        // A walkthrough keeps the cursor out between steps.
        guard !isLunoCursorEnabled && isOverlayVisible && !walkthroughSession.isActive else { return }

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

    /// The cursor is already flying to the raw point; this moves the target
    /// to the matching control when Accessibility or OCR finds one nearby.
    private func snapDetectedElement(rawLocation: CGPoint, label: String, capture: CompanionScreenCapture, turnTimer: LunoTurnTimer) {
        pointSnapTask?.cancel()
        pointSnapTask = Task {
            let outcome = await PointingTargetRefiner.refine(rawAppKitPoint: rawLocation, label: label, capture: capture)
            guard !Task.isCancelled, currentTurnTimer === turnTimer, detectedElementScreenLocation == rawLocation else { return }
            turnTimer.mark(.pointSnapped, detail: outcome.summary)
            if outcome.result.didSnap {
                detectedElementScreenLocation = outcome.snappedAppKitPoint
                if let pointed = currentTurnPointedTarget {
                    // Back into the JPEG's pixels, for the walkthrough record.
                    let horizontalScale = CGFloat(capture.screenshotWidthInPixels) / CGFloat(capture.displayWidthInPoints)
                    let verticalScale = CGFloat(capture.screenshotHeightInPixels) / CGFloat(capture.displayHeightInPoints)
                    currentTurnPointedTarget = (pointed.screenNumber,
                                                CGPoint(x: outcome.result.snappedPoint.x * horizontalScale, y: outcome.result.snappedPoint.y * verticalScale),
                                                pointed.label)
                }
            }
        }
    }

    // MARK: - Onboarding Prompt

    /// Called by BlueCursorView once the welcome message has faded out.
    /// Streams a one-line hint next to the cursor telling the user how to talk.
    func startOnboardingPromptAfterWelcome() {
        streamCursorHint("hold control + option and say hi")
    }

    /// The Notch Hub's Ask button: how to ask, next to the cursor.
    func showAskHint() { streamCursorHint("hold control + option and ask anything") }

    /// The Notch Hub's Dictate button: how to dictate, next to the cursor.
    func showDictationHint() { streamCursorHint("click where to type, then hold control + shift + space") }

    /// Streams a one-line hint next to the cursor, then fades it after 10 s.
    private func streamCursorHint(_ message: String) {
        if !isOverlayVisible {
            overlayWindowManager.hasShownOverlayBefore = true
            overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
            isOverlayVisible = true
        }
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

// MARK: - Guided walkthroughs

/// What one voice turn showed, for walkthrough records.
struct VoiceTurnOutcome {
    var spokenText: String
    /// The answer's card (Markdown), when there was one.
    var card: String? = nil
    var captures: [CompanionScreenCapture]
    var pointedTarget: (screenNumber: Int, pixel: CGPoint, label: String)?
    var drawings: [DrawingInstruction]
}

extension CompanionManager: WalkthroughHost {
    /// Starts a lesson from the panel.
    func startLesson(_ lessonPack: LessonPack) {
        NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
        walkthroughSession.start(lessonPack)
    }

    /// Commands, in-lesson questions and "walk me through …" requests.
    /// Returns true when the transcript was handled here.
    func routeWalkthroughTranscript(_ transcript: String, screens: Task<[CompanionScreenCapture], Error>, startsWalkthrough: Bool? = nil) -> Bool {
        if walkthroughSession.isActive || walkthroughSession.lastRecord != nil, let command = WalkthroughCommand.parse(transcript),
           walkthroughSession.isActive || command == .saveGuide {
            captureTask = nil
            voiceState = .idle
            currentTurnTimer?.mark(.walkthroughCommand, detail: "\(command)")
            if walkthroughSession.handle(command) { return true }
        }
        if let prompt = walkthroughSession.contextualQuestion(transcript) {
            sendTranscriptToBrainWithScreenshot(transcript: transcript, screens: screens, brainPrompt: prompt)
            return true
        }
        // The planner decides ("explain this diagram step by step" is teaching, not a walkthrough).
        guard startsWalkthrough ?? WalkthroughRequest.isWalkthroughRequest(transcript) else { return false }
        captureTask = nil
        voiceState = .idle
        lessonLibrary.reload()
        if let lessonPack = lessonLibrary.pack(matching: transcript) {
            currentTurnTimer?.mark(.walkthroughCommand, detail: "start lesson \(lessonPack.id)")
            walkthroughSession.start(lessonPack)
        } else {
            currentTurnTimer?.mark(.walkthroughCommand, detail: "plan")
            walkthroughSession.startPlanned(request: transcript)
        }
        return true
    }

    func walkthroughCaptureScreens() async throws -> [CompanionScreenCapture] {
        try await walkthroughScreenCapture()
    }

    func walkthroughAskSilently(_ prompt: String, screens: [CompanionScreenCapture]) async throws -> (spoken: String, card: String?) {
        let startedAt = ContinuousClock.now
        var card: String?
        let request = LunoBrainRequest(userTranscript: prompt, screenCaptures: screens, conversationHistory: [],
                                       replyLanguageCode: lastSpokenLanguageCode)
        let reply = try await brainRouter.streamReply(for: request, onCard: { card = $0 }, onTextChunk: { _ in })
        let elapsed = startedAt.duration(to: .now).components
        walkthroughStepTurnTimer?.mark(.walkthroughCheck, detail: "\(Int(elapsed.seconds) * 1000 + Int(elapsed.attoseconds / 1_000_000_000_000_000))ms · \(reply.answeringProviderName)")
        return (reply.fullReplyText, card)
    }

    func walkthroughPresent(prompt: String, screens: [CompanionScreenCapture], stepLabel: String, fallbackInstruction: String) async -> WalkthroughPresentation? {
        if !isLunoCursorEnabled && !isOverlayVisible {
            overlayWindowManager.hasShownOverlayBefore = true
            overlayWindowManager.showOverlay(onScreens: NSScreen.screens, companionManager: self)
            isOverlayVisible = true
        }
        transientHideTask?.cancel()
        clearDetectedElementLocation()
        screenDrawings.beginQuestion()
        screenDrawings.keepModelDrawingsUntilNextQuestion()
        responseCards.beginQuestion()
        let turnTimer = LunoTurnTimer()
        currentTurnTimer = turnTimer
        walkthroughStepTurnTimer = turnTimer
        turnTimer.mark(.walkthroughStep, detail: stepLabel)
        turnTimer.mark(.screenshotsCaptured, detail: "\(screens.count) screen(s)")
        let screensTask = Task<[CompanionScreenCapture], Error> { screens }
        let outcome = await withCheckedContinuation { (continuation: CheckedContinuation<VoiceTurnOutcome?, Never>) in
            sendTranscriptToBrainWithScreenshot(transcript: stepLabel, screens: screensTask, brainPrompt: prompt, recordsHistory: false,
                                                fallbackSpokenText: fallbackInstruction, keepsDrawings: true) { outcome in
                continuation.resume(returning: outcome)
            }
        }
        guard let outcome, !outcome.captures.isEmpty else { return nil }
        let cursorScreenNumber = (outcome.captures.firstIndex(where: \.isCursorScreen) ?? 0) + 1
        let screenNumber = outcome.pointedTarget?.screenNumber ?? outcome.drawings.first?.screenNumber ?? cursorScreenNumber
        guard outcome.captures.indices.contains(screenNumber - 1) else { return nil }
        let pointed = outcome.pointedTarget?.screenNumber == screenNumber ? outcome.pointedTarget : nil
        return WalkthroughPresentation(
            spokenText: outcome.spokenText,
            capture: outcome.captures[screenNumber - 1],
            pointedAt: pointed?.pixel,
            pointLabel: pointed?.label,
            annotations: outcome.drawings.filter { $0.screenNumber == screenNumber }.map { drawing in
                WalkthroughRecord.Annotation(kind: drawing.kind.rawValue, start: drawing.start, end: drawing.end, label: drawing.label)
            }
        )
    }

    func walkthroughSay(_ line: String) {
        speechOutput.stopSpeaking()
        speechOutput.begin(languageCode: lastSpokenLanguageCode) { _ in } onFinished: { [weak self] in
            self?.scheduleTransientHideIfNeeded()
        }
        speechOutput.enqueue(line)
        speechOutput.finishText()
    }

    var walkthroughUserIsBusy: Bool {
        buddyDictationManager.isDictationInProgress || pendingKeyboardShortcutStartTask != nil
            || speechOutput.isSpeaking || currentResponseTask != nil
    }
}

// MARK: - Background agents

extension CompanionManager {
    /// "Luno agent, …" starts a background job instead of a voice answer.
    func routeAgentTranscript(_ transcript: String, screens: Task<[CompanionScreenCapture], Error>) -> Bool {
        guard let task = AgentTrigger.task(in: transcript) else { return false }
        voiceState = .idle
        // "… every morning at 9 …" makes a routine instead of running once.
        if let parsed = RoutineRequest.parse(task) {
            captureTask = nil
            currentTurnTimer?.mark(.agentLaunched, detail: "routine \(parsed.cron)")
            Task {
                let created = await routines.create(title: AgentCenter.title(for: parsed.task), instructions: parsed.task, cron: parsed.cron)
                let when = created?.schedule?.summary.lowercased() ?? "on schedule"
                speakWhenFree(created == nil ? "Sorry, I couldn't save that routine." : "Okay. I'll do that \(when). It's in Settings, under Routines.")
                if let created { toasts.show(.info, "Routine added", detail: "\(created.title): \(when).") }
            }
            return true
        }
        currentTurnTimer?.mark(.agentLaunched, detail: task)
        // The screen goes along only when the job is about it ("summarize
        // this page"); "compare laptops" needs no screenshot.
        let wantsScreen = AgentTrigger.refersToScreen(task)
        if !wantsScreen { captureTask = nil }
        Task {
            let captures = wantsScreen ? ((try? await screens.value) ?? []).filter(\.isCursorScreen) : []
            captureTask = nil
            agents.start(task: task, screenCaptures: captures)
            speakWhenFree("On it. I'll work on that in the background.")
        }
        return true
    }

    /// Agent lines wait until Luno isn't listening or answering, one at a time.
    /// "Remember that…", "forget that…", "what do you remember about me?":
    /// handled on the Mac, saved into the chat like any turn.
    func routeMemoryCommand(_ transcript: String) -> Bool {
        guard let command = MemoryCommand.parse(transcript), let memoryService else { return false }
        captureTask?.cancel()
        captureTask = nil
        let reply = memoryService.handle(command, chatID: chatStore?.currentChatID)
        speakWhenFree(reply.spoken)
        if let card = reply.card { responseCards.show(question: transcript, markdown: card) }
        chatStore?.recordTurn(question: transcript, source: .voice, answer: reply.spoken, card: reply.card, chips: ["memory"], screenshots: [])
        voiceState = .idle
        return true
    }

    func speakWhenFree(_ line: String) {
        if let spokenLineObserver {
            spokenLineObserver(line)
            return
        }
        let previous = agentSpeechQueue
        agentSpeechQueue = Task {
            await previous?.value
            while buddyDictationManager.isDictationInProgress || pendingKeyboardShortcutStartTask != nil
                    || speechOutput.isSpeaking || currentResponseTask != nil {
                try? await Task.sleep(for: .milliseconds(250))
            }
            walkthroughSay(line)
            try? await Task.sleep(for: .milliseconds(300))
            while speechOutput.isSpeaking { try? await Task.sleep(for: .milliseconds(200)) }
        }
    }
}

// MARK: - Routines, connections and settings

extension CompanionManager {
    /// Settings live in the notch hub; this opens it at the right section.
    func showSettings(tab: SettingsTab) {
        showSettings(section: HubSettingsSection(tab))
    }

    func showSettings(section: HubSettingsSection) {
        NotificationCenter.default.post(name: .lunoDismissPanel, object: nil)
        NotificationCenter.default.post(name: .lunoOpenSettings, object: section.rawValue)
    }

    /// Settings → Voice: a short sample in the chosen voice.
    func previewVoice() {
        speechOutput.stopSpeaking()
        speakWhenFree("Hi, I'm Luno. This is how I sound.")
    }

    /// Starts services that live for the whole session (called from start()).
    func startBackgroundServices() {
        browserBridge.start()
        routineScheduler?.start()
        Task { await connections.refresh() }
    }

    func runRoutine(_ routine: Routine) {
        agents.start(task: routine.instructions.isEmpty ? routine.title : routine.instructions, routineID: routine.id)
    }

    /// A routine's result appears as a card, like an answer, plus the HUD card.
    func showRoutineResult(_ job: AgentCenter.Job) {
        guard let routineID = job.routineID else { return }
        let title = routines.routines.first { $0.id == routineID }?.title ?? job.title
        responseCards.show(question: "\(title) · routine", markdown: Self.routineCardMarkdown(job))
    }

    static func routineCardMarkdown(_ job: AgentCenter.Job) -> String {
        var lines: [String] = []
        switch job.status {
        case .finished: lines.append(job.summary.isEmpty ? "Done." : job.summary)
        case .stopped: lines.append("Stopped before it finished.")
        default: lines.append("Couldn't finish: \(job.failure ?? "unknown problem").")
        }
        if !job.outputs.isEmpty {
            lines.append("")
            lines.append("**Files**")
            lines.append(contentsOf: job.outputs.map { "- [\($0.lastPathComponent)](\($0.absoluteString))" })
        }
        lines.append("")
        lines.append("[Report](\(job.report.absoluteString))")
        return lines.joined(separator: "\n")
    }
}

// MARK: - System controls

/// Short requests that change the Mac directly ("volume to 20%", "dark mode
/// on", "next song") are recognised on the Mac and done in milliseconds:
/// no screenshot, no brain call. Anything less certain goes to the brain.
extension CompanionManager {
    func routeSystemCommand(_ transcript: String, source: ChatMessage.Source, speaks: Bool = true, chatID: String? = nil) -> Bool {
        // During a walkthrough "next" and "back" belong to it.
        if walkthroughSession.isActive, WalkthroughCommand.parse(transcript) != nil { return false }
        guard let command = SystemCommandParser.parse(transcript) else { return false }
        captureTask?.cancel()
        captureTask = nil
        let timer = currentTurnTimer
        timer?.mark(.systemCommand, detail: command.name)
        voiceState = .processing
        Task {
            let result = await systemControls.perform(command)
            timer?.mark(.systemCommandDone, detail: "\(result.succeeded ? "done" : "failed") · \(result.summary)")
            let line = Self.spokenLine(for: result)
            if voiceState == .processing { voiceState = .idle }
            if speaks { speakWhenFree(line) }
            if !result.succeeded {
                toasts.show(.error, Self.sentenceCase(result.summary), detail: result.detail)
            } else if !speaks {
                toasts.show(.success, Self.sentenceCase(result.summary), detail: result.detail?.contains("\n") == true ? nil : result.detail)
            }
            chatStore?.recordTurn(question: transcript, source: source, answer: line, card: nil, chips: [result.summary], screenshots: [], into: chatID)
        }
        return true
    }

    /// "Brightness 40%." or "Couldn't change the brightness. Your LG doesn't accept…"
    static func spokenLine(for result: ComputerActionResult) -> String {
        var line = sentenceCase(result.summary) + "."
        if let detail = result.detail, !detail.contains("\n"), !detail.hasPrefix("/") {
            line += " " + detail
        }
        return line
    }

    static func sentenceCase(_ text: String) -> String {
        guard let first = text.first else { return text }
        return first.uppercased() + text.dropFirst()
    }
}

// MARK: - Computer control

extension CompanionManager {
    /// Escape clears drawings; twice within 0.6 s it also stops every task
    /// (background tasks never take the keyboard, so one Escape is the user's own).
    /// Escape clears drawings and tucks the Helpers card away. Escape twice (Prompt 12I bug 4) clears every
    /// non-essential overlay; jobs and tasks keep running (Stop buttons and "stop everything" stop them; a
    /// confirm card and the "Luno is driving" border stay).
    func handleEscape(at now: Date = Date()) {
        screenDrawings.clear()
        if now.timeIntervalSince(lastEscapeAt) < OverlayPanicKey.window {
            lastEscapeAt = .distantPast
            OverlayRegistry.shared.clearNonEssential()
            responseCards.closeAll()
        } else {
            lastEscapeAt = now
            agentHUD?.escapePressed()
        }
    }

    func makeTaskScheduler() -> TaskScheduler {
        let scheduler = TaskScheduler { [weak self] request in
            guard let self else { throw CancellationError() }
            return try await self.brainRouter.complete(request)
        }
        scheduler.browser = browserBridge
        scheduler.onSpeak = { [weak self] line in self?.speakWhenFree(line) }
        scheduler.sessionRules = { [weak self] in self?.sessionRules(for: nil) ?? [] }
        scheduler.configureRunner = { [weak self] runner, id in
            runner.onMark = { stage, detail in self?.computerTaskOrigins[id]?.timer?.mark(stage, detail: detail) }
        }
        scheduler.onFinish = { [weak self] id, report, item in self?.computerTaskFinished(id, report: report, item: item) }
        takeOverOverlay.follow(scheduler)
        let ghosts = GhostCursorController(scheduler: scheduler)
        ghosts.onStop = { [weak scheduler] id in scheduler?.stop(id) }
        ghostCursors = ghosts
        return scheduler
    }

    private func computerTaskFinished(_ id: String, report: ComputerTaskRunner.Report, item: TaskScheduler.TaskItem) {
        let origin = computerTaskOrigins.removeValue(forKey: id)
        let route = WhatsAppRequest.parse(report.goal) != nil ? "whatsapp" : item.plan.direct != nil ? "direct" : "planner"
        computerTaskStats.record(report, route: "\(route) · \(item.plan.engine.rawValue)")
        speakWhenFree(report.spoken)
        let isStatus: Bool = {
            switch report.outcome {
            case .stopped, .timedOut, .stepLimit: true
            default: false
            }
        }()
        // Web searches saved their own turn (with the summary card).
        let savedItself = (item.plan.appName == "Google" && report.outcome == .done) || item.plan.appName == "Compare"
        if !savedItself {
            chatStore?.recordComputerTask(goal: origin?.goal ?? report.goal, source: origin?.source ?? .voice, answer: report.spoken,
                                          steps: report.steps, thumbnails: report.thumbnails, into: origin?.chatID, isStatus: isStatus)
        }
        // "Do the same on …" repeats this task; its result can be pasted or sent.
        if item.plan.appName != "Compare" {
            let goal = origin?.goal ?? report.goal
            addArtifact(.taskResult, summary: TaskContract.short(goal, 60), content: report.spoken, request: goal)
            conversationHistory.append((userTranscript: goal, assistantResponse: report.spoken))
            if conversationHistory.count > 10 { conversationHistory.removeFirst(conversationHistory.count - 10) }
        }
        // "Send another to him" knows who "him" is.
        if case .done = report.outcome, let request = WhatsAppRequest.parse(report.goal) {
            updateReferents(for: origin?.chatID) { referents in
                switch request.recipient {
                case .name(let name): referents.contact = .init(name: name, handle: nil, app: "WhatsApp")
                case .phone(let digits): referents.contact = .init(name: request.displayName, handle: digits, app: "WhatsApp")
                }
                referents.lastMessage = request.message
            }
        }
        // "Sent ✓, Undo (5s)": Undo deletes it for everyone, as its own small task.
        if let sent = report.sentMessage {
            toasts.show(.success, "Sent to \(sent.recipient) ✓", detail: "\u{201C}\(sent.text.prefix(80))\u{201D}",
                        action: .init(title: "Undo", seconds: 5) { [weak self] in
                            LunoLog.note(LunoLog.controller, "controller", "undo: deleting the sent message for everyone")
                            _ = self?.startComputerTask(sent.undoGoal, source: origin?.source ?? .voice, chatID: origin?.chatID)
                        })
        }
        switch report.outcome {
        case .done: break
        case .stopped: toasts.show(.info, "Stopped", detail: report.spoken)
        default: toasts.show(.error, "Couldn't finish", detail: report.spoken)
        }
    }
}

// MARK: - Window layout (Prompt 12G part 5)

extension CompanionManager {
    /// Tells the layout manager what Luno is showing, so cards stay off it and
    /// apps don't jump in front of a drawing (switching apps wipes drawings).
    func configureWindowLayout() {
        let layout = WindowLayoutManager.shared
        layout.setBusySource("drawings") { [weak self] in self?.screenDrawings.markFrames() ?? [] }
        layout.setBusySource("pointing") { [weak self] in
            // The buddy and its label at the pointed target.
            guard let point = self?.detectedElementScreenLocation else { return [] }
            return [CGRect(x: point.x - 40, y: point.y - 50, width: 240, height: 100)]
        }
        layout.setBusySource("circle") { [weak self] in
            guard let circled = self?.circles.model.highlight else { return [] }
            return [WindowLayoutManager.flipped(circled)]
        }
        layout.frontIsBusy = { [weak self] in
            guard let drawings = self?.screenDrawings else { return false }
            // A teaching explanation keeps its marks until the next question, so the marks cover it.
            return !drawings.marks.isEmpty || drawings.isInking
        }
    }
}

