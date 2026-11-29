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
    @Environment(\.lunoPalette) private var palette

    var body: some View {
        LunoCard(padding: LunoDS.Spacing.sm) {
            VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
                Text("Account").lunoText(.headline).foregroundStyle(palette.text)
                switch authManager.state {
                case .signedOut: signedOutContent
                case .waitingForBrowser: waitingForBrowserContent
                case .signedIn(let email): signedInContent(email: email)
                }
                if let lastErrorMessage = authManager.lastErrorMessage {
                    HStack(alignment: .top, spacing: LunoDS.Spacing.xs) {
                        LunoChip(title: "Problem", systemImage: "exclamationmark", fill: LunoDS.Colors.errorRed)
                        Text(lastErrorMessage).lunoText(.callout).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var signedOutContent: some View {
        if authManager.isBackendConfigured {
            LunoButton(title: "Sign in with Google", systemImage: "person.crop.circle", kind: .primary) {
                routePingResults = []
                authManager.signInWithGoogle()
            }
        } else {
            Text("Backend not connected yet. Set LunoBackendBaseURL in Info.plist.")
                .lunoText(.callout).foregroundStyle(palette.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var waitingForBrowserContent: some View {
        HStack(spacing: LunoDS.Spacing.xs) {
            LunoWorkingDots().foregroundStyle(palette.text)
            Text("Finish signing in in your browser…").lunoText(.callout).foregroundStyle(palette.text)
            Spacer()
            LunoButton(title: "Cancel", size: .small) { authManager.cancelSignIn() }
        }
    }

    private func signedInContent(email: String?) -> some View {
        VStack(alignment: .leading, spacing: LunoDS.Spacing.sm) {
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoChip(title: "Signed in", systemImage: "checkmark", fill: LunoDS.Colors.researchGreen)
                Text(email ?? "").lunoText(.callout).foregroundStyle(palette.text).lineLimit(1).truncationMode(.middle)
                Spacer()
            }
            HStack(spacing: LunoDS.Spacing.xs) {
                LunoButton(title: "Check backend", size: .small, isWorking: isCheckingBackend) { Task { await checkBackend() } }
                #if DEBUG
                LunoButton(title: "Copy token", size: .small) { Task { await authManager.copyAccessTokenToPasteboard() } }
                    .lunoTooltip("Debug builds only: for scripts/smoke-test-backend.sh")
                #endif
                Spacer()
                LunoButton(title: "Sign out", size: .small) {
                    routePingResults = []
                    authManager.signOut()
                }
            }
            if !routePingResults.isEmpty {
                VStack(alignment: .leading, spacing: LunoDS.Spacing.xxs) {
                    ForEach(routePingResults) { pingResult in routePingRow(pingResult) }
                }
            }
        }
    }

    private func routePingRow(_ pingResult: RoutePingResult) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: LunoDS.Spacing.xs) {
            Image(systemName: pingResult.succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(LunoDS.bodyFont(size: 11, weight: .bold))
                .foregroundStyle(pingResult.succeeded ? LunoDS.Colors.researchGreen : LunoDS.Colors.errorRed)
                .background(Circle().fill(LunoDS.Colors.ink).padding(1))
            Text(pingResult.route).lunoText(.callout).foregroundStyle(palette.text)
            Text(pingResult.detail).lunoText(.caption)
                .foregroundStyle(palette.secondaryText)
                .lineLimit(2)
            Spacer(minLength: 0)
            Text("\(pingResult.latencyMilliseconds) ms").lunoText(.caption).monospacedDigit().foregroundStyle(palette.secondaryText)
        }
    }

    private func checkBackend() async {
        isCheckingBackend = true
        routePingResults = await backendClient.pingAllProtectedRoutes()
        isCheckingBackend = false
    }
}
