//
//  ChatTabView.swift
//  Luno
//
//  The hub's Chat tab: a left rail of chats (search, grouped by day, pin,
//  rename, delete) and the conversation, with voice and typed turns, rich
//  results (cards, chips, screenshots Luno looked at, files helpers made)
//  and an input bar (attach, text, speak toggle, send, hold-to-talk mic).
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// What the Chat tab needs from the rest of Luno.
@MainActor
final class ChatTabActions: ObservableObject {
    @Published var isAnswering = false
    @Published var streamingAnswer = ""
    @Published var streamingSource: ChatMessage.Source = .voice
    @Published var isListening = false
    @Published var audioLevel: CGFloat = 0
    /// Bumped by ⌘K so the search field takes focus.
    @Published var focusSearchRequest = 0
    @Published var speakAnswers = UserDefaults.standard.object(forKey: "hubSpeakAnswers") as? Bool ?? false {
        didSet { UserDefaults.standard.set(speakAnswers, forKey: "hubSpeakAnswers") }
    }
    var ask: (String, Bool, CompanionManager.TypedAttachment, String?) -> Void = { _, _, _, _ in }
    var beginTalking: () -> Void = {}
    var endTalking: () -> Void = {}
    /// The current chat's standing rules ("Your tab only"), shown as chips.
    @Published var sessionRules: [SessionRule] = []
    var liftRule: (SessionRule) -> Void = { _ in }
    /// Opens a saved explanation in the explainer window again (12L).
    var playExplanation: (ExplainRecord) -> Void = { _ in }
}

struct ChatTabView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var actions: ChatTabActions
    @Environment(\.lunoPalette) private var palette
    @State private var query = ""
    @State private var renaming: ChatSummary?
    @State private var renameText = ""

    var body: some View {
        HStack(spacing: 0) {
            rail.frame(width: 230)
            Rectangle().fill(palette.line).frame(width: LunoDS.Border.small)
            ChatConversationView(store: store, actions: actions)
        }
        .sheet(item: $renaming) { chat in
            VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
                Text("Rename chat").lunoText(.title).foregroundStyle(palette.text)
                LunoInput(placeholder: "Chat name", text: $renameText, systemImage: "pencil") { commitRename(chat) }
                HStack {
                    Spacer()
                    LunoButton(title: "Cancel") { renaming = nil }
                    LunoButton(title: "Rename", kind: .primary) { commitRename(chat) }
                }
            }
            .padding(LunoDS.Spacing.lg)
            .frame(width: 360)
            .background(palette.background)
            .lunoThemed()
        }
    }

    private func commitRename(_ chat: ChatSummary) {
        store.rename(chat.id, to: renameText)
        renaming = nil
    }

    // MARK: Rail

    private var shownChats: [ChatSummary] { query.isEmpty ? store.chats : store.search(query) }

    private var rail: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            ChatSearchField(query: $query, focusRequest: actions.focusSearchRequest)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                    let groups = Dictionary(grouping: shownChats) { $0.pinned ? "Pinned" : ChatStore.group(for: $0.updatedAt) }
                    ForEach(["Pinned", "Today", "Yesterday", "This week", "Older"], id: \.self) { group in
                        if let chats = groups[group], !chats.isEmpty {
                            Text(group).lunoText(.caption).foregroundStyle(palette.secondaryText).padding(.top, LunoDS.Spacing.xs)
                            ForEach(chats) { chat in
                                chatRow(chat)
                                    .onAppear { if chat.id == store.chats.last?.id && query.isEmpty { store.loadMore() } }
                            }
                        }
                    }
                    if shownChats.isEmpty {
                        Text(query.isEmpty ? "No chats yet" : "Nothing matches \u{201C}\(query)\u{201D}")
                            .lunoText(.callout).foregroundStyle(palette.secondaryText).padding(.top, LunoDS.Spacing.sm)
                    }
                }
                .padding(.trailing, LunoDS.Spacing.xs)
            }
            .scrollIndicators(.never)
            LunoButton(title: "New chat", systemImage: "plus", size: .small) { store.newChat() }
        }
        .padding(LunoDS.Spacing.sm)
    }

    private func chatRow(_ chat: ChatSummary) -> some View {
        let isSelected = chat.id == store.currentChatID
        return Button { store.select(chat.id) } label: {
            HStack(spacing: LunoDS.Spacing.xs) {
                Image(systemName: chat.kind == .voice ? "mic.fill" : (chat.kind == .typed ? "keyboard" : "sparkles"))
                    .font(LunoDS.bodyFont(size: 11, weight: .bold)).frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(chat.title).lunoText(.callout).lineLimit(1)
                    Text(chat.updatedAt.formatted(date: .omitted, time: .shortened)).lunoText(.caption).foregroundStyle(palette.secondaryText)
                }
                Spacer(minLength: 0)
                if chat.pinned { Image(systemName: "pin.fill").font(LunoDS.bodyFont(size: 9, weight: .bold)) }
            }
            .foregroundStyle(palette.text)
            .padding(.horizontal, LunoDS.Spacing.xs)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).fill(isSelected ? LunoDS.Colors.lunoYellow : .clear))
            .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).strokeBorder(palette.line, lineWidth: isSelected ? 2 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .lunoPointerCursor()
        .contextMenu {
            Button(chat.pinned ? "Unpin" : "Pin") { store.togglePin(chat.id) }
            Button("Rename…") { renameText = chat.title; renaming = chat }
            Divider()
            Button("Delete", role: .destructive) { store.delete(chat.id) }
        }
    }
}

