import AppKit
import Combine
import SwiftUI

struct SentRequest: Identifiable, Codable {
    struct Image: Codable {
        let label: String
        let jpeg: Data
        let blurredRegions: Int
    }
    let id: UUID
    let date: Date
    let provider: String
    let instructions: String
    let text: String
    let history: [String]
    let images: [Image]
}

/// Stores only provider-bound data, atomically, outside cloud-synced folders.
/// A per-request file makes deleting one entry independent of older requests.
final class SentRequestLog: ObservableObject {
    @Published private(set) var entries: [SentRequest]
    @Published private(set) var errorMessage: String?
    let directory: URL
    private let files = FileManager.default
    private var panel: NSPanel?

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "Luno/Sent requests")) {
        self.directory = directory
        let urls = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
        entries = urls.filter { $0.pathExtension == "plist" }.compactMap { url in
            (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(SentRequest.self, from: $0) }
        }.sorted { $0.date > $1.date }
    }

    func record(provider: String, request: LunoBrainRequest) {
        record(SentRequest(id: UUID(), date: Date(), provider: provider, instructions: request.instructions, text: request.question,
            history: request.conversationHistory.flatMap { ["User · " + $0.userTranscript, "Luno · " + $0.assistantResponse] },
            images: request.screenCaptures.map { .init(label: $0.label, jpeg: $0.imageData, blurredRegions: $0.protectedImage.regionCount) }))
    }

    /// Requests that aren't voice-lane brain requests (background agents).
    func record(provider: String, instructions: String, text: String, captures: [CompanionScreenCapture]) {
        record(SentRequest(id: UUID(), date: Date(), provider: provider, instructions: instructions, text: text, history: [],
            images: captures.map { .init(label: $0.label, jpeg: $0.imageData, blurredRegions: $0.protectedImage.regionCount) }))
    }

    private func record(_ entry: SentRequest) {
        entries.insert(entry, at: 0)
        do {
            try files.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(entry).write(to: url(entry.id), options: .atomic)
            try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url(entry.id).path)
        } catch { errorMessage = "This request is available for this session only. " + error.localizedDescription }
        if entries.count > 20 { delete(ids: Set(entries.dropFirst(20).map(\.id))) }
    }

    private func url(_ id: UUID) -> URL { directory.appendingPathComponent(id.uuidString).appendingPathExtension("plist") }

    func delete(ids: Set<UUID>) {
        for id in ids {
            do {
                if files.fileExists(atPath: url(id).path) { try files.removeItem(at: url(id)) }
                entries.removeAll { $0.id == id }
            } catch { errorMessage = error.localizedDescription }
        }
    }

    func deleteAll() {
        do {
            if files.fileExists(atPath: directory.path) { try files.removeItem(at: directory) }
            entries.removeAll()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }

    func show() {
        if panel == nil {
            let window = NSPanel(contentRect: CGRect(x: 0, y: 0, width: 710, height: 520),
                                 styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            window.title = "What Luno sent"
            window.isReleasedWhenClosed = false
            window.backgroundColor = NSColor(LunoPalette.light.background)
            window.contentView = NSHostingView(rootView: SentRequestsView(log: self))
            window.center()
            panel = window
        }
        NSApp.activate(ignoringOtherApps: true)
        panel?.makeKeyAndOrderFront(nil)
    }
}

struct SentRequestsView: View {
    @ObservedObject var log: SentRequestLog
    @State private var selection: UUID?
    @State private var showsHistory = false
    @State private var showsInstructions = false
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        HStack(alignment: .top, spacing: LunoDS.Spacing.lg) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Text("What Luno sent").lunoText(.title).foregroundStyle(palette.text)
                Text("The last 20 requests, kept on this Mac").lunoText(.caption).foregroundStyle(palette.secondaryText)
                ScrollView {
                    VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                        ForEach(Array(log.entries.enumerated()), id: \.element.id) { index, entry in
                            LunoCardButton(fill: isSelected(entry) ? LunoDS.Colors.lunoYellow : nil, action: { selection = entry.id }) {
                                Text(entry.provider).lunoText(.headline).foregroundStyle(palette.text)
                                Text(entry.date.formatted(date: .abbreviated, time: .shortened)).lunoText(.caption).foregroundStyle(isSelected(entry) ? palette.text : palette.secondaryText)
                            }
                            .lunoStaggerIn(index: index)
                        }
                    }
                    .padding(.trailing, LunoDS.Shadow.small.width + 2)
                    .padding(.bottom, LunoDS.Shadow.small.height + 2)
                }
                .scrollIndicators(.never)
                LunoButton(title: "Delete all", systemImage: "trash", kind: .danger, size: .small) { log.deleteAll() }
                    .disabled(log.entries.isEmpty)
            }
            .frame(width: 210)
            ScrollView {
                if let entry = log.entries.first(where: { $0.id == selection }) ?? log.entries.first {
                    detail(entry)
                } else {
                    VStack(spacing: LunoDS.Spacing.md) {
                        LunoMascotView(state: .sleeping, size: 96)
                        Text("Nothing sent yet").lunoText(.title).foregroundStyle(palette.text)
                        Text("Each question you ask appears here with the exact screenshots and text that left your Mac.")
                            .lunoText(.body).foregroundStyle(palette.secondaryText).multilineTextAlignment(.center).frame(maxWidth: 320)
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                }
            }
            .scrollIndicators(.never)
        }
        .padding(LunoDS.Spacing.lg)
        .background(palette.background)
        .overlay(alignment: .bottom) {
            if let message = log.errorMessage {
                LunoChip(title: message, systemImage: "exclamationmark", fill: LunoDS.Colors.errorRed).padding()
            }
        }
        .lunoThemed()
    }

    private func isSelected(_ entry: SentRequest) -> Bool {
        entry.id == (selection ?? log.entries.first?.id)
    }

    private func detail(_ entry: SentRequest) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.md) {
            LunoCard(tab: LunoDS.Colors.lunoYellow) {
                Text("Your question").lunoText(.caption).foregroundStyle(palette.secondaryText)
                Text(verbatim: entry.text).lunoText(.body).foregroundStyle(palette.text).textSelection(.enabled)
            }
            ForEach(entry.images.indices, id: \.self) { index in
                let capture = entry.images[index]
                LunoCard(padding: LunoDS.Spacing.sm) {
                    HStack {
                        Text(capture.label).lunoText(.headline).foregroundStyle(palette.text)
                        Spacer()
                        LunoChip(title: "\(capture.blurredRegions) blurred", systemImage: "eye.slash", fill: capture.blurredRegions > 0 ? LunoDS.Colors.lime : nil)
                    }
                    if let image = NSImage(data: capture.jpeg) {
                        Image(nsImage: image).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: LunoDS.Radius.small, style: .continuous).strokeBorder(palette.line, lineWidth: 2))
                            .padding(.top, LunoDS.Spacing.xs)
                    }
                }
            }
            if !entry.history.isEmpty {
                disclosure("Conversation included", isOpen: $showsHistory, text: entry.history.joined(separator: "\n"))
            }
            disclosure("Instructions included", isOpen: $showsInstructions, text: entry.instructions)
            LunoButton(title: "Delete this request", systemImage: "trash", kind: .danger, size: .small) { log.delete(ids: [entry.id]) }
        }
        .padding(.trailing, LunoDS.Shadow.small.width + 2)
        .padding(.bottom, LunoDS.Shadow.small.height + 2)
    }

    private func disclosure(_ title: String, isOpen: Binding<Bool>, text: String) -> some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            Button { withAnimation(LunoDS.Motion.stateChange) { isOpen.wrappedValue.toggle() } } label: {
                HStack {
                    Text(title).lunoText(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").font(LunoDS.bodyFont(size: 11, weight: .bold)).rotationEffect(.degrees(isOpen.wrappedValue ? 180 : 0))
                }
                .foregroundStyle(palette.text)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lunoPointerCursor()
            if isOpen.wrappedValue {
                Text(verbatim: text).lunoText(.callout).foregroundStyle(palette.text).textSelection(.enabled).padding(.top, LunoDS.Spacing.xs)
            }
        }
    }
}
