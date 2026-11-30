//
//  MessagingPreferences.swift
//  Luno
//
//  How to reach each messaging service: the desktop app when it's
//  installed, then the web version in a background agent tab, then ask.
//  Editable per service in Settings → Apps.
//

import Foundation
import SwiftUI

nonisolated enum MessagingRoute: String, CaseIterable, Codable, Sendable {
    case app, web, ask

    var title: String {
        switch self {
        case .app: "Desktop app"
        case .web: "Web, in a background tab"
        case .ask: "Ask me"
        }
    }
}

nonisolated enum MessagingChoice: Equatable, Sendable {
    case app(InstalledApp)
    case web(URL)
    case ask(String)
}

@MainActor
enum MessagingPreferences {
    static let defaultOrder: [MessagingRoute] = [.app, .web, .ask]
    private static let key = "messagingRoutes"

    static func order(for service: MessageSlots.Service) -> [MessagingRoute] {
        let saved = UserDefaults.standard.dictionary(forKey: key)?[service.rawValue] as? [String] ?? []
        let routes = saved.compactMap(MessagingRoute.init(rawValue:))
        return routes.isEmpty ? defaultOrder : routes
    }

    static func setOrder(_ routes: [MessagingRoute], for service: MessageSlots.Service) {
        var all = UserDefaults.standard.dictionary(forKey: key) ?? [:]
        all[service.rawValue] = routes.map(\.rawValue)
        UserDefaults.standard.set(all, forKey: key)
    }

    /// The first route that works right now.
    static func choose(_ service: MessageSlots.Service, resolver: AppResolver, browserConnected: Bool,
                       order: [MessagingRoute]? = nil) -> MessagingChoice {
        for route in order ?? self.order(for: service) {
            switch route {
            case .app:
                if let app = service.bundleIDs.lazy.compactMap({ id in resolver.apps.first { $0.bundleID == id } }).first ?? resolver.resolve(service.displayName) {
                    return .app(app)
                }
            case .web:
                if browserConnected, let url = service.webURL { return .web(url) }
            case .ask:
                return .ask("\(service.displayName) isn't installed and Chrome isn't connected. Install \(service.displayName), or set up Chrome in Settings, Integrations.")
            }
        }
        return .ask("I can't reach \(service.displayName) right now.")
    }

    /// The service to use when the user didn't name one: WhatsApp if installed, else Messages.
    static func defaultService(resolver: AppResolver) -> MessageSlots.Service {
        let whatsApp = MessageSlots.Service.whatsapp.bundleIDs.contains { id in resolver.apps.contains { $0.bundleID == id } }
        return whatsApp ? .whatsapp : .messages
    }
}

/// Settings → Apps.
struct AppsSettingsPage: View {
    @ObservedObject var manager: CompanionManager
    @State private var contactsAccess = ContactDirectory.shared.hasContactsAccess
    @State private var refresh = 0
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        SettingsPage(title: "Apps", subtitle: "When you name an app, Luno uses that app. It never searches the web for an app's name.") {
            LunoCard {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                    Text("Messages: what Luno tries first").lunoText(.headline).foregroundStyle(palette.text)
                    ForEach(MessageSlots.Service.allCases, id: \.self) { service in
                        SettingRow(title: service.displayName, detail: installedDetail(service)) {
                            LunoMenu(title: service.displayName, options: Self.orders.map { ($0.map(\.rawValue).joined(separator: ","), $0.map(\.title).joined(separator: " → "), nil) },
                                     selection: Binding(get: { MessagingPreferences.order(for: service).map(\.rawValue).joined(separator: ",") },
                                                        set: { value in
                                                            MessagingPreferences.setOrder(value.split(separator: ",").compactMap { MessagingRoute(rawValue: String($0)) }, for: service)
                                                            refresh += 1
                                                        }))
                        }
                        .zIndex(Double(MessageSlots.Service.allCases.count - (MessageSlots.Service.allCases.firstIndex(of: service) ?? 0)))
                    }
                }
                .id(refresh)
            }
            .zIndex(2)
            LunoCard {
                SettingRow(title: "Contacts", detail: contactsAccess ? "Luno matches the names you say with your contacts, in English or Hindi (\u{201C}Rahul\u{201D} = \u{201C}राहुल\u{201D})." : "Let Luno match names you say with your contacts. They stay on this Mac.") {
                    if contactsAccess {
                        LunoChip(title: "On", systemImage: "checkmark", fill: LunoDS.Colors.lime)
                    } else {
                        LunoButton(title: "Use my Contacts", systemImage: "person.crop.circle", size: .small) {
                            Task { contactsAccess = await ContactDirectory.shared.requestContactsAccess() }
                        }
                    }
                }
            }
        }
    }

    static let orders: [[MessagingRoute]] = [[.app, .web, .ask], [.web, .app, .ask], [.app, .ask], [.web, .ask], [.ask]]

    private func installedDetail(_ service: MessageSlots.Service) -> String {
        let installed = service.bundleIDs.contains { id in AppResolver.shared.apps.contains { $0.bundleID == id } }
        return installed ? "Installed" : "Not installed" + (service.webURL == nil ? "" : ", web works with Chrome connected")
    }
}
