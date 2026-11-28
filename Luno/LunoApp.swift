//
//  LunoApp.swift
//  Luno
//
//  Menu bar-only companion app. No dock icon, no main window — just an
//  always-available status item in the macOS menu bar. Clicking the icon
//  opens a floating panel with companion voice controls.
//

import ServiceManagement
import SwiftUI

@main
struct LunoApp: App {
    @NSApplicationDelegateAdaptor(CompanionAppDelegate.self) var appDelegate

    var body: some Scene {
        // The app lives entirely in the menu bar panel managed by the AppDelegate.
        // This empty Settings scene satisfies SwiftUI's requirement for at least
        // one scene but is never shown (LSUIElement=true removes the app menu).
        Settings {
            EmptyView()
        }
    }
}

/// Manages the companion lifecycle: creates the menu bar panel and starts
/// the companion voice pipeline on launch.
@MainActor
final class CompanionAppDelegate: NSObject, NSApplicationDelegate {
    private var menuBarPanelManager: MenuBarPanelManager?
    private let companionManager = CompanionManager()

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("🌙 Luno: Starting...")
        print("🌙 Luno: Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")")

        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 0])

        menuBarPanelManager = MenuBarPanelManager(companionManager: companionManager)
        companionManager.start()
        // Auto-open the panel if the user still needs to do something:
        // either they haven't onboarded yet, or permissions were revoked.
        if !companionManager.hasCompletedOnboarding || !companionManager.allPermissionsGranted {
            menuBarPanelManager?.showPanelOnLaunch()
        }
        registerAsLoginItemIfNeeded()
    }

    func applicationWillTerminate(_ notification: Notification) {
        companionManager.stop()
    }

    /// Handles luno:// links. luno://auth/callback finishes Google sign-in;
    /// every link also opens the panel so the user sees the result.
    func application(_ application: NSApplication, open urls: [URL]) {
        for url in urls {
            let wasSignInCallback = companionManager.authManager.handleCallbackURL(url)
            // Never log the callback URL itself: it carries a one-time sign-in code.
            print("🌙 Luno: opened via \(wasSignInCallback ? "sign-in callback" : "URL \(url.absoluteString)")")
        }
        menuBarPanelManager?.showPanelFromExternalRequest()
    }

    /// Registers the app as a login item so it launches automatically on
    /// startup. Uses SMAppService which shows the app in System Settings >
    /// General > Login Items, letting the user toggle it off if they want.
    /// Skipped in Debug builds so development runs from Xcode don't register.
    private func registerAsLoginItemIfNeeded() {
        #if DEBUG
        return
        #else
        let loginItemService = SMAppService.mainApp
        if loginItemService.status != .enabled {
            do {
                try loginItemService.register()
                print("🌙 Luno: Registered as login item")
            } catch {
                print("⚠️ Luno: Failed to register as login item: \(error)")
            }
        }
        #endif
    }
}
