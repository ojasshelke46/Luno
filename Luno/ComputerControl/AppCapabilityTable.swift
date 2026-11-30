//
//  AppCapabilityTable.swift
//  Luno
//
//  Which background method works in which app, for clicking, typing and
//  scrolling: seeded from testing, then kept up to date from every step Luno
//  takes. When Accessibility keeps failing for an app's clicks (some
//  Electron and canvas apps), the driver goes straight to per-process events.
//

import Foundation

@MainActor
final class AppCapabilityTable {
    enum Kind: String, Codable, CaseIterable, Sendable { case click, type, scroll }
    enum Method: String, Codable, Sendable { case accessibility, events }

    struct Tally: Codable, Equatable, Sendable {
        var worked = 0
        var failed = 0
    }

    /// bundle id → "click.accessibility" → tally.
    private(set) var entries: [String: [String: Tally]] = [:]
    private let url: URL?

    /// Starting knowledge (from the background tests and real apps).
    static let seeds: [String: [Kind: Method]] = [
        "net.whatsapp.WhatsApp": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.apple.finder": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.apple.Notes": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.apple.mail": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.apple.MobileSMS": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.spotify.client": [.click: .accessibility, .type: .events, .scroll: .events],
        "com.tinyspeck.slackmacgap": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.microsoft.VSCode": [.click: .accessibility, .type: .accessibility, .scroll: .events],
        "com.google.Chrome": [.click: .accessibility, .type: .accessibility, .scroll: .events],
    ]

    init(url: URL? = AppCapabilityTable.defaultURL) {
        self.url = url
        if let url, let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode([String: [String: Tally]].self, from: data) {
            entries = saved
        }
    }

    /// Only the real app keeps the table on disk (harnesses pass their own file or none).
    static var defaultURL: URL? {
        guard Bundle.main.bundleIdentifier == "in.luno.app" else { return nil }
        return FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Luno/app-capabilities.json")
    }

    static func kind(of action: ComputerAction) -> Kind? {
        switch action {
        case .click, .doubleClick, .rightClick: .click
        case .typeText, .setValue, .key: .type
        case .scroll, .scrollTo: .scroll
        default: nil
        }
    }

    func record(bundleID: String?, action: ComputerAction, route: ComputerActionResult.Route, succeeded: Bool) {
        guard let bundleID, let kind = Self.kind(of: action) else { return }
        let method: Method
        switch route {
        case .accessibility: method = .accessibility
        case .events: method = .events
        default: return
        }
        let key = "\(kind.rawValue).\(method.rawValue)"
        var tally = entries[bundleID]?[key] ?? Tally()
        if succeeded { tally.worked += 1 } else { tally.failed += 1 }
        entries[bundleID, default: [:]][key] = tally
        save()
    }

    /// The method to try first: what has worked here, else the seed, else Accessibility.
    func preferred(_ kind: Kind, bundleID: String?) -> Method {
        guard let bundleID else { return .accessibility }
        let ax = entries[bundleID]?["\(kind.rawValue).accessibility"] ?? Tally()
        let events = entries[bundleID]?["\(kind.rawValue).events"] ?? Tally()
        // Accessibility that keeps failing while events work: skip it.
        if ax.failed >= 2, ax.worked == 0, events.worked > 0 { return .events }
        return Self.seeds[bundleID]?[kind] == .events && ax.worked == 0 ? .events : .accessibility
    }

    private func save() {
        guard let url, let data = try? JSONEncoder().encode(entries) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
