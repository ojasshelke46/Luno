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

/// Chrome launches this same binary as the Luno extension's native messaging
/// host, passing the extension's origin. That run relays messages and never
/// starts the app (no menu bar item, no second Luno).
@main
enum LunoMain {
    static func main() {
        if BrowserNativeHost.isHostLaunch(CommandLine.arguments) { BrowserNativeHost.run() }
        LunoApp.main()
    }
}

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
    private var notchHub: NotchHubController?
    private var onboarding: OnboardingWindowController?
    private let companionManager = CompanionManager()
    private let crashRecovery = CrashRecoveryController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        print("🌙 Luno: Starting...")
        print("🌙 Luno: Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "unknown")")

        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 0])
        LunoDS.FontFace.registerBundledFonts()
        quitOlderRunningCopies()
        let launch = crashRecovery.launch()

        menuBarPanelManager = MenuBarPanelManager(companionManager: companionManager)
        companionManager.start()
        notchHub = NotchHubController(companionManager: companionManager)
        notchHub?.start()
        // Auto-open the panel if the user still needs to do something:
        // either they haven't onboarded yet, or permissions were revoked.
        if !companionManager.hasCompletedOnboarding {
            onboarding = OnboardingWindowController(companionManager: companionManager)
            onboarding?.show()
        } else if !companionManager.allPermissionsGranted {
            menuBarPanelManager?.showPanelOnLaunch()
        }
        registerAsLoginItemIfNeeded()
        if launch.previousRunCrashed { reopenAfterCrash() }
    }

    /// The previous run died: say so once and put the user back in their latest chat.
    private func reopenAfterCrash() {
        companionManager.toasts.show(.info, "Luno restarted after a problem", detail: "Your chats are safe. The last one is open.")
        if let chatID = companionManager.chatStore?.chats.first?.id {
            NotificationCenter.default.post(name: .lunoOpenChat, object: chatID)
        }
    }

    /// Two Lunos fight over the hotkey, the microphone and the browser socket,
    /// and show two moons. The newest launch (usually Xcode's ⌘R) wins.
    private func quitOlderRunningCopies() {
        let bundleIdentifier = Bundle.main.bundleIdentifier ?? "in.luno.app"
        let currentProcessIdentifier = NSRunningApplication.current.processIdentifier
        for olderCopy in NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier)
        where olderCopy.processIdentifier != currentProcessIdentifier {
            print("🌙 Luno: quitting an older copy (pid \(olderCopy.processIdentifier))")
            olderCopy.terminate()
            Task {
                try? await Task.sleep(for: .seconds(3))
                if !olderCopy.isTerminated { olderCopy.forceTerminate() }
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        crashRecovery.terminate()
        notchHub?.stop()
        companionManager.stop()
    }

    /// Handles luno:// links. luno://auth/callback finishes Google sign-in and
    /// opens the panel so the user sees the result; a connected app shows in
    /// the hub's settings instead (opening both stacked them on each other).
    func application(_ application: NSApplication, open urls: [URL]) {
        var showsPanel = false
        for url in urls {
            // demo/reset.sh: remove what the demo made in Gmail, Calendar and GitHub.
            if url.host == "demo", url.path == "/reset" {
                Task { _ = await companionManager.demo.resetCreated() }
                continue
            }
            if url.host == "connections" {
                // Back from connecting an app in the browser.
                Task { await companionManager.connections.refresh() }
                companionManager.showSettings(tab: .connections)
                continue
            }
            showsPanel = true
            let wasSignInCallback = companionManager.authManager.handleCallbackURL(url)
            // Never log the callback URL itself: it carries a one-time sign-in code.
            print("🌙 Luno: opened via \(wasSignInCallback ? "sign-in callback" : "URL \(url.absoluteString)")")
        }
        if showsPanel { menuBarPanelManager?.showPanelFromExternalRequest() }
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
