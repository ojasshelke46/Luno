//
//  NotchHubView.swift
//  Luno
//
//  The Notch Hub's look. One shape morphs between three states: the black
//  pill that sits on the notch, the small cream peek panel while the hotkey
//  is held, and the full hub. Everything is drawn with LunoDS.
//

import AppKit
import SwiftUI

struct NotchHubRootView: View {
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shapeSize: CGSize {
        if model.isPoppedOut { return model.hubSize }
        switch model.mode {
        case .collapsed:
            let wings = model.showsStatusWings ? 2 * NotchGeometry.statusWingWidth : 0
            return CGSize(width: model.notchSize.width + wings, height: model.notchSize.height)
        case .peek: return NotchGeometry.peekSize
        case .notice: return NotchGeometry.noticeSize
        case .driving: return NotchGeometry.drivingSize(planLines: model.driving?.plan.count ?? 0)
        case .confirm: return NotchGeometry.confirmSize
        case .picker: return NotchGeometry.pickerSize(options: model.picker?.options.count ?? 2)
        case .expanded: return model.hubSize
        }
    }

    private var isOpen: Bool { model.mode != .collapsed || model.isPoppedOut }
    private var bottomRadius: CGFloat { isOpen ? LunoDS.Radius.panel : min(10, model.notchSize.height / 2) }
    private var topRadius: CGFloat { model.isPoppedOut ? LunoDS.Radius.panel : 0 }

    var body: some View {
        let shape = UnevenRoundedRectangle(topLeadingRadius: topRadius, bottomLeadingRadius: bottomRadius,
                                           bottomTrailingRadius: bottomRadius, topTrailingRadius: topRadius, style: .continuous)
        ZStack(alignment: .top) {
            ZStack(alignment: .top) {
                shape.fill(isOpen ? palette.background : LunoDS.Colors.notchBlack)
                content
                    .frame(width: shapeSize.width, height: shapeSize.height, alignment: .top)
                    .clipShape(shape)
                shape.strokeBorder(palette.line, lineWidth: isOpen ? LunoDS.Border.large : 0)
                // A job needs you: the collapsed pill pulses red (not in Focus).
                if !isOpen && !model.jobsNeedingYou.isEmpty && !model.isFocusOn {
                    NotchNeedsYouPulse(shape: shape)
                }
            }
            .frame(width: shapeSize.width, height: shapeSize.height)
            .background {
                shape.fill(palette.shadow)
                    .offset(isOpen ? LunoDS.Shadow.large : .zero)
                    .opacity(isOpen ? 1 : 0)
            }
            .onHover { hovering in
                if model.mode == .collapsed { model.onHoverPill(hovering) } else { model.onHoverPanel(hovering) }
            }
            .onTapGesture { if model.mode == .collapsed { model.onClickPill() } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, model.isPoppedOut ? NotchGeometry.windowMargin / 2 : 0)
        .animation(reduceMotion ? LunoDS.Motion.reducedMotionFade : .spring(response: 0.35, dampingFraction: 0.78), value: model.mode)
        .animation(LunoDS.Motion.stateChange, value: model.showsStatusWings)
    }

    @ViewBuilder private var content: some View {
        if model.isPoppedOut || model.mode == .expanded {
            NotchHubPanelContent(model: model)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.12)))
        } else if model.mode == .notice, let notice = model.notice {
            NotchNoticeContent(notice: notice, model: model)
                .padding(.top, model.notchSize.height)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.08)))
        } else if model.mode == .picker, let picker = model.picker {
            NotchPickerContent(picker: picker, model: model)
                .padding(.top, model.notchSize.height)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.08)))
        } else if model.mode == .confirm, let card = model.confirmation {
            NotchConfirmContent(card: card, model: model)
                .padding(.top, model.notchSize.height)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.08)))
        } else if model.mode == .driving, let driving = model.driving {
            NotchDrivingContent(driving: driving)
                .padding(.top, model.notchSize.height)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.08)))
        } else if model.mode == .peek {
            NotchPeekContent(model: model)
                .padding(.top, model.notchSize.height)
                .transition(.opacity.animation(LunoDS.Motion.hover.delay(0.08)))
        } else {
            NotchStatusWings(model: model)
        }
    }
}