/// The search box; ⌘K focuses it.
private struct ChatSearchField: View {
    @Binding var query: String
    let focusRequest: Int
    @FocusState private var focused: Bool
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            Image(systemName: "magnifyingglass").font(LunoDS.bodyFont(size: 12, weight: .bold)).foregroundStyle(palette.text)
            TextField("", text: $query, prompt: Text("Search chats").foregroundStyle(palette.secondaryText))
                .textFieldStyle(.plain).font(LunoDS.font(.callout)).foregroundStyle(palette.text).focused($focused)
        }
        .padding(.horizontal, LunoDS.Spacing.sm)
        .frame(height: 34)
        .lunoSurface(radius: LunoDS.Radius.button, border: LunoDS.Border.small, shadow: CGSize(width: 3, height: 4))
        .onChange(of: focusRequest) { _, _ in focused = true }
    }
}

// MARK: - Conversation

private struct ChatConversationView: View {
    @ObservedObject var store: ChatStore
    @ObservedObject var actions: ChatTabActions
    @Environment(\.lunoPalette) private var palette
    @State private var draft = ""
    @State private var attachment: CompanionManager.TypedAttachment = .none

    private var messages: [ChatMessage] {
        _ = store.revision
        return store.currentChatID.map(store.messages(in:)) ?? []
    }

    var body: some View {
        VStack(spacing: 0) {
            if !actions.sessionRules.isEmpty { ruleChips }
            if messages.isEmpty && !actions.isAnswering {
                emptyState
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
                            ForEach(messages) { message in ChatMessageView(message: message, onPlayExplanation: actions.playExplanation).id(message.id) }
                            if actions.isAnswering {
                                ChatStreamingBubble(text: actions.streamingAnswer).id("streaming")
                            }
                        }
                        .padding(LunoDS.Spacing.md)
                        .padding(.trailing, LunoDS.Shadow.small.width)
                    }
                    .scrollIndicators(.never)
                    .onChange(of: messages.count) { _, _ in withAnimation(LunoDS.Motion.stateChange) { proxy.scrollTo(messages.last?.id, anchor: .bottom) } }
                    .onChange(of: actions.streamingAnswer) { _, _ in proxy.scrollTo("streaming", anchor: .bottom) }
                    .onAppear { proxy.scrollTo(messages.last?.id, anchor: .bottom) }
                }
            }
            inputBar
        }
    }

    /// "Your tab only · No videos": what Luno was told to keep doing in this chat. × lifts one.
    private var ruleChips: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            Text("Rules").lunoText(.caption).foregroundStyle(palette.secondaryText)
            ForEach(actions.sessionRules) { rule in
                Button { actions.liftRule(rule) } label: {
                    LunoChip(title: rule.chip + "  ×", systemImage: rule == .noMedia ? "speaker.slash.fill" : "macwindow")
                }
                .buttonStyle(.plain)
                .lunoPointerCursor()
                .help("Luno keeps this for the chat. Click to lift it.")
                .accessibilityLabel("Rule: \(rule.chip). Remove")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, LunoDS.Spacing.md)
        .padding(.vertical, LunoDS.Spacing.xs)
    }

    private var emptyState: some View {
        VStack(spacing: LunoDS.Spacing.md) {
            Spacer()
            LunoMascotView(state: actions.isListening ? .listening : .idle, size: 88, audioLevel: actions.audioLevel)
            Text("No chats yet").lunoText(.title).foregroundStyle(palette.text)
            Text("Hold the mic or Control + Option and ask anything, or type below. Every question and answer is saved here, on this Mac.")
                .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 360)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Input bar

    private var inputBar: some View {
        HStack(spacing: LunoDS.Spacing.sm) {
            HoldToTalkButton(isListening: actions.isListening, level: actions.audioLevel, begin: actions.beginTalking, end: actions.endTalking)
            Menu {
                Button("Choose a file…") { chooseFile() }
                Button("A screenshot of my screens") { attachment = .screenshot }
                if attachment != .none { Divider(); Button("Remove attachment") { attachment = .none } }
            } label: {
                Image(systemName: attachment == .none ? "paperclip" : "paperclip.badge.ellipsis")
            }
            .menuStyle(.button)
            .buttonStyle(.luno(attachment == .none ? .icon : .primary, size: .small))
            .menuIndicator(.hidden)
            .fixedSize()
            .lunoTooltip(attachmentLabel)
            LunoInput(placeholder: "Ask Luno…", text: $draft, systemImage: nil) { send() }
            LunoIconButton(systemImage: actions.speakAnswers ? "speaker.wave.2.fill" : "speaker.slash",
                           help: actions.speakAnswers ? "Luno speaks typed answers" : "Typed answers are silent", size: .small) {
                actions.speakAnswers.toggle()
            }
            LunoButton(title: "Send", systemImage: "arrow.up", kind: .primary, size: .small, action: send)
                .disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || actions.isAnswering)
        }
        .padding(LunoDS.Spacing.sm)
        .overlay(alignment: .top) { Rectangle().fill(palette.line).frame(height: LunoDS.Border.small) }
    }

    private var attachmentLabel: String {
        switch attachment {
        case .none: "Attach a file or a screenshot"
        case .screenshot: "Sending a screenshot with your question"
        case .file(let url): "Sending \(url.lastPathComponent)"
        }
    }

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { attachment = .file(url) }
    }

    private func send() {
        let text = draft
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty, !actions.isAnswering else { return }
        draft = ""
        actions.ask(text, actions.speakAnswers, attachment, store.currentChatID)
        attachment = .none
    }
}

