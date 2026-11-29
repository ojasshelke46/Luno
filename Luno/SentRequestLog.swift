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
    var body: some View {
        VStack(alignment: .leading) {
            HSplitView {
                VStack(alignment: .leading) {
                    Text("Recent brain requests").font(.headline)
                    Text("Last 20 on this Mac").font(.caption).foregroundStyle(.secondary)
                    List(log.entries, selection: $selection) { entry in
                        VStack(alignment: .leading) {
                            Text(entry.provider)
                            Text(entry.date.formatted(date: .abbreviated, time: .standard)).font(.caption)
                        }.tag(entry.id)
                    }
                    Button("Delete all") { log.deleteAll() }
                        .disabled(log.entries.isEmpty).pointerCursor()
                }.frame(minWidth: 150, idealWidth: 180)
                ScrollView {
                    if let entry = log.entries.first(where: { $0.id == selection }) ?? log.entries.first {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(verbatim: entry.text).textSelection(.enabled)
                            ForEach(entry.images.indices, id: \.self) { index in
                                let capture = entry.images[index]
                                Text("\(capture.label) · \(capture.blurredRegions) blurred regions").font(.caption)
                                if let image = NSImage(data: capture.jpeg) { Image(nsImage: image).resizable().scaledToFit() }
                            }
                            if !entry.history.isEmpty {
                                DisclosureGroup("Conversation included") { Text(verbatim: entry.history.joined(separator: "\n")).textSelection(.enabled) }
                            }
                            DisclosureGroup("Instructions included") { Text(verbatim: entry.instructions).textSelection(.enabled) }
                            Button("Delete request") { log.delete(ids: [entry.id]) }.pointerCursor()
                        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                    } else { Text("No requests saved.").foregroundStyle(.secondary) }
                }.frame(minWidth: 260)
            }
            if let message = log.errorMessage { Text(message).font(.caption) }
        }.padding()
    }
}