// MARK: - Collapsed: status wings

/// Left wing: Luno's eyes while listening or answering, dots while thinking.
/// Right wing: running jobs as coloured dots, a red "!" when one needs you,
/// a green check for a moment when one finishes.
private struct NotchStatusWings: View {
    @ObservedObject var model: NotchHubModel

    var body: some View {
        if model.isFocusOn {
            // Focus: just a quiet dot when something wants attention.
            HStack {
                Spacer()
                if model.showsFinishedFlash || !model.jobsNeedingYou.isEmpty {
                    Circle().fill(model.jobsNeedingYou.isEmpty ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed).frame(width: 7, height: 7)
                        .frame(width: NotchGeometry.statusWingWidth)
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            wings
        }
    }

    private var wings: some View {
        HStack(spacing: 0) {
            ZStack {
                switch model.voiceStatus {
                case .listening, .answering: LunoEyes(color: LunoDS.Colors.lunoYellow, height: 12, isLively: true)
                case .thinking: LunoWorkingDots().foregroundStyle(LunoDS.Colors.lunoYellow)
                case .idle: EmptyView()
                }
            }
            .frame(width: NotchGeometry.statusWingWidth)
            Spacer(minLength: 0)
            ZStack {
                if !model.jobsNeedingYou.isEmpty {
                    Text("!").font(LunoDS.headingFont(size: 13)).foregroundStyle(LunoDS.Colors.ink)
                        .frame(width: 18, height: 18).background(Circle().fill(LunoDS.Colors.errorRed))
                } else if model.showsFinishedFlash {
                    Image(systemName: "checkmark").font(LunoDS.bodyFont(size: 10, weight: .bold)).foregroundStyle(LunoDS.Colors.ink)
                        .frame(width: 18, height: 18).background(Circle().fill(LunoDS.Colors.researchGreen))
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else if !model.runningJobs.isEmpty {
                    HStack(spacing: -4) {
                        ForEach(Array(model.runningJobs.prefix(3).enumerated()), id: \.offset) { _, job in
                            Circle().fill(job.helper.color).frame(width: 10, height: 10)
                        }
                    }
                }
            }
            .frame(width: NotchGeometry.statusWingWidth)
        }
        .frame(maxHeight: .infinity)
    }
}

/// Two vertical pills: Luno's eyes until the full mascot arrives (12B step 2).
struct LunoEyes: View {
    var color: Color = LunoDS.Colors.ink
    var height: CGFloat = 14
    /// Blinks now and then.
    var isLively = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !isLively || reduceMotion)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let blinkPhase = time.truncatingRemainder(dividingBy: 3.7)
            let openness: CGFloat = isLively && !reduceMotion && blinkPhase < 0.14 ? 0.15 : 1
            HStack(spacing: height * 0.55) {
                ForEach(0..<2, id: \.self) { _ in
                    Capsule(style: .circular).fill(color).frame(width: height * 0.36, height: height * openness)
                }
            }
            .frame(height: height)
        }
        .accessibilityHidden(true)
    }
}

// MARK: - Peek: hotkey held

private struct NotchPeekContent: View {
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: LunoDS.Spacing.md) {
            ZStack {
                Circle().fill(LunoDS.Colors.lunoYellow)
                    .overlay(Circle().strokeBorder(palette.line, lineWidth: LunoDS.Border.small))
                LunoEyes(height: 13, isLively: true)
            }
            .frame(width: 40, height: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(statusTitle).lunoText(.caption).foregroundStyle(palette.secondaryText)
                Text(model.liveTranscript.isEmpty ? "Listening…" : model.liveTranscript)
                    .lunoText(.body).foregroundStyle(palette.text)
                    .lineLimit(2).truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if model.voiceStatus == .listening {
                NotchMicLevel(level: model.audioLevel)
            } else if model.voiceStatus == .thinking {
                LunoWorkingDots().foregroundStyle(palette.text)
            }
        }
        .padding(.horizontal, LunoDS.Spacing.lg)
        .frame(maxHeight: .infinity)
    }

    private var statusTitle: String {
        switch model.voiceStatus {
        case .listening: "Listening"
        case .thinking: "Thinking"
        case .answering: "Answering"
        case .idle: "Luno"
        }
    }
}