/// Press and hold to talk; chunky bars dance inside while listening.
private struct HoldToTalkButton: View {
    let isListening: Bool
    let level: CGFloat
    let begin: () -> Void
    let end: () -> Void
    @State private var pressed = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        ZStack {
            Circle().fill(palette.shadow).offset(pressed ? .zero : CGSize(width: 3, height: 4))
            Circle().fill(isListening ? LunoDS.Colors.lunoYellow : palette.surface)
            Circle().strokeBorder(palette.line, lineWidth: LunoDS.Border.small)
            if isListening {
                NotchMicLevel(level: level).scaleEffect(0.6)
            } else {
                Image(systemName: "mic.fill").font(LunoDS.bodyFont(size: 16, weight: .bold)).foregroundStyle(palette.text)
            }
        }
        .frame(width: 46, height: 46)
        .offset(pressed ? CGSize(width: 3, height: 4) : .zero)
        .animation(LunoDS.Motion.pressDown, value: pressed)
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { _ in if !pressed { pressed = true; begin() } }
            .onEnded { _ in pressed = false; end() })
        .lunoPointerCursor()
        .lunoTooltip("Hold to talk")
        .accessibilityLabel("Hold to talk")
    }
}

// MARK: - Messages

private struct ChatMessageView: View {
    let message: ChatMessage
    var onPlayExplanation: (ExplainRecord) -> Void = { _ in }
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        if message.role == .user {
            HStack {
                Spacer(minLength: 80)
                VStack(alignment: .trailing, spacing: LunoDS.Spacing.xs) {
                    VStack(alignment: .leading, spacing: 4) {
                        if message.source == .voice {
                            LunoChip(title: "Said", systemImage: "mic.fill")
                        }
                        Text(message.text).lunoText(.body).foregroundStyle(LunoDS.Colors.onAccent).textSelection(.enabled)
                    }
                    .padding(LunoDS.Spacing.sm)
                    .lunoSurface(fill: LunoDS.Colors.lunoYellow, radius: LunoDS.Radius.card, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
                    ForEach(message.attachments.filter { $0.kind == .screenshot }) { attachment in
                        if let data = attachment.thumbnail, let image = NSImage(data: data) {
                            Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: 200)
                                .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).strokeBorder(palette.line, lineWidth: 2))
                                .lunoTooltip("What Luno looked at (passwords blurred)")
                        }
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                    LunoMascotView(state: .idle, size: 28, frozenTime: 0.5)
                    VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
                        Text(message.text).lunoText(.body).foregroundStyle(palette.text).textSelection(.enabled)
                        if !message.extras.chips.isEmpty {
                            HStack(spacing: LunoDS.Spacing.xxs) {
                                ForEach(message.extras.chips, id: \.self) { chip in
                                    LunoChip(title: chip, systemImage: chip.hasPrefix("pointed") ? "cursorarrow.rays" : (chip.hasPrefix("drew") ? "pencil.tip" : "sparkles"),
                                             fill: LunoDS.Colors.lime)
                                }
                            }
                        }
                        if let steps = message.extras.steps, !steps.isEmpty {
                            ChatStepList(steps: steps, attachments: message.attachments.filter { $0.kind == .step })
                        }
                        if let card = message.extras.card {
                            CardBlocksView(blocks: CardBlock.parse(card))
                        }
                        if let explanation = message.extras.explanation {
                            LunoButton(title: "Play again", systemImage: "play.rectangle", size: .small) { onPlayExplanation(explanation) }
                                .lunoPointerCursor()
                                .help("Open this explanation in the explainer window")
                        }
                        ForEach(message.extras.files, id: \.self) { path in ChatFileCard(url: URL(fileURLWithPath: path)) }
                        if let report = message.extras.report {
                            LunoButton(title: "Full report", systemImage: "doc.text", size: .small) { NSWorkspace.shared.open(URL(fileURLWithPath: report)) }
                        }
                    }
                    .padding(LunoDS.Spacing.sm)
                    .lunoSurface(radius: LunoDS.Radius.card, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
                    Spacer(minLength: 40)
                }
            }
        }
    }
}

