//
//  BackendClient.swift
//  Luno
//
//  Every network call Luno makes goes through this client, to Luno's own
//  Cloudflare Worker. The Worker holds every provider key; the app holds
//  only the signed-in user's Supabase session.
//
//  One long-lived URLSession is reused for everything so TLS connections to
//  the Worker stay warm (creating a session per request costs a handshake and
//  can corrupt the connection pool).
//

import Foundation

enum BackendError: LocalizedError {
    case notConfigured
    case notSignedIn
    case invalidResponse
    case http(statusCode: Int, code: String?, message: String)

    var errorDescription: String? {
        switch self {
        case .notConfigured:
            return "The Luno backend URL isn't set yet (LunoBackendBaseURL in Info.plist)."
        case .notSignedIn:
            return "Sign in to use this."
        case .invalidResponse:
            return "The backend sent a response Luno couldn't read."
        case .http(let statusCode, let code, let message):
            return "Backend error \(statusCode)\(code.map { " (\($0))" } ?? ""): \(message)"
        }
    }
}

/// One Server-Sent Event from a streaming route.
struct ServerSentEvent: Sendable {
    let eventName: String?
    let data: String
}

/// Result of pinging one protected route with the signed-in user's token.
struct RoutePingResult: Identifiable, Sendable {
    let route: String
    let succeeded: Bool
    let providerConfigured: Bool?
    let detail: String
    let latencyMilliseconds: Int
    var id: String { route }
}

/// One usage record for POST /usage.
struct UsageEvent: Encodable, Sendable {
    let kind: String
    var route: String? = nil
    var provider: String? = nil
    var model: String? = nil
    var inputTokens: Int? = nil
    var outputTokens: Int? = nil
    var audioMilliseconds: Int? = nil
    var latencyMilliseconds: Int? = nil

    enum CodingKeys: String, CodingKey {
        case kind, route, provider, model
        case inputTokens = "input_tokens"
        case outputTokens = "output_tokens"
        case audioMilliseconds = "audio_ms"
        case latencyMilliseconds = "latency_ms"
    }
}

@MainActor
final class BackendClient {
    /// Routes that require a signed-in user, checked by `pingAllProtectedRoutes`.
    static let protectedRoutes = ["/stt", "/tts", "/bedrock/chat", "/gemini/chat", "/usage"]

    let baseURL: URL?

    /// Supplies a valid access token; `forceRefresh` is true after a 401.
    /// Set by AuthManager so this client never stores tokens itself.
    var accessTokenProvider: ((_ forceRefresh: Bool) async throws -> String)?

    private let urlSession: URLSession

    init(baseURL: URL? = BackendClient.configuredBaseURL(), configuration: URLSessionConfiguration = .default) {
        self.baseURL = baseURL
        configuration.timeoutIntervalForRequest = 30
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        self.urlSession = URLSession(configuration: configuration)
    }

    /// The Worker URL: the `LUNO_BACKEND_BASE_URL` environment variable when
    /// set (for `wrangler dev` from Xcode's scheme), otherwise Info.plist.
    static func configuredBaseURL() -> URL? {
        let environmentOverride = ProcessInfo.processInfo.environment["LUNO_BACKEND_BASE_URL"]
        let configuredValue = environmentOverride ?? AppBundleConfiguration.stringValue(forKey: "LunoBackendBaseURL")
        guard let configuredValue, !configuredValue.isEmpty else { return nil }
        return URL(string: configuredValue.trimmingCharacters(in: CharacterSet(charactersIn: "/")))
    }

    var isConfigured: Bool { baseURL != nil }

    func endpointURL(path: String, queryItems: [URLQueryItem] = []) throws -> URL {
        guard let baseURL else { throw BackendError.notConfigured }
        var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        if !queryItems.isEmpty { components?.queryItems = queryItems }
        guard let url = components?.url else { throw BackendError.notConfigured }
        return url
    }

    // MARK: - Warm-up

    /// Opens the TLS connection to the Worker early (at launch) so the first
    /// real request doesn't pay for the handshake.
    func warmUpConnection() {
        guard let healthURL = try? endpointURL(path: "/health") else { return }
        let startedAt = Date()
        Task {
            _ = try? await urlSession.data(from: healthURL)
            print("🌐 Backend warm-up: \(Int(Date().timeIntervalSince(startedAt) * 1000))ms")
        }
    }

    // MARK: - Public (pre-sign-in) calls