/// Chunky bars driven by the mic level.
struct NotchMicLevel: View {
    let level: CGFloat
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(alignment: .center, spacing: 3) {
            ForEach(0..<5, id: \.self) { index in
                let weight: CGFloat = [0.55, 0.85, 1, 0.8, 0.5][index]
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(LunoDS.Colors.lunoYellow)
                    .overlay(RoundedRectangle(cornerRadius: 2.5, style: .continuous).strokeBorder(palette.line, lineWidth: 2))
                    .frame(width: 7, height: max(8, 30 * min(1, level * 1.6) * weight))
            }
        }
        .frame(height: 32)
        .animation(.easeOut(duration: 0.08), value: level)
        .accessibilityHidden(true)
    }
}

// MARK: - Expanded: the hub

struct NotchHubPanelContent: View {
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Group {
                switch model.tab {
                case .home: NotchHomeTab(model: model)
                case .settings:
                    if let manager = model.companionManager {
                        HubSettingsView(model: model, manager: manager)
                    } else {
                        NotchChatTab(model: model)
                    }
                case .chat:
                    if let store = model.chatStore {
                        ChatTabView(store: store, actions: model.chatActions)
                    } else {
                        NotchChatTab(model: model)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .overlay(alignment: .bottomTrailing) { NotchResizeGrip(model: model) }
        .background { keyboardShortcuts }
        .simultaneousGesture(TapGesture().onEnded { model.onInteraction() })
    }

    private var topBar: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            tabButton(.home, systemImage: "house", help: "Home (⌘1)")
            tabButton(.chat, systemImage: "bubble.left.and.bubble.right", help: "Chats (⌘2)")
            Spacer()
            LunoIconButton(systemImage: model.isPinned ? "pin.fill" : "pin", help: model.isPinned ? "Unpin" : "Keep open", size: .small) { model.onTogglePin() }
            if model.isPoppedOut {
                LunoIconButton(systemImage: "arrow.down.right.and.arrow.up.left", help: "Dock to the notch", size: .small) { model.onTogglePopOut() }
            } else {
                LunoIconButton(systemImage: "macwindow.badge.plus", help: "Pop out", size: .small) { model.onTogglePopOut() }
            }
            Button { model.onOpenSettings() } label: { Image(systemName: "gearshape") }
                .buttonStyle(.luno(model.tab == .settings ? .primary : .icon, size: .small))
                .accessibilityLabel("Settings")
                .lunoTooltip("Settings (⌘,)")
        }
        .padding(.horizontal, LunoDS.Spacing.lg)
        // The top bar sits beside the camera when docked under a real notch.
        .padding(.top, model.isPoppedOut || !model.hasNotch ? LunoDS.Spacing.md : max(LunoDS.Spacing.sm, model.notchSize.height - 24))
        .padding(.bottom, LunoDS.Spacing.sm)
    }

    private func tabButton(_ tab: NotchHubModel.Tab, systemImage: String, help: String) -> some View {
        Button { withAnimation(LunoDS.Motion.stateChange) { model.tab = tab } } label: { Image(systemName: systemImage) }
            .buttonStyle(.luno(model.tab == tab ? .primary : .icon, size: .small))
            .frame(width: 30)
            .accessibilityLabel(help)
            .accessibilityAddTraits(model.tab == tab ? .isSelected : [])
            .lunoTooltip(help)
    }

    static func keyEquivalent(_ binding: ShortcutBinding) -> KeyEquivalent {
        if binding.keyCode == 49 { return .space }
        if binding.keyCode == 36 { return .return }
        return KeyEquivalent(Character(ShortcutBinding.keyName(binding.keyCode).lowercased().prefix(1).description))
    }

