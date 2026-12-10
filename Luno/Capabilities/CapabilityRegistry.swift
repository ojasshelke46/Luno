//
//  CapabilityRegistry.swift
//  Luno
//
//  What Luno can do right now, from live state: the browser extension and its
//  tabs, computer-control permissions, the background driver, file making,
//  WhatsApp, connected apps, each brain and system controls. Every lane gets
//  its short "What you can do right now" block on every turn, and the refusal
//  guard asks it whether an "I can't" is true.
//

import AppKit
import Combine
import CoreGraphics

@MainActor
final class CapabilityRegistry: ObservableObject {
    enum ID: String, CaseIterable, Sendable {
        case drawing, browser, computerControl, backgroundDriver, files, whatsapp, connectedApps, brain, systemControls
    }

    struct Capability: Equatable, Sendable {
        let id: ID
        let available: Bool
        /// One line for the prompt: "Chrome via the Luno extension (6 tabs): search, read and act on pages in background tabs".
        let summary: String
        /// Why not, in plain words, when unavailable.
        let reason: String?
    }

    /// Live state, as closures so tests can set any combination.
    struct Sources {
        var browserName: () -> String? = { nil }
        var tabCount: () -> Int? = { nil }
        var accessibility: () -> Bool = { AXIsProcessTrusted() }
        var screenRecording: () -> Bool = { CGPreflightScreenCaptureAccess() }
        var whatsAppInstalled: () -> Bool = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "net.whatsapp.WhatsApp") != nil }
        var connectedApps: () -> [String] = { [] }
        /// (name, ready) in priority order.
        var brains: () -> [(String, Bool)] = { [] }
        var fileFormats: () -> [FileFormat] = { FileFormat.allCases }
    }

    var sources: Sources

    init(sources: Sources = Sources()) {
        self.sources = sources
    }

    func capability(_ id: ID) -> Capability {
        switch id {
        case .drawing:
            // Ink on a transparent layer: it never needs an element, a permission or an app.
            return .init(id: id, available: true, summary: Self.drawingSummary, reason: nil)
        case .browser:
            if let name = sources.browserName() {
                let tabs = sources.tabCount().map { " (\($0) tab\($0 == 1 ? "" : "s") open)" } ?? ""
                return .init(id: id, available: true, summary: "\(name) through the Luno extension\(tabs): search Google, open sites, read pages, fill forms and click in background tabs without touching the user's tab", reason: nil)
            }
            return .init(id: id, available: false, summary: "Chrome", reason: "Chrome isn't connected to Luno. Set up the extension in Settings, Integrations")
        case .computerControl:
            let ax = sources.accessibility()
            return .init(id: id, available: ax, summary: "Mac apps: open, click, type, scroll and read any app's window",
                         reason: ax ? nil : "Accessibility permission is off for Luno (System Settings, Privacy and Security, Accessibility)")
        case .backgroundDriver:
            let ready = sources.accessibility() && sources.screenRecording()
            return .init(id: id, available: ready, summary: "work in apps in the background with its own ghost cursor, never moving the user's cursor or taking focus",
                         reason: ready ? nil : "Background control needs Accessibility and Screen Recording for Luno")
        case .files:
            let formats = sources.fileFormats().map(\.displayName)
            return .init(id: id, available: !formats.isEmpty, summary: "make files on the Mac (\(formats.joined(separator: ", "))), saved to the Desktop or where asked", reason: nil)
        case .whatsapp:
            let app = sources.whatsAppInstalled()
            let web = sources.browserName() != nil
            let how = [app ? "the WhatsApp app" : nil, web ? "WhatsApp Web in a background tab" : nil].compactMap { $0 }.joined(separator: " or ")
            return .init(id: id, available: app || web, summary: "send WhatsApp messages through \(how), after the user confirms",
                         reason: app || web ? nil : "WhatsApp isn't installed and Chrome isn't connected")
        case .connectedApps:
            let apps = sources.connectedApps()
            return .init(id: id, available: !apps.isEmpty, summary: "connected apps: \(apps.joined(separator: ", ")) (read and act through their APIs)",
                         reason: apps.isEmpty ? "No apps are connected yet (Settings, Integrations)" : nil)
        case .brain:
            let ready = sources.brains().filter(\.1).map(\.0)
            return .init(id: id, available: !ready.isEmpty, summary: "brains: \(ready.joined(separator: ", "))",
                         reason: ready.isEmpty ? "No brain is signed in" : nil)
        case .systemControls:
            return .init(id: id, available: true, summary: "brightness, volume, dark mode, Wi-Fi, Bluetooth, Do Not Disturb, opening apps, URLs and any Settings pane", reason: nil)
        }
    }

    static let drawingSummary = "Drawing: available everywhere on screen, including images, PDFs, videos and empty space. No element needed (arrows, curved arrows, circles, boxes, underlines, highlights, brackets, labels, numbered steps, freehand)"

    var all: [Capability] { ID.allCases.map(capability) }
    /// What can run right now; the ResponsePlanner reads it every turn.
    var availableIDs: Set<ID> { Set(all.filter(\.available).map(\.id)) }

    /// The block every lane sees, every turn.
    func promptBlock() -> String {
        let available = all.filter(\.available)
        let unavailable = all.filter { !$0.available }.compactMap(\.reason)
        var lines = ["What you (Luno) can do right now, for real, on this Mac:"]
        lines += available.map { "- \($0.summary)" }
        if !unavailable.isEmpty { lines.append("Not available now: " + unavailable.joined(separator: "; ") + ".") }
        lines.append("Never say you can't do something on this list; Luno does it.")
        return lines.joined(separator: "\n")
    }

    /// What an intent needs; nil when nothing special.
    static func requirement(for intent: Intent) -> ID? {
        switch intent {
        case .answer, .point, .circleQuery: nil
        case .systemSetting: .systemControls
        case .makeFile: .files
        case .browserTask: .browser
        case .appTask: .computerControl
        case .message: .whatsapp
        case .job: .brain
        case .compare: nil
        case .insertText: .computerControl
        }
    }

    /// nil when the intent can run; otherwise the real, specific reason.
    func blocker(for intent: Intent) -> String? {
        guard let id = Self.requirement(for: intent) else { return nil }
        let needed = capability(id)
        if needed.available { return nil }
        // The web also works without the extension: a background agent searches.
        if id == .browser, capability(.brain).available { return nil }
        return needed.reason
    }
}