    /// For the sign-in routes, which can't carry a token yet.
    func postPublicJSON(path: String, body: some Encodable, bearerToken: String? = nil) async throws -> Data {
        var request = URLRequest(url: try endpointURL(path: path))
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearerToken {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await urlSession.data(for: request)
        try Self.throwIfUnsuccessful(data: data, response: response)
        return data
    }

    // MARK: - Signed-in calls

    /// Sends a request with the user's access token. On a 401 it refreshes the
    /// token once and retries, so an expired token never surfaces as an error.
    func sendAuthorized(
        path: String,
        method: String = "POST",
        jsonBody: Data? = nil,
        extraHeaders: [String: String] = [:]
    ) async throws -> (Data, HTTPURLResponse) {
        var lastResponse: (Data, HTTPURLResponse)?
        for attempt in 0..<2 {
            let request = try await authorizedRequest(
                url: try endpointURL(path: path),
                method: method,
                jsonBody: jsonBody,
                extraHeaders: extraHeaders,
                forceTokenRefresh: attempt > 0
            )
            let (data, response) = try await urlSession.data(for: request)
            guard let httpResponse = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
            lastResponse = (data, httpResponse)
            if httpResponse.statusCode != 401 { break }
        }
        guard let (data, httpResponse) = lastResponse else { throw BackendError.invalidResponse }
        try Self.throwIfUnsuccessful(data: data, response: httpResponse)
        return (data, httpResponse)
    }

    /// Streams a POST route that answers with Server-Sent Events
    /// (/bedrock/chat, /gemini/chat).
    func streamServerSentEvents(path: String, jsonBody: Data, onSend: @escaping () -> Void = {}) -> AsyncThrowingStream<ServerSentEvent, Error> {
        AsyncThrowingStream { continuation in
            let streamingTask = Task {
                do {
                    let (bytes, response) = try await authorizedEventStream(path: path, jsonBody: jsonBody, onSend: onSend)
                    guard let httpResponse = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
                    guard (200..<300).contains(httpResponse.statusCode) else {
                        var errorBody = Data()
                        for try await byte in bytes { errorBody.append(byte) }
                        try Self.throwIfUnsuccessful(data: errorBody, response: httpResponse)
                        return
                    }

                    var pendingEventName: String?
                    var pendingDataLines: [String] = []
                    // AsyncBytes.lines may skip empty lines. SSE needs those
                    // delimiters to dispatch an event before the connection closes.
                    func consumeLine(_ line: String) {
                        if line.isEmpty {
                            if !pendingDataLines.isEmpty {
                                continuation.yield(ServerSentEvent(eventName: pendingEventName, data: pendingDataLines.joined(separator: "\n")))
                            }
                            pendingEventName = nil
                            pendingDataLines = []
                        } else if line.hasPrefix("event:") {
                            pendingEventName = line.dropFirst("event:".count).trimmingCharacters(in: .whitespaces)
                        } else if line.hasPrefix("data:") {
                            pendingDataLines.append(String(line.dropFirst("data:".count)).trimmingCharacters(in: .whitespaces))
                        }
                    }
                    var lineBytes = Data()
                    for try await byte in bytes {
                        if byte == 10 {
                            if lineBytes.last == 13 { lineBytes.removeLast() }
                            consumeLine(String(decoding: lineBytes, as: UTF8.self))
                            lineBytes.removeAll(keepingCapacity: true)
                        } else {
                            lineBytes.append(byte)
                        }
                    }
                    if !lineBytes.isEmpty { consumeLine(String(decoding: lineBytes, as: UTF8.self)) }
                    if !pendingDataLines.isEmpty {
                        continuation.yield(ServerSentEvent(eventName: pendingEventName, data: pendingDataLines.joined(separator: "\n")))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in streamingTask.cancel() }
        }
    }

    private func authorizedEventStream(path: String, jsonBody: Data, onSend: () -> Void) async throws -> (URLSession.AsyncBytes, URLResponse) {
        for attempt in 0..<2 {
            let request = try await authorizedRequest(url: endpointURL(path: path), method: "POST", jsonBody: jsonBody,
                                                      extraHeaders: ["Accept": "text/event-stream"], forceTokenRefresh: attempt == 1)
            try Task.checkCancellation()
            onSend()
            let (bytes, response) = try await urlSession.bytes(for: request)
            if attempt == 0, (response as? HTTPURLResponse)?.statusCode == 401 {
                bytes.task.cancel()
                continue
            }
            return (bytes, response)
        }
        throw BackendError.invalidResponse
    }

    /// Opens a WebSocket to /stt or /tts with the user's token in the handshake.
    /// Pass `forceTokenRefresh` after a handshake was refused with 401.
    func openWebSocket(path: String, queryItems: [URLQueryItem] = [], forceTokenRefresh: Bool = false) async throws -> URLSessionWebSocketTask {
        guard var webSocketComponents = URLComponents(url: try endpointURL(path: path, queryItems: queryItems), resolvingAgainstBaseURL: false) else {
            throw BackendError.notConfigured
        }
        // http:// (local wrangler dev) becomes ws://, https:// becomes wss://.
        let isLocalPlainHTTP = webSocketComponents.scheme == "http"
        webSocketComponents.scheme = isLocalPlainHTTP ? "ws" : "wss"
        guard let webSocketURL = webSocketComponents.url else { throw BackendError.notConfigured }

        let request = try await authorizedRequest(url: webSocketURL, method: "GET", jsonBody: nil, extraHeaders: [:], forceTokenRefresh: forceTokenRefresh)
        let webSocketTask = urlSession.webSocketTask(with: request)
        webSocketTask.resume()
        return webSocketTask
    }

    func recordUsage(_ events: [UsageEvent]) async throws {
        let body = try JSONEncoder().encode(["events": events])
        _ = try await sendAuthorized(path: "/usage", jsonBody: body)
    }

    // MARK: - Pings

    /// Proves auth works on every protected route without calling any
    /// provider: the Worker answers right after verifying the token.
    func pingAllProtectedRoutes() async -> [RoutePingResult] {
        var results: [RoutePingResult] = []
        for route in Self.protectedRoutes {
            results.append(await pingRoute(route))
        }
        return results
    }

    func pingRoute(_ route: String) async -> RoutePingResult {
        let startedAt = Date()
        func elapsedMilliseconds() -> Int { Int(Date().timeIntervalSince(startedAt) * 1000) }

        do {
            let (data, _) = try await sendAuthorized(path: route, method: "GET", extraHeaders: ["X-Luno-Ping": "1"])
            let pingBody = try JSONDecoder().decode(PingResponseBody.self, from: data)
            let providerConfigured = pingBody.providerConfigured
            return RoutePingResult(
                route: route,
                succeeded: pingBody.ok,
                providerConfigured: providerConfigured,
                detail: providerConfigured ? "authenticated" : "authenticated · provider key not added yet",
                latencyMilliseconds: elapsedMilliseconds()
            )
        } catch {
            return RoutePingResult(route: route, succeeded: false, providerConfigured: nil, detail: error.localizedDescription, latencyMilliseconds: elapsedMilliseconds())
        }
    }

    private struct PingResponseBody: Decodable {
        let ok: Bool
        let providerConfigured: Bool
        enum CodingKeys: String, CodingKey {
            case ok
            case providerConfigured = "provider_configured"
        }
    }

    // MARK: - Helpers

    private func authorizedRequest(
        url: URL,
        method: String,
        jsonBody: Data?,
        extraHeaders: [String: String],
        forceTokenRefresh: Bool
    ) async throws -> URLRequest {
        guard let accessTokenProvider else { throw BackendError.notSignedIn }
        let accessToken = try await accessTokenProvider(forceTokenRefresh)

        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = jsonBody
        }
        for (headerName, headerValue) in extraHeaders {
            request.setValue(headerValue, forHTTPHeaderField: headerName)
        }
        return request
    }

    private struct WorkerErrorBody: Decodable {
        struct Detail: Decodable {
            let code: String?
            let message: String?
        }
        let error: Detail?
    }

    private struct SupabaseErrorBody: Decodable {
        let error_description: String?
        let msg: String?
        let message: String?
    }

    private static func throwIfUnsuccessful(data: Data, response: URLResponse) throws {
        guard let httpResponse = response as? HTTPURLResponse else { throw BackendError.invalidResponse }
        guard !(200..<300).contains(httpResponse.statusCode) else { return }

        if let workerError = try? JSONDecoder().decode(WorkerErrorBody.self, from: data), let detail = workerError.error {
            throw BackendError.http(statusCode: httpResponse.statusCode, code: detail.code, message: detail.message ?? "Request failed.")
        }
        if let supabaseError = try? JSONDecoder().decode(SupabaseErrorBody.self, from: data) {
            let message = supabaseError.error_description ?? supabaseError.msg ?? supabaseError.message ?? "Request failed."
            throw BackendError.http(statusCode: httpResponse.statusCode, code: nil, message: message)
        }
        let bodyPreview = String(data: data.prefix(200), encoding: .utf8) ?? ""
        throw BackendError.http(statusCode: httpResponse.statusCode, code: nil, message: bodyPreview.isEmpty ? "Request failed." : bodyPreview)
    }
}