    static func modifiers(_ binding: ShortcutBinding) -> EventModifiers {
        var modifiers: EventModifiers = []
        if binding.command { modifiers.insert(.command) }
        if binding.option { modifiers.insert(.option) }
        if binding.control { modifiers.insert(.control) }
        if binding.shift { modifiers.insert(.shift) }
        return modifiers
    }

    /// New chat (rebindable), ⌘K search chats, ⌘, settings, ⌘1 / ⌘2 tabs.
    private var keyboardShortcuts: some View {
        ZStack {
            Button("") { model.onNewChat() }.keyboardShortcut(Self.keyEquivalent(LunoSettings.shared.newChatShortcut), modifiers: Self.modifiers(LunoSettings.shared.newChatShortcut))
            Button("") { model.onSearchChats() }.keyboardShortcut("k")
            Button("") { model.onOpenSettings() }.keyboardShortcut(",")
            Button("") { model.tab = .home }.keyboardShortcut("1")
            Button("") { model.tab = .chat }.keyboardShortcut("2")
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// Drag the bottom-right corner to resize the hub.
private struct NotchResizeGrip: View {
    let model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        Image(systemName: "arrow.down.right")
            .font(LunoDS.bodyFont(size: 10, weight: .bold))
            .foregroundStyle(palette.secondaryText)
            .frame(width: 22, height: 22)
            .overlay { NotchResizeHandle(model: model) }
            .padding(6)
            .accessibilityLabel("Resize")
    }
}

/// AppKit, not a SwiftUI drag: it reads the pointer in screen coordinates and
/// stops a popped-out window from moving while it is being resized.
private struct NotchResizeHandle: NSViewRepresentable {
    let model: NotchHubModel

    func makeNSView(context: Context) -> HandleView {
        let view = HandleView()
        view.model = model
        return view
    }

    func updateNSView(_ view: HandleView, context: Context) { view.model = model }

    final class HandleView: NSView {
        var model: NotchHubModel?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) { model?.onResizeBegan(NSEvent.mouseLocation) }
        override func mouseDragged(with event: NSEvent) { model?.onResize(NSEvent.mouseLocation) }
        override func mouseUp(with event: NSEvent) { model?.onResizeEnded() }

        // Tracking areas, because cursor rects only apply in the key window.
        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways], owner: self))
        }

        override func mouseEntered(with event: NSEvent) { NSCursor.crosshair.set() }
        override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
    }
}

// MARK: - Home

