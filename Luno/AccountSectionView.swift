//
//  AccountSectionView.swift
//  Luno
//
//  Account block in the menu bar panel: Google sign-in, the signed-in email,
//  sign-out, and a "Check backend" button that pings every protected Worker
//  route with the user's token and shows the result for each.
//

import SwiftUI

struct AccountSectionView: View {
    @ObservedObject var authManager: AuthManager
    let backendClient: BackendClient

    @State private var routePingResults: [RoutePingResult] = []
    @State private var isCheckingBackend = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("ACCOUNT")
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundColor(DS.Colors.textTertiary)

            switch authManager.state {
            case .signedOut:
                signedOutContent
            case .waitingForBrowser:
                waitingForBrowserContent
            case .signedIn(let email):
                signedInContent(email: email)
            }

            if let lastErrorMessage = authManager.lastErrorMessage {
                Text(lastErrorMessage)
                    .font(.system(size: 11))
                    .foregroundColor(DS.Colors.destructiveText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - States

    @ViewBuilder
    private var signedOutContent: some View {
        if authManager.isBackendConfigured {
            primaryButton(title: "Sign in with Google", systemImage: "person.crop.circle") {
                routePingResults = []
                authManager.signInWithGoogle()
            }
        } else {
            Text("Backend not connected yet. Set LunoBackendBaseURL in Info.plist.")
                .font(.system(size: 11))
                .foregroundColor(DS.Colors.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var waitingForBrowserContent: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
            Text("Finish signing in in your browser…")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(DS.Colors.textSecondary)
            Spacer()
            secondaryButton(title: "Cancel") {
                authManager.cancelSignIn()
            }
        }
    }

    private func signedInContent(email: String?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Circle()
                    .fill(DS.Colors.success)
                    .frame(width: 6, height: 6)
                Text(email ?? "Signed in")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(DS.Colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                secondaryButton(title: "Sign out") {
                    routePingResults = []
                    authManager.signOut()
                }
            }

            HStack(spacing: 6) {
                secondaryButton(title: isCheckingBackend ? "Checking…" : "Check backend") {
                    Task { await checkBackend() }
                }
                .disabled(isCheckingBackend)

                #if DEBUG
                secondaryButton(title: "Copy token") {
                    Task { await authManager.copyAccessTokenToPasteboard() }
                }
                .help("Debug builds only: copies the access token for scripts/smoke-test-backend.sh")
                #endif
            }

            if !routePingResults.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(routePingResults) { pingResult in
                        routePingRow(pingResult)
                    }
                }
            }
        }
    }

    private func routePingRow(_ pingResult: RoutePingResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: pingResult.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.system(size: 10))
                .foregroundColor(pingResult.succeeded ? DS.Colors.success : DS.Colors.destructiveText)
            Text(pingResult.route)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundColor(DS.Colors.textSecondary)
            Text(pingResult.detail)
                .font(.system(size: 10))
                .foregroundColor(pingResult.providerConfigured == false ? DS.Colors.warningText : DS.Colors.textTertiary)
                .lineLimit(2)
            Spacer(minLength: 0)
            Text("\(pingResult.latencyMilliseconds)ms")
                .font(.system(size: 10, design: .monospaced))
                .foregroundColor(DS.Colors.textTertiary)
        }
    }

    private func checkBackend() async {
        isCheckingBackend = true
        routePingResults = await backendClient.pingAllProtectedRoutes()
        isCheckingBackend = false
    }

    // MARK: - Buttons

    private func primaryButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundColor(DS.Colors.textOnAccent)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: DS.CornerRadius.medium, style: .continuous)
                    .fill(DS.Colors.accent)
            )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }

    private func secondaryButton(title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundColor(DS.Colors.textSecondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .stroke(DS.Colors.borderSubtle, lineWidth: 0.8)
                )
        }
        .buttonStyle(.plain)
        .pointerCursor()
    }
}