/// Each action Luno took on the Mac, with before/after thumbnails (hover to enlarge).
private struct ChatStepList: View {
    let steps: [ChatMessage.StepLog]
    let attachments: [ChatMessage.Attachment]
    @State private var expanded = false
    @Environment(\.lunoPalette) private var palette

    private var visibleSteps: [ChatMessage.StepLog] { expanded || steps.count <= 4 ? steps : Array(steps.suffix(4)) }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xxs) {
            if steps.count > 4 {
                Button(expanded ? "Show fewer" : "Show all \(steps.count) steps") { withAnimation(LunoDS.Motion.stateChange) { expanded.toggle() } }
                    .buttonStyle(.plain).lunoText(.caption).foregroundStyle(palette.secondaryText).lunoPointerCursor()
            }
            ForEach(visibleSteps, id: \.number) { step in
                HStack(spacing: LunoDS.Spacing.xs) {
                    LunoChip(title: "\(step.number). \(step.summary)", systemImage: step.succeeded ? "cursorarrow.click.2" : "exclamationmark.triangle",
                             fill: step.succeeded ? LunoDS.Colors.lime : LunoDS.Colors.errorRed)
                    Spacer(minLength: 0)
                    thumbnail(step.number, "before")
                    Image(systemName: "arrow.right").font(LunoDS.bodyFont(size: 9, weight: .bold)).foregroundStyle(palette.secondaryText)
                    thumbnail(step.number, "after")
                }
            }
        }
    }

    @ViewBuilder private func thumbnail(_ number: Int, _ moment: String) -> some View {
        if let data = attachments.first(where: { $0.path == "\(number):\(moment)" })?.thumbnail, let image = NSImage(data: data) {
            Image(nsImage: image).resizable().scaledToFill().frame(width: 54, height: 34)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(palette.line, lineWidth: 1.5))
                .lunoTooltip(moment == "before" ? "Before step \(number)" : "After step \(number)")
        } else {
            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(palette.line.opacity(0.3), lineWidth: 1.5).frame(width: 54, height: 34)
        }
    }
}

/// A file a helper made: Open (or Open image) and Show in Finder.
private struct ChatFileCard: View {
    let url: URL
    @Environment(\.lunoPalette) private var palette
    private var isImage: Bool { ["png", "jpg", "jpeg", "gif", "heic", "webp"].contains(url.pathExtension.lowercased()) }

    var body: some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.xs) {
            if isImage, let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 160)
                    .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous))
            }
            HStack(spacing: LunoDS.Spacing.xs) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 24, height: 24)
                Text(url.lastPathComponent).lunoText(.callout).foregroundStyle(palette.text).lineLimit(1)
                Spacer()
                LunoButton(title: isImage ? "Open image" : "Open", kind: .primary, size: .small) { NSWorkspace.shared.open(url) }
                LunoIconButton(systemImage: "folder", help: "Show in Finder", size: .small) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
        }
        .padding(LunoDS.Spacing.xs)
        .lunoSurface(radius: LunoDS.Radius.button, border: 2, shadow: CGSize(width: 2, height: 3))
    }
}

/// Luno's answer as it streams in.
private struct ChatStreamingBubble: View {
    let text: String
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
            LunoMascotView(state: text.isEmpty ? .thinking : .speaking, size: 28)
            Group {
                if text.isEmpty {
                    LunoWorkingDots().foregroundStyle(palette.text)
                } else {
                    Text(text).lunoText(.body).foregroundStyle(palette.text)
                }
            }
            .padding(LunoDS.Spacing.sm)
            .lunoSurface(radius: LunoDS.Radius.card, border: LunoDS.Border.small, shadow: LunoDS.Shadow.small)
            Spacer(minLength: 40)
        }
    }
}