private struct NotchHomeTab: View {
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette
    @State private var waving = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.lg) {
                HStack(alignment: .center, spacing: LunoDS.Spacing.md) {
                    Text(model.firstName.isEmpty ? "\(NotchHubModel.greeting(at: model.clock()))." : "\(NotchHubModel.greeting(at: model.clock())), \(model.firstName).")
                        .lunoText(.display).foregroundStyle(palette.text)
                    LunoMascotView(state: model.showsFinishedFlash || waving ? .stepDone : (model.jobsNeedingYou.isEmpty ? .idle : .needsYou), size: 64,
                                   squishTrigger: model.helperLaunchCount, frozenTime: model.mascotFrozenTime)
                        .task {
                            guard model.mascotFrozenTime == nil else { return }
                            // A little hello hop when Home opens.
                            waving = true
                            try? await Task.sleep(for: .milliseconds(1100))
                            waving = false
                        }
                }
                quickActions
                if !model.ideas.isEmpty {
                    IdeaDeck(ideas: model.ideas, doIt: model.onDoIdea, dismiss: model.onDismissIdea, never: model.onNeverIdea)
                }
                if !model.jobsNeedingYou.isEmpty {
                    section("Needs you") {
                        ForEach(model.jobsNeedingYou) { job in NotchNeedsYouCard(job: job, model: model) }
                    }
                }
                if !model.runningJobs.isEmpty {
                    section("Running now") {
                        ForEach(Array(model.runningJobs.enumerated()), id: \.element.id) { index, job in
                            NotchRunningCard(job: job).lunoStaggerIn(index: index)
                        }
                    }
                }
                section("Recent results") {
                    if model.finishedJobs.isEmpty {
                        Text("Nothing yet. Say \u{201C}Luno agent, …\u{201D} and hand off a job; it lands here when it's done.")
                            .lunoText(.body).foregroundStyle(palette.secondaryText)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: LunoDS.Spacing.lg)], alignment: .leading, spacing: LunoDS.Spacing.lg) {
                            ForEach(Array(model.finishedJobs.prefix(6).enumerated()), id: \.element.id) { index, job in
                                NotchResultSticker(job: job, tilt: index.isMultiple(of: 2) ? -1.5 : 1.2) { model.onOpenJob(job.id) }
                                    .lunoStaggerIn(index: index)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, LunoDS.Spacing.lg)
            .padding(.bottom, LunoDS.Spacing.xl)
        }
        .scrollIndicators(.never)
    }

    private var quickActions: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            LunoButton(title: "Ask", systemImage: "sparkle", kind: .primary, size: .small) { model.onAsk() }
            if model.lessons.isEmpty {
                LunoButton(title: "Start lesson", systemImage: "graduationcap", size: .small) {}.disabled(true)
            } else {
                Menu {
                    ForEach(model.lessons, id: \.id) { lesson in Button(lesson.title) { model.onStartLesson(lesson.id) } }
                } label: {
                    Label("Start lesson", systemImage: "graduationcap")
                }
                .menuStyle(.button)
                .buttonStyle(.luno(.secondary, size: .small))
                .fixedSize()
            }
            LunoButton(title: "Dictate", systemImage: "mic", size: .small) { model.onDictate() }
            LunoButton(title: "Draw on screen", systemImage: "pencil.tip", size: .small) { model.onDraw() }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            Text(title).lunoText(.title).foregroundStyle(palette.text)
            content()
        }
    }
}

private struct NotchNeedsYouCard: View {
    let job: NotchHubModel.JobSummary
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette
    @State private var reply = ""

    var body: some View {
        LunoCard(tab: LunoDS.Colors.errorRed) {
            HStack(spacing: LunoDS.Spacing.xs) {
                SubagentMascotView(kind: job.helper, phase: .needsYou, size: 34)
                LunoChip(title: "Needs you", systemImage: "exclamationmark", fill: LunoDS.Colors.errorRed)
                Text(job.title).lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(1)
            }
            Text(job.question?.title ?? "").lunoText(.headline).foregroundStyle(palette.text).padding(.top, LunoDS.Spacing.xs)
            if let detail = job.question?.detail, !detail.isEmpty {
                Text(detail).lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(3)
            }
            HStack(spacing: LunoDS.Spacing.sm) {
                if job.question?.isApproval == true {
                    LunoButton(title: "Approve", kind: .primary, size: .small) { model.onAnswer(job.id, .approve) }
                    LunoButton(title: "Decline", size: .small) { model.onAnswer(job.id, .decline) }
                } else if let options = job.question?.options, !options.isEmpty {
                    ForEach(options, id: \.self) { option in
                        LunoButton(title: option, size: .small) { model.onAnswer(job.id, .text(option)) }
                    }
                } else {
                    LunoInput(placeholder: "Your answer", text: $reply) { model.onAnswer(job.id, .text(reply)) }
                }
            }
            .padding(.top, LunoDS.Spacing.sm)
        }
    }
}

private struct NotchRunningCard: View {
    let job: NotchHubModel.JobSummary
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(tab: job.helper.color) {
            HStack(alignment: .center) {
                SubagentMascotView(kind: job.helper, phase: .working, size: 34)
                Text(job.title).lunoText(.headline).foregroundStyle(palette.text).lineLimit(1)
                Spacer()
                if job.stepsTotal > 0 {
                    Text("\(job.stepsDone) of \(job.stepsTotal)").lunoText(.caption).foregroundStyle(palette.secondaryText).monospacedDigit()
                }
            }
            Text(job.activity).lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(1).padding(.bottom, LunoDS.Spacing.sm)
            LunoProgressBar(value: job.stepsTotal > 0 ? Double(job.stepsDone) / Double(job.stepsTotal) : 0.08, height: 14)
        }
    }
}

