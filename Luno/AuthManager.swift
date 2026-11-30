//
//  AuthManager.swift
//  Luno
//
//  Signs the user in with Google through Supabase and keeps the session in
//  the Keychain.
//
//  Flow (OAuth with PKCE, so an intercepted code is useless on its own):
//   1. Make a random code verifier and its SHA-256 challenge.
//   2. Open the Worker's /auth/authorize in the default browser. The Worker
//      forwards to Supabase, which sends the user to Google.
//   3. Supabase redirects to luno://auth/callback?code=…; the app delegate
//      passes that URL to `handleCallbackURL`.
//   4. Exchange code + verifier at the Worker's /auth/token for a session.
//
//  Access tokens are short-lived; `validAccessToken` refreshes them shortly
//  before expiry, and only one refresh runs at a time.
//

import AppKit
import Combine
import CryptoKit
import Foundation
import Security

/// A signed-in Supabase session as stored in the Keychain.
struct AuthSession: Codable, Sendable {
    let accessToken: String
    let refreshToken: String
    let expiresAt: Date
    let userID: String
    let email: String?
}

enum AuthError: LocalizedError {
    case noPendingSignIn
    case callbackMissingCode(String?)
    case sessionExpired

    var errorDescription: String? {
        switch self {
        case .noPendingSignIn:
            return "That sign-in link wasn't started from this Mac. Click Sign in again."
        case .callbackMissingCode(let reason):
            return "Sign-in didn't finish\(reason.map { ": \($0)" } ?? ".")"
        case .sessionExpired:
            return "Your session expired. Please sign in again."
        }
    }
}

@MainActor
final class AuthManager: ObservableObject {
    enum State: Equatable {
        case signedOut
        case waitingForBrowser
        case signedIn(email: String?)
    }

    @Published private(set) var state: State = .signedOut
    @Published private(set) var lastErrorMessage: String?

    static let callbackURLString = "luno://auth/callback"

    private let backendClient: BackendClient
    private let keychainStore = KeychainStore(service: "in.luno.app.auth")
    private let keychainAccount = "supabase-session"

    private var session: AuthSession?
    private var pendingCodeVerifier: String?
    private var inFlightRefresh: Task<AuthSession, Error>?

    /// Refresh this long before the token actually expires, so a request
    /// never leaves with a token that dies in flight.
    private let refreshMarginSeconds: TimeInterval = 60

    init(backendClient: BackendClient) {
        self.backendClient = backendClient
        loadStoredSession()
        backendClient.accessTokenProvider = { [weak self] forceRefresh in
            guard let self else { throw BackendError.notSignedIn }
            return try await self.validAccessToken(forceRefresh: forceRefresh)
        }
    }

    var isBackendConfigured: Bool { backendClient.isConfigured }

    // MARK: - Sign in

    func signInWithGoogle() {
        lastErrorMessage = nil
        let codeVerifier = Self.makeCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)

        do {
            let authorizeURL = try backendClient.endpointURL(path: "/auth/authorize", queryItems: [
                URLQueryItem(name: "provider", value: "google"),
                URLQueryItem(name: "code_challenge", value: codeChallenge),
            ])
            pendingCodeVerifier = codeVerifier
            state = .waitingForBrowser
            NSWorkspace.shared.open(authorizeURL)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }

    func cancelSignIn() {
        pendingCodeVerifier = nil
        if state == .waitingForBrowser { state = .signedOut }
    }

    /// Returns true when the URL was a sign-in callback (handled or rejected),
    /// so the app delegate knows not to treat it as anything else.
    @discardableResult
    func handleCallbackURL(_ url: URL) -> Bool {
        guard url.scheme == "luno", url.host == "auth", url.path == "/callback" else { return false }

        Task { await completeSignIn(callbackURL: url) }
        return true
    }

    private func completeSignIn(callbackURL: URL) async {
        let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let queryValue: (String) -> String? = { name in components?.queryItems?.first { $0.name == name }?.value }

        do {
            guard let codeVerifier = pendingCodeVerifier else { throw AuthError.noPendingSignIn }
            guard let authorizationCode = queryValue("code") else {
                throw AuthError.callbackMissingCode(queryValue("error_description") ?? queryValue("error"))
            }

            let responseData = try await backendClient.postPublicJSON(
                path: "/auth/token",
                body: ["auth_code": authorizationCode, "code_verifier": codeVerifier]
            )
            pendingCodeVerifier = nil
            try storeSession(try Self.decodeSession(from: responseData))
            print("🔐 Signed in as \(session?.email ?? "unknown")")
        } catch {
            pendingCodeVerifier = nil
            state = session == nil ? .signedOut : .signedIn(email: session?.email)
            lastErrorMessage = error.localizedDescription
        }
    }

    // MARK: - Tokens

    func validAccessToken(forceRefresh: Bool = false) async throws -> String {
        guard let currentSession = session else { throw BackendError.notSignedIn }
        let expiresSoon = currentSession.expiresAt.timeIntervalSinceNow < refreshMarginSeconds
        if !forceRefresh && !expiresSoon {
            return currentSession.accessToken
        }
        return try await refreshedSession(using: currentSession.refreshToken).accessToken
    }

