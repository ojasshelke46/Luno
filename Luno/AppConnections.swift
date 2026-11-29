//
//  AppConnections.swift
//  Luno
//
//  Gmail, Google Calendar, Notion, GitHub and Linear for agents, through
//  Composio. The Composio key lives on the Worker: the app asks it for
//  status and Connect Links, and agent threads reach their tools through
//  the Worker's /mcp relay, authenticated with the user's own Luno token.
//

import AppKit
import Combine
import os

@MainActor
final class AppConnections: ObservableObject {
    struct App: Identifiable, Equatable, Decodable {
        let app: String
        let name: String
        let connected: Bool
        let status: String?
        var id: String { app }
    }

    @Published private(set) var apps: [App] = AppConnections.defaultApps
    @Published private(set) var message = ""
    @Published private(set) var busyApp: String?

    private let backendClient: BackendClient
    private let isSignedIn: () -> Bool
    private let accessToken: () async throws -> String
    private static let logger = Logger(subsystem: "in.luno.app", category: "connections")

    static let defaultApps: [App] = [("gmail", "Gmail"), ("googlecalendar", "Google Calendar"), ("notion", "Notion"),
                                     ("github", "GitHub"), ("linear", "Linear")].map { App(app: $0.0, name: $0.1, connected: false, status: nil) }

    init(backendClient: BackendClient, isSignedIn: @escaping () -> Bool, accessToken: @escaping () async throws -> String) {
        self.backendClient = backendClient
        self.isSignedIn = isSignedIn
        self.accessToken = accessToken
    }

    var isAvailable: Bool { backendClient.isConfigured && isSignedIn() }
    var connectedApps: [App] { apps.filter(\.connected) }

    func refresh() async {
        guard isAvailable else {
            message = backendClient.isConfigured ? "Sign in to Luno to connect apps." : "Connections need Luno's backend, which isn't set up yet."
            return
        }
        do {
            struct Listing: Decodable { let apps: [App] }
            let (data, _) = try await backendClient.sendAuthorized(path: "/connections", method: "GET")
            apps = try JSONDecoder().decode(Listing.self, from: data).apps
            message = ""
        } catch {
            message = "Couldn't load connections: \(error.localizedDescription)"
        }
    }

    /// Opens Composio's Connect Link in the browser; luno://connections/callback refreshes.
    func connect(_ app: String) async {
        busyApp = app
        defer { busyApp = nil }
        do {
            struct Link: Decodable { let redirect_url: String }
            let (data, _) = try await backendClient.sendAuthorized(path: "/connections/\(app)/connect", method: "POST", jsonBody: Data("{}".utf8))
            let link = try JSONDecoder().decode(Link.self, from: data)
            guard let url = URL(string: link.redirect_url), url.scheme == "https" else { throw BrainFailure("Invalid Connect Link") }
            NSWorkspace.shared.open(url)
            message = "Finish connecting in your browser."
        } catch {
            message = "Couldn't start connecting: \(error.localizedDescription)"
        }
    }

    func disconnect(_ app: String) async {
        busyApp = app
        defer { busyApp = nil }
        do {
            _ = try await backendClient.sendAuthorized(path: "/connections/\(app)", method: "DELETE")
            await refresh()
        } catch {
            message = "Couldn't disconnect: \(error.localizedDescription)"
        }
    }

    /// Codex config for the luno_apps MCP server, or nil when apps aren't available.
    func agentMCPServer() async -> [String: Any]? {
        guard isAvailable, let mcp = try? backendClient.endpointURL(path: "/mcp"), let token = try? await accessToken() else { return nil }
        return ["url": mcp.absoluteString, "http_headers": ["Authorization": "Bearer \(token)"],
                "startup_timeout_sec": 20, "tool_timeout_sec": 120]
    }
}