/// A finished job as a slightly tilted sticker card.
private struct NotchResultSticker: View {
    let job: NotchHubModel.JobSummary
    let tilt: Double
    let open: () -> Void
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCardButton(action: open) {
            HStack {
                LunoChip(title: job.failure == nil ? "Done" : "Didn't finish", systemImage: job.failure == nil ? "checkmark" : "xmark",
                         fill: job.failure == nil ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                Spacer()
            }
            Text(job.title).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2).padding(.top, LunoDS.Spacing.sm)
            Text(job.failure ?? job.summary).lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(2)
        }
        .rotationEffect(.degrees(tilt))
        .accessibilityLabel("\(job.title), \(job.failure == nil ? "done" : "didn't finish")")
    }
}

// MARK: - Chat (filled in by 12C step 2)

private struct NotchChatTab: View {
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(spacing: LunoDS.Spacing.md) {
            Spacer()
            ZStack {
                RoundedRectangle(cornerRadius: LunoDS.Radius.card, style: .continuous).fill(LunoDS.Colors.coderCyan)
                    .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.card, style: .continuous).strokeBorder(palette.line, lineWidth: LunoDS.Border.large))
                LunoEyes(height: 18)
            }
            .frame(width: 76, height: 64)
            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.card, style: .continuous).fill(palette.shadow).offset(x: 4, y: 5))
            Text("No chats yet").lunoText(.title).foregroundStyle(palette.text)
            Text("Hold Control + Option and ask anything. Every question and answer will be saved here.")
                .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 360)
            LunoButton(title: "Ask Luno", systemImage: "sparkle", kind: .primary) { model.onAsk() }
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
}


// MARK: - Notifications

/// A red glow that pulses around the pill while a job waits for the user.
private struct NotchNeedsYouPulse: View {
    let shape: UnevenRoundedRectangle
    @State private var bright = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        shape.strokeBorder(LunoDS.Colors.errorRed, lineWidth: 3)
            .opacity(reduceMotion ? 1 : (bright ? 1 : 0.25))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 0.7).repeatForever(autoreverses: true)) { bright = true }
            }
            .allowsHitTesting(false)
    }
}

/// "Which Rahul?": one button per match, or say the name or "the second one".
private struct NotchPickerContent: View {
    let picker: PickerCard
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            HStack(spacing: LunoDS.Spacing.sm) {
                SubagentMascotView(kind: .operator, phase: .needsYou, size: 32)
                Text(picker.question).lunoText(.headline).foregroundStyle(palette.text)
                Spacer()
                LunoIconButton(systemImage: "xmark", help: "Cancel", size: .small) { model.onPick(nil) }
            }
            ForEach(Array(picker.options.prefix(5).enumerated()), id: \.offset) { index, option in
                Button { model.onPick(index) } label: {
                    HStack {
                        Text("\(index + 1)").lunoText(.caption).foregroundStyle(palette.secondaryText).frame(width: 14)
                        Text(option).lunoText(.callout).foregroundStyle(palette.text).lineLimit(1)
                        Spacer()
                    }
                    .padding(.horizontal, LunoDS.Spacing.xs)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    .lunoSurface(radius: LunoDS.Radius.small, border: LunoDS.Border.small, shadow: .zero)
                }
                .buttonStyle(.plain)
                .lunoPointerCursor()
            }
        }
        .padding(.horizontal, LunoDS.Spacing.md)
        .padding(.vertical, LunoDS.Spacing.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        .onHover { model.onHoverPanel($0) }
    }
}