    private func refreshedSession(using refreshToken: String) async throws -> AuthSession {
        // Several requests can need a refresh at once; they all share one.
        if let inFlightRefresh {
            return try await inFlightRefresh.value
        }
        let refreshTask = Task { () throws -> AuthSession in
            let responseData = try await backendClient.postPublicJSON(
                path: "/auth/refresh",
                body: ["refresh_token": refreshToken]
            )
            return try Self.decodeSession(from: responseData)
        }
        inFlightRefresh = refreshTask
        defer { inFlightRefresh = nil }

        do {
            let newSession = try await refreshTask.value
            try storeSession(newSession)
            return newSession
        } catch let BackendError.http(statusCode, _, _) where (400...401).contains(statusCode) {
            // The refresh token itself is no longer valid: sign out locally.
            clearLocalSession()
            lastErrorMessage = AuthError.sessionExpired.localizedDescription
            throw AuthError.sessionExpired
        }
    }

    // MARK: - Sign out

    func signOut() {
        let accessToken = session?.accessToken
        clearLocalSession()
        // Revoke the session server-side too; best effort, the local copy is already gone.
        if let accessToken {
            Task {
                _ = try? await backendClient.postPublicJSON(path: "/auth/logout", body: [String: String](), bearerToken: accessToken)
            }
        }
    }

    // MARK: - Debug helpers

    #if DEBUG
    /// Copies the current access token so scripts/smoke-test-backend.sh can
    /// call the deployed Worker. Debug builds only.
    func copyAccessTokenToPasteboard() async {
        do {
            let accessToken = try await validAccessToken()
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(accessToken, forType: .string)
        } catch {
            lastErrorMessage = error.localizedDescription
        }
    }
    #endif

    // MARK: - Persistence

    /// Only the real app touches the Keychain. Test harnesses (no in.luno.app
    /// bundle) would otherwise read the user's session, or stall on a Keychain
    /// permission dialog because the item belongs to the app.
    private var usesKeychain: Bool { Bundle.main.bundleIdentifier == "in.luno.app" }

    private func loadStoredSession() {
        guard usesKeychain else { return }
        do {
            guard let storedData = try keychainStore.readData(forAccount: keychainAccount) else { return }
            let storedSession = try JSONDecoder().decode(AuthSession.self, from: storedData)
            session = storedSession
            state = .signedIn(email: storedSession.email)
        } catch {
            print("⚠️ Auth: couldn't load the stored session: \(error.localizedDescription)")
        }
    }

    private func storeSession(_ newSession: AuthSession) throws {
        if usesKeychain { try keychainStore.saveData(try JSONEncoder().encode(newSession), forAccount: keychainAccount) }
        session = newSession
        state = .signedIn(email: newSession.email)
        lastErrorMessage = nil
    }

    private func clearLocalSession() {
        session = nil
        pendingCodeVerifier = nil
        state = .signedOut
        guard usesKeychain else { return }
        do {
            try keychainStore.deleteData(forAccount: keychainAccount)
        } catch {
            print("⚠️ Auth: couldn't delete the stored session: \(error.localizedDescription)")
        }
    }

    // MARK: - Supabase token response

    private struct SupabaseTokenResponse: Decodable {
        struct User: Decodable {
            let id: String
            let email: String?
        }
        let access_token: String
        let refresh_token: String
        let expires_in: Double?
        let expires_at: Double?
        let user: User
    }

    private static func decodeSession(from data: Data) throws -> AuthSession {
        let tokenResponse = try JSONDecoder().decode(SupabaseTokenResponse.self, from: data)
        let expiresAt: Date
        if let absoluteExpiry = tokenResponse.expires_at {
            expiresAt = Date(timeIntervalSince1970: absoluteExpiry)
        } else {
            expiresAt = Date().addingTimeInterval(tokenResponse.expires_in ?? 3600)
        }
        return AuthSession(
            accessToken: tokenResponse.access_token,
            refreshToken: tokenResponse.refresh_token,
            expiresAt: expiresAt,
            userID: tokenResponse.user.id,
            email: tokenResponse.user.email
        )
    }

    // MARK: - PKCE

    /// 32 random bytes as base64url: a 43-character verifier (RFC 7636).
    private static func makeCodeVerifier() -> String {
        var randomBytes = [UInt8](repeating: 0, count: 32)
        // nil selects the default generator (same as kSecRandomDefault).
        let status = SecRandomCopyBytes(nil, randomBytes.count, &randomBytes)
        precondition(status == errSecSuccess, "SecRandomCopyBytes failed")
        return base64URLEncoded(Data(randomBytes))
    }

    private static func codeChallenge(for codeVerifier: String) -> String {
        base64URLEncoded(Data(SHA256.hash(data: Data(codeVerifier.utf8))))
    }

    private static func base64URLEncoded(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
}