/// A risky step, exactly as it will happen: the app, who it goes to (name
/// and number, so a misheard name is caught) and the full text.
private struct NotchConfirmContent: View {
    let card: ConfirmationCard
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            HStack(spacing: LunoDS.Spacing.sm) {
                SubagentMascotView(kind: .operator, phase: .needsYou, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(card.title).lunoText(.headline).foregroundStyle(palette.text)
                    Text("In \(card.appName)").lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer()
            }
            if let name = card.recipientName ?? card.recipientHandle {
                HStack(spacing: LunoDS.Spacing.xxs) {
                    Text("To").lunoText(.caption).foregroundStyle(palette.secondaryText)
                    Text(name).lunoText(.callout).fontWeight(.semibold).foregroundStyle(palette.text)
                    if card.recipientName != nil {
                        Text(card.recipientHandle ?? "number not shown: check the name")
                            .lunoText(.caption).foregroundStyle(card.recipientHandle == nil ? LunoDS.Colors.errorRed : palette.secondaryText)
                    }
                }
            }
            if card.writtenByLuno {
                // The user asked Luno to write it: say so, so these words are never mistaken for theirs.
                LunoChip(title: "Luno wrote this", systemImage: "pencil", fill: LunoDS.Colors.lunoYellow)
            }
            ScrollView {
                Text(card.text ?? card.detail)
                    .lunoText(.callout).foregroundStyle(palette.text).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(LunoDS.Spacing.xs)
            }
            .frame(maxHeight: 76)
            .lunoSurface(radius: LunoDS.Radius.small, border: LunoDS.Border.small, shadow: .zero)
            HStack(spacing: LunoDS.Spacing.xs) {
                Text("or say \u{201C}yes, \(card.kind.verb.lowercased()) it\u{201D}").lunoText(.caption).foregroundStyle(palette.secondaryText)
                Spacer()
                LunoButton(title: "Cancel", size: .small) { model.onDecideConfirmation(false) }
                    .keyboardShortcut(.cancelAction)
                LunoButton(title: card.kind.verb, systemImage: "checkmark", kind: .primary, size: .small) { model.onDecideConfirmation(true) }
            }
        }
        .padding(.horizontal, LunoDS.Spacing.md)
        .padding(.vertical, LunoDS.Spacing.xs)
        .frame(maxHeight: .infinity, alignment: .top)
        .onHover { model.onHoverPanel($0) }
    }
}

/// "Luno is driving: step 3, typing the message", and how to stop it.
private struct NotchDrivingContent: View {
    let driving: NotchHubModel.Driving
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            SubagentMascotView(kind: .operator, phase: driving.isWaiting ? .needsYou : .working, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(driving.isWaiting ? "Luno needs you" : "Luno is driving").lunoText(.headline).foregroundStyle(palette.text)
                Text(driving.isWaiting ? driving.activity : "Step \(driving.step), \(driving.activity)")
                    .lunoText(.callout).foregroundStyle(palette.secondaryText).lineLimit(1)
                    .contentTransition(.opacity)
                    .animation(LunoDS.Motion.stateChange, value: driving)
                // The plan: what Luno is aiming for and what it assumed, so nobody has to ask.
                if !driving.isWaiting {
                    ForEach(Array(driving.plan.prefix(4).enumerated()), id: \.offset) { _, line in
                        Text(line).lunoText(.caption).foregroundStyle(palette.secondaryText).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: LunoDS.Spacing.xs)
            if !driving.isWaiting {
                LunoChip(title: "esc to stop", systemImage: "escape", fill: SubagentKind.operator.color)
            }
        }
        .padding(.horizontal, LunoDS.Spacing.md)
        .frame(maxHeight: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// "<job> is ready" under the notch, with the helper hopping.
private struct NotchNoticeContent: View {
    let notice: NotchHubModel.Notice
    @ObservedObject var model: NotchHubModel
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            SubagentMascotView(kind: notice.helper, phase: notice.succeeded ? .done : .failed, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(notice.title).lunoText(.headline).foregroundStyle(palette.text).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Text(notice.succeeded ? "is ready" : "couldn't finish").lunoText(.callout).foregroundStyle(palette.secondaryText)
            }
            Spacer(minLength: LunoDS.Spacing.xs)
            LunoButton(title: "Open", kind: .primary, size: .small) { model.onOpenNotice() }
            LunoIconButton(systemImage: "xmark", help: "Dismiss", size: .small) { model.onDismissNotice() }
        }
        .padding(.horizontal, LunoDS.Spacing.md)
        .frame(maxHeight: .infinity)
        .onHover { model.onHoverPanel($0) }
    }
}
